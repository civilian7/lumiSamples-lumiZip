unit LumiZip.Engine;

{ What the windows and the command line call: open, extract, create, test, change, repair. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.SyncObjs,
  System.Generics.Collections,
  LumiZip.Types,
  LumiZip.Zip;
{$ENDREGION}

type
  TArchiveKind = (akZip, akZipZstd, akExe, ak7z, akTar, akTgz, akTxz, akTzst, akIso, akGz, akXz, akZst);

  TArchiveKindInfo = record
    Extension: string;
    Caption: string;
    { a single file only }
    Single: Boolean;
    Password: Boolean;
    Level: Boolean;
  end;

  TCreateOptions = record
    FileName: string;
    Kind: TArchiveKind;
    Level: Integer;
    Password: string;
    { 0: not split }
    VolumeSize: Int64;
    Comment: string;
    Threads: Integer;
    TestAfter: Boolean;
    DeleteSources: Boolean;
    Utf8Names: Boolean;
    StoreCompressed: Boolean;
    class function Standard(const AFileName: string): TCreateOptions; static;
  end;

  { extracted files on disk }
  TDiskSink = class(TExtractSink)
  private type
    TOpened = class
      Path: string;
    end;
  private
    FFolder: string;
    FBase: string;
    FState: TJobState;
    FPolicy: TConflictAction;
    FLock: TCriticalSection;
    FOpened: TObjectDictionary<TStream, TOpened>;
    FZone: TBytes;
    FWritten: TStringList;
    { folders that are there; True: made here, so nothing was in them before }
    FFolders: TDictionary<string, Boolean>;
    { files made here, upper case: two items may have one name }
    FClaimed: THashSet<string>;
    FComposeNames: Boolean;
    function MakeFolder(const APath: string): Boolean;
    function Taken(const APath: string; AFolderIsNew: Boolean): Boolean;
    function FreeName(const APath: string): string;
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

const
  { what the open dialogs offer, and what is associated }
  ArchiveExtensions: array[0..34] of string = ('.zip', '.zipx', '.7z', '.rar', '.alz', '.egg', '.tar',
    '.gz', '.tgz', '.bz2', '.tbz', '.tbz2', '.xz', '.txz', '.zst', '.tzst', '.lzma', '.tlz', '.lz', '.z', '.cab', '.iso',
    '.lzh', '.lha', '.cpio', '.deb', '.rpm', '.warc', '.jar', '.apk', '.xpi', '.exe', '.001', '.z01', '.ar');

function KindInfo(AKind: TArchiveKind): TArchiveKindInfo;
{ by the extension; akZip when it says nothing }
function KindOf(const AFileName: string): TArchiveKind;
function IsArchiveName(const AFileName: string): Boolean;
{ '사진.tar.gz' -> '사진', '사진.7z.001' -> '사진', '사진.vol1.egg' -> '사진' }
function ArchiveStem(const AFileName: string): string;
{ a path like APath that does not exist: 'name (2).ext' }
function UnusedPath(const APath: string): string;

function OpenArchive(const AFileName: string; ACodePage: Integer; AState: TJobState): TArchive;
{ every method, also those of ZIP that only the library knows. AItems nil: all }
procedure ExtractItems(AArchive: TArchive; const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState);
{ the folder with everything below it, for a selection that names folders }
function WithContents(AArchive: TArchive; const AItems: TArchiveItems): TArchiveItems;
{ '알아서 풀기': AFolder itself when the archive has one thing at its top, else a folder of its own in it }
function SmartFolder(AArchive: TArchive; const AFolder: string; AComposeNames: Boolean = False): string;
procedure TestArchive(const AFileName: string; const APassword: string; AState: TJobState);

{ files and folders as they go into an archive. ABase: the folder in the archive to put them in.
  AExcludes: masks ('*.tmp') for what is in the folders, not for APaths themselves; one with '/' or '\' at its end is
  for folders only. ARecurse False: folders without what is in them }
function CollectSources(const APaths: TArray<string>; const ABase: string; const AExcludes: TArray<string>;
  AKeepRoot: Boolean = True; ARecurse: Boolean = True): TSourceEntries;
function TotalSize(const ASources: TSourceEntries): Int64;
procedure CreateArchive(const AOptions: TCreateOptions; const ASources: TSourceEntries; AState: TJobState);
{ to the recycle bin, or for good }
procedure RemoveFiles(const APaths: TArray<string>; ARecycle: Boolean);

type
  TChecksum = record
    Name: string;
    Value: string;
  end;

function Checksums(const AFileName: string; AState: TJobState): TArray<TChecksum>;

implementation

{$REGION 'uses'}
uses
  System.Math,
  System.StrUtils,
  System.DateUtils,
  System.Masks,
  System.Hash,
  Winapi.Windows,
  Winapi.ShellAPI,
  LumiZip.Volumes,
  LumiZip.Codec,
  LumiZip.Alzip,
  LumiZip.Update,
  LumiZip.Workers,
  LumiZip.Native;
{$ENDREGION}

const
  Kinds: array[TArchiveKind] of TArchiveKindInfo = (
    (Extension: '.zip'; Caption: 'ZIP'; Single: False; Password: True; Level: True),
    (Extension: '.zip'; Caption: 'ZIP (Zstandard)'; Single: False; Password: True; Level: True),
    (Extension: '.exe'; Caption: 'EXE'; Single: False; Password: True; Level: True),
    (Extension: '.7z'; Caption: '7Z'; Single: False; Password: False; Level: True),
    (Extension: '.tar'; Caption: 'TAR'; Single: False; Password: False; Level: False),
    (Extension: '.tgz'; Caption: 'TGZ'; Single: False; Password: False; Level: True),
    (Extension: '.txz'; Caption: 'TXZ'; Single: False; Password: False; Level: True),
    (Extension: '.tzst'; Caption: 'TZST'; Single: False; Password: False; Level: True),
    (Extension: '.iso'; Caption: 'ISO'; Single: False; Password: False; Level: False),
    (Extension: '.gz'; Caption: 'GZ'; Single: True; Password: False; Level: True),
    (Extension: '.xz'; Caption: 'XZ'; Single: True; Password: False; Level: True),
    (Extension: '.zst'; Caption: 'ZST'; Single: True; Password: False; Level: True));

function KindInfo(AKind: TArchiveKind): TArchiveKindInfo;
begin
  Result := Kinds[AKind];
end;

function KindOf(const AFileName: string): TArchiveKind;
begin
  var Lower := AFileName.ToLower;
  if Lower.EndsWith('.tar.gz') then
    Exit(akTgz);
  if Lower.EndsWith('.tar.xz') then
    Exit(akTxz);
  if Lower.EndsWith('.tar.zst') then
    Exit(akTzst);
  for var Kind := Low(TArchiveKind) to High(TArchiveKind) do
    if Lower.EndsWith(Kinds[Kind].Extension) then
      Exit(Kind);
  Result := akZip;
end;

function IsArchiveName(const AFileName: string): Boolean;
begin
  var Extension := ExtractFileExt(AFileName);
  Result := not SameText(Extension, '.exe') and MatchText(Extension, ArchiveExtensions);
end;

function ArchiveStem(const AFileName: string): string;
begin
  Result := ExtractFileName(AFileName);
  var Extension := ExtractFileExt(Result);
  if (Length(Extension) = 4) and (StrToIntDef(Copy(Extension, 2, 3), 0) > 0) then
    Result := ChangeFileExt(Result, '');
  if ExtractFileExt(Result) <> '' then
    Result := ChangeFileExt(Result, '');
  Extension := ExtractFileExt(Result);
  if SameText(Extension, '.tar') or ContainsText(Extension, '.part') or
    (StartsText('.vol', Extension) and (StrToIntDef(Copy(Extension, 5, MaxInt), 0) > 0)) then
    Result := ChangeFileExt(Result, '');
end;

function PathExists(const APath: string): Boolean;
begin
  Result := GetFileAttributes(PChar(LongPath(APath))) <> INVALID_FILE_ATTRIBUTES;
end;

function UnusedPath(const APath: string): string;
begin
  Result := APath;
  var Extension := ExtractFileExt(APath);
  var Stem := Copy(APath, 1, Length(APath) - Length(Extension));
  var Number := 1;
  while PathExists(Result) do
  begin
    Inc(Number);
    Result := Format('%s (%d)%s', [Stem, Number, Extension]);
  end;
end;

{ opening }

function OpenArchive(const AFileName: string; ACodePage: Integer; AState: TJobState): TArchive;
begin
  var Main := TVolumes.MainPart(ExpandFileName(AFileName));
  if not FileExists(Main) then
    raise EArchiveProblem.Create('파일을 찾을 수 없습니다: ' + AFileName);
  RecoverZip(Main);
  var Signature: Cardinal := 0;
  var Source := TVolumeReader.Create(Main);
  try
    Source.Read(Signature, 4);
  finally
    Source.Free;
  end;

  const SignatureZip = $4B50;
  const SignatureProgram = $5A4D;
  const SignatureAlz = $015A4C41;
  const SignatureEgg = $41474745;
  var Zip := Word(Signature) = SignatureZip;
  if Word(Signature) = SignatureProgram then
    Zip := TZipArchive.Recognize(Main);
  if Zip then
    Exit(TZipArchive.Create(Main, ACodePage));
  if Signature = SignatureAlz then
    Exit(TAlzArchive.Create(Main, ACodePage, AState));
  if Signature = SignatureEgg then
    Exit(TEggArchive.Create(Main, ACodePage, AState));
  Result := TNativeArchive.Create(Main, ACodePage, AState);
end;

{ stored, deflate, Zstandard }
function CanDecode(AMethod: Word): Boolean;
begin
  Result := (AMethod = 0) or (AMethod = 8) or ((AMethod = 93) and HasZstd);
end;

procedure ExtractItems(AArchive: TArchive; const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState);
begin
  if not (AArchive is TZipArchive) then
  begin
    AArchive.Extract(AItems, ASink, AState);
    Exit;
  end;

  var Known: TArchiveItems := nil;
  var Others: TArchiveItems := nil;
  for var Item in (if AItems = nil then AArchive.Items.ToArray else AItems) do
    if CanDecode(TZipItem(Item).DataMethod) then
      Known := Known + [Item]
    else
      Others := Others + [Item];
  if (Known <> nil) or (Others = nil) then
    AArchive.Extract(Known, ASink, AState);
  if Others <> nil then
    TNativeArchive.ExtractPaths(AArchive.FileName, Others, ASink, AState);
end;

function WithContents(AArchive: TArchive; const AItems: TArchiveItems): TArchiveItems;
begin
  var Taken := TDictionary<TArchiveItem, Boolean>.Create;
  var Found := TList<TArchiveItem>.Create;
  try
    for var Chosen in AItems do
    begin
      if Taken.TryAdd(Chosen, True) then
        Found.Add(Chosen);
      if Chosen.Kind = ikFolder then
        for var Item in AArchive.Items do
          if StartsText(Chosen.Path + '/', Item.Path) and Taken.TryAdd(Item, True) then
            Found.Add(Item);
    end;
    Result := Found.ToArray;
  finally
    Found.Free;
    Taken.Free;
  end;
end;

function SmartFolder(AArchive: TArchive; const AFolder: string; AComposeNames: Boolean): string;
begin
  var Top := '';
  for var Item in AArchive.Items do
  begin
    var First := Item.Path;
    if First.IndexOf('/') >= 0 then
      First := Copy(First, 1, First.IndexOf('/'));
    if Top = '' then
      Top := First
    else if not SameText(Top, First) then
    begin
      var Stem := ArchiveStem(AArchive.FileName);
      if AComposeNames then
        Stem := ComposedName(Stem);
      Exit(UnusedPath(IncludeTrailingPathDelimiter(AFolder) + Stem));
    end;
  end;
  Result := AFolder;
end;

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

constructor TDiskSink.Create(const AFolder, ABase: string; APolicy: TConflictAction; const AArchive: string;
  AState: TJobState);
begin
  inherited Create;
  FFolder := ExcludeTrailingPathDelimiter(ExpandFileName(AFolder));
  FBase := if ABase = '' then '' else ABase + '/';
  FPolicy := APolicy;
  FState := AState;
  FLock := TCriticalSection.Create;
  FOpened := TObjectDictionary<TStream, TOpened>.Create([doOwnsValues]);
  FWritten := TStringList.Create;
  FFolders := TDictionary<string, Boolean>.Create;
  FClaimed := THashSet<string>.Create;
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

destructor TDiskSink.Destroy;
begin
  FClaimed.Free;
  FFolders.Free;
  FWritten.Free;
  FOpened.Free;
  FLock.Free;
  inherited;
end;

function TDiskSink.FreeName(const APath: string): string;
begin
  Result := APath;
  var Extension := ExtractFileExt(APath);
  var Stem := Copy(APath, 1, Length(APath) - Length(Extension));
  var Number := 1;
  while Taken(Result, False) do
  begin
    Inc(Number);
    Result := Format('%s (%d)%s', [Stem, Number, Extension]);
  end;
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
      raise EArchiveProblem.Create('폴더를 만들 수 없습니다: ' + APath + ' ' + SysErrorMessage(GetLastError));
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

function TDiskSink.Open(AItem: TArchiveItem): TStream;
begin
  Result := nil;
  var Relative := if FComposeNames or (AItem.GivenPath = '') then AItem.Path else AItem.GivenPath;
  if (FBase <> '') and StartsText(FBase, AItem.Path) then
    { the base is of a Path: a GivenPath has other letters, but the same folders }
    for var I := 1 to FBase.CountChar('/') do
      Delete(Relative, 1, Pos('/', Relative));
  Relative := SafeRelativePath(Relative);
  if Relative = '' then
    Exit;
  var Target := FFolder + '\' + Relative;

  { the names are given out one at a time, the files are made side by side: making one takes the longest }
  FLock.Enter;
  try
    if AItem.Kind = ikFolder then
    begin
      MakeFolder(Target);
      Exit;
    end;
    var FolderIsNew := MakeFolder(ExtractFileDir(Target));
    if Taken(Target, FolderIsNew) then
    begin
      FState.Check;
      var Action := FPolicy;
      if Action = caAsk then
      begin
        var Question: TConflictQuestion;
        Question.ExistingPath := Target;
        Question.ExistingModified := ModifiedOf(Target, Question.ExistingSize);
        Question.ItemPath := AItem.Path;
        Question.ItemSize := AItem.Size;
        Question.ItemModified := AItem.Modified;
        Question.RenamedTo := FreeName(Target);
        var ForAll := False;
        Action := if Assigned(FState.OnConflict) then FState.OnConflict(Question, ForAll) else caSkip;
        if ForAll then
          FPolicy := Action;
        FState.Check;
      end;
      case Action of
        caRename: Target := FreeName(Target);
        caOverwrite: SetFileAttributes(PChar(LongPath(Target)), FILE_ATTRIBUTE_NORMAL);
      else
        Exit;
      end;
    end;
    FClaimed.Add(Target.ToUpper);
  finally
    FLock.Leave;
  end;

  Result := TFileStream.Create(LongPath(Target), fmCreate);
  FLock.Enter;
  try
    var Opened := TOpened.Create;
    Opened.Path := Target;
    FOpened.Add(Result, Opened);
  finally
    FLock.Leave;
  end;
end;

procedure TDiskSink.Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean);
begin
  var Path: string;
  FLock.Enter;
  try
    Path := FOpened[AStream].Path;
    FOpened.Remove(AStream);
    if AComplete then
      FWritten.Add(Path);
  finally
    FLock.Leave;
  end;

  if AComplete and (AItem.Modified > 0) then
  begin
    { 100 ns steps since 1601, UTC }
    var Ticks: Int64 := (DateTimeToUnix(AItem.Modified, False) + 11644473600) * 10000000;
    SetFileTime(TFileStream(AStream).Handle, nil, nil, PFileTime(@Ticks));
  end;
  AStream.Free;
  if not AComplete then
  begin
    System.SysUtils.DeleteFile(LongPath(Path));
    Exit;
  end;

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

