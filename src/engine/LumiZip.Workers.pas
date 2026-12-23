unit LumiZip.Workers;

{ Items of an archive that do not depend on each other, taken out side by side. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  LumiZip.Types,
  LumiZip.Volumes;
{$ENDREGION}

type
  TItemWork = reference to procedure(ASource: TVolumeReader; AItem: TArchiveItem);

  { takes everything and keeps nothing }
  TNullStream = class(TStream)
  public
    function Read(var ABuffer; ACount: Longint): Longint; override;
    function Write(const ABuffer; ACount: Longint): Longint; override;
    function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
  end;

{ every thread reads through a stream of its own and takes the next item until none is left. An item that fails is a
  problem of AState, the others go on }
procedure ForEachItem(const AFileName: string; const AItems: TArchiveItems; AThreads: Integer; AState: TJobState;
  const AWork: TItemWork);

{ AWork(0) .. AWork(ACount - 1), side by side. The first that fails ends it and its problem is raised here }
procedure ForEachIndex(ACount, AThreads: Integer; const AWork: TProc<Integer>);

implementation

{$REGION 'uses'}
uses
  System.Math,
  System.SyncObjs;
{$ENDREGION}

function TNullStream.Read(var ABuffer; ACount: Longint): Longint;
begin
  Result := 0;
end;

function TNullStream.Write(const ABuffer; ACount: Longint): Longint;
begin
  Result := ACount;
end;

function TNullStream.Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64;
begin
  Result := 0;
end;

procedure ForEachIndex(ACount, AThreads: Integer; const AWork: TProc<Integer>);
begin
  var Next := -1;
  var Failure: TObject := nil;
  var Work: TProc := procedure
    begin
      try
        while Failure = nil do
        begin
          var Place := TInterlocked.Increment(Next);
          if Place >= ACount then
            Break;
          AWork(Place);
        end;
      except
        var Problem := TObject(AcquireExceptionObject);
        if TInterlocked.CompareExchange(Failure, Problem, nil) <> nil then
          Problem.Free;
      end;
    end;

  var Threads: TArray<TThread>;
  SetLength(Threads, Max(Min(AThreads, ACount) - 1, 0));
  for var I := 0 to High(Threads) do
  begin
    Threads[I] := TThread.CreateAnonymousThread(Work);
    Threads[I].FreeOnTerminate := False;
    Threads[I].Start;
  end;
  Work();
  for var Worker in Threads do
  begin
    Worker.WaitFor;
    Worker.Free;
  end;
  if Failure <> nil then
    raise Failure;
end;

procedure ForEachItem(const AFileName: string; const AItems: TArchiveItems; AThreads: Integer; AState: TJobState;
  const AWork: TItemWork);
begin
  var Next := -1;
  var Guard := TCriticalSection.Create;
  var Failure := '';
  var Work: TProc := procedure
    begin
      try
        var Source := TVolumeReader.Create(AFileName);
        try
          while not AState.Cancelled do
          begin
            var Index := TInterlocked.Increment(Next);
            if Index > High(AItems) then
              Break;
            try
              AWork(Source, AItems[Index]);
            except
              on EJobCancelled do
                Break;
              on Problem: Exception do
                AState.AddProblem(AItems[Index].Path + ': ' + Problem.Message);
            end;
            AState.ItemDone;
          end;
        finally
          Source.Free;
        end;
      except
        on Problem: Exception do
        begin
          Guard.Enter;
          Failure := Problem.Message;
          Guard.Leave;
        end;
      end;
    end;

  var Threads: TArray<TThread>;
  SetLength(Threads, Max(Min(Min(TThread.ProcessorCount, AThreads), Length(AItems)) - 1, 0));
  try
    for var I := 0 to High(Threads) do
    begin
      Threads[I] := TThread.CreateAnonymousThread(Work);
      Threads[I].FreeOnTerminate := False;
      Threads[I].Start;
    end;
    Work();
  finally
    for var Worker in Threads do
      if Worker <> nil then
      begin
        Worker.WaitFor;
        Worker.Free;
      end;
    Guard.Free;
  end;
  if Failure <> '' then
    raise EArchiveProblem.Create(Failure);
  AState.Check;
end;

end.
