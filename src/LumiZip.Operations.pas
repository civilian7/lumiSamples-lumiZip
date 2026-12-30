unit LumiZip.Operations;

{ Whole commands with their progress window: what a menu item and a command line both do. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.SafePaths,
  LumiZip.Types,
  LumiZip.Zip,
  LumiZip.Engine,
  LumiZip.Files,
  LumiZip.Sinks,
  LumiZip.Sources,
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
    { a file on the disk with the same contents stays, whatever Conflict says }
    SkipSame: Boolean;
    DeleteArchive: Boolean;
    { asked for also when there is room enough: the archive's space is given back while it is extracted }
    Reclaim: Boolean;
    { lets go of the archive, before that; in the thread of the windows }
    Release: TProc;
    { program.ex_ becomes program.exe }
    RestoreNames: Boolean;
    class function Standard(const AArchiveName: string): TExtractRequest; static;
  end;

const
  { what an archive can become: those for a single file, and a program, are left out }
  ConvertKinds: array[0..7] of TArchiveKind = (akZip, akZipZstd, ak7z, akTar, akTgz, akTxz, akTzst, akIso);

type
  TConvertRequest = record
    Names: TArray<string>;
    Kind: TArchiveKind;
    { '': beside each archive }
    Folder: string;
    { '': an archive with a password keeps it }
    NewPassword: string;
    Level: Integer;
    { only one that was converted without any problem }
    DeleteArchives: Boolean;
    class function Standard(const ANames: TArray<string>): TConvertRequest; static;
  end;

{ each archive into a new one. AMade: the new ones }
function ConvertArchives(const ARequest: TConvertRequest; const AOptions: TJobOptions;
  out AMade: TArray<string>): TJobOutcome;

{ the folder things went to }
function ExtractArchive(const ARequest: TExtractRequest; const AOptions: TJobOptions; out AFolder: string): TJobOutcome;
{ several, one after the other in one job; one with problems does not keep the others back. ARequest: for each of them,
  its Folder '' is that of the archive. AFolder: the one the results are in, '' when there are more }
function ExtractArchives(const ANames: TArray<string>; const ARequest: TExtractRequest; const AOptions: TJobOptions;
  out AFolder: string): TJobOutcome;
{ without folders, and each split archive once however many of its parts are there }
function ArchivesAmong(const ANames: TArray<string>): TArray<string>;
{ into the work folder, for opening, dragging, copying; the paths of the topmost files and folders }
function ExtractForUse(AArchive: TArchive; const APaths: TArray<string>; const ABase: string;
  out AFiles: TArray<string>): Boolean;
{ the same into a folder the caller has chosen }
function ExtractInto(AArchive: TArchive; const APaths: TArray<string>; const ABase, AFolder: string): Boolean;
function SaveCopy(const AFileName, ATarget: string): Boolean;
{ gives every file to the virus scanner; what it finds is listed as problems }
function ScanArchive(AArchive: TArchive): TJobOutcome;

function TestArchives(const ANames: TArray<string>; const AOptions: TJobOptions): TJobOutcome;
{ a recovery file beside each archive }
function MakeRecovery(const ANames: TArray<string>; APercent: Integer; const AJob: TJobOptions): TJobOutcome;
{ what the repaired one is called when nobody says }
function RepairedNameOf(const ADamaged: string): string;
{ by its recovery file when it has one, else by what is still to be found in a ZIP. AText: what came of it }
function RepairArchive(const ADamaged, ARepaired: string; const AJob: TJobOptions; out AText: string): TJobOutcome;
function MakeArchive(const AOptions: TCreateOptions; const APaths: TArray<string>; const AFilter: TSourceFilter;
  const AJob: TJobOptions): TJobOutcome;
type
  { fills in what to change; the items are those of the archive it is given }
  TArchiveEdit = reference to procedure(AArchive: TArchive; var AChanges: TArchiveChanges; AState: TJobState);

{ for a TArchiveEdit: the item with just this path, not what is in the folder; raises when there is none }
procedure SetItemComment(AArchive: TArchive; const APath, AText: string; const AChanges: TArchiveChanges);

{ opens the ZIP or 7Z anew, so nothing else may have it open. AAdding: new files get the password the others have }
function EditArchive(const AFileName, APassword: string; ACodePage: Integer; AAdding: Boolean; const AOptions: TZipOptions;
  const AEdit: TArchiveEdit; const AJob: TJobOptions): TJobOutcome;

{ each folder in a ZIP of its own, quick to make; one that is there already is brought up to date.
  ATarget: where the archives go, '' beside the folders }
function StoreFolders(const AFolders: TArray<string>; const ATarget: string; const AFilter: TSourceFilter;
  ALevel: Integer; ARemoveMissing: Boolean; const AJob: TJobOptions): TJobOutcome;
{ new and changed files into a ZIP that is there }
function RefreshZip(const AFileName: string; const APaths: TArray<string>; const ABase: string;
  const AFilter: TSourceFilter; AKeepRoot: Boolean; const AOptions: TZipOptions; ARemoveMissing: Boolean;
  const AJob: TJobOptions): TJobOutcome;

{ asks about each file that would take the place of another one in the archive; without those that are not to }
function AskReplacing(AArchive: TArchive; const ASources: TSourceEntries; AState: TJobState): TSourceEntries;
{ what the options say about AMasks, links and .gitignore }
function ChosenFilter(const AMasks: string): TSourceFilter;
{ '사진' for several files in 사진\, the file's own name for one }
function SuggestedArchiveName(const APaths: TArray<string>; AKind: TArchiveKind): string;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.StrUtils,
  System.Math,
  System.IOUtils,
  System.Generics.Collections,
  LumiZip.Volumes,
  LumiZip.Recovery,
  LumiZip.Reclaim,
  LumiZip.Update,
  LumiZip.Settings,
  LumiZip.Shell,
  Vcl.Dialogs,
  System.UITypes;
{$ENDREGION}

class function TExtractRequest.Standard(const AArchiveName: string): TExtractRequest;
begin
  Result := Default(TExtractRequest);
  Result.ArchiveName := ExpandFileName(AArchiveName);
  Result.Folder := ExtractFileDir(Result.ArchiveName);
  Result.Conflict := TConflictAction(EnsureRange(Settings.ConflictAction, 0, Ord(High(TConflictAction))));
  Result.SkipSame := Settings.SkipSameFiles;
end;

function ChosenFilter(const AMasks: string): TSourceFilter;
begin
  Result := TSourceFilter.Make(AMasks, if Settings.SkipLinks then lrSkip else lrFollow, Settings.UseGitIgnore);
  Result.NoGitHistory := Settings.SkipGitHistory;
end;

function AskReplacing(AArchive: TArchive; const ASources: TSourceEntries; AState: TJobState): TSourceEntries;
begin
  Result := nil;
  var Known := TDictionary<string, TArchiveItem>.Create;
  var Kept := TList<TSourceEntry>.Create;
  try
    for var Item in AArchive.Items do
      Known.AddOrSetValue(Item.Path.ToLower, Item);
    for var Source in ASources do
      if not Source.Folder then
        Known.TryAdd(Source.ItemPath.ToLower, nil);
    var ForAll := False;
    var Action := caOverwrite;
    for var Given in ASources do
    begin
      AState.Check;
      var Source := Given;
      var Item: TArchiveItem := nil;
      if Known.TryGetValue(Source.ItemPath.ToLower, Item) and (Item <> nil) and
        not (Source.Folder and (Item.Kind = ikFolder)) then
      begin
        var Extension := ExtractFileExt(Source.ItemPath);
        var Stem := Copy(Source.ItemPath, 1, Length(Source.ItemPath) - Length(Extension));
        var Other := '';
        var Number := 1;
        repeat
          Inc(Number);
          Other := Format('%s (%d)%s', [Stem, Number, Extension]);
        until not Known.ContainsKey(Other.ToLower);
        if not ForAll then
        begin
          var Question: TConflictQuestion;
          Question.ExistingPath := Item.Path;
          Question.ExistingSize := Item.Size;
          Question.ExistingModified := Item.Modified;
          Question.ItemPath := Source.FullPath;
          Question.ItemSize := Source.Size;
          Question.ItemModified := Source.Modified;
          Question.RenamedTo := Other;
          Question.Adding := True;
          Action := if Assigned(AState.OnConflict) then AState.OnConflict(Question, ForAll) else caSkip;
          AState.Check;
        end;
        case Action of
          caOverwrite: ;
          caRename:
            begin
              Source.ItemPath := Other;
              Known.Add(Other.ToLower, nil);
            end;
        else
          Continue;
        end;
      end;
      Kept.Add(Source);
    end;
    Result := Kept.ToArray;
  finally
    Kept.Free;
    Known.Free;
  end;
end;

{ True: stop, there is malware in it }
procedure Scan(AArchive: TArchive; const AItems: TArchiveItems; AState: TJobState);
begin
  var Sink := TScanSink.Create;
  try
    ExtractItems(AArchive, AItems, Sink, AState);
    if Sink.Found.Count > 0 then
      raise EArchiveProblem.Create(Tr('악성코드가 발견되었습니다: ') + Sink.Found.CommaText);
    if Sink.Skipped > 0 then
      AState.AddProblem(Format(Tr('파일 %s개는 검사하지 못했습니다.'), [NumberText(Sink.Skipped)]));
  finally
    Sink.Free;
  end;
end;

function LeftText(ATaken, ALeft: Integer): string;
begin
  Result := Format(Tr('%s개를 꺼냈고 %s개는 압축 파일에 남아 있습니다. 압축 파일을 다시 풀면 이어서 합니다.'),
    [NumberText(ATaken), NumberText(ALeft)]);
end;

{ is the archive to go while it is extracted? Raises when it is to and cannot }
function WantsReclaim(AArchive: TArchive; const AItems: TArchiveItems; const ARequest: TExtractRequest;
  const AFolder: string; AState: TJobState): Boolean;
begin
  Result := False;
  var Question: TSpaceQuestion;
  Question.Need := SpaceFor(if AItems = nil then AArchive.Items.ToArray else AItems);
  Question.Free := FreeSpaceAt(AFolder);
  Question.Release := ARequest.Release;
  var Short := (Question.Free >= 0) and (Question.Free < Question.Need);
  if not Short and not ARequest.Reclaim then
    Exit;
  Question.Reason := if ARequest.Paths <> nil then Tr('일부만 풀 때는 원본을 지우면서 풀 수 없습니다.')
    else WhyNotReclaim(AArchive, AFolder);
  if (Question.Reason = '') and (Question.Free >= 0) then
  begin
    var Least := PlanOfArchive(TZipArchive(AArchive)).Need;
    if Question.Free < Least then
      Question.Reason := Format(Tr('원본을 지우면서 풀어도 %s가 필요합니다.'), [SizeText(Least)]);
  end;
  if ARequest.Reclaim and (Question.Reason <> '') then
    raise EArchiveProblem.Create(Question.Reason);
  { a script has said what it wants }
  if not Assigned(AState.OnSpace) then
    Exit(ARequest.Reclaim);
  case AState.OnSpace(Question) of
    saReclaim: Result := True;
    saStop: raise EJobCancelled.Create('');
  end;
end;

{ AFolder: where the files went. ATaken, ALeft: when the archive's space was given back, the files that are out of it now
  and those that are not }
procedure ExtractOne(const ARequest: TExtractRequest; AState: TJobState; out AFolder: string; out ATaken, ALeft: Integer);
begin
  ATaken := 0;
  ALeft := 0;
  AFolder := ARequest.Folder;
  { all of it, to a folder that does not depend on what is inside: the list need not be read first }
  var Archive: TArchive := nil;
  if (ARequest.Paths = nil) and (ARequest.Target <> etSmart) and not ARequest.Reclaim and not Settings.ScanBeforeExtract then
    Archive := OpenToExtractAll(ARequest.ArchiveName, ARequest.CodePage, FreeSpaceAt(AFolder));
  if Archive = nil then
    Archive := OpenArchive(ARequest.ArchiveName, ARequest.CodePage, AState, ARequest.Password);
  try
    var Items: TArchiveItems := nil;
    if ARequest.Paths <> nil then
    begin
      Items := ItemsUnder(Archive, ARequest.Paths);
      if Items = nil then
        raise EArchiveProblem.Create(Tr('압축 파일에 없는 파일입니다: ') + string.Join(', ', ARequest.Paths));
    end;
    case ARequest.Target of
      etNameFolder: AFolder := IncludeTrailingPathDelimiter(AFolder) +
        (if Settings.ComposeNames then ComposedName(ArchiveStem(Archive.FileName))
          else ArchiveStem(Archive.FileName));
      etSmart: AFolder := SmartFolder(Archive, AFolder, Settings.ComposeNames);
      etFolder: ;
    end;
    { a job that was stopped goes on }
    if (Items = nil) and (Archive is TZipArchive) and (TZipArchive(Archive).TakenCount > 0) then
    begin
      AState.AddNote(Format(Tr('이미 꺼낸 파일 %s개는 압축 파일에 없습니다.'),
        [NumberText(TZipArchive(Archive).TakenCount)]));
      Items := TZipArchive(Archive).LeftItems;
      { all are out, it was stopped just before the empty archive was deleted; nil would be everything }
      if Items = nil then
      begin
        if ARequest.Reclaim then
          DeleteTakenOut(TZipArchive(Archive))
        else
          AState.AddNote(Tr('압축 파일이 비어 있습니다. 삭제해도 됩니다.'));
        Exit;
      end;
    end;
    var Reclaim := WantsReclaim(Archive, Items, ARequest, AFolder, AState);
    if Settings.ScanBeforeExtract then
      Scan(Archive, Items, AState);

    var Before := AState.ProblemCount;
    { everything in the archive is on the disk now }
    var Whole := False;
    var Made := not DirectoryExists(LongPath(AFolder));
    ForceDirectories(LongPath(AFolder));
    var Sink := TDiskSink.Create(AFolder, ARequest.Base, ARequest.Conflict,
      if Settings.CopyZone then Archive.FileName else '', AState);
    try
      Sink.ComposeNames := Settings.ComposeNames;
      Sink.SkipSame := ARequest.SkipSame;
      Sink.RestoreNames := ARequest.RestoreNames;
      if Reclaim then
      begin
        Sink.Durable := True;
        { what a crash left on the disk without a note is not extracted twice }
        Sink.SkipSame := True;
        ALeft := TZipArchive(Archive).Items.Count - TZipArchive(Archive).TakenCount;
        try
          ExtractReclaiming(TZipArchive(Archive), Sink, AFolder, AState, ATaken);
        finally
          Dec(ALeft, ATaken);
          if (ATaken > 0) and (ALeft > 0) then
            AState.AddNote(LeftText(ATaken, ALeft));
        end;
      end
      else
        ExtractItems(Archive, Items, Sink, AState);
      if Sink.Same > 0 then
        AState.AddNote(Format(Tr('내용이 같은 파일 %s개를 건너뛰었습니다.'), [NumberText(Sink.Same)]));
      if Sink.Skipped > 0 then
        AState.AddNote(Format(Tr('이미 있는 파일 %s개를 건너뛰었습니다.'), [NumberText(Sink.Skipped)]));
      var FileCount := 0;
      for var Item in if Items = nil then Archive.Items.ToArray else Items do
        if Item.Kind <> ikFolder then
          Inc(FileCount);
      Whole := Sink.Written.Count + Sink.Same = FileCount;
    finally
      Sink.Free;
      { nothing came of it, as without the password: only an empty folder is removed by this }
      if Made and not Whole then
        RemoveDir(LongPath(AFolder));
    end;
    if Reclaim or not ARequest.DeleteArchive or (AState.ProblemCount > Before) then
      Exit;
    if not Whole then
    begin
      AState.AddNote(Tr('풀지 않은 파일이 있어 압축 파일을 삭제하지 않았습니다.'));
      Exit;
    end;
  finally
    Archive.Free;
  end;
  RemoveFiles(TVolumes.PartsOf(ARequest.ArchiveName), Settings.UseRecycleBin);
end;

function ExtractArchive(const ARequest: TExtractRequest; const AOptions: TJobOptions; out AFolder: string): TJobOutcome;
begin
  var Taken := 0;
  var Left := 0;
  var Request := ARequest;
  var Folder := Request.Folder;
  Result := RunJob(Tr('%s 압축 풀기', [ExtractFileName(Request.ArchiveName)]),
    procedure(AState: TJobState)
    begin
      ExtractOne(Request, AState, Folder, Taken, Left);
    end, AOptions, var Problems);
  { the progress window of a cancelled job is gone with its notes }
  if (Result = joCancelled) and (Taken > 0) and (Left > 0) and not AOptions.Silent then
    MessageDlg(LeftText(Taken, Left), mtInformation, [mbOK], 0);
  AFolder := Folder;
end;

function ArchivesAmong(const ANames: TArray<string>): TArray<string>;
begin
  Result := nil;
  var Known := TDictionary<string, Boolean>.Create;
  try
    for var Given in ANames do
    begin
      if DirectoryExists(LongPath(ExpandFileName(Given))) then
        Continue;
      var Name := ExpandFileName(Given);
      try
        Name := TVolumes.MainPart(Name);
      except
        { a part is missing, or it cannot be read: opening it says so }
        on Exception do ;
      end;
      if Known.TryAdd(Name.ToLower, True) then
        Result := Result + [Name];
    end;
  finally
    Known.Free;
  end;
end;

function ExtractArchives(const ANames: TArray<string>; const ARequest: TExtractRequest; const AOptions: TJobOptions;
  out AFolder: string): TJobOutcome;
begin
  var Names := ANames;
  var Request := ARequest;
  var Taken := 0;
  var Left := 0;
  var Unfinished := '';
  Result := RunJob(Tr('압축 풀기'),
    procedure(AState: TJobState)
    begin
      { an answer for all is one for the archives that follow too }
      var AskConflict := AState.OnConflict;
      AState.OnConflict := function(const AQuestion: TConflictQuestion; out AForAll: Boolean): TConflictAction
        begin
          Result := AskConflict(AQuestion, AForAll);
          if AForAll then
            Request.Conflict := Result;
        end;
      var AskError := AState.OnError;
      var SkipErrors := False;
      AState.OnError := function(const APath, AReason: string; out AForAll: Boolean): TErrorAction
        begin
          AForAll := True;
          if SkipErrors then
            Exit(eaSkip);
          Result := AskError(APath, AReason, AForAll);
          SkipErrors := AForAll and (Result = eaSkip);
        end;
      { and several often have the same password }
      var AskPassword := AState.OnPassword;
      AState.OnPassword := function(const AArchive: string; ARetry: Boolean; var APassword: string): Boolean
        begin
          Result := AskPassword(AArchive, ARetry, APassword);
          if Result then
            AState.KnownPasswords := AState.KnownPasswords + [APassword];
        end;

      var Whole := 0;
      for var I := 0 to High(Names) do
      begin
        AState.Check;
        var Name := ExtractFileName(Names[I]);
        AState.Title := Format('(%s/%s) ', [NumberText(I + 1), NumberText(Length(Names))]) + Tr('%s 푸는 중', [Name]);
        AState.Subject := Name;
        var Before := AState.ProblemCount;
        var One := Request;
        One.ArchiveName := Names[I];
        if One.Folder = '' then
          One.Folder := ExtractFileDir(Names[I]);
        try
          Unfinished := Name;
          ExtractOne(One, AState, var Folder, Taken, Left);
        except
          on Problem: EJobCancelled do
          begin
            { without a text the user stopped it; with one a password was not given, and the others may need none }
            if AState.Cancelled or (Problem.Message = '') then
              raise;
            AState.AddProblem(Problem.Message);
          end;
          on Problem: Exception do
            AState.AddProblem(Problem.Message);
        end;
        if AState.ProblemCount = Before then
          Inc(Whole);
      end;
      AState.Subject := '';
      AState.Title := if Whole = Length(Names) then Format(Tr('압축 파일 %s개를 풀었습니다'), [NumberText(Whole)])
        else Format(Tr('압축 파일 %s개 가운데 %s개를 풀었습니다'), [NumberText(Length(Names)), NumberText(Whole)]);
    end, AOptions, var Problems);
  if (Result = joCancelled) and (Taken > 0) and (Left > 0) and not AOptions.Silent then
    MessageDlg(Unfinished + ': ' + LeftText(Taken, Left), mtInformation, [mbOK], 0);
  { the one they are all in, if there is one }
  AFolder := Request.Folder;
  if AFolder <> '' then
    Exit;
  AFolder := ExtractFileDir(Names[0]);
  for var Name in Names do
    if not SameText(ExtractFileDir(Name), AFolder) then
    begin
      AFolder := '';
      Break;
    end;
end;

class function TConvertRequest.Standard(const ANames: TArray<string>): TConvertRequest;
begin
  Result := Default(TConvertRequest);
  Result.Names := ANames;
  Result.Kind := akZip;
  Result.Level := Settings.Level;
end;

{ with all in it, read-only files too }
procedure DeleteFolder(const AFolder: string);
begin
  if not DirectoryExists(LongPath(AFolder)) then
    Exit;
  { the job's own may be cancelled }
  var State := TJobState.Create;
  try
    var Files := TList<string>.Create;
    var Folders := TList<string>.Create;
    try
      for var Source in CollectSources([AFolder], '', TSourceFilter.Make('')) do
        if Source.Folder then
          Folders.Add(Source.FullPath)
        else
          Files.Add(Source.FullPath);
      DeleteSources(Files.ToArray, Folders.ToArray, State);
    finally
      Folders.Free;
      Files.Free;
    end;
  finally
    State.Free;
  end;
end;

{ a downloaded archive stays one when it is converted }
procedure CopyZone(const AFrom, ATo: string);
const
  ZoneName = ':Zone.Identifier';
begin
  try
    var Source := TFileStream.Create(AFrom + ZoneName, fmOpenRead or fmShareDenyNone);
    try
      var Target := TFileStream.Create(ATo + ZoneName, fmCreate);
      try
        Target.CopyFrom(Source, 0);
      finally
        Target.Free;
      end;
    finally
      Source.Free;
    end;
  except
    { it has none, or the disk does not keep any }
    on EStreamError do ;
  end;
end;

{ the new archive's name }
function ConvertOne(const AName, AWork: string; const ARequest: TConvertRequest; const APassword: string;
  AState: TJobState): string;
begin
  var Before := AState.ProblemCount;
  var Folder := if ARequest.Folder = '' then ExtractFileDir(AName) else ExpandFileName(ARequest.Folder);
  var Options := TCreateOptions.Standard('');
  Options.Kind := ARequest.Kind;
  Options.Level := ARequest.Level;
  Options.Password := ARequest.NewPassword;
  Options.Utf8Names := Settings.Utf8Names;
  Options.StoreCompressed := Settings.StoreCompressed;
  if Settings.Threads > 0 then
    Options.Threads := Settings.Threads;
  { it is all there is when the original goes }
  Options.TestAfter := True;

  AState.Title := Tr('%s 푸는 중', [ExtractFileName(AName)]);
  var Archive := OpenArchive(AName, 0, AState, APassword);
  try
    if Archive.HasEncrypted then
    begin
      { without a word it would lie open }
      if not KindInfo(ARequest.Kind).Password then
        raise EArchiveProblem.Create(Tr('암호가 걸린 압축 파일은 ZIP이나 7Z로만 변환할 수 있습니다.'));
      Archive.NeedPassword(AState, nil);
      if Options.Password = '' then
        Options.Password := Archive.Password;
    end;
    Options.Comment := Archive.Comment;
    ForceDirectories(LongPath(AWork));
    var Sink := TDiskSink.Create(AWork, '', caRename, '', AState);
    try
      Sink.ComposeNames := Settings.ComposeNames;
      ExtractItems(Archive, nil, Sink, AState);
    finally
      Sink.Free;
    end;
  finally
    Archive.Free;
  end;

  ForceDirectories(LongPath(Folder));
  Options.FileName := UnusedPath(IncludeTrailingPathDelimiter(Folder) + ArchiveStem(AName) +
    KindInfo(ARequest.Kind).Extension);
  AState.Title := Tr('%s 만드는 중', [ExtractFileName(Options.FileName)]);
  CreateArchive(Options, CollectSources([AWork], '', TSourceFilter.Make(''), False, True, AState), AState);
  Result := Options.FileName;
  if Settings.CopyZone then
    CopyZone(AName, Result);
  if not ARequest.DeleteArchives then
    Exit;
  if AState.ProblemCount = Before then
    RemoveFiles(TVolumes.PartsOf(AName), Settings.UseRecycleBin)
  else
    AState.AddNote(ExtractFileName(AName) + Tr(': 문제가 있어 원본을 삭제하지 않았습니다.'));
end;

function ConvertArchives(const ARequest: TConvertRequest; const AOptions: TJobOptions;
  out AMade: TArray<string>): TJobOutcome;
begin
  var Request := ARequest;
  var Password := AOptions.Password;
  var Made: TArray<string> := nil;
  var Work := TPath.Combine(WorkFolder, IntToHex(Random(MaxInt), 8));
  Result := RunJob(Tr('압축 형식 변환'),
    procedure(AState: TJobState)
    begin
      for var Name in Request.Names do
        try
          try
            Made := Made + [ConvertOne(TVolumes.MainPart(ExpandFileName(Name)), Work, Request, Password, AState)];
          finally
            DeleteFolder(Work);
          end;
        except
          on EJobCancelled do
            raise;
          on Problem: Exception do
            AState.AddProblem(ExtractFileName(Name) + ': ' + Problem.Message);
        end;
      AState.Title := if Length(Made) = 1 then Tr('%s 파일을 만들었습니다', [ExtractFileName(Made[0])])
        else Format(Tr('압축 파일 %s개를 만들었습니다'), [NumberText(Length(Made))]);
    end, AOptions, var Problems);
  AMade := Made;
end;

function ExtractForUse(AArchive: TArchive; const APaths: TArray<string>; const ABase: string;
  out AFiles: TArray<string>): Boolean;
begin
  { each time a folder of its own: a file opened before may be open still }
  var Folder := TPath.Combine(WorkFolder, IntToHex(Random(MaxInt), 8));
  Result := ExtractInto(AArchive, APaths, ABase, Folder);
  AFiles := nil;
  if Result then
    AFiles := TDirectory.GetFileSystemEntries(Folder);
end;

function ExtractInto(AArchive: TArchive; const APaths: TArray<string>; const ABase, AFolder: string): Boolean;
begin
  var Paths := APaths;
  var Base := ABase;
  var Folder := AFolder;
  Result := RunJob(Tr('압축 풀기'),
    procedure(AState: TJobState)
    begin
      ForceDirectories(Folder);
      var Sink := TDiskSink.Create(Folder, Base, caOverwrite,
        if Settings.CopyZone then AArchive.FileName else '', AState);
      try
        Sink.ComposeNames := Settings.ComposeNames;
        ExtractItems(AArchive, ItemsUnder(AArchive, Paths), Sink, AState);
      finally
        Sink.Free;
      end;
    end) = joDone;
end;

function SaveCopy(const AFileName, ATarget: string): Boolean;
begin
  var Source := AFileName;
  var Target := ATarget;
  Result := RunJob(Tr('%s 저장', [ExtractFileName(Target)]),
    procedure(AState: TJobState)
    begin
      CopyWhole(Source, Target, AState);
    end) = joDone;
end;

function ScanArchive(AArchive: TArchive): TJobOutcome;
begin
  var Job := Default(TJobOptions);
  Job.KeepOpen := True;
  Result := RunJob(Tr('%s 악성코드 검사', [ExtractFileName(AArchive.FileName)]),
    procedure(AState: TJobState)
    begin
      Scan(AArchive, nil, AState);
    end, Job, var Problems);
end;

procedure SetItemComment(AArchive: TArchive; const APath, AText: string; const AChanges: TArchiveChanges);
begin
  var Found := False;
  for var Item in AArchive.Items do
    if SameText(Item.Path, APath) then
    begin
      AChanges.ItemComments.AddOrSetValue(Item, AText);
      Found := True;
    end;
  if not Found then
    raise EArchiveProblem.Create(Tr('압축 파일에 없는 파일입니다: ') + APath);
end;

function EditArchive(const AFileName, APassword: string; ACodePage: Integer; AAdding: Boolean; const AOptions: TZipOptions;
  const AEdit: TArchiveEdit; const AJob: TJobOptions): TJobOutcome;
begin
  var FileName := AFileName;
  var Password := APassword;
  var CodePage := ACodePage;
  var Adding := AAdding;
  var Options := AOptions;
  Result := RunJob(Tr('%s 수정', [ExtractFileName(FileName)]),
    procedure(AState: TJobState)
    begin
      var Changes := Default(TArchiveChanges);
      var Archive := OpenArchive(FileName, CodePage, AState, Password);
      try
        Changes.Rename := TDictionary<TArchiveItem, string>.Create;
        Changes.ItemComments := TDictionary<TArchiveItem, string>.Create;
        AEdit(Archive, Changes, AState);
        if Adding and Archive.HasEncrypted then
        begin
          Archive.NeedPassword(AState, nil);
          Options.Password := Archive.Password;
        end;
        { it frees the archive, whatever happens }
        var Given := Archive;
        Archive := nil;
        ModifyArchive(Given, Changes, Options, AState);
        RenewRecovery(FileName, AState);
      finally
        Archive.Free;
        Changes.ItemComments.Free;
        Changes.Rename.Free;
      end;
    end, AJob, var Problems);
end;

function CountsText(const ACounts: TUpdateCounts): string;
begin
  if ACounts.Added + ACounts.Changed + ACounts.Removed = 0 then
    Exit(Tr('바뀐 파일이 없습니다'));
  Result := Format(Tr('추가 %s개, 변경 %s개'), [NumberText(ACounts.Added), NumberText(ACounts.Changed)]);
  if ACounts.Removed > 0 then
    Result := Result + Format(Tr(', 삭제 %s개'), [NumberText(ACounts.Removed)]);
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
  AState.Title := Tr('%s 보관', [ExtractFileName(AArchive)]);
  var Sources := CollectSources([AFolder], '', AFilter, True, True, AState);
  if not FileExists(AArchive) then
  begin
    ForceDirectories(LongPath(ExtractFileDir(AArchive)));
    var Options := TCreateOptions.Standard(AArchive);
    Options.Kind := akZip;
    Options.Level := ALevel;
    CreateArchive(Options, Sources, AState);
    AState.Title := Format(Tr('%s: 추가 %s개'), [ExtractFileName(AArchive), NumberText(Length(Sources))]);
    Exit;
  end;

  var Options := TZipOptions.Standard;
  Options.Level := ALevel;
  var Counts := UpdateZip(AArchive, Sources, Options, ARemoveMissing, AState,
    ExtractFileName(AFolder));
  if Counts.Added + Counts.Changed + Counts.Removed > 0 then
    RenewRecovery(AArchive, AState);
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
      raise EArchiveProblem.Create(Tr('폴더를 찾을 수 없습니다: ') + Given);
    if ExtractFileName(Folder) = '' then
      raise EArchiveProblem.Create(Tr('드라이브 전체는 보관할 수 없습니다: ') + Given);
    var Place := StorePlace(Folder, ATarget);
    if StartsText(Folder + '\', Place) then
      raise EArchiveProblem.Create(Tr('보관할 폴더 안에는 보관할 수 없습니다: ') + Place);
    var Outcome := RunJob(Tr('%s 보관', [ExtractFileName(Place)]), StoreWork(Folder, Place, AFilter, ALevel, ARemoveMissing),
      AJob, var Problems);
    if (ATarget <> '') and FileExists(Place) then
      ChangeSettings(
        procedure
        begin
          Settings.SetStoredArchive(Folder, Place);
        end);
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
  Result := RunJob(Tr('%s 업데이트', [ExtractFileName(FileName)]),
    procedure(AState: TJobState)
    begin
      var Counts := UpdateZip(FileName, CollectSources(Paths, Base, Filter, KeepRoot, True, AState), Options, RemoveMissing, AState);
      if Counts.Added + Counts.Changed + Counts.Removed > 0 then
        RenewRecovery(FileName, AState);
      AState.Title := ExtractFileName(FileName) + ': ' + CountsText(Counts);
    end, AJob, var Problems);
end;

{ a damaged archive that can be put together again }
procedure TellRecovery(const AName: string; AState: TJobState);
begin
  var Recovery := FindRecovery(AName);
  if Recovery <> '' then
    AState.AddNote(Tr('이 파일로 되살릴 수 있을지도 모릅니다: ') + ExtractFileName(Recovery));
end;

function TestArchives(const ANames: TArray<string>; const AOptions: TJobOptions): TJobOutcome;
begin
  var Names := ANames;
  Result := RunJob(Tr('압축 파일 테스트'),
    procedure(AState: TJobState)
    begin
      for var Name in Names do
        try
          AState.Title := Tr('%s 테스트', [ExtractFileName(Name)]);
          var Before := AState.ProblemCount;
          TestArchive(Name, '', AState);
          if AState.ProblemCount > Before then
            TellRecovery(Name, AState);
        except
          on EJobCancelled do
            raise;
          on Problem: Exception do
          begin
            AState.AddProblem(ExtractFileName(Name) + ': ' + Problem.Message);
            TellRecovery(Name, AState);
          end;
        end;
    end, AOptions, var Problems);
end;

function MakeRecovery(const ANames: TArray<string>; APercent: Integer; const AJob: TJobOptions): TJobOutcome;
begin
  var Names := ANames;
  var Percent := APercent;
  Result := RunJob(Tr('복구 파일 만들기'),
    procedure(AState: TJobState)
    begin
      for var Name in Names do
      begin
        var Main := TVolumes.MainPart(ExpandFileName(Name));
        AState.Title := Tr('%s 만드는 중', [ExtractFileName(RecoveryNameOf(Main))]);
        CreateRecovery(TVolumes.PartsOf(Main), RecoveryNameOf(Main), Percent, AState);
      end;
      AState.Title := if Length(Names) = 1 then Tr('%s 파일을 만들었습니다', [ExtractFileName(RecoveryNameOf(Names[0]))])
        else Format(Tr('복구 파일 %s개를 만들었습니다'), [NumberText(Length(Names))]);
    end, AJob, var Problems);
end;

function RepairedNameOf(const ADamaged: string): string;
begin
  var Name := ADamaged;
  if SameText(ExtractFileExt(Name), RecoveryExtension) then
    Name := ChangeFileExt(Name, '');
  if SameText(ExtractFileExt(Name), '.001') then
    Name := ChangeFileExt(Name, '');
  var Extension := ExtractFileExt(Name);
  Result := UnusedPath(ChangeFileExt(Name, '') + Tr('_복구') + (if Extension = '' then '.zip' else Extension));
end;

function RepairArchive(const ADamaged, ARepaired: string; const AJob: TJobOptions; out AText: string): TJobOutcome;
begin
  var Damaged := ExpandFileName(ADamaged);
  var Repaired := ExpandFileName(ARepaired);
  var Text := '';
  Result := RunJob(Tr('%s 복구', [ExtractFileName(Damaged)]),
    procedure(AState: TJobState)
    begin
      var Recovery := FindRecovery(Damaged);
      if Recovery <> '' then
        try
          var Report := RepairByRecovery(Recovery, Damaged, Repaired, AState);
          Text := if Report.Written = nil then Tr('손상된 곳이 없습니다. 원래 파일 그대로입니다.')
            else if Report.Missing = 0 then Tr('원래 파일과 똑같이 되살렸습니다.')
            else Format(Tr('손상된 조각 %s개를 복구해 원래 파일과 똑같이 되살렸습니다.'), [NumberText(Report.Missing)]);
          AState.Title := Text;
          Exit;
        except
          on Problem: EArchiveProblem do
          begin
            { some of its files may still be whole }
            if not MatchText(ExtractFileExt(Damaged), ['.zip', '.zipx']) or not FileExists(Damaged) then
              raise;
            AState.AddNote(Problem.Message);
          end;
        end;
      var Saved := RepairZip(Damaged, Repaired, AState);
      if Saved = 0 then
        raise EArchiveProblem.Create(Tr('복구할 수 있는 파일을 찾지 못했습니다.'));
      Text := Format(Tr('파일 %s개를 복구했습니다.'), [NumberText(Saved)]);
      AState.Title := Text;
    end, AJob, var Problems);
  AText := Text;
end;

{ what may be deleted after ASources were packed: the files that are still as they were. True: that is all there is in
  APaths, so their folders may go too. What was left out stays, what came or changed meanwhile, what is behind a link,
  and the archive itself when it was made in one of the folders }
function PackedOnly(const APaths: TArray<string>; const ASources: TSourceEntries; const AFilter: TSourceFilter;
  ALeftOut: Integer; out AFiles, AFolders: TArray<string>): Boolean;
begin
  var Files := TList<string>.Create;
  var Folders := TList<string>.Create;
  var Now_ := TDictionary<string, TSourceEntry>.Create;
  try
    var LeftOut := 0;
    for var Source in CollectSources(APaths, '', AFilter, True, True, LeftOut) do
      Now_.AddOrSetValue(Source.FullPath, Source);
    var Whole := (ALeftOut = 0) and (LeftOut = 0) and (Now_.Count = Length(ASources));
    for var Source in ASources do
    begin
      var Present: TSourceEntry;
      var Same := Now_.TryGetValue(Source.FullPath, Present) and (Present.Folder = Source.Folder) and
        (Source.Folder or (Present.Size = Source.Size) and (Present.UnixTime = Source.UnixTime));
      Whole := Whole and Same;
      if Same and not Source.ThroughLink then
        if Source.Folder then
          Folders.Add(Source.FullPath)
        else
          Files.Add(Source.FullPath);
    end;
    Result := Whole;
    AFiles := Files.ToArray;
    AFolders := if Whole then Folders.ToArray else nil;
  finally
    Folders.Free;
    Files.Free;
    Now_.Free;
  end;
end;

function MakeArchive(const AOptions: TCreateOptions; const APaths: TArray<string>; const AFilter: TSourceFilter;
  const AJob: TJobOptions): TJobOutcome;
begin
  var Options := AOptions;
  var Paths := APaths;
  var Filter := AFilter;
  Result := RunJob(Tr('%s 압축', [ExtractFileName(Options.FileName)]),
    procedure(AState: TJobState)
    begin
      var Before := AState.ProblemCount;
      var Sources := CollectSources(Paths, '', Filter, True, True, var LeftOut, AState);
      CreateArchive(Options, Sources, AState);
      { a file that could not be read is not in the archive: nothing is deleted then }
      if not Options.DeleteSources or (AState.ProblemCount > Before) then
        Exit;
      AState.Title := Tr('원본 삭제');
      AState.Current := '';
      AState.Start(0);
      var Whole := PackedOnly(Paths, Sources, Filter, LeftOut, var Files, var Folders);
      if Settings.UseRecycleBin then
        RemoveFiles(if Whole then Paths else Files, True)
      else
        DeleteSources(Files, Folders, AState);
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
