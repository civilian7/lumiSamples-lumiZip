unit LumiZip.Segments;

{ One large file read on every core. Inflating needs the 32 KB before each byte, so a file in a ZIP can only be read from
  its start, on one core. lumiZip lets go of what came before at every 4 MB of a large file and notes in the archive's
  directory where those segments start: they can be read side by side. The data stays an ordinary deflate stream.
  A stored file can be cut anywhere.

  For large files other programs made, TSideWriter at least takes the checksum and the writing off the thread that
  inflates. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.SyncObjs,
  System.Generics.Collections,
  LumiZip.Types;
{$ENDREGION}

const
  SegmentSize = 4 shl 20;

type
  TSegment = record
    Position: Int64;      { from the start of the item's data }
    PackedSize: Integer;
    Size: Integer;
  end;

  TSegmentPlan = record
    Segments: TArray<TSegment>;
    { as in the ZIP header: 0 stored, 8 deflate, 93 Zstandard }
    Method: Word;
    { larger segments for very large files: the table must fit into 64 KB }
    class function SizeFor(ASize: Int64): Int64; static;
    class function ForStored(ASize: Int64): TSegmentPlan; static;
    class function ToBytes(ASegmentSize: Cardinal; const APackedSizes: TArray<Cardinal>): TBytes; static;
    { no segments when the table does not go with the item's sizes }
    class function FromBytes(const ATable: TBytes; AMethod: Word; ASize, APackedSize: Int64): TSegmentPlan; static;
  end;

  { takes filled buffers over and gives an empty one back; a thread makes the checksum and writes }
  TSideWriter = class
  public const
    BufferSize = 1 shl 19;
    WorthSize = 8 shl 20;
  private const
    BufferCount = 6;
  private type
    TFilled = record
      Buffer: TBytes;
      Count: Integer;
    end;
  private
    FTarget: TStream;
    FThread: TThread;
    FFilled: TThreadedQueue<TFilled>;
    FEmpty: TThreadedQueue<TBytes>;
    FCrc: Cardinal;
    FFailed: Boolean;
    { what went wrong, until it is raised }
    FProblem: TObject;
    procedure Run;
    procedure CheckFailure;
  public
    constructor Create(ATarget: TStream);
    destructor Destroy; override;
    procedure Write(var ABuffer: TBytes; ACount: Integer);
    { all is written; the checksum }
    function Finish: Cardinal;
  end;

{ the data starts at ADataPosition of the archive; the checksum of what was written }
function DecodeSegments(const AArchive: string; ADataPosition: Int64; const APlan: TSegmentPlan; ATarget: TStream;
  AState: TJobState): Cardinal;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.ZLib,
  System.Compress.Codec,
  System.Compress.Blocks,
  LumiZip.Volumes;
{$ENDREGION}

const
  TableVersion = 1;
  TableHead = 5;
  MaxSegments = 8000;
  { a segment is held in memory whole: a table that asks for more is not ours }
  MaxSegmentSize = 256 shl 20;
  MaxThreads = 16;

{ TSegmentPlan }

class function TSegmentPlan.SizeFor(ASize: Int64): Int64;
begin
  Result := SegmentSize;
  while ASize div Result >= MaxSegments do
    Result := Result * 2;
end;

class function TSegmentPlan.ForStored(ASize: Int64): TSegmentPlan;
begin
  Result.Method := 0;
  SetLength(Result.Segments, (ASize + SegmentSize - 1) div SegmentSize);
  for var I := 0 to High(Result.Segments) do
  begin
    Result.Segments[I].Position := Int64(I) * SegmentSize;
    Result.Segments[I].Size := Min(SegmentSize, ASize - Result.Segments[I].Position);
    Result.Segments[I].PackedSize := Result.Segments[I].Size;
  end;
end;

class function TSegmentPlan.ToBytes(ASegmentSize: Cardinal; const APackedSizes: TArray<Cardinal>): TBytes;
begin
  SetLength(Result, TableHead + Length(APackedSizes) * SizeOf(Cardinal));
  Result[0] := TableVersion;
  PCardinal(@Result[1])^ := ASegmentSize;
  Move(APackedSizes[0], Result[TableHead], Length(APackedSizes) * SizeOf(Cardinal));
end;

class function TSegmentPlan.FromBytes(const ATable: TBytes; AMethod: Word; ASize, APackedSize: Int64): TSegmentPlan;
begin
  Result := Default(TSegmentPlan);
  if (Length(ATable) <= TableHead) or (ATable[0] <> TableVersion) then
    Exit;
  var Step: Int64 := PCardinal(@ATable[1])^;
  var Count := (Length(ATable) - TableHead) div SizeOf(Cardinal);
  if (Step <= 0) or (Step > MaxSegmentSize) or ((ASize + Step - 1) div Step <> Count) then
    Exit;

  var Segments: TArray<TSegment>;
  SetLength(Segments, Count);
  var Position: Int64 := 0;
  for var I := 0 to Count - 1 do
  begin
    var Size: Cardinal := PCardinal(@ATable[TableHead + I * SizeOf(Cardinal)])^;
    if (Size = 0) or (Size > 2 * MaxSegmentSize) then
      Exit;
    Segments[I].Position := Position;
    Segments[I].PackedSize := Size;
    Segments[I].Size := Min(Step, ASize - I * Step);
    Inc(Position, Size);
  end;
  if Position = APackedSize then
  begin
    Result.Segments := Segments;
    Result.Method := AMethod;
  end;
end;

{ DecodeSegments }

type
  TSlot = class
    Ready: TEvent;
    Output: TBytes;
    Crc: Cardinal;
    Failure: string;
    constructor Create;
    destructor Destroy; override;
  end;

constructor TSlot.Create;
begin
  inherited Create;
  Ready := TEvent.Create(nil, False, False, '');
end;

destructor TSlot.Destroy;
begin
  Ready.Free;
  inherited;
end;

{ AInput is kept from one segment to the next }
procedure ReadSegment(ASource: TStream; ADataPosition: Int64; const ASegment: TSegment; AMethod: Word;
  ALast: Boolean; var AInflater: z_stream; AZstd: Pointer; var AInput: TBytes; ASlot: TSlot);
begin
  if Length(ASlot.Output) < ASegment.Size then
    SetLength(ASlot.Output, ASegment.Size);
  ASource.Position := ADataPosition + ASegment.Position;
  if AMethod = 0 then
    ASource.ReadBuffer(ASlot.Output[0], ASegment.Size)
  else
  begin
    if Length(AInput) < ASegment.PackedSize then
      SetLength(AInput, ASegment.PackedSize);
    ASource.ReadBuffer(AInput[0], ASegment.PackedSize);
    if AMethod = 93 then
    begin
      if DecompressZstd(AZstd, @ASlot.Output[0], ASegment.Size, @AInput[0], ASegment.PackedSize) <> ASegment.Size then
        raise EArchiveProblem.Create(Tr('압축 데이터가 손상되었습니다.'));
      ASlot.Crc := UpdateCrc(0, @ASlot.Output[0], ASegment.Size);
      Exit;
    end;
    ResetInflate(AInflater);
    AInflater.next_in := @AInput[0];
    AInflater.avail_in := ASegment.PackedSize;
    AInflater.next_out := @ASlot.Output[0];
    AInflater.avail_out := ASegment.Size;
    var Status := StepInflate(AInflater, Z_SYNC_FLUSH);
    { the last one ends the stream, the others end at a flush with nothing left over }
    if (Status <> (if ALast then Z_STREAM_END else Z_OK)) or (AInflater.avail_out <> 0) or
      (AInflater.avail_in <> 0) then
      raise EArchiveProblem.Create(Tr('압축 데이터가 손상되었습니다.'));
  end;
  ASlot.Crc := UpdateCrc(0, @ASlot.Output[0], ASegment.Size);
end;

function DecodeSegments(const AArchive: string; ADataPosition: Int64; const APlan: TSegmentPlan; ATarget: TStream;
  AState: TJobState): Cardinal;
begin
  Result := 0;
  var Plan := APlan;
  var Count := Length(Plan.Segments);
  var ThreadCount := Min(Min(TThread.ProcessorCount, MaxThreads), Count);
  { a worker takes a permit before a segment, the writer gives it back after it: what is ahead of the writer always
    fits into the slots }
  var Slots: TArray<TSlot>;
  SetLength(Slots, ThreadCount + 4);
  var Permits := TSemaphore.Create(nil, Length(Slots), MaxInt, '');
  var Next := -1;
  var Stopping := False;
  var Threads: TArray<TThread>;
  SetLength(Threads, ThreadCount);
  try
    for var I := 0 to High(Slots) do
      Slots[I] := TSlot.Create;

    var Work: TProc := procedure
      var
        Inflater: z_stream;
      begin
        var Input: TBytes := nil;
        var Source: TVolumeReader := nil;
        var Started := StartInflate(Inflater) = Z_OK;
        var Zstd := if Plan.Method = 93 then OpenZstd(False) else nil;
        try
          while True do
          begin
            Permits.WaitFor(INFINITE);
            var Index := TInterlocked.Increment(Next);
            if Stopping or (Index >= Count) then
              Break;
            var Slot := Slots[Index mod Length(Slots)];
            try
              if not Started then
                raise EArchiveProblem.Create('inflateInit2');
              if Source = nil then
                Source := TVolumeReader.Create(AArchive);
              ReadSegment(Source, ADataPosition, Plan.Segments[Index], Plan.Method, Index = Count - 1, Inflater, Zstd,
                Input, Slot);
            except
              on Problem: Exception do
                Slot.Failure := Problem.Message;
            end;
            Slot.Ready.SetEvent;
          end;
        finally
          Source.Free;
          CloseZstd(Zstd, False);
          if Started then
            EndInflate(Inflater);
        end;
      end;
    for var I := 0 to High(Threads) do
    begin
      Threads[I] := TThread.CreateAnonymousThread(Work);
      Threads[I].FreeOnTerminate := False;
      Threads[I].Start;
    end;

    for var I := 0 to Count - 1 do
    begin
      AState.Check;
      var Slot := Slots[I mod Length(Slots)];
      Slot.Ready.WaitFor(INFINITE);
      if Slot.Failure <> '' then
        raise EArchiveProblem.Create(Slot.Failure);
      var Size := Plan.Segments[I].Size;
      ATarget.WriteBuffer(Slot.Output[0], Size);
      Result := CombineCrc(Result, Slot.Crc, Size);
      Permits.Release;
      AState.Advance(Size);
    end;
  finally
    Stopping := True;
    for var Worker in Threads do
      if Worker <> nil then
        Permits.Release;
    for var Worker in Threads do
      if Worker <> nil then
      begin
        Worker.WaitFor;
        Worker.Free;
      end;
    for var Slot in Slots do
      Slot.Free;
    Permits.Free;
  end;
end;

{ TSideWriter }

constructor TSideWriter.Create(ATarget: TStream);
begin
  inherited Create;
  FTarget := ATarget;
  FFilled := TThreadedQueue<TFilled>.Create(BufferCount + 1, INFINITE, INFINITE);
  FEmpty := TThreadedQueue<TBytes>.Create(BufferCount + 1, INFINITE, INFINITE);
  for var I := 1 to BufferCount do
  begin
    var Buffer: TBytes := nil;
    SetLength(Buffer, BufferSize);
    FEmpty.PushItem(Buffer);
  end;
  FThread := TThread.CreateAnonymousThread(Run);
  FThread.FreeOnTerminate := False;
  FThread.Start;
end;

destructor TSideWriter.Destroy;
begin
  if FThread <> nil then
  begin
    FFilled.PushItem(Default(TFilled));
    FThread.WaitFor;
    FThread.Free;
  end;
  FFilled.Free;
  FEmpty.Free;
  FProblem.Free;
  inherited;
end;

procedure TSideWriter.CheckFailure;
begin
  if not FFailed then
    Exit;
  var Problem := FProblem;
  FProblem := nil;
  if Problem = nil then
    raise EJobCancelled.Create('');
  raise Problem;
end;

procedure TSideWriter.Run;
begin
  while True do
  begin
    var Filled := FFilled.PopItem;
    if Filled.Count = 0 then
      Break;
    if not FFailed then
      try
        FCrc := UpdateCrc(FCrc, @Filled.Buffer[0], Filled.Count);
        FTarget.WriteBuffer(Filled.Buffer[0], Filled.Count);
      except
        FProblem := TObject(AcquireExceptionObject);
        FFailed := True;
      end;
    { also after a failure: the other side waits for buffers until it sees it }
    FEmpty.PushItem(Filled.Buffer);
  end;
end;

procedure TSideWriter.Write(var ABuffer: TBytes; ACount: Integer);
begin
  var Filled: TFilled;
  Filled.Buffer := ABuffer;
  Filled.Count := ACount;
  FFilled.PushItem(Filled);
  ABuffer := FEmpty.PopItem;
  CheckFailure;
end;

function TSideWriter.Finish: Cardinal;
begin
  FFilled.PushItem(Default(TFilled));
  FThread.WaitFor;
  FreeAndNil(FThread);
  CheckFailure;
  Result := FCrc;
end;

end.
