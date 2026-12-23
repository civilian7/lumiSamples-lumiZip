unit LumiZip.Operations;

{ Whole commands with their progress window: what a menu item and a command line both do. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  LumiZip.Types,
  LumiZip.Zip,
  LumiZip.Engine,
  ProgressForm;
{$ENDREGION}

type
  TExtractTarget = (etFolder, etNameFolder, etSmart);

  TExtractRequest = record
    ArchiveName: string;
    CodePage: Integer;
    Password: string;
    Folder: string;
    Target: TExtractTarget;
    { paths in the archive, folders with all below them; nil: everything }
    Paths: TArray<string>;
    { left out of the extracted paths }
    Base: string;
    Conflict: TConflictAction;
    DeleteArchive: Boolean;
    class function Standard(const AArchiveName: string): TExtractRequest; static;
  end;

{ the folder things went to }
function ExtractArchive(const ARequest: TExtractRequest; const AOptions: TJobOptions; out AFolder: string): TJobOutcome;
{ into the work folder, for opening, dragging, copying; the paths of the topmost files and folders }
function ExtractForUse(AArchive: TArchive; const APaths: TArray<string>; const ABase: string;
  out AFiles: TArray<string>): Boolean;
{ gives every file to the virus scanner; what it finds is listed as problems }
function ScanArchive(AArchive: TArchive): TJobOutcome;

function TestArchives(const ANames: TArray<string>; const AOptions: TJobOptions): TJobOutcome;
function MakeArchive(const AOptions: TCreateOptions; const APaths: TArray<string>; const AFilter: TSourceFilter;
  const AJob: TJobOptions): TJobOutcome;
type
  { fills in what to change; the items are those of the archive it is given }
  TZipEdit = reference to procedure(AArchive: TZipArchive; var AChanges: TZipChanges);

{ opens the ZIP anew, so nothing else may have it open. AAdding: new files get the password the others have }
function EditZip(const AFileName, APassword: string; ACodePage: Integer; AAdding: Boolean; const AOptions: TZipOptions;
  const AEdit: TZipEdit; const AJob: TJobOptions): TJobOutcome;

{ each folder in a ZIP of its own, quick to make; one that is there already is brought up to date.
  ATarget: where the archives go, '' beside the folders }
function StoreFolders(const AFolders: TArray<string>; const ATarget: string; const AFilter: TSourceFilter;
  ALevel: Integer; ARemoveMissing: Boolean; const AJob: TJobOptions): TJobOutcome;
{ new and changed files into a ZIP that is there }
function RefreshZip(const AFileName: string; const APaths: TArray<string>; const ABase: string;
  const AFilter: TSourceFilter; AKeepRoot: Boolean; const AOptions: TZipOptions; ARemoveMissing: Boolean;
  const AJob: TJobOptions): TJobOutcome;

{ what the options say about AMasks, links and .gitignore }
function ChosenFilter(const AMasks: string): TSourceFilter;
{ the items for paths that may be folders without an item of their own }
function ItemsUnder(AArchive: TArchive; const APaths: TArray<string>): TArchiveItems;
{ '사진' for several files in 사진\, the file's own name for one }
function SuggestedArchiveName(const APaths: TArray<string>; AKind: TArchiveKind): string;

implementation

{$REGION 'uses'}
uses
  System.StrUtils,
  System.Math,
  System.IOUtils,
  System.Generics.Collections,
  LumiZip.Volumes,
  LumiZip.Update,
  LumiZip.Settings,
  LumiZip.Shell;
{$ENDREGION}

class function TExtractRequest.Standard(const AArchiveName: string): TExtractRequest;
begin
  Result := Default(TExtractRequest);
  Result.ArchiveName := ExpandFileName(AArchiveName);
  Result.Folder := ExtractFileDir(Result.ArchiveName);
  Result.Conflict := TConflictAction(EnsureRange(Settings.ConflictAction, 0, Ord(High(TConflictAction))));
end;

function ChosenFilter(const AMasks: string): TSourceFilter;
begin
  Result := TSourceFilter.Make(AMasks, if Settings.SkipLinks then lrSkip else lrFollow, Settings.UseGitIgnore);
end;

function ItemsUnder(AArchive: TArchive; const APaths: TArray<string>): TArchiveItems;
begin
  Result := nil;
  for var Item in AArchive.Items do
    for var Path in APaths do
      if SameText(Item.Path, Path) or StartsText(Path + '/', Item.Path) then
      begin
        Result := Result + [Item];
        Break;
      end;
end;

{ True: stop, there is malware in it }
procedure Scan(AArchive: TArchive; const AItems: TArchiveItems; AState: TJobState);
begin
  var Sink := TScanSink.Create;
  try
    ExtractItems(AArchive, AItems, Sink, AState);
    if Sink.Found.Count > 0 then
      raise EArchiveProblem.Create('악성코드가 발견되었습니다: ' + Sink.Found.CommaText);
    if Sink.Skipped > 0 then
      AState.AddProblem(Format('파일 %d개는 검사하지 못했습니다.', [Sink.Skipped]));
  finally
    Sink.Free;
  end;
end;

function ExtractArchive(const ARequest: TExtractRequest; const AOptions: TJobOptions; out AFolder: string): TJobOutcome;
begin
  var Request := ARequest;
  var Folder := Request.Folder;
  Result := RunJob(ExtractFileName(Request.ArchiveName) + ' 압축 풀기',
    procedure(AState: TJobState)
    begin
      var Archive := OpenArchive(Request.ArchiveName, Request.CodePage, AState);
      try
        Archive.Password := Request.Password;
        var Items: TArchiveItems := nil;
        if Request.Paths <> nil then
        begin
          Items := ItemsUnder(Archive, Request.Paths);
          if Items = nil then
            raise EArchiveProblem.Create('압축 파일에 없는 파일입니다: ' + string.Join(', ', Request.Paths));
        end;
        case Request.Target of
          etNameFolder: Folder := IncludeTrailingPathDelimiter(Folder) +
            (if Settings.ComposeNames then ComposedName(ArchiveStem(Archive.FileName))
              else ArchiveStem(Archive.FileName));
          etSmart: Folder := SmartFolder(Archive, Folder, Settings.ComposeNames);
          etFolder: ;
        end;
        if Settings.ScanBeforeExtract then
          Scan(Archive, Items, AState);

        var Before := AState.ProblemCount;
        ForceDirectories(LongPath(Folder));
        var Sink := TDiskSink.Create(Folder, Request.Base, Request.Conflict,
          if Settings.CopyZone then Archive.FileName else '', AState);
        try
          Sink.ComposeNames := Settings.ComposeNames;
          ExtractItems(Archive, Items, Sink, AState);
        finally
          Sink.Free;
        end;
        if not Request.DeleteArchive or (AState.ProblemCount > Before) then
          Exit;
      finally
        Archive.Free;
      end;
      RemoveFiles(TVolumes.PartsOf(Request.ArchiveName), Settings.UseRecycleBin);
    end, AOptions, var Problems);
  AFolder := Folder;
end;

function ExtractForUse(AArchive: TArchive; const APaths: TArray<string>; const ABase: string;
  out AFiles: TArray<string>): Boolean;
begin
  var Paths := APaths;
  { each time a folder of its own: a file opened before may be open still }
  var Folder := TPath.Combine(WorkFolder, IntToHex(Random(MaxInt), 8));
  Result := RunJob('압축 풀기',
    procedure(AState: TJobState)
    begin
      ForceDirectories(Folder);
      var Sink := TDiskSink.Create(Folder, ABase, caOverwrite,
        if Settings.CopyZone then AArchive.FileName else '', AState);
      try
        Sink.ComposeNames := Settings.ComposeNames;
        ExtractItems(AArchive, ItemsUnder(AArchive, Paths), Sink, AState);
      finally
        Sink.Free;
      end;
    end) = joDone;
  AFiles := nil;
  if Result then
    AFiles := TDirectory.GetFileSystemEntries(Folder);
end;

function ScanArchive(AArchive: TArchive): TJobOutcome;
begin
  var Job := Default(TJobOptions);
  Job.KeepOpen := True;
  Result := RunJob(ExtractFileName(AArchive.FileName) + ' 악성코드 검사',
    procedure(AState: TJobState)
    begin
      Scan(AArchive, nil, AState);
    end, Job, var Problems);
end;

function EditZip(const AFileName, APassword: string; ACodePage: Integer; AAdding: Boolean; const AOptions: TZipOptions;
  const AEdit: TZipEdit; const AJob: TJobOptions): TJobOutcome;
begin
  var FileName := AFileName;
  var Password := APassword;
  var CodePage := ACodePage;
  var Adding := AAdding;
  var Options := AOptions;
  Result := RunJob(ExtractFileName(FileName) + ' 수정',
    procedure(AState: TJobState)
    begin
      var Changes := Default(TZipChanges);
      var Archive := TZipArchive.Create(FileName, CodePage);
      try
        Archive.Password := Password;
        Changes.Rename := TDictionary<TArchiveItem, string>.Create;
        AEdit(Archive, Changes);
        if Adding and Archive.HasEncrypted then
        begin
          Archive.NeedPassword(AState, nil);
          Options.Password := Archive.Password;
        end;
        { it frees the archive, whatever happens }
        var Given := Archive;
        Archive := nil;
        ModifyZip(Given, Changes, Options, AState);
      finally
        Archive.Free;
        Changes.Rename.Free;
      end;
    end, AJob, var Problems);
end;

function CountsText(const ACounts: TUpdateCounts): string;
begin
  if ACounts.Added + ACounts.Changed + ACounts.Removed = 0 then
    Exit('바뀐 파일이 없습니다');
  Result := Format('추가 %d개, 변경 %d개', [ACounts.Added, ACounts.Changed]);
  if ACounts.Removed > 0 then
    Result := Result + Format(', 삭제 %d개', [ACounts.Removed]);
end;

{ where the folder's archive is, or will be }
function StorePlace(const AFolder, ATarget: string): string;
begin
  var Name := ExtractFileName(AFolder) + '.zip';
  if ATarget = '' then
    Exit(ExtractFilePath(AFolder) + Name);
  var Target := IncludeTrailingPathDelimiter(ExpandFileName(ATarget));
  { folders of the same name from different places come together there: each keeps the archive it got first }
  Result := Settings.StoredArchive(AFolder);
  if (Result = '') or not SameText(ExtractFilePath(Result), Target) then
    Result := UnusedPath(Target + Name);
end;

procedure StoreFolder(const AFolder, AArchive: string; const AFilter: TSourceFilter; ALevel: Integer;
  ARemoveMissing: Boolean; AState: TJobState);
begin
  AState.Title := ExtractFileName(AArchive) + ' 보관';
  var Sources := CollectSources([AFolder], '', AFilter);
  if not FileExists(AArchive) then
  begin
    ForceDirectories(LongPath(ExtractFileDir(AArchive)));
    var Options := TCreateOptions.Standard(AArchive);
    Options.Kind := akZip;
    Options.Level := ALevel;
    CreateArchive(Options, Sources, AState);
    AState.Title := Format('%s: 추가 %d개', [ExtractFileName(AArchive), Length(Sources)]);
    Exit;
  end;

  var Options := TZipOptions.Standard;
  Options.Level := ALevel;
  var Counts := UpdateZip(AArchive, Sources, Options, ARemoveMissing, AState,
    ExtractFileName(AFolder));
  AState.Title := ExtractFileName(AArchive) + ': ' + CountsText(Counts);
end;

{ made in a function of its own: closures of one loop share its variables }
function StoreWork(const AFolder, AArchive: string; const AFilter: TSourceFilter; ALevel: Integer;
  ARemoveMissing: Boolean): TProc<TJobState>;
begin
  var Folder := AFolder;
  var Archive := AArchive;
  var Filter := AFilter;
  var Level := ALevel;
  var RemoveMissing := ARemoveMissing;
  Result := procedure(AState: TJobState)
    begin
      StoreFolder(Folder, Archive, Filter, Level, RemoveMissing, AState);
    end;
end;

function StoreFolders(const AFolders: TArray<string>; const ATarget: string; const AFilter: TSourceFilter;
  ALevel: Integer; ARemoveMissing: Boolean; const AJob: TJobOptions): TJobOutcome;
begin
  Result := joDone;
  for var Given in AFolders do
  begin
    var Folder := ExcludeTrailingPathDelimiter(ExpandFileName(Given));
    if not DirectoryExists(Folder) then
      raise EArchiveProblem.Create('폴더를 찾을 수 없습니다: ' + Given);
    if ExtractFileName(Folder) = '' then
      raise EArchiveProblem.Create('드라이브 전체는 보관할 수 없습니다: ' + Given);
    var Place := StorePlace(Folder, ATarget);
    if StartsText(Folder + '\', Place) then
      raise EArchiveProblem.Create('보관할 폴더 안에는 보관할 수 없습니다: ' + Place);
    var Outcome := RunJob(ExtractFileName(Place) + ' 보관', StoreWork(Folder, Place, AFilter, ALevel, ARemoveMissing),
      AJob, var Problems);
    if (ATarget <> '') and FileExists(Place) then
    begin
      Settings.SetStoredArchive(Folder, Place);
      SaveSettings;
    end;
    if Outcome = joCancelled then
      Exit(Outcome);
    if Outcome <> joDone then
      Result := Outcome;
  end;
end;

function RefreshZip(const AFileName: string; const APaths: TArray<string>; const ABase: string;
  const AFilter: TSourceFilter; AKeepRoot: Boolean; const AOptions: TZipOptions; ARemoveMissing: Boolean;
  const AJob: TJobOptions): TJobOutcome;
begin
  var FileName := AFileName;
  var Paths := APaths;
  var Base := ABase;
  var Filter := AFilter;
  var KeepRoot := AKeepRoot;
  var Options := AOptions;
  var RemoveMissing := ARemoveMissing;
  Result := RunJob(ExtractFileName(FileName) + ' 업데이트',
    procedure(AState: TJobState)
    begin
      var Counts := UpdateZip(FileName, CollectSources(Paths, Base, Filter, KeepRoot), Options, RemoveMissing, AState);
      AState.Title := ExtractFileName(FileName) + ': ' + CountsText(Counts);
    end, AJob, var Problems);
end;

function TestArchives(const ANames: TArray<string>; const AOptions: TJobOptions): TJobOutcome;
begin
  var Names := ANames;
  Result := RunJob('압축 파일 테스트',
    procedure(AState: TJobState)
    begin
      for var Name in Names do
        try
          AState.Title := ExtractFileName(Name) + ' 테스트';
          TestArchive(Name, '', AState);
        except
          on EJobCancelled do
            raise;
          on Problem: Exception do
            AState.AddProblem(ExtractFileName(Name) + ': ' + Problem.Message);
        end;
    end, AOptions, var Problems);
end;

function MakeArchive(const AOptions: TCreateOptions; const APaths: TArray<string>; const AFilter: TSourceFilter;
  const AJob: TJobOptions): TJobOutcome;
begin
  var Options := AOptions;
  var Paths := APaths;
  var Filter := AFilter;
  Result := RunJob(ExtractFileName(Options.FileName) + ' 압축',
    procedure(AState: TJobState)
    begin
      var Before := AState.ProblemCount;
      var Sources := CollectSources(Paths, '', Filter, True, True, var LeftOut);
      CreateArchive(Options, Sources, AState);
      { a file that could not be read is not in the archive: nothing is deleted then }
      if not Options.DeleteSources or (AState.ProblemCount > Before) then
        Exit;
      { what was left out must stay, and the folders it is in }
      if LeftOut > 0 then
      begin
        Paths := nil;
        for var Source in Sources do
          if not Source.Folder and not Source.ThroughLink then
            Paths := Paths + [Source.FullPath];
      end;
      RemoveFiles(Paths, Settings.UseRecycleBin);
    end, AJob, var Problems);
end;

function SuggestedArchiveName(const APaths: TArray<string>; AKind: TArchiveKind): string;
begin
  if APaths = nil then
    Exit('');
  var First := ExcludeTrailingPathDelimiter(ExpandFileName(APaths[0]));
  var Folder := ExtractFileDir(First);
  var Info := KindInfo(AKind);
  var Name := ExtractFileName(First);
  if Length(APaths) > 1 then
  begin
    Name := ExtractFileName(ExcludeTrailingPathDelimiter(Folder));
    { files at the top of a drive }
    if Name = '' then
      Name := ExtractFileName(First);
  end
  else if not DirectoryExists(First) and not Info.Single then
    Name := ChangeFileExt(Name, '');
  Result := UnusedPath(IncludeTrailingPathDelimiter(Folder) + Name + Info.Extension);
end;

end.
