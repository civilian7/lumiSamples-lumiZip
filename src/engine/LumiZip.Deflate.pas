unit LumiZip.Deflate;

{ Deflate (and Zstandard) on every core. The data of all files is cut into blocks of 1 MB; worker threads compress them side by side and
  the caller takes the results back in order. A block starts with the 32 KB before it as its dictionary and ends on a
  byte boundary, so the blocks of one file, put together, are one ordinary deflate stream, and next to nothing is lost
  in size. A checksum is made per block too and put together by the caller (CombineCrc).
  A Zstandard block is a frame of its own: the format allows several in a row.
  LZMA2 blocks are cut and joined by LumiZip.StreamPacker, as LumiZip.Lzma2 plans it. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.SyncObjs,
  System.Generics.Collections,
  LumiZip.Crypto,
  LumiZip.Lzma2,
  LumiZip.Types;
{$ENDREGION}

const
  DeflateBlockSize = 1 shl 20;
  ZstdBlockSize = 4 shl 20;

type
  { bcStore: kept as it is, only the checksum is made }
  TBlockCodec = (bcStore, bcDeflate, bcZstd, bcLzma2);

  TDeflateBlock = class
  private
    FReady: TEvent;
    FFailure: string;
  public
    Input: TBytes;
    InputSize: Integer;
    Dictionary: TBytes;
    { of a large file: the worker reads the input itself, InputSize bytes from Offset on, and what is before them for the
      dictionary. The file must not change its size until the block is finished }
    SourcePath: string;
    Offset: Int64;
    DictionarySize: Integer;
    { bcLzma2: the end mark stays behind the data }
    Last: Boolean;
    { bcLzma2, which takes long: State is told about Progress bytes while the block is packed, and may stop it }
    State: TJobState;
    Progress: Int64;
    Codec: TBlockCodec;
    Output: TBytes;
    OutputSize: Integer;
    Crc: Cardinal;
    { not nil: the worker makes the keys for a new salt as well. That takes longer than to pack a small file }
    Password: TBytes;
    Salt: TBytes;
    Aes: TZipAes;
    { the caller's }
    Owner: TObject;
    First: Boolean;
    constructor Create;
    destructor Destroy; override;
  end;

  TDeflatePool = class
  private
    FLevel: Integer;
    FPlan: TLzma2Plan;
    FThreads: TArray<TThread>;
    FWork: TQueue<TDeflateBlock>;
    FLock: TCriticalSection;
    FAvailable: TSemaphore;
    FStopping: Boolean;
    procedure Run;
    procedure PackLzma2(APacker: TLzma2Packer; ABlock: TDeflateBlock);
  public
    constructor Create(AThreads, ALevel: Integer);
    constructor CreateLzma2(const APlan: TLzma2Plan);
    destructor Destroy; override;
    procedure Submit(ABlock: TDeflateBlock);
    { waits for the block; raises what went wrong with it }
    procedure Finish(ABlock: TDeflateBlock);
    function ThreadCount: Integer;
  end;

{ the checksum of two pieces of data, one after the other, from the checksum of each }
function CombineCrc(AFirst, ASecond: Cardinal; ASecondSize: Int64): Cardinal;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.ZLib,
  LumiZip.Codec;
{$ENDREGION}

type
  TCrcMatrix = array[0..31] of Cardinal;

function Multiply(const AMatrix: TCrcMatrix; AVector: Cardinal): Cardinal;
begin
  Result := 0;
  var Row := 0;
  while AVector <> 0 do
  begin
    if Odd(AVector) then
      Result := Result xor AMatrix[Row];
    AVector := AVector shr 1;
    Inc(Row);
  end;
end;

procedure Square(out AResult: TCrcMatrix; const AMatrix: TCrcMatrix);
begin
  for var I := 0 to 31 do
    AResult[I] := Multiply(AMatrix, AMatrix[I]);
end;

{ zlib's crc32_combine: AFirst taken through ASecondSize zero bytes by squaring the operator of one zero bit }
function CombineCrc(AFirst, ASecond: Cardinal; ASecondSize: Int64): Cardinal;
var
  Odds, Evens: TCrcMatrix;
begin
  if ASecondSize <= 0 then
    Exit(AFirst);
  Odds[0] := $EDB88320;
  for var I := 1 to 31 do
    Odds[I] := Cardinal(1) shl (I - 1);
  Square(Evens, Odds);
  Square(Odds, Evens);
  repeat
    Square(Evens, Odds);
    if Odd(ASecondSize) then
      AFirst := Multiply(Evens, AFirst);
    ASecondSize := ASecondSize shr 1;
    if ASecondSize = 0 then
      Break;
    Square(Odds, Evens);
    if Odd(ASecondSize) then
      AFirst := Multiply(Odds, AFirst);
    ASecondSize := ASecondSize shr 1;
  until ASecondSize = 0;
  Result := AFirst xor ASecond;
end;

{ TDeflateBlock }

constructor TDeflateBlock.Create;
begin
  inherited Create;
  FReady := TEvent.Create(nil, True, False, '');
end;

destructor TDeflateBlock.Destroy;
begin
  Aes.Free;
  FReady.Free;
  inherited;
end;

{ TDeflatePool }

constructor TDeflatePool.Create(AThreads, ALevel: Integer);
begin
  inherited Create;
  FLevel := ALevel;
  FLock := TCriticalSection.Create;
  FWork := TQueue<TDeflateBlock>.Create;
  FAvailable := TSemaphore.Create(nil, 0, MaxInt, '');
  SetLength(FThreads, AThreads);
  for var I := 0 to High(FThreads) do
  begin
    FThreads[I] := TThread.CreateAnonymousThread(Run);
    FThreads[I].FreeOnTerminate := False;
    FThreads[I].Start;
  end;
end;

constructor TDeflatePool.CreateLzma2(const APlan: TLzma2Plan);
begin
  FPlan := APlan;
  Create(APlan.Threads, APlan.Level);
end;

destructor TDeflatePool.Destroy;
begin
  FStopping := True;
  for var I := 0 to High(FThreads) do
    FAvailable.Release;
  for var Worker in FThreads do
  begin
    Worker.WaitFor;
    Worker.Free;
  end;
  FAvailable.Free;
  FWork.Free;
  FLock.Free;
  inherited;
end;

function TDeflatePool.ThreadCount: Integer;
begin
  Result := Length(FThreads);
end;

procedure TDeflatePool.Submit(ABlock: TDeflateBlock);
begin
  FLock.Enter;
  try
    FWork.Enqueue(ABlock);
  finally
    FLock.Leave;
  end;
  FAvailable.Release;
end;

procedure TDeflatePool.Finish(ABlock: TDeflateBlock);
begin
  ABlock.FReady.WaitFor(INFINITE);
  if ABlock.FFailure = '' then
    Exit;
  { a cancelled job says so itself }
  if ABlock.State <> nil then
    ABlock.State.Check;
  raise EArchiveProblem.Create(ABlock.FFailure);
end;

procedure TDeflatePool.PackLzma2(APacker: TLzma2Packer; ABlock: TDeflateBlock);
begin
  var Told: Int64 := 0;
  APacker.Pack(FPlan, ABlock.Dictionary, ABlock.Input, ABlock.InputSize, ABlock.Output, ABlock.OutputSize,
    procedure(ADone: Integer)
    begin
      if FStopping then
        raise EJobCancelled.Create('LZMA2');
      if ABlock.State = nil then
        Exit;
      var Reached := if ADone >= ABlock.InputSize then ABlock.Progress
        else ABlock.Progress * ADone div ABlock.InputSize;
      ABlock.State.Advance(Reached - Told);
      Told := Reached;
    end);
  if not ABlock.Last then
  begin
    Dec(ABlock.OutputSize);
    SetLength(ABlock.Output, ABlock.OutputSize);
  end;
  { large, and not needed any more }
  ABlock.Dictionary := nil;
  ABlock.Input := nil;
end;

procedure CompressBlock(var AStream: z_stream; ABlock: TDeflateBlock);
const
  { a sync flush adds an empty stored block }
  FlushRoom = 64;
begin
  if ResetDeflate(AStream) <> Z_OK then
    raise EArchiveProblem.Create('deflateReset');
  if Length(ABlock.Dictionary) > 0 then
    SetDeflateDictionary(AStream, @ABlock.Dictionary[0], Length(ABlock.Dictionary));

  SetLength(ABlock.Output, DeflateLimit(AStream, ABlock.InputSize) + FlushRoom);
  AStream.next_in := if ABlock.InputSize > 0 then @ABlock.Input[0] else nil;
  AStream.avail_in := ABlock.InputSize;
  AStream.next_out := @ABlock.Output[0];
  AStream.avail_out := Length(ABlock.Output);
  var Status := StepDeflate(AStream, if ABlock.Last then Z_FINISH else Z_SYNC_FLUSH);
  if (Status <> (if ABlock.Last then Z_STREAM_END else Z_OK)) or (AStream.avail_in <> 0) or
    (AStream.avail_out = 0) then
    raise EArchiveProblem.CreateFmt('deflate: %d', [Status]);
  ABlock.OutputSize := Length(ABlock.Output) - Integer(AStream.avail_out);
end;

{ our 1 .. 9 as Zstandard's 1 .. 22: 9 still takes seconds, not minutes }
function ZstdLevel(ALevel: Integer): Integer;
begin
  Result := if ALevel <= 2 then 1 else if ALevel <= 4 then 3 else if ALevel = 5 then 5 else if ALevel <= 7 then 7 else 15;
end;

procedure CompressFrame(AContext: Pointer; ABlock: TDeflateBlock; ALevel: Integer);
begin
  if AContext = nil then
    raise EArchiveProblem.Create(Tr('Zstandard 에는 lumiarc.dll 이 필요합니다.'));
  SetLength(ABlock.Output, ZstdLimit(ABlock.InputSize));
  var Size := CompressZstd(AContext, @ABlock.Output[0], Length(ABlock.Output), PByte(ABlock.Input), ABlock.InputSize,
    ZstdLevel(ALevel));
  if Size < 0 then
    raise EArchiveProblem.Create('Zstandard');
  ABlock.OutputSize := Size;
end;

{ AReader: the file of the block before, most often the same }
procedure ReadInput(var AReader: TFileStream; var AReaderPath: string; ABlock: TDeflateBlock);
begin
  if AReaderPath <> ABlock.SourcePath then
  begin
    AReaderPath := '';
    FreeAndNil(AReader);
    AReader := TFileStream.Create(LongPath(ABlock.SourcePath), fmOpenRead or fmShareDenyNone);
    AReaderPath := ABlock.SourcePath;
  end;
  SetLength(ABlock.Dictionary, ABlock.DictionarySize);
  SetLength(ABlock.Input, ABlock.InputSize);
  AReader.Position := ABlock.Offset - ABlock.DictionarySize;
  try
    if ABlock.DictionarySize > 0 then
      AReader.ReadBuffer(ABlock.Dictionary[0], ABlock.DictionarySize);
    AReader.ReadBuffer(ABlock.Input[0], ABlock.InputSize);
  except
    on Problem: EStreamError do
      raise EArchiveProblem.Create(Tr('파일을 읽을 수 없습니다: ') + ABlock.SourcePath + ' ' + Problem.Message);
  end;
end;

procedure TDeflatePool.Run;
var
  Stream: z_stream;
begin
  var Reader: TFileStream := nil;
  var ReaderPath := '';
  var Started := StartDeflate(Stream, FLevel) = Z_OK;
  var Zstd: Pointer := nil;
  var Lzma2: TLzma2Packer := nil;
  try
    while True do
    begin
      FAvailable.WaitFor(INFINITE);
      if FStopping then
        Break;
      var Block: TDeflateBlock;
      FLock.Enter;
      try
        Block := FWork.Dequeue;
      finally
        FLock.Leave;
      end;

      try
        if Block.SourcePath <> '' then
          ReadInput(Reader, ReaderPath, Block);
        if Block.InputSize > 0 then
          Block.Crc := UpdateCrc(0, @Block.Input[0], Block.InputSize);
        case Block.Codec of
          bcDeflate:
            begin
              if not Started then
                raise EArchiveProblem.Create('deflateInit2');
              CompressBlock(Stream, Block);
            end;
          bcZstd:
            begin
              if Zstd = nil then
                Zstd := OpenZstd(True);
              CompressFrame(Zstd, Block, FLevel);
            end;
          bcLzma2:
            begin
              if Lzma2 = nil then
                Lzma2 := TLzma2Packer.Create;
              PackLzma2(Lzma2, Block);
            end;
          bcStore:
            begin
              Block.Output := Block.Input;
              Block.OutputSize := Block.InputSize;
            end;
        end;
        if Block.Password <> nil then
        begin
          Block.Salt := TZipAes.RandomSalt(AesStrength256);
          Block.Aes := TZipAes.Create(Block.Password, Block.Salt, AesStrength256);
        end;
        { given back here, side by side; the caller may store a whole file instead }
        if Block.SourcePath <> '' then
          Block.Input := nil;
      except
        on Problem: Exception do
          Block.FFailure := Problem.Message;
      end;
      Block.FReady.SetEvent;
    end;
  finally
    Reader.Free;
    CloseZstd(Zstd, True);
    Lzma2.Free;
    if Started then
      EndDeflate(Stream);
  end;
end;

end.
