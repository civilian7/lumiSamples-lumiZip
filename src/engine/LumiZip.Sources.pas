unit LumiZip.Sources;

{ Files and folders on the disk that are to go into an archive }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.Generics.Collections,
  System.SafePaths,
  LumiZip.Types,
  LumiZip.Zip;
{$ENDREGION}

type
  { symbolic links, junctions, disks mounted in a folder. Plain: a folder stays empty, a file is taken }
  TLinkRule = (lrPlain, lrSkip, lrFollow);

  TSourceFilter = record
    { '*.tmp'; with '/' or '\' at the end for folders only }
    Masks: TArray<string>;
    { what .gitignore files say is left out }
    GitIgnore: Boolean;
    { .git is left out: the history of a repository (a folder; a file in a submodule or a worktree) }
    NoGitHistory: Boolean;
    Links: TLinkRule;
    { program.exe goes into the archive as program.ex_ }
    MailNames: Boolean;
    { AMasks: with ';' between them }
    class function Make(const AMasks: string; ALinks: TLinkRule = lrPlain; AGitIgnore: Boolean = False): TSourceFilter;
      static;
  end;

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
{ a folder that is on no disk: it is made in the archive }
function NewFolderEntry(const AItemPath: string): TSourceEntry;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.StrUtils,
  System.DateUtils,
  System.Masks,
  System.IOUtils,
  System.Generics.Defaults,
  System.Compress.Workers,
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

class function TSourceFilter.Make(const AMasks: string; ALinks: TLinkRule; AGitIgnore: Boolean): TSourceFilter;
begin
  Result.Masks := AMasks.Split([';']);
  Result.Links := ALinks;
  Result.GitIgnore := AGitIgnore;
  Result.NoGitHistory := False;
  Result.MailNames := False;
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
      AState.AddProblem(Path + Tr(': 폴더를 읽을 수 없습니다. ') + SysErrorMessage(Reason));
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
      if IsExcluded(Data.Name, Source.Folder, AFilter.Masks) or (AFilter.NoGitHistory and SameText(Data.Name, '.git')) or (Link and (AFilter.Links = lrSkip)) or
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
        raise EArchiveProblem.Create(Tr('파일을 찾을 수 없습니다: ') + Given);
      { masks ('*.txt') give several }
      var Mask := (Pos('*', Path) > 0) or (Pos('?', Path) > 0);
      try
        repeat
          if (Data.Name = '.') or (Data.Name = '..') then
            Continue;
          var Folder := Data.Attr and faDirectory <> 0;
          var Link := IsLink(Data);
          if Mask and (IsExcluded(Data.Name, Folder, AFilter.Masks) or (AFilter.NoGitHistory and SameText(Data.Name, '.git')) or (Link and (AFilter.Links = lrSkip))) then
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
    if AFilter.MailNames then
      GiveMailNames(Result);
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

function NewFolderEntry(const AItemPath: string): TSourceEntry;
begin
  Result := Default(TSourceEntry);
  Result.FullPath := AItemPath;
  Result.ItemPath := AItemPath;
  Result.Folder := True;
  Result.Modified := Now;
  var Time: TFileTime;
  GetSystemTimeAsFileTime(Time);
  Result.FileTime := Int64(Time);
  Result.UnixTime := Result.FileTime div 10000000 - 11644473600;
  Result.Attributes := FILE_ATTRIBUTE_DIRECTORY;
end;

end.
