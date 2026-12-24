unit LumiZip.Cab;

{ Cabinets (.cab), unpacked by Windows' own cabinet.dll: it knows every method (MSZIP, LZX, Quantum) and goes on in the
  next file of a set. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  LumiZip.Types;
{$ENDREGION}

type
  TCabArchive = class(TArchive)
  protected
    function GetFormatName: string; override;
  public
    { raises when it is damaged }
    constructor Create(const AFileName: string; AState: TJobState);
    procedure Extract(const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState); override;
    { items that have other names (ANames) in this cabinet than their own. It does not begin AState }
    class procedure ExtractNamed(const AFileName: string; const ANames: TArray<string>; const AItems: TArchiveItems;
      ASink: TExtractSink; AState: TJobState); static;
  end;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.Classes,
  System.DateUtils,
  System.Generics.Collections;
{$ENDREGION}

type
  TFdiError = record
    Code: Integer;
    Kind: Integer;
    Failed: LongBool;
  end;

  PFdiNotice = ^TFdiNotice;
  TFdiNotice = record
    Size: Integer;
    Text1, Text2, Text3: PAnsiChar;
    Context: Pointer;
    FileHandle: NativeInt;
    Date, Time, Attributes: Word;
    SetId, CabinetIndex, FolderIndex: Word;
    Error: Integer;
  end;

  TFdiAllocate = function(ASize: Cardinal): Pointer; cdecl;
  TFdiRelease = procedure(AMemory: Pointer); cdecl;
  TFdiOpen = function(AName: PAnsiChar; AFlags, AMode: Integer): NativeInt; cdecl;
  TFdiTransfer = function(AFile: NativeInt; ABuffer: Pointer; ACount: Cardinal): Cardinal; cdecl;
  TFdiClose = function(AFile: NativeInt): Integer; cdecl;
  TFdiSeek = function(AFile: NativeInt; ADistance, AOrigin: Integer): Integer; cdecl;
  TFdiNotify = function(AKind: Integer; ANotice: PFdiNotice): NativeInt; cdecl;

function FDICreate(AAllocate: TFdiAllocate; ARelease: TFdiRelease; AOpen: TFdiOpen; ARead, AWrite: TFdiTransfer;
  AClose: TFdiClose; ASeek: TFdiSeek; AProcessor: Integer; var AError: TFdiError): Pointer; cdecl;
  external 'cabinet.dll';
function FDICopy(AHandle: Pointer; AName, APath: PAnsiChar; AFlags: Integer; ANotify: TFdiNotify; ADecrypt,
  AContext: Pointer): LongBool; cdecl; external 'cabinet.dll';
function FDIDestroy(AHandle: Pointer): LongBool; cdecl; external 'cabinet.dll';

const
  NoticeCopy = 2;
  NoticeClose = 3;
  NoticeNext = 4;

type
  { one run through a cabinet }
  TCabRun = class
  public
    FileName: string;
    State: TJobState;
    Index: Integer;
    { what is being unpacked }
    Target: TStream;
    TargetProc: TFunc<string, PFdiNotice, TStream>;
    CloseProc: TProc<Boolean>;
    { nothing more is wanted }
    Enough: Boolean;
    Failure: string;
    Cancelled: Boolean;
    { a next file of the set was asked for }
    Missing: string;
    procedure Run;
  end;

  { cabinet.dll knows one kind of file }
  TCabFile = class
    Run: TCabRun;
    { nil: Run.Target }
    Source: TStream;
    destructor Destroy; override;
  end;

destructor TCabFile.Destroy;
begin
  Source.Free;
  inherited;
end;

function OnAllocate(ASize: Cardinal): Pointer; cdecl;
begin
  try
    GetMem(Result, ASize);
  except
    Result := nil;
  end;
end;

procedure OnRelease(AMemory: Pointer); cdecl;
begin
  FreeMem(AMemory);
end;

{ the name begins with the run's address: there is no other way for it to come here }
function OnOpen(AName: PAnsiChar; AFlags, AMode: Integer): NativeInt; cdecl;
begin
  Result := -1;
  try
    var Name := string(UTF8String(AName));
    var Run := TCabRun(Pointer(NativeInt(StrToInt64('$' + Copy(Name, 1, 16)))));
    Name := Copy(Name, 18);
    { a name, never a path: the cabinet is not to lead anywhere else }
    var Path := if Name = '' then Run.FileName else ExtractFilePath(Run.FileName) + ExtractFileName(Name);
    if not FileExists(Path) then
    begin
      Run.Missing := ExtractFileName(Path);
      Exit;
    end;
    var Opened := TCabFile.Create;
    Opened.Run := Run;
    try
      Opened.Source := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
    except
      Opened.Free;
      Exit;
    end;
    Result := NativeInt(Pointer(Opened));
  except
    Result := -1;
  end;
end;

procedure Keep(ARun: TCabRun; AProblem: Exception);
begin
  if AProblem is EJobCancelled then
    ARun.Cancelled := True
  else if ARun.Failure = '' then
    ARun.Failure := AProblem.Message;
end;

function OnRead(AFile: NativeInt; ABuffer: Pointer; ACount: Cardinal): Cardinal; cdecl;
begin
  var Opened := TCabFile(Pointer(AFile));
  try
    Opened.Run.State.Check;
    Result := Opened.Source.Read(ABuffer^, ACount);
  except
    on Problem: Exception do
    begin
      Keep(Opened.Run, Problem);
      Result := High(Cardinal);
    end;
  end;
end;

function OnWrite(AFile: NativeInt; ABuffer: Pointer; ACount: Cardinal): Cardinal; cdecl;
begin
  var Opened := TCabFile(Pointer(AFile));
  try
    Opened.Run.State.Check;
    Opened.Run.Target.WriteBuffer(ABuffer^, ACount);
    Opened.Run.State.Advance(ACount);
    Result := ACount;
  except
    on Problem: Exception do
    begin
      Keep(Opened.Run, Problem);
      Result := High(Cardinal);
    end;
  end;
end;

function OnClose(AFile: NativeInt): Integer; cdecl;
begin
  TCabFile(Pointer(AFile)).Free;
  Result := 0;
end;

function OnSeek(AFile: NativeInt; ADistance, AOrigin: Integer): Integer; cdecl;
begin
  try
    Result := TCabFile(Pointer(AFile)).Source.Seek(Int64(ADistance), TSeekOrigin(AOrigin));
  except
    Result := -1;
  end;
end;

function OnNotice(AKind: Integer; ANotice: PFdiNotice): NativeInt; cdecl;
const
  NameIsUtf8 = $80;
begin
  Result := 0;
  var Run := TCabRun(ANotice.Context);
  try
    case AKind of
      NoticeCopy:
      begin
        Run.State.Check;
        if Run.Enough then
          Exit(-1);
        var Name := if ANotice.Attributes and NameIsUtf8 <> 0 then string(UTF8String(ANotice.Text1))
          else string(AnsiString(ANotice.Text1));
        Run.Target := Run.TargetProc(Name, ANotice);
        Inc(Run.Index);
        if Run.Target <> nil then
        begin
          var Opened := TCabFile.Create;
          Opened.Run := Run;
          Result := NativeInt(Pointer(Opened));
        end;
      end;
      NoticeClose:
      begin
        TCabFile(Pointer(ANotice.FileHandle)).Free;
        Run.Target := nil;
        Run.CloseProc(True);
        Result := 1;
      end;
      NoticeNext:
        { it was not there, or not the right one: it would ask for ever }
        if ANotice.Error <> 0 then
        begin
          if Run.Missing = '' then
            Run.Missing := string(AnsiString(ANotice.Text1));
          Result := -1;
        end;
    end;
  except
    on Problem: Exception do
    begin
      Keep(Run, Problem);
      Result := -1;
    end;
  end;
end;

procedure TCabRun.Run;
begin
  var Error := Default(TFdiError);
  var Handle := FDICreate(OnAllocate, OnRelease, OnOpen, OnRead, OnWrite, OnClose, OnSeek, -1, Error);
  if Handle = nil then
    raise EArchiveProblem.Create(Tr('데이터가 손상되었거나 메모리가 모자랍니다.'));
  var Done := False;
  try
    var Path := AnsiString(IntToHex(Int64(NativeInt(Pointer(Self))), 16) + '|');
    Done := FDICopy(Handle, '', PAnsiChar(Path), 0, OnNotice, nil, Self);
  finally
    { it was closed by the library, but not finished }
    if Target <> nil then
    begin
      Target := nil;
      CloseProc(False);
    end;
    FDIDestroy(Handle);
  end;
  if Cancelled then
    raise EJobCancelled.Create(Tr('사용자가 작업을 중지했습니다.'));
  if Failure <> '' then
    raise EArchiveProblem.Create(Failure);
  if Done or Enough then
    Exit;
  if Missing <> '' then
    raise EArchiveProblem.Create(Tr('함께 있어야 할 파일이 없습니다: ') + Missing);
  raise EArchiveProblem.Create(Tr('파일이 손상되었습니다.'));
end;

function TimeOf(ANotice: PFdiNotice): TDateTime;
begin
  if not TryEncodeDateTime(1980 + ANotice.Date shr 9, (ANotice.Date shr 5) and 15, ANotice.Date and 31,
    ANotice.Time shr 11, (ANotice.Time shr 5) and 63, Min((ANotice.Time and 31) * 2, 59), 0, Result) then
    Result := 0;
end;

constructor TCabArchive.Create(const AFileName: string; AState: TJobState);
begin
  inherited Create(AFileName);
  var Run := TCabRun.Create;
  try
    Run.FileName := AFileName;
    Run.State := AState;
    Run.TargetProc :=
      function(AName: string; ANotice: PFdiNotice): TStream
      begin
        var Item := TArchiveItem.Create;
        Item.Kind := ikFile;
        Item.Position := FItems.Count;
        Item.Size := ANotice.Size;
        Item.PackedSize := -1;
        Item.Modified := TimeOf(ANotice);
        { read-only, hidden, system, archive }
        Item.Attributes := ANotice.Attributes and $27;
        Item.SetPath(NormalizeItemPath(AName));
        FItems.Add(Item);
        Result := nil;
      end;
    Run.Run;
  finally
    Run.Free;
  end;
end;

function TCabArchive.GetFormatName: string;
begin
  Result := 'CAB';
end;

type
  TPicker = reference to function(AIndex: Integer; const AName: string): TArchiveItem;

{ ACount: how many APick will find. The library stops at the first damaged place: it runs again for the other folders
  (pieces that are packed on their own) of the cabinet }
procedure Unpack(const AFileName: string; ACount: Integer; const APick: TPicker; ASink: TExtractSink; AState: TJobState);
begin
  var Current: TArchiveItem := nil;
  var Stream: TStream := nil;
  var Left := ACount;
  var Failed: TArchiveItem := nil;
  var Reason := '';
  var Piece := 0;
  var Run: TCabRun := nil;
  var Seen := TDictionary<Integer, Boolean>.Create;
  var Broken := TDictionary<Integer, Boolean>.Create;
  try
    var OnTarget: TFunc<string, PFdiNotice, TStream> :=
      function(AName: string; ANotice: PFdiNotice): TStream
      begin
        Result := nil;
        if Seen.ContainsKey(Run.Index) then
          Exit;
        var Item := APick(Run.Index, AName);
        if Item = nil then
          Exit;
        Seen.Add(Run.Index, True);
        Piece := Integer(ANotice.CabinetIndex) shl 16 or ANotice.FolderIndex;
        if Broken.ContainsKey(Piece) then
        begin
          AState.AddProblem(Item.Path + ': ' + Reason);
          AState.Advance(ANotice.Size);
          AState.ItemDone;
          Dec(Left);
          Run.Enough := Left = 0;
          Exit;
        end;
        AState.Current := Item.Path;
        if Item.Modified = 0 then
          Item.Modified := TimeOf(ANotice);
        Result := ASink.Open(Item);
        Dec(Left);
        if Result = nil then
        begin
          AState.Advance(ANotice.Size);
          AState.ItemDone;
          Run.Enough := Left = 0;
          Exit;
        end;
        Current := Item;
        Stream := Result;
      end;
    var OnCloseItem: TProc<Boolean> :=
      procedure(AComplete: Boolean)
      begin
        if not AComplete then
          Failed := Current;
        ASink.Close(Current, Stream, AComplete);
        AState.ItemDone;
        Run.Enough := AComplete and (Left = 0);
      end;
    while True do
    begin
      FreeAndNil(Run);
      Run := TCabRun.Create;
      Run.FileName := AFileName;
      Run.State := AState;
      Run.TargetProc := OnTarget;
      Run.CloseProc := OnCloseItem;
      Failed := nil;
      try
        Run.Run;
        Break;
      except
        on EJobCancelled do
          raise;
        on Problem: EArchiveProblem do
        begin
          if Failed = nil then
            raise;
          Reason := Problem.Message;
          AState.AddProblem(Failed.Path + ': ' + Reason);
          Broken.AddOrSetValue(Piece, True);
        end;
      end;
      if Left = 0 then
        Break;
    end;
  finally
    Broken.Free;
    Seen.Free;
    Run.Free;
  end;
end;

procedure TCabArchive.Extract(const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState);
begin
  var Wanted: TArray<Boolean> := nil;
  SetLength(Wanted, FItems.Count);
  var Total: Int64 := 0;
  var Count := 0;
  for var Item in (if AItems = nil then FItems.ToArray else AItems) do
  begin
    Wanted[Item.Position] := True;
    Inc(Total, Item.Size);
    Inc(Count);
  end;
  AState.Start(Total, Count);
  if Count = 0 then
    Exit;
  try
    Unpack(FFileName, Count,
      function(AIndex: Integer; const AName: string): TArchiveItem
      begin
        Result := if (AIndex < Length(Wanted)) and Wanted[AIndex] then FItems[AIndex] else nil;
      end, ASink, AState);
  except
    on EJobCancelled do
      raise;
    on Problem: Exception do
      AState.AddProblem((if AState.Current <> '' then AState.Current + ': ' else '') + Problem.Message);
  end;
end;

class procedure TCabArchive.ExtractNamed(const AFileName: string; const ANames: TArray<string>;
  const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState);
begin
  var Wanted := TDictionary<string, TArchiveItem>.Create;
  try
    for var I := 0 to High(AItems) do
      Wanted.AddOrSetValue(ANames[I], AItems[I]);
    Unpack(AFileName, Wanted.Count,
      function(AIndex: Integer; const AName: string): TArchiveItem
      begin
        if Wanted.TryGetValue(AName, Result) then
          Wanted.Remove(AName)
        else
          Result := nil;
      end, ASink, AState);
    for var Item in Wanted.Values do
      AState.AddProblem(Item.Path + ': ' + Tr('내용이 이 파일에 없습니다.'));
  finally
    Wanted.Free;
  end;
end;

end.