procedure TestArchive(const AFileName: string; const APassword: string; AState: TJobState);
begin
  var Archive := OpenArchive(AFileName, 0, AState);
  var Sink := TTestSink.Create;
  try
    Archive.Password := APassword;
    ExtractItems(Archive, nil, Sink, AState);
  finally
    Sink.Free;
    Archive.Free;
  end;
end;

{ creating }

class function TCreateOptions.Standard(const AFileName: string): TCreateOptions;
begin
  Result := Default(TCreateOptions);
  Result.FileName := AFileName;
  Result.Kind := KindOf(AFileName);
  Result.Level := 5;
  Result.Threads := Min(TThread.ProcessorCount, 64);
  Result.Utf8Names := True;
  Result.StoreCompressed := True;
end;

const
  { more than processors: they wait more than they work }
  FolderThreads = 16;

type
  { a folder while its tree is read }
  TFolderNode = class
  public
    Path: string;
    ItemPath: string;
    Entries: TSourceEntries;
    { beside Entries; nil for files }
    Children: TArray<TFolderNode>;
    destructor Destroy; override;
    procedure Read(const AExcludes: TArray<string>);
    procedure AddTo(ATarget: TList<TSourceEntry>);
  end;

function IsExcluded(const AName: string; AFolder: Boolean; const AExcludes: TArray<string>): Boolean;
begin
  for var Given in AExcludes do
  begin
    var Mask := Given.Trim;
    if EndsStr('/', Mask) or EndsStr('\', Mask) then
    begin
      if not AFolder then
        Continue;
      SetLength(Mask, Length(Mask) - 1);
    end;
    if Mask = '' then
      Continue;
    { most are plain names, and there may be very many files }
    if if Mask.IndexOfAny(['*', '?', '[']) < 0 then SameText(AName, Mask) else MatchesMask(AName, Mask) then
      Exit(True);
  end;
  Result := False;
end;

function SourceOf(const APath, AItemPath: string; const AData: TSearchRec): TSourceEntry;
begin
  Result.FullPath := APath;
  Result.ItemPath := AItemPath;
  Result.Folder := AData.Attr and faDirectory <> 0;
  Result.Size := if Result.Folder then 0 else AData.Size;
  Result.Modified := AData.TimeStamp;
  Result.UnixTime := Int64(AData.FindData.ftLastWriteTime) div 10000000 - 11644473600;
  Result.Attributes := AData.Attr and $37;
end;

destructor TFolderNode.Destroy;
begin
  for var Child in Children do
    Child.Free;
  inherited;
end;

procedure TFolderNode.Read(const AExcludes: TArray<string>);
var
  Data: TSearchRec;
begin
  if FindFirst(LongPath(Path + '\*'), faAnyFile, Data) <> 0 then
    Exit;
  var Found := TList<TSourceEntry>.Create;
  var Below := TList<TFolderNode>.Create;
  try
    repeat
      if (Data.Name = '.') or (Data.Name = '..') or
        IsExcluded(Data.Name, Data.Attr and faDirectory <> 0, AExcludes) then
        Continue;
      var Source := SourceOf(Path + '\' + Data.Name, (if ItemPath = '' then '' else ItemPath + '/') + Data.Name, Data);
      Found.Add(Source);
      var Child: TFolderNode := nil;
      { not into links to other places: they may lead back here }
      if Source.Folder and (Data.Attr and FILE_ATTRIBUTE_REPARSE_POINT = 0) then
      begin
        Child := TFolderNode.Create;
        Child.Path := Source.FullPath;
        Child.ItemPath := Source.ItemPath;
      end;
      Below.Add(Child);
    until FindNext(Data) <> 0;
    Entries := Found.ToArray;
    Children := Below.ToArray;
  finally
    Below.Free;
    Found.Free;
    System.SysUtils.FindClose(Data);
  end;
end;

procedure TFolderNode.AddTo(ATarget: TList<TSourceEntry>);
begin
  for var I := 0 to High(Entries) do
  begin
    ATarget.Add(Entries[I]);
    if Children[I] <> nil then
      Children[I].AddTo(ATarget);
  end;
end;

function CollectSources(const APaths: TArray<string>; const ABase: string; const AExcludes: TArray<string>;
  AKeepRoot: Boolean; ARecurse: Boolean): TSourceEntries;
var
  Found: TList<TSourceEntry>;

  { the folders of one depth are read side by side: on a network drive each answer has to be waited for }
  procedure Walk(const AFolder, AItemPath: string);
  begin
    var Root := TFolderNode.Create;
    try
      Root.Path := AFolder;
      Root.ItemPath := AItemPath;
      var Level: TArray<TFolderNode> := [Root];
      while Level <> nil do
      begin
        var Nodes := Level;
        ForEachIndex(Length(Nodes), FolderThreads,
          procedure(APlace: Integer)
          begin
            Nodes[APlace].Read(AExcludes);
          end);
        var Below := TList<TFolderNode>.Create;
        try
          for var Node in Nodes do
            for var Child in Node.Children do
              if Child <> nil then
                Below.Add(Child);
          Level := Below.ToArray;
        finally
          Below.Free;
        end;
      end;
      Root.AddTo(Found);
    finally
      Root.Free;
    end;
  end;

begin
  Found := TList<TSourceEntry>.Create;
  try
    var Prefix := if ABase = '' then '' else ABase + '/';
    for var Given in APaths do
    begin
      var Path := ExcludeTrailingPathDelimiter(ExpandFileName(Given));
      var Data: TSearchRec;
      if FindFirst(LongPath(Path), faAnyFile, Data) <> 0 then
        raise EArchiveProblem.Create('파일을 찾을 수 없습니다: ' + Given);
      { masks ('*.txt') give several }
      var Mask := (Pos('*', Path) > 0) or (Pos('?', Path) > 0);
      try
        repeat
          if (Data.Name = '.') or (Data.Name = '..') or
            (Mask and IsExcluded(Data.Name, Data.Attr and faDirectory <> 0, AExcludes)) then
            Continue;
          var Full := if Mask then ExtractFilePath(Path) + Data.Name else Path;
          var Folder := Data.Attr and faDirectory <> 0;
          if AKeepRoot or not Folder then
            Found.Add(SourceOf(Full, Prefix + Data.Name, Data));
          if Folder and ARecurse then
            Walk(Full, if AKeepRoot then Prefix + Data.Name else ABase);
        until not Mask or (FindNext(Data) <> 0);
      finally
        System.SysUtils.FindClose(Data);
      end;
    end;
    Result := Found.ToArray;
  finally
    Found.Free;
  end;
end;

function TotalSize(const ASources: TSourceEntries): Int64;
begin
  Result := 0;
  for var Source in ASources do
    Inc(Result, Source.Size);
end;

procedure WriteArchive(const AOptions: TCreateOptions; const ASources: TSourceEntries; AOutput: TVolumeWriter;
  AState: TJobState);
begin
  if AOptions.Kind in [akZip, akZipZstd, akExe] then
  begin
    var Zip := TZipOptions.Standard;
    Zip.Level := AOptions.Level;
    Zip.Password := AOptions.Password;
    Zip.Threads := AOptions.Threads;
    Zip.Utf8Names := AOptions.Utf8Names;
    Zip.Zstandard := AOptions.Kind = akZipZstd;
    Zip.StoreCompressed := AOptions.StoreCompressed;
    var Writer := TZipWriter.Create(AOutput, Zip);
    try
      { this program itself: one with an archive behind it opens as an extractor (LumiZipApp) }
      if AOptions.Kind = akExe then
        Writer.WriteStub(ParamStr(0));
      Writer.Comment := AOptions.Comment;
      Writer.AddFiles(ASources, AState);
      Writer.Finish;
    finally
      Writer.Free;
    end;
    Exit;
  end;

  if AOptions.Password <> '' then
    raise EArchiveProblem.Create('암호는 ZIP 과 EXE 형식에서만 쓸 수 있습니다.');
  var Format := nfTar;
  var Filter := nlNone;
  case AOptions.Kind of
    ak7z: Format := nf7z;
    akIso: Format := nfIso;
    akGz, akXz, akZst: Format := nfRaw;
  end;
  case AOptions.Kind of
    akTgz, akGz: Filter := nlGzip;
    akTxz, akXz: Filter := nlXz;
    akTzst, akZst: Filter := nlZstd;
  end;
  if (Format = nfRaw) and ((Length(ASources) <> 1) or ASources[0].Folder) then
    raise EArchiveProblem.Create(KindInfo(AOptions.Kind).Caption + ' 형식은 파일 하나만 압축할 수 있습니다.');
  WriteNative(AOutput, Format, Filter, AOptions.Level, AOptions.Threads, ASources, AState);
end;

procedure CreateArchive(const AOptions: TCreateOptions; const ASources: TSourceEntries; AState: TJobState);
begin
  if ASources = nil then
    raise EArchiveProblem.Create('압축할 파일이 없습니다.');
  if (AOptions.VolumeSize > 0) and (AOptions.VolumeSize < 65536) then
    raise EArchiveProblem.Create('분할 압축 크기는 64KB 이상이어야 합니다.');
  if (AOptions.VolumeSize > 0) and (AOptions.Kind = akExe) then
    raise EArchiveProblem.Create('EXE 형식은 분할할 수 없습니다.');
  for var Source in ASources do
    if SameText(Source.FullPath, AOptions.FileName) then
      raise EArchiveProblem.Create('만들 압축 파일이 압축할 파일 목록에 들어 있습니다: ' + Source.FullPath);

  AState.Start(TotalSize(ASources));
  { written under another name first: what was there stays until the new one is whole }
  var Split := AOptions.VolumeSize > 0;
  var WritePath := if Split then AOptions.FileName else AOptions.FileName + '.lumizip.tmp';
  var Output := TVolumeWriter.Create(WritePath, AOptions.VolumeSize,
    if AOptions.Kind in [akZip, akZipZstd] then vsZip else vsNumbered);
  try
    try
      WriteArchive(AOptions, ASources, Output, AState);
      Output.Finish;
    except
      Output.Discard;
      raise;
    end;
    if not Split and not MoveFileEx(PChar(LongPath(WritePath)), PChar(LongPath(AOptions.FileName)),
      MOVEFILE_REPLACE_EXISTING) then
    begin
      var Reason := SysErrorMessage(GetLastError);
      System.SysUtils.DeleteFile(LongPath(WritePath));
      raise EArchiveProblem.Create('파일을 만들 수 없습니다: ' + AOptions.FileName + ' ' + Reason);
    end;
  finally
    Output.Free;
  end;

  if AOptions.TestAfter or AOptions.DeleteSources then
  begin
    AState.Title := '테스트';
    var Before := AState.ProblemCount;
    var Main := if Split and not (AOptions.Kind in [akZip, akZipZstd]) then AOptions.FileName + '.001' else AOptions.FileName;
    TestArchive(Main, AOptions.Password, AState);
    if AState.ProblemCount > Before then
      raise EArchiveProblem.Create('만든 압축 파일이 테스트를 통과하지 못했습니다.');
  end;
end;

procedure RemoveFiles(const APaths: TArray<string>; ARecycle: Boolean);
var
  Operation: TSHFileOpStruct;
begin
  if APaths = nil then
    Exit;
  var Names := '';
  for var Path in APaths do
    Names := Names + Path + #0;
  Names := Names + #0;
  FillChar(Operation, SizeOf(Operation), 0);
  Operation.wFunc := FO_DELETE;
  Operation.pFrom := PChar(Names);
  Operation.fFlags := FOF_NOCONFIRMATION or FOF_SILENT or FOF_NOERRORUI;
  if ARecycle then
    Operation.fFlags := Operation.fFlags or FOF_ALLOWUNDO;
  if (SHFileOperation(Operation) <> 0) or Operation.fAnyOperationsAborted then
    raise EArchiveProblem.Create('삭제하지 못한 파일이 있습니다.');
end;

function Checksums(const AFileName: string; AState: TJobState): TArray<TChecksum>;

  function Make(const AName, AValue: string): TChecksum;
  begin
    Result.Name := AName;
    Result.Value := AValue.ToLower;
  end;

begin
  var Source := TFileStream.Create(LongPath(AFileName), fmOpenRead or fmShareDenyNone);
  try
    AState.Start(Source.Size);
    var Crc: Cardinal := 0;
    var Md5 := THashMD5.Create;
    var Sha1 := THashSHA1.Create;
    var Sha256 := THashSHA2.Create(THashSHA2.TSHA2Version.SHA256);
    var Sha512 := THashSHA2.Create(THashSHA2.TSHA2Version.SHA512);
    var Buffer: TBytes;
    SetLength(Buffer, 1 shl 20);
    while True do
    begin
      var Count := Source.Read(Buffer[0], Length(Buffer));
      if Count <= 0 then
        Break;
      Crc := UpdateCrc(Crc, @Buffer[0], Count);
      Md5.Update(Buffer, Count);
      Sha1.Update(Buffer, Count);
      Sha256.Update(Buffer, Count);
      Sha512.Update(Buffer, Count);
      AState.Advance(Count);
    end;
    Result := [Make('CRC32', IntToHex(Crc, 8)), Make('MD5', Md5.HashAsString), Make('SHA-1', Sha1.HashAsString),
      Make('SHA-256', Sha256.HashAsString), Make('SHA-512', Sha512.HashAsString)];
  finally
    Source.Free;
  end;
end;

end.
