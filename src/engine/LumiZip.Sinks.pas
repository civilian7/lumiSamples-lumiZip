unit LumiZip.Sinks;

{ Where the contents of an archive go: onto the disk, into memory, nowhere }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.SyncObjs,
  System.Generics.Collections,
  System.SafePaths,
  LumiZip.Types;
{$ENDREGION}

type
  { where an item of a Durable sink is now }
  TPlacedFile = record
    Path: string;
    Folder: Boolean;
    Size: Int64;
    { of what the archive had }
    Crc: Cardinal;
    { Size and Crc are known }
    Known: Boolean;
    { it was written here and is not only in Windows' memory. False: a file that was there has the same contents }
    Flushed: Boolean;
  end;

  { extracted files on disk }
  TDiskSink = class(TExtractSink)
  private
    FFolder: string;
    FBase: string;
    FState: TJobState;
    FPolicy: TConflictAction;
    FLock: TCriticalSection;
    { one question at a time }
    FAsk: TCriticalSection;
    { how often the user wanted to try again }
    FRetries: Integer;
    FSkipErrors: Boolean;
    FZone: TBytes;
    FWritten: TStringList;
    { folders that are there; True: made here, so nothing was in them before }
    FFolders: TDictionary<string, Boolean>;
    { files made here, upper case: two items may have one name }
    FClaimed: THashSet<string>;
    { for a name that was taken, the number its last new name got }
    FNumbers: TDictionary<string, Integer>;
    FComposeNames: Boolean;
    FSkipSame: Boolean;
    FRestoreNames: Boolean;
    FSkipped: Integer;
    FSame: Integer;
    FDurable: Boolean;
    FPlaced: TDictionary<TArchiveItem, TPlacedFile>;
    procedure Place(AItem: TArchiveItem; const AFile: TPlacedFile);
    function MakeFolder(const APath: string): Boolean;
    function Taken(const APath: string; AFolderIsNew: Boolean): Boolean;
    function FreeName(const APath: string): string;
    { asks when AAction is caAsk }
    function Decide(AItem: TArchiveItem; AAction: TConflictAction; const ATarget: string): TConflictAction;
    { ASeen: FRetries before what failed was tried }
    function AskError(const APath: string; AReason: Cardinal; ASeen: Integer): TErrorAction;
    { the finished file gets its name. False: it is not wanted, or it cannot }
    { ASame: what is there has the same contents }
    function PutInPlace(AItem: TArchiveItem; const APath: string; var ATarget: string; ACompare: Boolean;
      AAction: TConflictAction; out ASame: Boolean): Boolean;
  public
    { ABase: the folder inside the archive that is left out of the paths. AArchive: where the mark of the web is taken
      from ('': none) }
    constructor Create(const AFolder, ABase: string; APolicy: TConflictAction; const AArchive: string;
      AState: TJobState);
    destructor Destroy; override;
    function Open(AItem: TArchiveItem): TStream; override;
    procedure Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean); override;
    { full paths, in the order they were finished }
    property Written: TStringList read FWritten;
    { TArchiveItem.Path (True) or GivenPath }
    property ComposeNames: Boolean read FComposeNames write FComposeNames;
    { a file on the disk with the contents of the item stays as it is, whatever the policy is; no question }
    property SkipSame: Boolean read FSkipSame write FSkipSame;
    { program.ex_ becomes program.exe }
    property RestoreNames: Boolean read FRestoreNames write FRestoreNames;
    { every file is flushed before it counts as written, and FindPlaced knows it }
    property Durable: Boolean read FDurable write FDurable;
    { no item gets this name }
    procedure Claim(const APath: string);
    { False: the item is not on the disk }
    function FindPlaced(AItem: TArchiveItem; out AFile: TPlacedFile): Boolean;
    { files that were left out for the one on the disk; Same: those with the same contents, which are not in Skipped }
    property Skipped: Integer read FSkipped;
    property Same: Integer read FSame;
  end;

  { reads everything, keeps nothing }
  TTestSink = class(TExtractSink)
  public
    function Open(AItem: TArchiveItem): TStream; override;
    procedure Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean); override;
  end;

  { one item into memory }
  TMemorySink = class(TExtractSink)
  private
    FData: TMemoryStream;
    FComplete: Boolean;
  public
    constructor Create;
    destructor Destroy; override;
    function Open(AItem: TArchiveItem): TStream; override;
    procedure Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean); override;
    property Data: TMemoryStream read FData;
    property Complete: Boolean read FComplete;
  end;

