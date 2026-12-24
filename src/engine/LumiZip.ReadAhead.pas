unit LumiZip.ReadAhead;

{ Opens and reads the files that come next, several at once. The first time a file is opened the virus scanner looks at
  it, and a network drive has to answer: one after another, small files wait far longer than they take to read. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.SyncObjs,
  LumiZip.Types;
{$ENDREGION}

type
  { the disk does not give what is in a file }
  EReadProblem = class(EArchiveProblem);

  { a file that was opened. Stream: it is too large to be read ahead, whoever takes it frees it }
  TReadFile = record
    Data: TBytes;
    Stream: TFileStream;
    Failure: string;
  end;

  TReadAhead = class
  private type
    TSlot = record
      Content: TReadFile;
      Ready: TEvent;
    end;
  private
    FPaths: TArray<string>;
    FSlots: TArray<TSlot>;
    { slots that may be filled }
    FRoom: TSemaphore;
    FThreads: TArray<TThread>;
    FNext: Integer;
    FTaken: Integer;
    FStopping: Boolean;
    procedure Run;
  public
    constructor Create(const APaths: TArray<string>);
    destructor Destroy; override;
    { the files in the order they were given }
    function Take: TReadFile;
  end;

{ 0: the end of the file. TStream.Read says that too when the disk refuses (a part that is locked, a network that is
  gone); this raises EReadProblem }
function ReadPart(AInput: TFileStream; var ABuffer; ACount: Integer): Integer;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math;
{$ENDREGION}

const
  { most of the time they wait for the virus scanner }
  ThreadMax = 32;
  SlotMax = 256;
  { must not be more than a block of the compressors }
  SmallSize = 256 * 1024;

function ReadPart(AInput: TFileStream; var ABuffer; ACount: Integer): Integer;
begin
  Result := FileRead(AInput.Handle, ABuffer, ACount);
  if Result < 0 then
    raise EReadProblem.Create(Tr('파일을 읽을 수 없습니다. ') + SysErrorMessage(GetLastOSError));
end;

function ReadFileAt(const APath: string): TReadFile;
begin
  Result := Default(TReadFile);
  try
    var Input := TFileStream.Create(LongPath(APath), fmOpenRead or fmShareDenyNone);
    try
      var Size := Input.Size;
      if Size > SmallSize then
      begin
        Result.Stream := Input;
        Input := nil;
        Exit;
      end;
      SetLength(Result.Data, Size);
      var Count := 0;
      while Count < Size do
      begin
        var Part := ReadPart(Input, Result.Data[Count], Size - Count);
        if Part = 0 then
          Break;
        Inc(Count, Part);
      end;
      SetLength(Result.Data, Count);
    finally
      Input.Free;
    end;
  except
    on Problem: Exception do
      Result.Failure := Problem.Message;
  end;
end;

constructor TReadAhead.Create(const APaths: TArray<string>);
begin
  inherited Create;
  FPaths := APaths;
  FNext := -1;
  SetLength(FSlots, Min(Length(APaths), SlotMax));
  for var I := 0 to High(FSlots) do
    FSlots[I].Ready := TEvent.Create(nil, False, False, '');
  FRoom := TSemaphore.Create(nil, Length(FSlots), MaxInt, '');
  SetLength(FThreads, Min(Length(APaths), ThreadMax));
  for var I := 0 to High(FThreads) do
  begin
    FThreads[I] := TThread.CreateAnonymousThread(Run);
    FThreads[I].FreeOnTerminate := False;
    FThreads[I].Start;
  end;
end;

destructor TReadAhead.Destroy;
begin
  FStopping := True;
  for var I := 0 to High(FThreads) do
    FRoom.Release;
  for var Worker in FThreads do
  begin
    Worker.WaitFor;
    Worker.Free;
  end;
  for var I := 0 to High(FSlots) do
  begin
    FSlots[I].Content.Stream.Free;
    FSlots[I].Ready.Free;
  end;
  FRoom.Free;
  inherited;
end;

procedure TReadAhead.Run;
begin
  while True do
  begin
    FRoom.WaitFor(INFINITE);
    if FStopping then
      Break;
    var Place := TInterlocked.Increment(FNext);
    if Place > High(FPaths) then
      Break;
    { no more are under way than there are slots: this one is empty }
    var Slot := Place mod Length(FSlots);
    FSlots[Slot].Content := ReadFileAt(FPaths[Place]);
    FSlots[Slot].Ready.SetEvent;
  end;
end;

function TReadAhead.Take: TReadFile;
begin
  var Slot := FTaken mod Length(FSlots);
  Inc(FTaken);
  FSlots[Slot].Ready.WaitFor(INFINITE);
  Result := FSlots[Slot].Content;
  FSlots[Slot].Content := Default(TReadFile);
  FRoom.Release;
end;

end.
