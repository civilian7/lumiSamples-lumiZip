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

  { symbolic links, junctions, disks mounted in a folder. Plain: a folder stays empty, a file is taken }
  TLinkRule = (lrPlain, lrSkip, lrFollow);

  TSourceFilter = record
    { '*.tmp'; with '/' or '\' at the end for folders only }
    Masks: TArray<string>;
    { what .gitignore files say is left out }
    GitIgnore: Boolean;
    Links: TLinkRule;
    { AMasks: with ';' between them }
    class function Make(const AMasks: string; ALinks: TLinkRule = lrPlain; AGitIgnore: Boolean = False): TSourceFilter;
      static;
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
    FComposeNames: Boolean;
    FSkipSame: Boolean;
    FSkipped: Integer;
    FSame: Integer;
    function MakeFolder(const APath: string): Boolean;
    function Taken(const APath: string; AFolderIsNew: Boolean): Boolean;
    function FreeName(const APath: string): string;
    { asks when AAction is caAsk }
    function Decide(AItem: TArchiveItem; AAction: TConflictAction; const ATarget: string): TConflictAction;
    { ASeen: FRetries before what failed was tried }
    function AskError(const APath: string; AReason: Cardinal; ASeen: Integer): TErrorAction;
    { the finished file gets its name. False: it is not wanted, or it cannot }
    function PutInPlace(AItem: TArchiveItem; const APath: string; var ATarget: string; ACompare: Boolean;
      AAction: TConflictAction): Boolean;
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

{ APassword: '' when it is not known yet; AState is asked for it when the names cannot be read without }
function OpenArchive(const AFileName: string; ACodePage: Integer; AState: TJobState;
  const APassword: string = ''): TArchive;
{ every method, also those of ZIP that only the library knows. AItems nil: all }
procedure ExtractItems(AArchive: TArchive; const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState);
{ the folder with everything below it, for a selection that names folders }
function WithContents(AArchive: TArchive; const AItems: TArchiveItems): TArchiveItems;
{ '알아서 풀기': AFolder itself when the archive has one thing at its top, else a folder of its own in it }
function SmartFolder(AArchive: TArchive; const AFolder: string; AComposeNames: Boolean = False): string;
procedure TestArchive(const AFileName: string; const APassword: string; AState: TJobState);

{ files and folders as they go into an archive. ABase: the folder in the archive to put them in.
  AFilter is for what is in the folders, not for APaths themselves (but see ChosenPaths).
  ARecurse False: folders without what is in them. AState hears of folders that cannot be read }
function CollectSources(const APaths: TArray<string>; const ABase: string; const AFilter: TSourceFilter;
  AKeepRoot: Boolean = True; ARecurse: Boolean = True; AState: TJobState = nil): TSourceEntries; overload;
{ ALeftOut: how many files and folders the filter took, a folder with all in it as one }
function CollectSources(const APaths: TArray<string>; const ABase: string; const AFilter: TSourceFilter;
  AKeepRoot: Boolean; ARecurse: Boolean; out ALeftOut: Integer; AState: TJobState = nil): TSourceEntries; overload;
{ links among several chosen files are left out too: who takes everything in a folder does not mean what is behind
  them. A link alone is meant }
function ChosenPaths(const APaths: TArray<string>; const AFilter: TSourceFilter): TArray<string>;
function TotalSize(const ASources: TSourceEntries): Int64;
{ files that CreateArchive would replace }
function ExistingOutput(const AOptions: TCreateOptions): TArray<string>;
procedure CreateArchive(const AOptions: TCreateOptions; const ASources: TSourceEntries; AState: TJobState);
{ for good: AFiles, then those of AFolders with nothing left in them. A folder that got something new stays }
procedure DeleteSources(const AFiles, AFolders: TArray<string>; AState: TJobState);
{ to the recycle bin, or for good }
procedure RemoveFiles(const APaths: TArray<string>; ARecycle: Boolean);
{ False: network and removable drives have no recycle bin }
function CanRecycle(const APaths: TArray<string>): Boolean;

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
  System.Generics.Defaults,
  Winapi.Windows,
  Winapi.ShellAPI,
  LumiZip.Volumes,
  LumiZip.Codec,
  LumiZip.Alzip,
  LumiZip.Udf,
  LumiZip.Ignore,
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

{ most images have an ISO 9660 list too. On those of Windows it holds nothing but a note that says to use the other }
function OpenUdf(const AFileName: string; ACodePage: Integer; AState: TJobState): TArchive;
begin
  var Reason := '';
  try
    Exit(TUdfArchive.Create(AFileName, AState));
  except
    on EJobCancelled do
      raise;
    on Problem: Exception do
      Reason := Problem.Message;
  end;
  Result := nil;
  try
    Result := TNativeArchive.Create(AFileName, ACodePage, AState);
  except
    on EJobCancelled do
      raise;
    on EArchiveProblem do
      { the first reason says more }
      Result := nil;
  end;
  if (Result <> nil) and (Result.Items.Count > 0) then
  begin
    AState.AddProblem(Reason + ' ISO 9660 목록을 대신 보여 줍니다. 빠진 파일이 있을 수 있습니다.');
    Exit;
  end;
  Result.Free;
  raise EArchiveProblem.Create(Reason);
end;

function OpenByContent(const AFileName: string; ACodePage: Integer; AState: TJobState;
  const APassword: string): TArchive;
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
  Result := if TUdfArchive.Recognize(Main) then OpenUdf(Main, ACodePage, AState)
    else TNativeArchive.Create(Main, ACodePage, AState, APassword);
end;

function OpenArchive(const AFileName: string; ACodePage: Integer; AState: TJobState;
  const APassword: string): TArchive;
begin
  Result := OpenByContent(AFileName, ACodePage, AState, APassword);
  { else it stays the one that was asked for }
  if Result.Password = '' then
    Result.Password := APassword;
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

  var Wanted := if AItems = nil then AArchive.Items.ToArray else AItems;
  var Known: TArchiveItems := nil;
  var Others: TArchiveItems := nil;
  SetLength(Known, Length(Wanted));
  SetLength(Others, Length(Wanted));
  var KnownCount := 0;
  var OtherCount := 0;
  for var Item in Wanted do
    if CanDecode(TZipItem(Item).DataMethod) then
    begin
      Known[KnownCount] := Item;
      Inc(KnownCount);
    end
    else
    begin
      Others[OtherCount] := Item;
      Inc(OtherCount);
    end;
  SetLength(Known, KnownCount);
  SetLength(Others, OtherCount);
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
  FAsk := TCriticalSection.Create;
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
  FAsk.Free;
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
      Exit(ACount);
    var Reason := GetLastError;
    if Reason = 0 then
      Reason := ERROR_DISK_FULL;
    Position := Place;
    if Sink.AskError(if Target <> '' then Target else Path, Reason, Seen) <> eaRetry then
    begin
      Failure := Reason;
      Exit(ACount);
    end;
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
        var Count := First.Read(Block[0], Length(Block));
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
    end;
  finally
    Second.Free;
    First.Free;
  end;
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
  begin
    if AItem.Kind <> ikFolder then
      FState.AddProblem(AItem.Path + ': 파일 이름으로 쓸 수 없는 이름입니다.');
    Exit;
  end;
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
      Compare := FSkipSame and (Action <> caSkip) and (AItem.Size = Size) and not DirectoryExists(LongPath(Target));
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
      Written := FreeName(Target + '.lumizip.tmp');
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
      FState.AddProblem(AItem.Path + ': 파일을 만들 수 없습니다. ' + SysErrorMessage(Reason));
      Exit;
    end;
  end;
end;

function TDiskSink.PutInPlace(AItem: TArchiveItem; const APath: string; var ATarget: string; ACompare: Boolean;
  AAction: TConflictAction): Boolean;
begin
  Result := False;
  try
    var Action := AAction;
    if ACompare then
    begin
      var Same := HasContents(APath, ATarget, 0, FState);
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
        FState.AddProblem(AItem.Path + ': 같은 이름의 폴더가 있어 덮어쓸 수 없습니다.');
        Exit;
      end;
      var Seen := FRetries;
      var Before := GetFileAttributes(PChar(LongPath(ATarget)));
      var Protected_ := (Before <> INVALID_FILE_ATTRIBUTES) and (Before and FILE_ATTRIBUTE_READONLY <> 0);
      if Protected_ then
        SetFileAttributes(PChar(LongPath(ATarget)), Before and not FILE_ATTRIBUTE_READONLY);
      Result := MoveFileEx(PChar(LongPath(APath)), PChar(LongPath(ATarget)),
        if Action = caRename then 0 else MOVEFILE_REPLACE_EXISTING);
      if Result then
        Break;
      var Reason := GetLastError;
      if Protected_ then
        SetFileAttributes(PChar(LongPath(ATarget)), Before);
      if AskError(ATarget, Reason, Seen) <> eaRetry then
      begin
        FState.AddProblem(AItem.Path + ': 파일을 덮어쓸 수 없습니다. ' + SysErrorMessage(Reason));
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
  AStream.Free;
  if Failure <> 0 then
    FState.AddProblem(AItem.Path + ': 파일을 쓸 수 없습니다. ' + SysErrorMessage(Failure));
  if not AComplete or (Failure <> 0) then
  begin
    System.SysUtils.DeleteFile(LongPath(Path));
    Exit;
  end;
  if Target <> '' then
  begin
    if not PutInPlace(AItem, Path, Target, Compare, Action) then
      Exit;
    Path := Target;
  end;
  FLock.Enter;
  try
    FWritten.Add(Path);
  finally
    FLock.Leave;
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
  var Archive := OpenArchive(AFileName, 0, AState, APassword);
  var Sink := TTestSink.Create;
  try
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

class function TSourceFilter.Make(const AMasks: string; ALinks: TLinkRule; AGitIgnore: Boolean): TSourceFilter;
begin
  Result.Masks := AMasks.Split([';']);
  Result.Links := ALinks;
  Result.GitIgnore := AGitIgnore;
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
    Above: TFolderNode;
    { without links on the way; only when they are followed }
    Real: string;
    ThroughLink: Boolean;
    { the rules for what is in the folder }
    Ignore: TIgnoreFile;
    OwnIgnore: TIgnoreFile;
    LeftOut: Integer;
    destructor Destroy; override;
    function LeadsBack(const AReal: string): Boolean;
    procedure Read(const AFilter: TSourceFilter; AState: TJobState);
    procedure AddTo(ATarget: TList<TSourceEntry>; var ALeftOut: Integer);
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
  Result.ThroughLink := False;
  Result.FullPath := APath;
  Result.ItemPath := AItemPath;
  Result.Folder := AData.Attr and faDirectory <> 0;
  Result.Size := if Result.Folder then 0 else AData.Size;
  Result.Modified := AData.TimeStamp;
  Result.FileTime := Int64(AData.FindData.ftLastWriteTime);
  Result.UnixTime := Result.FileTime div 10000000 - 11644473600;
  Result.Attributes := AData.Attr and $37;
end;

{ symbolic links, junctions and disks mounted in a folder. OneDrive and others mark what they keep in the same way:
  only the tag tells }
function IsLink(const AData: TSearchRec): Boolean;
begin
  const NameSurrogate = $20000000;
  Result := (AData.Attr and FILE_ATTRIBUTE_REPARSE_POINT <> 0) and
    (AData.FindData.dwReserved0 and NameSurrogate <> 0);
end;

{ where a path leads in the end, for comparing; '' when it leads nowhere }
function RealPath(const APath: string): string;
begin
  Result := '';
  var Handle := CreateFile(PChar(LongPath(APath)), 0, FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE, nil,
    OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, 0);
  if Handle = INVALID_HANDLE_VALUE then
    Exit;
  try
    var Buffer: string;
    SetLength(Buffer, 32768);
    { with the volume's own name: a mounted disk may have no letter. A network folder has only the other }
    const VolumeNameGuid = 1;
    const VolumeNameDos = 0;
    var Count := GetFinalPathNameByHandle(Handle, PChar(Buffer), Length(Buffer), VolumeNameGuid);
    if Count = 0 then
      Count := GetFinalPathNameByHandle(Handle, PChar(Buffer), Length(Buffer), VolumeNameDos);
    if Integer(Count) < Length(Buffer) then
      Result := Copy(Buffer, 1, Count).TrimRight(['\']);
  finally
    CloseHandle(Handle);
  end;
end;

{ the size and time of the file behind a link: a search gives those of the link }
procedure FollowFile(var ASource: TSourceEntry);
var
  Info: TByHandleFileInformation;
  Local: TFileTime;
  Parts: TSystemTime;
begin
  var Handle := CreateFile(PChar(LongPath(ASource.FullPath)), FILE_READ_ATTRIBUTES,
    FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE, nil, OPEN_EXISTING, 0, 0);
  { it leads nowhere: reading it says so }
  if Handle = INVALID_HANDLE_VALUE then
    Exit;
  try
    if not GetFileInformationByHandle(Handle, Info) then
      Exit;
    ASource.Size := Int64(Info.nFileSizeHigh) shl 32 or Info.nFileSizeLow;
    ASource.FileTime := Int64(Info.ftLastWriteTime);
    ASource.UnixTime := ASource.FileTime div 10000000 - 11644473600;
    if FileTimeToSystemTime(Info.ftLastWriteTime, Parts) and SystemTimeToTzSpecificLocalTime(nil, @Parts, @Parts) then
      ASource.Modified := SystemTimeToDateTime(Parts);
  finally
    CloseHandle(Handle);
  end;
end;

destructor TFolderNode.Destroy;
begin
  for var Child in Children do
    Child.Free;
  OwnIgnore.Free;
  inherited;
end;

{ a folder that is on the way to this one }
function TFolderNode.LeadsBack(const AReal: string): Boolean;
begin
  var Node := Self;
  while Node <> nil do
  begin
    if SameText(Node.Real, AReal) then
      Exit(True);
    Node := Node.Above;
  end;
  Result := False;
end;

procedure TFolderNode.Read(const AFilter: TSourceFilter; AState: TJobState);
var
  Data: TSearchRec;
begin
  var Reason := FindFirst(LongPath(Path + '\*'), faAnyFile, Data);
  if Reason <> 0 then
  begin
    { an empty drive says so }
    if (AState <> nil) and (Reason <> ERROR_FILE_NOT_FOUND) then
      AState.AddProblem(Path + ': 폴더를 읽을 수 없습니다. ' + SysErrorMessage(Reason));
    Exit;
  end;
  if AFilter.GitIgnore then
  begin
    { a repository in another one has nothing to do with its rules }
    if (Above <> nil) and PathExists(Path + '\.git') then
      Ignore := nil;
    if PathExists(Path + '\' + IgnoreFileName) then
    begin
      OwnIgnore := TIgnoreFile.Create(Path, Ignore);
      Ignore := OwnIgnore;
    end;
  end;
  var Found := TList<TSourceEntry>.Create;
  var Below := TList<TFolderNode>.Create;
  try
    repeat
      if (Data.Name = '.') or (Data.Name = '..') then
        Continue;
      var Source := SourceOf(Path + '\' + Data.Name, (if ItemPath = '' then '' else ItemPath + '/') + Data.Name, Data);
      Source.ThroughLink := ThroughLink;
      var Link := IsLink(Data);
      if IsExcluded(Data.Name, Source.Folder, AFilter.Masks) or (Link and (AFilter.Links = lrSkip)) or
        ((Ignore <> nil) and Ignore.Ignores(Source.FullPath, Source.Folder)) then
      begin
        Inc(LeftOut);
        Continue;
      end;
      if Link and not Source.Folder then
        FollowFile(Source);
      Found.Add(Source);
      var Child: TFolderNode := nil;
      if Source.Folder and (not Link or (AFilter.Links = lrFollow)) then
      begin
        var ChildReal := '';
        if AFilter.Links = lrFollow then
          ChildReal := if Link then RealPath(Source.FullPath) else Real + '\' + Data.Name;
        if not Link or ((ChildReal <> '') and not LeadsBack(ChildReal)) then
        begin
          Child := TFolderNode.Create;
          Child.Above := Self;
          Child.Path := Source.FullPath;
          Child.ItemPath := Source.ItemPath;
          Child.Real := ChildReal;
          Child.ThroughLink := ThroughLink or Link;
          Child.Ignore := Ignore;
        end;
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

procedure TFolderNode.AddTo(ATarget: TList<TSourceEntry>; var ALeftOut: Integer);
begin
  Inc(ALeftOut, LeftOut);
  for var I := 0 to High(Entries) do
  begin
    ATarget.Add(Entries[I]);
    if Children[I] <> nil then
      Children[I].AddTo(ATarget, ALeftOut);
  end;
end;

{ the rules of the repository AFolder is in, from the folders above it; AFiles owns them }
function IgnoreAbove(const AFolder: string; AFiles: TObjectList<TIgnoreFile>): TIgnoreFile;
begin
  Result := nil;
  var Folders: TArray<string> := nil;
  var Folder := AFolder;
  while not PathExists(Folder + '\.git') do
  begin
    var Parent := ExcludeTrailingPathDelimiter(ExtractFileDir(Folder));
    if (Parent = '') or (Parent = Folder) then
      Exit;
    Folder := Parent;
    Folders := [Folder] + Folders;
  end;
  for var Each in Folders do
  begin
    Result := TIgnoreFile.Create(Each, Result);
    AFiles.Add(Result);
  end;
end;

function ChosenPaths(const APaths: TArray<string>; const AFilter: TSourceFilter): TArray<string>;
var
  Data: TSearchRec;
begin
  Result := APaths;
  if (AFilter.Links <> lrSkip) or (Length(APaths) < 2) then
    Exit;
  var Others: TArray<string> := nil;
  for var Path in APaths do
  begin
    var Link := False;
    if FindFirst(LongPath(ExcludeTrailingPathDelimiter(ExpandFileName(Path))), faAnyFile, Data) = 0 then
    begin
      Link := IsLink(Data);
      System.SysUtils.FindClose(Data);
    end;
    if not Link then
      Others := Others + [Path];
  end;
  if Others <> nil then
    Result := Others;
end;

function CollectSources(const APaths: TArray<string>; const ABase: string; const AFilter: TSourceFilter;
  AKeepRoot: Boolean; ARecurse: Boolean; AState: TJobState): TSourceEntries;
begin
  Result := CollectSources(APaths, ABase, AFilter, AKeepRoot, ARecurse, var LeftOut, AState);
end;

function CollectSources(const APaths: TArray<string>; const ABase: string; const AFilter: TSourceFilter;
  AKeepRoot: Boolean; ARecurse: Boolean; out ALeftOut: Integer; AState: TJobState): TSourceEntries;
var
  Found: TList<TSourceEntry>;
  IgnoreFiles: TObjectList<TIgnoreFile>;
  Missing: Integer;

  { the folders of one depth are read side by side: on a network drive each answer has to be waited for }
  procedure Walk(const AFolder, AItemPath: string; ALink: Boolean);
  begin
    var Filter := AFilter;
    var State := AState;
    var Root := TFolderNode.Create;
    try
      Root.Path := AFolder;
      Root.ItemPath := AItemPath;
      Root.ThroughLink := ALink;
      if Filter.Links = lrFollow then
        Root.Real := RealPath(AFolder);
      if Filter.GitIgnore then
        Root.Ignore := IgnoreAbove(AFolder, IgnoreFiles);
      var Level: TArray<TFolderNode> := [Root];
      while Level <> nil do
      begin
        var Nodes := Level;
        ForEachIndex(Length(Nodes), FolderThreads,
          procedure(APlace: Integer)
          begin
            Nodes[APlace].Read(Filter, State);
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
      Root.AddTo(Found, Missing);
    finally
      Root.Free;
    end;
  end;

begin
  Found := TList<TSourceEntry>.Create;
  IgnoreFiles := TObjectList<TIgnoreFile>.Create(True);
  try
    var Prefix := if ABase = '' then '' else ABase + '/';
    var Paths := ChosenPaths(APaths, AFilter);
    Missing := Length(APaths) - Length(Paths);
    for var Given in Paths do
    begin
      var Path := ExcludeTrailingPathDelimiter(ExpandFileName(Given));
      var Data: TSearchRec;
      if FindFirst(LongPath(Path), faAnyFile, Data) <> 0 then
        raise EArchiveProblem.Create('파일을 찾을 수 없습니다: ' + Given);
      { masks ('*.txt') give several }
      var Mask := (Pos('*', Path) > 0) or (Pos('?', Path) > 0);
      try
        repeat
          if (Data.Name = '.') or (Data.Name = '..') then
            Continue;
          var Folder := Data.Attr and faDirectory <> 0;
          var Link := IsLink(Data);
          if Mask and (IsExcluded(Data.Name, Folder, AFilter.Masks) or (Link and (AFilter.Links = lrSkip))) then
          begin
            Inc(Missing);
            Continue;
          end;
          var Source := SourceOf(if Mask then ExtractFilePath(Path) + Data.Name else Path, Prefix + Data.Name, Data);
          if Link and not Folder then
            FollowFile(Source);
          if AKeepRoot or not Folder then
            Found.Add(Source);
          if Folder and ARecurse then
            Walk(Source.FullPath, if AKeepRoot then Source.ItemPath else ABase, Link);
        until not Mask or (FindNext(Data) <> 0);
      finally
        System.SysUtils.FindClose(Data);
      end;
    end;
    ALeftOut := Missing;
    Result := Found.ToArray;
  finally
    IgnoreFiles.Free;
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
      AState.Current := '압축 파일을 마무리하고 있습니다.';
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

function ExistingOutput(const AOptions: TCreateOptions): TArray<string>;
begin
  Result := nil;
  if (AOptions.VolumeSize > 0) and not (AOptions.Kind in [akZip, akZipZstd]) then
  begin
    while FileExists(AOptions.FileName + Format('.%.3d', [Length(Result) + 1])) do
      Result := Result + [AOptions.FileName + Format('.%.3d', [Length(Result) + 1])];
    Exit;
  end;
  if AOptions.VolumeSize > 0 then
    while FileExists(ChangeFileExt(AOptions.FileName, Format('.z%.2d', [Length(Result) + 1]))) do
      Result := Result + [ChangeFileExt(AOptions.FileName, Format('.z%.2d', [Length(Result) + 1]))];
  if FileExists(AOptions.FileName) then
    Result := Result + [AOptions.FileName];
end;

{ the finished files get their names; what is there is replaced only now }
procedure PlaceOutput(const AOptions: TCreateOptions; const AWritten: TArray<string>);
begin
  var Before := ExistingOutput(AOptions);
  var Split := AOptions.VolumeSize > 0;
  var AsZip := AOptions.Kind in [akZip, akZipZstd];
  for var I := 0 to High(AWritten) do
  begin
    var Name := AOptions.FileName;
    if Split and not AsZip then
      Name := Name + ExtractFileExt(AWritten[I])
    else if Split and (I < High(AWritten)) then
      Name := ChangeFileExt(Name, ExtractFileExt(AWritten[I]));
    if MoveFileEx(PChar(LongPath(AWritten[I])), PChar(LongPath(Name)), MOVEFILE_REPLACE_EXISTING) then
      Continue;
    var Reason := SysErrorMessage(GetLastError);
    for var K := I to High(AWritten) do
      System.SysUtils.DeleteFile(LongPath(AWritten[K]));
    raise EArchiveProblem.Create('파일을 만들 수 없습니다: ' + Name + ' ' + Reason);
  end;
  { parts of the larger one that was there would be read as part of this. A ZIP says how many it has }
  if Split and not AsZip then
    for var I := Length(AWritten) to High(Before) do
      System.SysUtils.DeleteFile(LongPath(Before[I]));
end;

procedure CreateArchive(const AOptions: TCreateOptions; const ASources: TSourceEntries; AState: TJobState);
begin
  if ASources = nil then
    raise EArchiveProblem.Create('압축할 파일이 없습니다.');
  if (AOptions.VolumeSize > 0) and (AOptions.VolumeSize < 65536) then
    raise EArchiveProblem.Create('분할 압축 크기는 64KB 이상이어야 합니다.');
  if (AOptions.VolumeSize > 0) and (AOptions.Kind = akExe) then
    raise EArchiveProblem.Create('EXE 형식은 분할할 수 없습니다.');
  var Replaced := ExistingOutput(AOptions);
  for var Source in ASources do
    if SameText(Source.FullPath, AOptions.FileName) or MatchText(Source.FullPath, Replaced) then
      raise EArchiveProblem.Create('만들 압축 파일이 압축할 파일 목록에 들어 있습니다: ' + Source.FullPath);

  var Total := TotalSize(ASources);
  AState.Start(Total, Length(ASources), if AOptions.Kind = akIso then Total else 0);
  { written under another name first: what was there stays until the new one is whole }
  var Split := AOptions.VolumeSize > 0;
  var WritePath := AOptions.FileName + '.lumizip.tmp';
  { the parts of a ZIP have their numbers in place of the extension }
  if Split and (AOptions.Kind in [akZip, akZipZstd]) then
    WritePath := WritePath + '.zip';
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
    PlaceOutput(AOptions, Output.Created.ToStringArray);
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

{ 0: it is gone }
function DeleteOne(const APath: string; AFolder: Boolean): Cardinal;

  function Tried: Cardinal;
  begin
    var Name := LongPath(APath);
    var Gone := if AFolder then RemoveDirectory(PChar(Name)) else Winapi.Windows.DeleteFile(PChar(Name));
    Result := if Gone then 0 else GetLastError;
    if (Result = ERROR_FILE_NOT_FOUND) or (Result = ERROR_PATH_NOT_FOUND) then
      Result := 0;
  end;

begin
  Result := Tried;
  if Result <> ERROR_ACCESS_DENIED then
    Exit;
  var Name := LongPath(APath);
  var Attributes := GetFileAttributes(PChar(Name));
  if (Attributes = INVALID_FILE_ATTRIBUTES) or (Attributes and FILE_ATTRIBUTE_READONLY = 0) then
    Exit;
  SetFileAttributes(PChar(Name), Attributes and not FILE_ATTRIBUTE_READONLY);
  Result := Tried;
  if Result <> 0 then
    SetFileAttributes(PChar(Name), Attributes);
end;

procedure DeleteSources(const AFiles, AFolders: TArray<string>; AState: TJobState);
const
  DeleteThreads = 16;
begin
  var Files := AFiles;
  var Failed := 0;
  AState.Start(0, Length(AFiles) + Length(AFolders));
  ForEachIndex(Length(Files), DeleteThreads,
    procedure(APlace: Integer)
    begin
      AState.Check;
      AState.Current := Files[APlace];
      var Reason := DeleteOne(Files[APlace], False);
      { with very many the first ones tell enough }
      if (Reason <> 0) and (TInterlocked.Increment(Failed) <= 20) then
        AState.AddProblem(Files[APlace] + ': 삭제하지 못했습니다. ' + SysErrorMessage(Reason));
      AState.ItemDone;
    end);
  if Failed > 20 then
    AState.AddProblem(Format('삭제하지 못한 파일이 모두 %d개 있습니다.', [Failed]));

  { what is in a folder has a longer path than the folder }
  var Folders := Copy(AFolders);
  TArray.Sort<string>(Folders, TComparer<string>.Construct(
    function(const ALeft, ARight: string): Integer
    begin
      Result := Length(ARight) - Length(ALeft);
    end));
  var Kept := '';
  for var Folder in Folders do
  begin
    AState.Check;
    var Reason := DeleteOne(Folder, True);
    if Reason = ERROR_DIR_NOT_EMPTY then
      Kept := Folder
    else if Reason <> 0 then
      AState.AddProblem(Folder + ': 삭제하지 못했습니다. ' + SysErrorMessage(Reason));
    AState.ItemDone;
  end;
  if (Kept <> '') and (Failed = 0) then
    AState.AddNote('압축하지 않은 파일이 있어 폴더를 남겨 두었습니다: ' + Kept);
end;

procedure RemoveFiles(const APaths: TArray<string>; ARecycle: Boolean);
var
  Operation: TSHFileOpStruct;
begin
  if APaths = nil then
    Exit;
  { and one more at the end }
  var Names := string.Join(#0, APaths) + #0#0;
  FillChar(Operation, SizeOf(Operation), 0);
  Operation.wFunc := FO_DELETE;
  Operation.pFrom := PChar(Names);
  Operation.fFlags := FOF_NOCONFIRMATION or FOF_SILENT or FOF_NOERRORUI;
  { Windows asks before it deletes for good what the recycle bin cannot take }
  if ARecycle then
    Operation.fFlags := FOF_NOCONFIRMATION or FOF_SILENT or FOF_ALLOWUNDO or FOF_WANTNUKEWARNING;
  if (SHFileOperation(Operation) <> 0) or Operation.fAnyOperationsAborted then
    raise EArchiveProblem.Create('삭제하지 못한 파일이 있습니다.');
end;

function CanRecycle(const APaths: TArray<string>): Boolean;
begin
  for var Path in APaths do
  begin
    var Full := ExpandFileName(Path);
    if Full.StartsWith('\\') or
      (GetDriveType(PChar(IncludeTrailingPathDelimiter(ExtractFileDrive(Full)))) <> DRIVE_FIXED) then
      Exit(False);
  end;
  Result := True;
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