{ where TDiskSink puts the item below its folder ('': nowhere). ABase ends with '/', or is '' }
function PathBelow(AItem: TArchiveItem; const ABase: string; AComposeNames: Boolean): string;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.StrUtils,
  System.DateUtils,
  System.IOUtils,
  System.Generics.Defaults,
  System.Compress.Codec,
  System.Compress.ReadAhead,
  Winapi.Windows,
  Winapi.ShellAPI,
  LumiZip.Files,
  LumiZip.MailNames,
  LumiZip.Volumes,
  LumiZip.Alzip,
  LumiZip.Udf,
  LumiZip.Wim,
  LumiZip.DiskImages,
  LumiZip.Cab,
  LumiZip.Ignore,
  LumiZip.Update,
  LumiZip.Native;
{$ENDREGION}

{ TDiskSink }

{ one part of a path as Windows can store it; '' for what leads out of the folder }
function SafeName(const AName: string): string;
begin
  Result := AName;
  for var I := 1 to Length(Result) do
    if (Result[I] < ' ') or CharInSet(Result[I], ['<', '>', ':', '"', '|', '?', '*', '\', '/']) then
      Result[I] := '_';
  Result := Result.TrimRight(['.', ' ']);
  if Result = '' then
    Exit;
  var Stem := Result;
  if Stem.IndexOf('.') >= 0 then
    Stem := Copy(Stem, 1, Stem.IndexOf('.'));
  if MatchText(Stem, ['CON', 'PRN', 'AUX', 'NUL', 'COM1', 'COM2', 'COM3', 'COM4', 'COM5', 'COM6', 'COM7', 'COM8',
    'COM9', 'LPT1', 'LPT2', 'LPT3', 'LPT4', 'LPT5', 'LPT6', 'LPT7', 'LPT8', 'LPT9']) then
    Result := '_' + Result;
end;

function SafeRelativePath(const APath: string): string;
begin
  Result := '';
  for var Part in APath.Split(['/', '\']) do
  begin
    var Name := SafeName(Part);
    if Name <> '' then
      Result := Result + (if Result = '' then '' else '\') + Name;
  end;
end;

{ ABase ends with '/', or is '' }
function PathBelow(AItem: TArchiveItem; const ABase: string; AComposeNames: Boolean): string;
begin
  var Relative := if AComposeNames or (AItem.GivenPath = '') then AItem.Path else AItem.GivenPath;
  if (ABase <> '') and StartsText(ABase, AItem.Path) then
    { the base is of a Path: a GivenPath has other letters, but the same folders }
    for var I := 1 to ABase.CountChar('/') do
      Delete(Relative, 1, Pos('/', Relative));
  Result := SafeRelativePath(Relative);
end;

constructor TDiskSink.Create(const AFolder, ABase: string; APolicy: TConflictAction; const AArchive: string;
  AState: TJobState);
begin
  inherited Create;
  FFolder := ExcludeTrailingPathDelimiter(ExpandFileName(AFolder));
  FBase := if ABase = '' then '' else ABase + '/';
  FPolicy := APolicy;
  FState := AState;
  FLock := TCriticalSection.Create;
  FAsk := TCriticalSection.Create;
  FWritten := TStringList.Create;
  FFolders := TDictionary<string, Boolean>.Create;
  FClaimed := THashSet<string>.Create;
  FNumbers := TDictionary<string, Integer>.Create;
  FPlaced := TDictionary<TArchiveItem, TPlacedFile>.Create;
  if AArchive <> '' then
    try
      { the mark of a downloaded file (Zone.Identifier) goes to what comes out of it }
      var Zone := TFileStream.Create(AArchive + ':Zone.Identifier', fmOpenRead or fmShareDenyNone);
      try
        SetLength(FZone, Min(Zone.Size, 65536));
        if FZone <> nil then
          Zone.ReadBuffer(FZone[0], Length(FZone));
      finally
        Zone.Free;
      end;
    except
      on EStreamError do
        FZone := nil;
    end;
end;

procedure TDiskSink.Place(AItem: TArchiveItem; const AFile: TPlacedFile);
begin
  if not FDurable then
    Exit;
  FLock.Enter;
  try
    FPlaced.AddOrSetValue(AItem, AFile);
  finally
    FLock.Leave;
  end;
end;

procedure TDiskSink.Claim(const APath: string);
begin
  FClaimed.Add(APath.ToUpper);
end;

function TDiskSink.FindPlaced(AItem: TArchiveItem; out AFile: TPlacedFile): Boolean;
begin
  FLock.Enter;
  try
    Result := FPlaced.TryGetValue(AItem, AFile);
  finally
    FLock.Leave;
  end;
end;

destructor TDiskSink.Destroy;
begin
  FPlaced.Free;
  FNumbers.Free;
  FClaimed.Free;
  FFolders.Free;
  FWritten.Free;
  FAsk.Free;
  FLock.Free;
  inherited;
end;

function TDiskSink.FreeName(const APath: string): string;
begin
  Result := APath;
  var Extension := ExtractFileExt(APath);
  var Stem := Copy(APath, 1, Length(APath) - Length(Extension));
  if not Taken(Result, False) then
    Exit;
  { an archive can have one name many thousand times: it goes on where it was }
  var Key := APath.ToUpper;
  var Number: Integer;
  if not FNumbers.TryGetValue(Key, Number) then
    Number := 2;
  while True do
  begin
    Result := Format('%s (%d)%s', [Stem, Number, Extension]);
    if not Taken(Result, False) then
      Break;
    Inc(Number);
  end;
  FNumbers.AddOrSetValue(Key, Number);
end;

{ the folder with those above it }
function TDiskSink.MakeFolder(const APath: string): Boolean;
begin
  var Key := APath.ToUpper;
  if FFolders.TryGetValue(Key, Result) then
    Exit;
  Result := not PathExists(APath);
  if Result then
  begin
    var Parent := ExtractFileDir(APath);
    if (Parent <> '') and (Parent <> APath) then
      MakeFolder(Parent);
    if not CreateDirectory(PChar(LongPath(APath)), nil) and (GetLastError <> ERROR_ALREADY_EXISTS) then
      raise EArchiveProblem.Create(Tr('폴더를 만들 수 없습니다: ') + APath + ' ' + SysErrorMessage(GetLastError));
  end;
  FFolders.Add(Key, Result);
end;

function TDiskSink.Taken(const APath: string; AFolderIsNew: Boolean): Boolean;
begin
  Result := FClaimed.Contains(APath.ToUpper) or (not AFolderIsNew and PathExists(APath));
end;

function ModifiedOf(const APath: string; out ASize: Int64): TDateTime;
var
  Data: TWin32FileAttributeData;
  Local: TFileTime;
  Parts: TSystemTime;
begin
  Result := 0;
  ASize := 0;
  if not GetFileAttributesEx(PChar(LongPath(APath)), GetFileExInfoStandard, @Data) then
    Exit;
  ASize := Int64(Data.nFileSizeHigh) shl 32 or Data.nFileSizeLow;
  if FileTimeToSystemTime(Data.ftLastWriteTime, Parts) and SystemTimeToTzSpecificLocalTime(nil, @Parts, @Parts) then
    Result := SystemTimeToDateTime(Parts);
end;

type
  { a file that is being extracted. When the disk refuses to take more and the user skips it, the rest goes nowhere:
    the items behind it can still be read }
  TDiskFile = class(THandleStream)
  public
    Sink: TDiskSink;
    Path: string;
    { the file whose place it takes once it is whole; '': none }
    Target: string;
    { what is there may have the same contents: known when this one is whole, and only then Action is needed }
    Compare: Boolean;
    Action: TConflictAction;
    { why it could not be written, 0: nothing failed }
    Failure: Cardinal;
    { of what was written, one piece behind the other; Summed: up to where }
    Crc: Cardinal;
    Summed: Int64;
    destructor Destroy; override;
    function Write(const ABuffer; ACount: Longint): Longint; override;
  end;

destructor TDiskFile.Destroy;
begin
  CloseHandle(Handle);
  inherited;
end;

function TDiskFile.Write(const ABuffer; ACount: Longint): Longint;
begin
  if Failure <> 0 then
    Exit(ACount);
  var Place := Position;
  while True do
  begin
    var Seen := Sink.FRetries;
    var Count: DWORD := 0;
    if WriteFile(Handle, ABuffer, ACount, Count, nil) and (Integer(Count) = ACount) then
    begin
      if Sink.FDurable and (Place = Summed) then
      begin
        Crc := UpdateCrc(Crc, @ABuffer, ACount);
        Inc(Summed, ACount);
      end;
      Exit(ACount);
    end;
    var Reason := GetLastError;
    if Reason = 0 then
      Reason := ERROR_DISK_FULL;
    Position := Place;
    { also when the answer is to stop, which is raised: this file is not whole }
    Failure := Reason;
    if Sink.AskError(if Target <> '' then Target else Path, Reason, Seen) <> eaRetry then
      Exit(ACount);
    Failure := 0;
  end;
end;

function TDiskSink.AskError(const APath: string; AReason: Cardinal; ASeen: Integer): TErrorAction;
begin
  Result := eaSkip;
  { it will not go better the next time }
  if (AReason = ERROR_FILE_NOT_FOUND) or (AReason = ERROR_PATH_NOT_FOUND) or (AReason = ERROR_INVALID_NAME) or
    (AReason = ERROR_FILENAME_EXCED_RANGE) or not Assigned(FState.OnError) then
    Exit;
  FAsk.Enter;
  try
    FState.Check;
    { another thread asked meanwhile, and the user has done something about it }
    if FRetries <> ASeen then
      Exit(eaRetry);
    if FSkipErrors then
      Exit;
    var ForAll := False;
    Result := FState.OnError(APath, SysErrorMessage(AReason), ForAll);
    case Result of
      eaRetry: Inc(FRetries);
      eaSkip: FSkipErrors := ForAll;
      eaStop:
        begin
          FState.Cancel;
          raise EJobCancelled.Create('');
        end;
    end;
  finally
    FAsk.Leave;
  end;
end;

function TDiskSink.Decide(AItem: TArchiveItem; AAction: TConflictAction; const ATarget: string): TConflictAction;
begin
  Result := AAction;
  if Result <> caAsk then
    Exit;
  { it may have been answered for all by now }
  Result := FPolicy;
  if Result <> caAsk then
    Exit;
  FState.Check;
  var Question: TConflictQuestion;
  Question.ExistingPath := ATarget;
  Question.ExistingModified := ModifiedOf(ATarget, Question.ExistingSize);
  Question.ItemPath := AItem.Path;
  Question.ItemSize := AItem.Size;
  Question.ItemModified := AItem.Modified;
  Question.RenamedTo := FreeName(ATarget);
  Question.Adding := False;
  var ForAll := False;
  FAsk.Enter;
  try
    Result := if Assigned(FState.OnConflict) then FState.OnConflict(Question, ForAll) else caSkip;
  finally
    FAsk.Leave;
  end;
  if ForAll then
    FPolicy := Result;
  FState.Check;
end;

{ AOther '': the contents are to have ACrc }
function HasContents(const APath, AOther: string; ACrc: Cardinal; AState: TJobState): Boolean;
begin
  Result := False;
  var First: TFileStream := nil;
  var Second: TFileStream := nil;
  try
    try
      First := TFileStream.Create(LongPath(APath), fmOpenRead or fmShareDenyNone);
      if AOther <> '' then
      begin
        Second := TFileStream.Create(LongPath(AOther), fmOpenRead or fmShareDenyNone);
        if First.Size <> Second.Size then
          Exit;
      end;
      var Block: TBytes;
      var OtherBlock: TBytes;
      SetLength(Block, Max(Min(First.Size, 1024 * 1024), 1));
      SetLength(OtherBlock, Length(Block));
      var Crc: Cardinal := 0;
      while True do
      begin
        AState.Check;
        var Count := ReadPart(First, Block[0], Length(Block));
        if Count <= 0 then
          Break;
        if Second = nil then
          Crc := UpdateCrc(Crc, @Block[0], Count)
        else
        begin
          Second.ReadBuffer(OtherBlock[0], Count);
          if not CompareMem(@Block[0], @OtherBlock[0], Count) then
            Exit;
        end;
      end;
      Result := (Second <> nil) or (Crc = ACrc);
    except
      { one that cannot be read is not known to be the same }
      on EStreamError do
        Result := False;
      on ECompressReadError do
        Result := False;
    end;
  finally
    Second.Free;
    First.Free;
  end;
end;

function TDiskSink.Open(AItem: TArchiveItem): TStream;
begin
  Result := nil;
  var Relative := PathBelow(AItem, FBase, FComposeNames);
  if Relative = '' then
  begin
    if AItem.Kind <> ikFolder then
      FState.AddProblem(AItem.Path + Tr(': 파일 이름으로 쓸 수 없는 이름입니다.'));
    Exit;
  end;
  if FRestoreNames and (AItem.Kind <> ikFolder) then
    Relative := WithoutMailName(Relative);
  var Target := FFolder + '\' + Relative;
  var Written := Target;
  var Compare := False;
  var Action := caOverwrite;

  { the names are given out one at a time, the files are made side by side: making one takes the longest }
  FLock.Enter;
  try
    if AItem.Kind = ikFolder then
    begin
      MakeFolder(Target);
      var Placed := Default(TPlacedFile);
      Placed.Path := Target;
      Placed.Folder := True;
      Place(AItem, Placed);
      Exit;
    end;
    var FolderIsNew := MakeFolder(ExtractFileDir(Target));
    var OnDisk := not FClaimed.Contains(Target.ToUpper) and Taken(Target, FolderIsNew);
    if OnDisk then
    begin
      var Size: Int64;
      var Modified := ModifiedOf(Target, Size);
      Action := FPolicy;
      { a ZIP has steps of two seconds }
      if Action = caNewer then
        Action := if (AItem.Modified > Modified) and (SecondSpan(AItem.Modified, Modified) > 2) then caOverwrite
          else caSkip;
      { Durable: what was skipped stays in the archive, so it matters whether it is the same }
      Compare := FSkipSame and (FDurable or (Action <> caSkip)) and (AItem.Size = Size) and
        not DirectoryExists(LongPath(Target));
      if Compare and AItem.HasCrc and not AItem.Encrypted then
      begin
        Compare := False;
        var Same := False;
        { reading takes its time: the others go on }
        FLock.Leave;
        try
          Same := HasContents(Target, '', AItem.Crc, FState);
        finally
          FLock.Enter;
        end;
        OnDisk := not FClaimed.Contains(Target.ToUpper);
        if OnDisk and Same then
        begin
          FClaimed.Add(Target.ToUpper);
          Inc(FSame);
          var Placed := Default(TPlacedFile);
          Placed.Path := Target;
          Placed.Size := AItem.Size;
          Placed.Crc := AItem.Crc;
          Placed.Known := True;
          Place(AItem, Placed);
          Exit;
        end;
      end;
      if OnDisk and not Compare then
        Action := Decide(AItem, Action, Target);
    end;
    if OnDisk and (Action = caSkip) then
    begin
      Inc(FSkipped);
      Exit;
    end;
    { two items of the archive with one name: both are kept }
    if FClaimed.Contains(Target.ToUpper) or OnDisk and not Compare and (Action = caRename) then
    begin
      Target := FreeName(Target);
      Written := Target;
    end
    else if OnDisk then
    begin
      { what is there stays until the new one is whole }
      Written := FreeName(Target + TemporaryExtension);
      FClaimed.Add(Written.ToUpper);
    end;
    FClaimed.Add(Target.ToUpper);
  finally
    FLock.Leave;
  end;

  while True do
  begin
    var Seen := FRetries;
    var Handle := CreateFile(PChar(LongPath(Written)), GENERIC_READ or GENERIC_WRITE, FILE_SHARE_READ, nil,
      CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, 0);
    if Handle <> INVALID_HANDLE_VALUE then
    begin
      var Disk := TDiskFile.Create(Handle);
      Disk.Sink := Self;
      Disk.Path := Written;
      Disk.Target := if Written = Target then '' else Target;
      Disk.Compare := Compare;
      Disk.Action := Action;
      Exit(Disk);
    end;
    var Reason := GetLastError;
    if AskError(Target, Reason, Seen) <> eaRetry then
    begin
      FState.AddProblem(AItem.Path + Tr(': 파일을 만들 수 없습니다. ') + SysErrorMessage(Reason));
      Exit;
    end;
  end;
end;

function TDiskSink.PutInPlace(AItem: TArchiveItem; const APath: string; var ATarget: string; ACompare: Boolean;
  AAction: TConflictAction; out ASame: Boolean): Boolean;
begin
  Result := False;
  ASame := False;
  try
    var Action := AAction;
    if ACompare then
    begin
      var Same := HasContents(APath, ATarget, 0, FState);
      ASame := Same;
      FLock.Enter;
      try
        if Same then
          Inc(FSame)
        else
        begin
          Action := Decide(AItem, Action, ATarget);
          if Action = caSkip then
            Inc(FSkipped)
          else if Action = caRename then
          begin
            ATarget := FreeName(ATarget);
            FClaimed.Add(ATarget.ToUpper);
          end;
        end;
      finally
        FLock.Leave;
      end;
      if Same or (Action = caSkip) then
        Exit;
    end;

    while not Result do
    begin
      if DirectoryExists(LongPath(ATarget)) then
      begin
        FState.AddProblem(AItem.Path + Tr(': 같은 이름의 폴더가 있어 덮어쓸 수 없습니다.'));
        Exit;
      end;
      var Seen := FRetries;
      var Before := GetFileAttributes(PChar(LongPath(ATarget)));
      var Protected_ := (Before <> INVALID_FILE_ATTRIBUTES) and (Before and FILE_ATTRIBUTE_READONLY <> 0);
      if Protected_ then
        SetFileAttributes(PChar(LongPath(ATarget)), Before and not FILE_ATTRIBUTE_READONLY);
      Result := MoveFileEx(PChar(LongPath(APath)), PChar(LongPath(ATarget)),
        (if Action = caRename then 0 else MOVEFILE_REPLACE_EXISTING) or (if FDurable then MOVEFILE_WRITE_THROUGH else 0));
      if Result then
        Break;
      var Reason := GetLastError;
      if Protected_ then
        SetFileAttributes(PChar(LongPath(ATarget)), Before);
      if AskError(ATarget, Reason, Seen) <> eaRetry then
      begin
        FState.AddProblem(AItem.Path + Tr(': 파일을 덮어쓸 수 없습니다. ') + SysErrorMessage(Reason));
        Exit;
      end;
    end;
  finally
    if not Result then
      System.SysUtils.DeleteFile(LongPath(APath));
  end;
end;

procedure TDiskSink.Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean);
begin
  var Disk := TDiskFile(AStream);
  var Path := Disk.Path;
  var Target := Disk.Target;
  var Compare := Disk.Compare;
  var Action := Disk.Action;
  var Failure := Disk.Failure;
  if AComplete and (Failure = 0) and (AItem.Modified > 0) then
  begin
    { 100 ns steps since 1601, UTC }
    var Ticks: Int64 := (DateTimeToUnix(AItem.Modified, False) + 11644473600) * 10000000;
    SetFileTime(Disk.Handle, nil, nil, PFileTime(@Ticks));
  end;
  var Placed := Default(TPlacedFile);
  if FDurable and AComplete and (Failure = 0) then
  begin
    Placed.Size := Disk.Size;
    Placed.Crc := Disk.Crc;
    Placed.Known := Disk.Summed = Placed.Size;
    Placed.Flushed := FlushFileBuffers(Disk.Handle);
    if not Placed.Flushed then
      Failure := GetLastError;
  end;
  AStream.Free;
  if Failure <> 0 then
    FState.AddProblem(AItem.Path + Tr(': 파일을 쓸 수 없습니다. ') + SysErrorMessage(Failure));
  if not AComplete or (Failure <> 0) then
  begin
    System.SysUtils.DeleteFile(LongPath(Path));
    Exit;
  end;
  if Target <> '' then
  begin
    if not PutInPlace(AItem, Path, Target, Compare, Action, var Same) then
    begin
      if Same then
      begin
        Placed.Path := Target;
        Placed.Flushed := False;
        Place(AItem, Placed);
      end;
      Exit;
    end;
    Path := Target;
  end;
  FLock.Enter;
  try
    FWritten.Add(Path);
  finally
    FLock.Leave;
  end;
  Placed.Path := Path;

  if FZone <> nil then
    try
      var Zone := TFileStream.Create(LongPath(Path) + ':Zone.Identifier', fmCreate);
      try
        Zone.WriteBuffer(FZone[0], Length(FZone));
      finally
        Zone.Free;
      end;
      if AItem.Modified > 0 then
      begin
        { writing the mark touched the file }
        var Handle := CreateFile(PChar(LongPath(Path)), FILE_WRITE_ATTRIBUTES, FILE_SHARE_READ or FILE_SHARE_WRITE, nil,
          OPEN_EXISTING, 0, 0);
        if Handle <> INVALID_HANDLE_VALUE then
        begin
          var Ticks: Int64 := (DateTimeToUnix(AItem.Modified, False) + 11644473600) * 10000000;
          SetFileTime(Handle, nil, nil, PFileTime(@Ticks));
          CloseHandle(Handle);
        end;
      end;
    except
      { a drive without streams (FAT) }
      on EStreamError do;
    end;
  { "archive" is what a new file has anyway: setting it would open the file, and have it scanned, once more }
  const Kept = FILE_ATTRIBUTE_READONLY or FILE_ATTRIBUTE_HIDDEN or FILE_ATTRIBUTE_SYSTEM;
  if AItem.Attributes and Kept <> 0 then
    SetFileAttributes(PChar(LongPath(Path)), AItem.Attributes and (Kept or FILE_ATTRIBUTE_ARCHIVE));
  Place(AItem, Placed);
end;

{ TTestSink }

type
  TNowhere = class(TStream)
  public
    function Read(var ABuffer; ACount: Longint): Longint; override;
    function Write(const ABuffer; ACount: Longint): Longint; override;
    function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
  end;

function TNowhere.Read(var ABuffer; ACount: Longint): Longint;
begin
  Result := 0;
end;

function TNowhere.Write(const ABuffer; ACount: Longint): Longint;
begin
  Result := ACount;
end;

function TNowhere.Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64;
begin
  Result := 0;
end;

function TTestSink.Open(AItem: TArchiveItem): TStream;
begin
  Result := if AItem.Kind = ikFile then TNowhere.Create else nil;
end;

procedure TTestSink.Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean);
begin
  AStream.Free;
end;

{ TMemorySink }

constructor TMemorySink.Create;
begin
  inherited Create;
  FData := TMemoryStream.Create;
end;

destructor TMemorySink.Destroy;
begin
  FData.Free;
  inherited;
end;

function TMemorySink.Open(AItem: TArchiveItem): TStream;
begin
  FData.Clear;
  Result := FData;
end;

procedure TMemorySink.Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean);
begin
  FComplete := AComplete;
  FData.Position := 0;
end;

end.
