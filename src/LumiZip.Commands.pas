unit LumiZip.Commands;

{ The command line. Without a command the first file is opened in the main window.
  x bx t bt c cd cv bc a u s d rn l h rc rp dup scan; the switches are those of Bandizip's command line, and -json. h shows checksums,
  rc makes recovery files, rp repairs, dup lists files with the same contents, scan those with keys or passwords in them. }

interface

{ True: a command was given and has been carried out (the exit code is set), there is no main window.
  AOpen: the archive to open in it }
function RunCommandLine(out AOpen: string): Boolean;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.SysUtils,
  System.Classes,
  System.StrUtils,
  System.Math,
  System.IOUtils,
  System.Generics.Collections,
  Winapi.Windows,
  LumiZip.Types,
  LumiZip.Zip,
  LumiZip.Engine,
  LumiZip.Sources,
  LumiZip.Settings,
  LumiZip.Shell,
  LumiZip.Operations,
  LumiZip.Duplicates,
  LumiZip.Secrets,
  LumiZip.Compare,
  ProgressForm,
  CompressForm,
  ConvertForm,
  ExtractForm,
  ChecksumForm,
  RecoveryForm;
{$ENDREGION}

const
  Commands: array[0..22] of string = ('x', 'bx', 't', 'bt', 'c', 'cd', 'cv', 'bc', 'a', 'u', 's', 'd', 'rn', 'md', 'cm', 'pw', 'l', 'h',
    'rc', 'rp', 'dup', 'df', 'scan');
  { of stored folders: with many small files a lower one is not faster }
  StoreLevel = 5;

type
  TCommandLine = record
    Command: string;
    Paths: TArray<string>;
    Switches: TStringList;
    function Has(const AName: string): Boolean;
    function Value(const AName: string; const ADefault: string = ''): string;
    { from Explorer's menu }
    function IsFromExplorer: Boolean;
    procedure Parse;
  end;

procedure TCommandLine.Parse;
begin
  for var I := 1 to ParamCount do
  begin
    var Text := ParamStr(I);
    if (I = 1) and (IndexText(Text, Commands) >= 0) and not FileExists(Text) then
      Command := Text.ToLower
    else if StartsStr('-', Text) and not FileExists(Text) then
    begin
      var Colon := Pos(':', Text);
      if Colon = 0 then
        Switches.Values[Copy(Text, 2).ToLower] := '1'
      else
      begin
        Switches.Values[Copy(Text, 2, Colon - 2).ToLower] := Copy(Text, Colon + 1);
        { Values forgets a name without a value: here it means that the comment or the password goes }
        if MatchText(Text, ['-cmt:', '-np:']) then
          Switches.Add(Copy(Text, 2, Colon - 2).ToLower + '=');
      end;
    end
    else
      Paths := Paths + [Text];
  end;
end;

function TCommandLine.Has(const AName: string): Boolean;
begin
  Result := Switches.IndexOfName(AName) >= 0;
end;

function TCommandLine.Value(const AName, ADefault: string): string;
begin
  Result := if Has(AName) then Switches.Values[AName] else ADefault;
end;

function TCommandLine.IsFromExplorer: Boolean;
begin
  Result := Has('gather') or Has('list');
end;

{ '700m', '1g', '4096k' or bytes }
function VolumeBytes(const AText: string): Int64;
begin
  if AText = '' then
    Exit(0);
  var Text := AText.ToLower.TrimRight(['b']);
  var Factor: Int64 := 1;
  if EndsStr('k', Text) then
    Factor := 1024
  else if EndsStr('m', Text) then
    Factor := 1024 * 1024
  else if EndsStr('g', Text) then
    Factor := 1024 * 1024 * 1024;
  if Factor > 1 then
    SetLength(Text, Length(Text) - 1);
  if not TryStrToInt64(Text, Result) or (Result <= 0) then
    raise EArchiveProblem.Create(Tr('분할 크기를 알 수 없습니다: ') + AText);
  Result := Result * Factor;
end;

function CommentOf(const ALine: TCommandLine): string;
begin
  Result := if ALine.Has('cmtfile') then TFile.ReadAllText(ALine.Value('cmtfile')) else ALine.Value('cmt');
end;

function JobOf(const ALine: TCommandLine): TJobOptions;
begin
  Result := Default(TJobOptions);
  Result.Silent := ALine.Has('y');
  Result.Password := ALine.Value('p');
end;

{ Explorer's menu has no switches: there it is what the options say. A script gets everything it does not leave out }
function FilterOf(const ALine: TCommandLine): TSourceFilter;
begin
  Result := if ALine.IsFromExplorer then ChosenFilter(Settings.Excludes) else TSourceFilter.Make('');
  if ALine.Has('ex') then
    Result.Masks := ALine.Value('ex').Split([';']);
  if ALine.Has('gitignore') then
    Result.GitIgnore := True;
  if ALine.Has('nogit') then
    Result.NoGitHistory := True;
  Result.MailNames := ALine.Has('mail');
  if ALine.Has('links') then
    case ALine.Value('links').ToLower of
      'skip': Result.Links := lrSkip;
      'follow': Result.Links := lrFollow;
    else
      raise EArchiveProblem.Create(Tr('-links:skip 또는 -links:follow'));
    end;
end;

{ a profile of the compress window: its values are taken for the switches that are not there. It never deletes }
procedure ApplyProfile(var ALine: TCommandLine);
begin
  if not MatchText(ALine.Command, ['c', 'bc']) then
    raise EArchiveProblem.Create(Tr('-profile은 c와 bc에서만 쓸 수 있습니다.'));
  var Place := Settings.ProfileIndex(ALine.Value('profile'));
  if Place < 0 then
    raise EArchiveProblem.Create(Tr('없는 프로필입니다: ') + ALine.Value('profile'));
  var Profile := Settings.ProfileList[Place];
  var Kind := TArchiveKind(Min(Max(Profile.Format, 0), Ord(High(TArchiveKind))));
  { the name of the archive says more }
  if not ALine.Has('fmt') and ((ALine.Command = 'bc') or (ALine.Paths <> nil) and (ExtractFileExt(ALine.Paths[0]) = '')) then
    ALine.Switches.Values['fmt'] := if Kind = akZipZstd then 'zstdzip' else Copy(KindInfo(Kind).Extension, 2);
  if not ALine.Has('l') then
    ALine.Switches.Values['l'] := IntToStr(Profile.Level);
  if not ALine.Has('v') and (Kind <> akExe) and (VolumeOfText(Profile.Volume) > 0) then
    ALine.Switches.Values['v'] := IntToStr(VolumeOfText(Profile.Volume));
  if not ALine.Has('ex') and (Profile.Excludes <> '') then
    ALine.Switches.Values['ex'] := Profile.Excludes;
  if Profile.MailNames then
    ALine.Switches.Values['mail'] := '1';
  if not ALine.Has('rr') and (Profile.Recovery > 0) then
    ALine.Switches.Values['rr'] := IntToStr(Profile.Recovery);
  if Profile.TestAfter then
    ALine.Switches.Values['test'] := '1';
end;

procedure SetOutcome(AOutcome: TJobOutcome);
begin
  if AOutcome <> joDone then
    ExitCode := if AOutcome = joCancelled then 2 else 1;
end;

var
  { -json: the answer to the command is one JSON object on the standard output, for a program that reads it }
  AsJson: Boolean = False;
  { what the command adds to that object: ',"name":value' each }
  JsonMembers: string = '';
  { what went wrong in the jobs of this command line }
  Reported: TArray<string> = nil;

{ to the console the program was started from, or to where its output was sent }
procedure WriteText(const AText: string; AHandle: DWORD = STD_OUTPUT_HANDLE);
begin
  var Output := GetStdHandle(AHandle);
  if (Output = 0) or (GetFileType(Output) = FILE_TYPE_UNKNOWN) then
  begin
    AttachConsole(ATTACH_PARENT_PROCESS);
    Output := GetStdHandle(AHandle);
  end;
  var Written: DWORD;
  var Mode: DWORD;
  if GetConsoleMode(Output, Mode) then
    WriteConsole(Output, PChar(AText), Length(AText), Written, nil)
  else
  begin
    var Bytes := TEncoding.UTF8.GetBytes(AText);
    if Bytes <> nil then
      WriteFile(Output, Bytes[0], Length(Bytes), Written, nil);
  end;
end;

function JsonText(const AText: string): string;
begin
  var Builder := TStringBuilder.Create;
  try
    Builder.Append('"');
    for var Letter in AText do
      if Letter = '"' then
        Builder.Append('\"')
      else if Letter = '\' then
        Builder.Append('\\')
      else if Letter < ' ' then
        Builder.Append('\u' + IntToHex(Ord(Letter), 4))
      else
        Builder.Append(Letter);
    Builder.Append('"');
    Result := Builder.ToString;
  finally
    Builder.Free;
  end;
end;

function JsonBool(AValue: Boolean): string;
begin
  Result := if AValue then 'true' else 'false';
end;

{ -1: not known }
function JsonSize(AValue: Int64): string;
begin
  Result := if AValue < 0 then 'null' else IntToStr(AValue);
end;

{ of values that are JSON already }
function JsonList(const AValues: TArray<string>): string;
begin
  Result := '[' + string.Join(',', AValues) + ']';
end;

procedure AddJson(const AName, AValue: string);
begin
  if AsJson then
    JsonMembers := JsonMembers + ',' + JsonText(AName) + ':' + AValue;
end;

function JsonItem(AItem: TArchiveItem): string;
const
  Kinds: array[TItemKind] of string = ('file', 'folder', 'link');
begin
  Result := '{"path":' + JsonText(AItem.Path) + ',"kind":"' + Kinds[AItem.Kind] + '","size":' + JsonSize(AItem.Size) +
    ',"packedSize":' + JsonSize(AItem.PackedSize) +
    ',"modified":' + (if AItem.Modified > 0 then JsonText(FormatDateTime('yyyy-mm-dd', AItem.Modified) + 'T' +
      FormatDateTime('hh:nn:ss', AItem.Modified)) else 'null') +
    ',"encrypted":' + JsonBool(AItem.Encrypted) + ',"method":' + JsonText(AItem.Method) +
    ',"crc":' + (if AItem.HasCrc then JsonText(IntToHex(AItem.Crc, 8)) else 'null') + '}';
end;

function KindOfName(const AName: string): TArchiveKind;
begin
  if SameText(AName, 'zstdzip') then
    Exit(akZipZstd);
  for var Kind := Low(TArchiveKind) to High(TArchiveKind) do
    if SameText('.' + AName, KindInfo(Kind).Extension) then
      Exit(Kind);
  raise EArchiveProblem.Create(Tr('알 수 없는 압축 형식입니다: ') + AName);
end;

procedure RunExtract(const ALine: TCommandLine; const AArchives, AItems: TArray<string>);
begin
  var Names := AArchives;
  if Length(Names) > 1 then
    Names := ArchivesAmong(Names);
  if Names = nil then
    raise EArchiveProblem.Create(Tr('풀 압축 파일이 없습니다.'));
  var Request := TExtractRequest.Standard(Names[0]);
  { each beside itself }
  if Length(Names) > 1 then
    Request.Folder := '';
  for var Item in AItems do
    Request.Paths := Request.Paths + [NormalizeItemPath(Item)];
  Request.CodePage := StrToIntDef(ALine.Value('cp'), 0);
  Request.Password := ALine.Value('p');
  if ALine.Has('o') then
    Request.Folder := ExpandFileName(ALine.Value('o'));
  if ALine.Has('aoa') then
    Request.Conflict := caOverwrite
  else if ALine.Has('aos') then
    Request.Conflict := caSkip
  else if ALine.Has('aou') then
    Request.Conflict := caRename
  else if ALine.Has('aon') then
    Request.Conflict := caNewer
  else if ALine.Has('y') then
    Request.Conflict := caOverwrite;
  Request.RestoreNames := ALine.Has('mail');
  Request.Reclaim := ALine.Has('free');
  if ALine.Has('same') then
    Request.SkipSame := not SameText(ALine.Value('same'), 'keep');
  var Target := ALine.Value('target');
  if SameText(Target, 'dlg') then
  begin
    ExtractWithDialog(Names, Request);
    Exit;
  end;
  Request.Target := if SameText(Target, 'auto') then etSmart else if SameText(Target, 'name') then etNameFolder
    else etFolder;
  var Folder := '';
  var Outcome := if Length(Names) > 1 then ExtractArchives(Names, Request, JobOf(ALine), Folder)
    else ExtractArchive(Request, JobOf(ALine), Folder);
  SetOutcome(Outcome);
  if Folder <> '' then
    AddJson('folder', JsonText(Folder));
  if (Outcome = joDone) and (Folder <> '') and ALine.IsFromExplorer and not ALine.Has('y') and Settings.ExtractOpenFolder then
    OpenWithShell(Folder);
end;

function LevelOf(const ALine: TCommandLine; ADefault: Integer): Integer;
begin
  Result := StrToIntDef(ALine.Value('l'), ADefault);
  if (Result < 0) or (Result > 9) then
    raise EArchiveProblem.Create(Tr('압축 수준은 0에서 9까지입니다.'));
end;

{ the percentage of -rr; ADefault without it }
function RecoveryOf(const ALine: TCommandLine; ADefault: Integer): Integer;
begin
  if not ALine.Has('rr') then
    Exit(ADefault);
  Result := StrToIntDef(ALine.Value('rr').TrimRight(['%']), 0);
  if (Result < 1) or (Result > 100) then
    raise EArchiveProblem.Create(Tr('복구 비율은 1에서 100까지입니다.'));
end;

function CreateOne(const ALine: TCommandLine; const AArchive: string; const APaths: TArray<string>): TJobOutcome;
begin
  var Name := ExpandFileName(AArchive);
  if ALine.Has('date') then
    Name := ChangeFileExt(Name, FormatDateTime('_yyyymmdd', Date) + ExtractFileExt(Name));
  var Options := StandardOptions(Name);
  if ALine.Has('fmt') then
    Options.Kind := KindOfName(ALine.Value('fmt'));
  if ExtractFileExt(Name) = '' then
    Options.FileName := Name + KindInfo(Options.Kind).Extension;
  Options.Level := LevelOf(ALine, Options.Level);
  Options.Password := ALine.Value('p');
  Options.VolumeSize := VolumeBytes(ALine.Value('v'));
  Options.TestAfter := ALine.Has('test');
  Options.Recovery := RecoveryOf(ALine, 0);
  Options.Threads := StrToIntDef(ALine.Value('t'), Options.Threads);
  Options.Comment := CommentOf(ALine);
  if not ALine.Has('y') and not ConfirmReplacing(Options) then
    Exit(joCancelled);
  var Paths := APaths;
  var Filter := FilterOf(ALine);
  var Root := NormalizeItemPath(ALine.Value('root'));
  var KeepRoot := not SameText(ALine.Value('storeroot'), 'no');
  var Recurse := not ALine.Has('r-');
  AddJson('archive', JsonText(Options.FileName));
  Result := RunJob(Tr('%s 압축', [ExtractFileName(Options.FileName)]),
    procedure(AState: TJobState)
    begin
      CreateArchive(Options, CollectSources(Paths, Root, Filter, KeepRoot, Recurse, AState), AState);
    end, JobOf(ALine), var Problems);
end;

procedure RunConvert(const ALine: TCommandLine; const AArchives: TArray<string>);
begin
  var Request := TConvertRequest.Standard(AArchives);
  Request.Folder := ALine.Value('o');
  if not ALine.Has('fmt') then
  begin
    if not ChooseConversion(Request) then
    begin
      SetOutcome(joCancelled);
      Exit;
    end;
  end
  else
  begin
    Request.Kind := KindOfName(ALine.Value('fmt'));
    var Known := False;
    for var Kind in ConvertKinds do
      Known := Known or (Kind = Request.Kind);
    if not Known then
      raise EArchiveProblem.Create(Tr('이 형식으로는 변환할 수 없습니다: ') + ALine.Value('fmt'));
    Request.DeleteArchives := ALine.Has('del');
  end;
  Request.Level := LevelOf(ALine, Request.Level);
  Request.NewPassword := ALine.Value('np');
  if (Request.NewPassword <> '') and not KindInfo(Request.Kind).Password then
    raise EArchiveProblem.Create(Tr('암호는 ZIP, 7Z 형식에서만 쓸 수 있습니다.'));
  SetOutcome(ConvertArchives(Request, JobOf(ALine), var Made));
end;

procedure RunStore(const ALine: TCommandLine; const AFolders: TArray<string>);
begin
  var Job := JobOf(ALine);
  Job.KeepOpen := ALine.IsFromExplorer and not Job.Silent;
  { a backup: what .gitignore leaves out is wanted in it, unless one says so }
  var Filter := FilterOf(ALine);
  Filter.GitIgnore := ALine.Has('gitignore');
  Filter.NoGitHistory := ALine.Has('nogit');
  if not ALine.Has('ex') then
    Filter.Masks := Settings.Excludes.Split([';']);
  if not ALine.Has('links') then
    Filter.Links := ChosenFilter('').Links;
  SetOutcome(StoreFolders(AFolders, ALine.Value('o', Settings.StoreFolder), Filter, LevelOf(ALine, StoreLevel), ALine.Has('sync'), Job));
end;

procedure RunUpdate(const ALine: TCommandLine; const AArchive: string; const APaths: TArray<string>);
begin
  if not FileExists(AArchive) then
  begin
    SetOutcome(CreateOne(ALine, AArchive, APaths));
    Exit;
  end;
  var Options := TZipOptions.Standard;
  Options.Level := LevelOf(ALine, Settings.Level);
  Options.Password := ALine.Value('p');
  Options.Utf8Names := Settings.Utf8Names;
  Options.StoreCompressed := Settings.StoreCompressed;
  SetOutcome(RefreshZip(ExpandFileName(AArchive), APaths, NormalizeItemPath(ALine.Value('root')),
    FilterOf(ALine), not SameText(ALine.Value('storeroot'), 'no'), Options, ALine.Has('sync'),
    JobOf(ALine)));
end;

procedure RunEdit(const ALine: TCommandLine; const AArchive: string; AAdding: Boolean; const AEdit: TArchiveEdit);
begin
  var Options := TZipOptions.Standard;
  Options.Level := StrToIntDef(ALine.Value('l'), Settings.Level);
  Options.Password := ALine.Value('p');
  Options.Utf8Names := Settings.Utf8Names;
  Options.StoreCompressed := Settings.StoreCompressed;
  SetOutcome(EditArchive(ExpandFileName(AArchive), ALine.Value('p'), StrToIntDef(ALine.Value('cp'), 0), AAdding, Options,
    AEdit, JobOf(ALine)));
end;

procedure RunList(const ALine: TCommandLine; const AArchive: string);
begin
  var Text := '';
  var Name := AArchive;
  var Page := StrToIntDef(ALine.Value('cp'), 0);
  var Items: TArray<string> := nil;
  var About := '';
  var Outcome := RunJob(ExtractFileName(Name),
    procedure(AState: TJobState)
    begin
      var Archive := OpenArchive(ExpandFileName(Name), Page, AState, ALine.Value('p'));
      var Builder := TStringBuilder.Create;
      try
        for var Item in Archive.Items do
          Builder.AppendLine(Format('%-19s %14s %s', [
            if Item.Modified > 0 then FormatDateTime('yyyy-mm-dd hh:nn:ss', Item.Modified) else '',
            if Item.Kind = ikFolder then '<DIR>' else IntToStr(Item.Size), Item.Path]));
        Text := Builder.ToString;
        if AsJson then
        begin
          SetLength(Items, Archive.Items.Count);
          for var I := 0 to Archive.Items.Count - 1 do
            Items[I] := JsonItem(Archive.Items[I]);
          About := JsonText(Archive.FormatName) + ',"encrypted":' + JsonBool(Archive.HasEncrypted) + ',"canModify":' +
            JsonBool(Archive.CanModify) + ',"comment":' + JsonText(Archive.Comment);
        end;
      finally
        Builder.Free;
        Archive.Free;
      end;
    end, JobOf(ALine), var Problems);
  SetOutcome(Outcome);
  if not AsJson then
    WriteText(Text)
  else if About <> '' then
  begin
    AddJson('archive', JsonText(ExpandFileName(Name)));
    AddJson('format', About);
    AddJson('items', JsonList(Items));
  end;
end;

{ each group, and an empty line after it }
procedure RunDuplicates(const ALine: TCommandLine; const AFolders: TArray<string>);
begin
  var Folders := AFolders;
  var Smallest := VolumeBytes(ALine.Value('min'));
  var Text := '';
  var Groups: TArray<string> := nil;
  SetOutcome(RunJob(Tr('중복 파일 찾기'),
    procedure(AState: TJobState)
    begin
      var Builder := TStringBuilder.Create;
      try
        for var Group in FindDuplicates(Folders, Smallest, AState) do
        begin
          var Entries: TArray<string> := nil;
          for var Entry in Group do
          begin
            Builder.AppendLine(Format('%14s %s', [IntToStr(Entry.Size), Entry.Path]));
            Entries := Entries + ['{"size":' + IntToStr(Entry.Size) + ',"path":' + JsonText(Entry.Path) + '}'];
          end;
          Builder.AppendLine;
          Groups := Groups + [JsonList(Entries)];
        end;
        Text := Builder.ToString;
      finally
        Builder.Free;
      end;
    end, JobOf(ALine), var Problems));
  if not AsJson then
    WriteText(Text);
  AddJson('groups', JsonList(Groups));
end;

{ what would go into an archive of APaths, with the switches of c. In each line the line in the file (0: its name says
  it), what it is and the path, with tabs between them. Exit code 1 when there is anything }
procedure RunScan(const ALine: TCommandLine; const APaths: TArray<string>);
begin
  var Paths := APaths;
  var Filter := FilterOf(ALine);
  var Recurse := not ALine.Has('r-');
  var Findings: TSecretFindings := nil;
  SetOutcome(RunJob(Tr('민감 정보 검사'),
    procedure(AState: TJobState)
    begin
      Findings := FindSecrets(CollectSources(Paths, '', Filter, True, Recurse, AState), AState);
    end, JobOf(ALine), var Problems));
  var Text := TStringBuilder.Create;
  try
    var Found: TArray<string> := nil;
    for var Finding in Findings do
    begin
      Text.AppendLine(Format('%d'#9'%s'#9'%s', [Finding.Line, Tr(Finding.What), Finding.Path]));
      Found := Found + ['{"line":' + IntToStr(Finding.Line) + ',"what":' + JsonText(Tr(Finding.What)) + ',"path":' +
        JsonText(Finding.Path) + '}'];
    end;
    if not AsJson then
      WriteText(Text.ToString);
    AddJson('findings', JsonList(Found));
  finally
    Text.Free;
  end;
  if (ExitCode = 0) and (Findings <> nil) then
    ExitCode := 1;
end;

{ a mark and a path in each line: '*' different, '-' only in the archive, '+' only in the folder, '?' not compared }
procedure RunCompare(const ALine: TCommandLine; const APaths: TArray<string>);
const
  Marks: array[TDifference] of string = ('*', '-', '+', '?', '=');
  Names: array[TDifference] of string = ('different', 'onlyInArchive', 'onlyInFolder', 'notCompared', 'same');
begin
  if Length(APaths) <> 2 then
    raise EArchiveProblem.Create(Tr('df <압축 파일> <폴더>'));
  var Name := ExpandFileName(APaths[0]);
  var Folder := APaths[1];
  var Page := StrToIntDef(ALine.Value('cp'), 0);
  var Password := ALine.Value('p');
  var Files: TArray<TComparedFile> := nil;
  SetOutcome(RunJob(Tr('폴더와 비교'),
    procedure(AState: TJobState)
    begin
      var Archive := OpenArchive(Name, Page, AState, Password);
      try
        Files := CompareWithFolder(Archive, Folder, AState);
      finally
        Archive.Free;
      end;
    end, JobOf(ALine), var Problems));
  var Text := TStringBuilder.Create;
  try
    var Different: TArray<string> := nil;
    for var Entry in Files do
      if Entry.Difference <> dfSame then
      begin
        Text.AppendLine(Marks[Entry.Difference] + ' ' + Entry.Path);
        Different := Different + ['{"path":' + JsonText(Entry.Path) + ',"difference":"' + Names[Entry.Difference] + '"}'];
      end;
    if not AsJson then
      WriteText(Text.ToString);
    AddJson('same', IntToStr(CountOf(Files, dfSame)));
    AddJson('differences', JsonList(Different));
  finally
    Text.Free;
  end;
  if (ExitCode = 0) and (CountOf(Files, dfSame) < Length(Files)) then
    ExitCode := 1;
end;

procedure Execute(const ALine: TCommandLine);
begin
  var Paths := ALine.Paths;
  if ALine.Has('gather') then
  begin
    { Explorer starts the program for each selected file: one of them does the work }
    Paths := GatherSelection(ALine.Command, Paths);
    if Paths = nil then
      Exit;
  end;
  if ALine.Has('list') then
  begin
    { of lumizipmenu.dll, a path in each line; it was made for this one time }
    var ListFile := ALine.Value('list');
    Paths := TFile.ReadAllText(ListFile, TEncoding.UTF8).Trim([#10, #13]).Split([#10]);
    if SameText(ExtractFileExt(ListFile), '.tmp') then
      System.SysUtils.DeleteFile(ListFile);
  end;
  if (Paths = nil) and (ALine.Command <> 'cd') and (ALine.Command <> 'cv') then
    raise EArchiveProblem.Create(Tr('파일 이름이 없습니다.'));
  var Rest := Copy(Paths, 1, Length(Paths));
  if ALine.Has('profile') then
  begin
    var Line := ALine;
    ApplyProfile(Line);
  end;

  case ALine.Command of
    'x':
      if ALine.IsFromExplorer then
        RunExtract(ALine, Paths, nil)
      else
        RunExtract(ALine, [Paths[0]], Rest);
    'h': ShowChecksums(Paths);
    'rc': SetOutcome(MakeRecovery(Paths, RecoveryOf(ALine, StandardRecovery), JobOf(ALine)));
    'rp':
      begin
        var Repaired := if Rest = nil then RepairedNameOf(ExpandFileName(Paths[0])) else Rest[0];
        if FileExists(Repaired) and not ALine.Has('y') then
          raise EArchiveProblem.Create(Tr('같은 이름의 파일이 이미 있습니다: ') + Repaired);
        var Job := JobOf(ALine);
        Job.KeepOpen := not Job.Silent;
        SetOutcome(RepairArchive(Paths[0], Repaired, Job, var Text));
      end;
    'bx': RunExtract(ALine, Paths, nil);
    't', 'bt':
      begin
        var Job := JobOf(ALine);
        Job.KeepOpen := not Job.Silent;
        SetOutcome(TestArchives(Paths, Job));
      end;
    'cd': CompressFiles(Paths);
    'cv': RunConvert(ALine, Paths);
    'c':
      if ALine.IsFromExplorer then
        SetOutcome(CreateOne(ALine, SuggestedArchiveName(Paths, KindOfName(ALine.Value('fmt', 'zip'))), Paths))
      else
        SetOutcome(CreateOne(ALine, Paths[0], Rest));
    'bc':
      for var Path in ChosenPaths(Paths, FilterOf(ALine)) do
      begin
        var Outcome := CreateOne(ALine, SuggestedArchiveName([Path], KindOfName(ALine.Value('fmt', 'zip'))), [Path]);
        SetOutcome(Outcome);
        if Outcome = joCancelled then
          Break;
      end;
    's': RunStore(ALine, Paths);
    'u': RunUpdate(ALine, Paths[0], Rest);
    'a':
      if not FileExists(Paths[0]) then
        SetOutcome(CreateOne(ALine, Paths[0], Rest))
      else
      begin
        var Filter := FilterOf(ALine);
        var Root := NormalizeItemPath(ALine.Value('root'));
        var KeepRoot := not SameText(ALine.Value('storeroot'), 'no');
        var Recurse := not ALine.Has('r-');
        RunEdit(ALine, Paths[0], True,
          procedure(AArchive: TArchive; var AChanges: TArchiveChanges; AState: TJobState)
          begin
            AChanges.Add := CollectSources(Rest, Root, Filter, KeepRoot, Recurse, AState);
          end);
      end;
    'd':
      begin
        for var I := 0 to High(Rest) do
          Rest[I] := NormalizeItemPath(Rest[I]);
        RunEdit(ALine, Paths[0], False,
          procedure(AArchive: TArchive; var AChanges: TArchiveChanges; AState: TJobState)
          begin
            AChanges.Delete := ItemsUnder(AArchive, Rest);
            if AChanges.Delete = nil then
              raise EArchiveProblem.Create(Tr('압축 파일에 없는 파일입니다: ') + string.Join(', ', Rest));
          end);
      end;
    'rn':
      begin
        if Length(Rest) <> 2 then
          raise EArchiveProblem.Create(Tr('rn <압축 파일> <이전 이름> <새 이름>'));
        var OldPath := NormalizeItemPath(Rest[0]);
        var NewPath := NormalizeItemPath(Rest[1]);
        RunEdit(ALine, Paths[0], False,
          procedure(AArchive: TArchive; var AChanges: TArchiveChanges; AState: TJobState)
          begin
            if not SameText(OldPath, NewPath) and (ItemsUnder(AArchive, [NewPath]) <> nil) then
              raise EArchiveProblem.Create(Tr('같은 이름의 파일이 이미 있습니다: ') + NewPath);
            for var Item in ItemsUnder(AArchive, [OldPath]) do
              AChanges.Rename.Add(Item, NewPath + Copy(Item.Path, Length(OldPath) + 1));
            if AChanges.Rename.Count = 0 then
              raise EArchiveProblem.Create(Tr('압축 파일에 없는 파일입니다: ') + OldPath);
          end);
      end;
    'md':
      begin
        for var I := 0 to High(Rest) do
          Rest[I] := NormalizeItemPath(Rest[I]).TrimRight(['/']);
        RunEdit(ALine, Paths[0], False,
          procedure(AArchive: TArchive; var AChanges: TArchiveChanges; AState: TJobState)
          begin
            if Rest = nil then
              raise EArchiveProblem.Create(Tr('md <압축 파일> <새 폴더>'));
            for var Path in Rest do
            begin
              if ItemsUnder(AArchive, [Path]) <> nil then
                raise EArchiveProblem.Create(Tr('같은 이름의 파일이 이미 있습니다: ') + Path);
              AChanges.Add := AChanges.Add + [NewFolderEntry(Path)];
            end;
          end);
      end;
    'cm':
      begin
        if not ALine.Has('cmt') and not ALine.Has('cmtfile') then
          raise EArchiveProblem.Create(Tr('cm <압축 파일> [항목 ...] -cmt:<설명>'));
        var Text := CommentOf(ALine);
        for var I := 0 to High(Rest) do
          Rest[I] := NormalizeItemPath(Rest[I]).TrimRight(['/']);
        RunEdit(ALine, Paths[0], False,
          procedure(AArchive: TArchive; var AChanges: TArchiveChanges; AState: TJobState)
          begin
            AChanges.SetComment := Rest = nil;
            AChanges.Comment := Text;
            for var Path in Rest do
              SetItemComment(AArchive, Path, Text, AChanges);
          end);
      end;
    'pw':
      begin
        { without a word nobody's password is taken off }
        if (Rest <> nil) or not ALine.Has('np') then
          raise EArchiveProblem.Create(Tr('pw <압축 파일> -np:<새 암호> [-p:<지금 암호>]'));
        var NewPassword := ALine.Value('np');
        RunEdit(ALine, Paths[0], False,
          procedure(AArchive: TArchive; var AChanges: TArchiveChanges; AState: TJobState)
          begin
            AChanges.SetPassword := True;
            AChanges.NewPassword := NewPassword;
          end);
      end;
    'l': RunList(ALine, Paths[0]);
    'dup': RunDuplicates(ALine, Paths);
    'df': RunCompare(ALine, Paths);
    'scan': RunScan(ALine, Paths);
  end;
end;

function RunCommandLine(out AOpen: string): Boolean;
begin
  AOpen := '';
  { the installer's (launcher\installer.iss) }
  if StartsStr('--register=', ParamStr(1)) then
  begin
    SetMenuOptions(Settings.Language, Settings.MenuHidden, Settings.MenuCascade);
    RegisterProgram(Copy(ParamStr(1), Length('--register=') + 1).Split([',']));
    Exit(True);
  end;
  if ParamStr(1) = '--unregister' then
  begin
    UnregisterProgram;
    Exit(True);
  end;
  { store\build.ps1's }
  if StartsStr('--package-info=', ParamStr(1)) then
  begin
    WritePackageInfo(Copy(ParamStr(1), Length('--package-info=') + 1));
    Exit(True);
  end;
  { the build's form check (lumi build starts the program with --formcheck): the first form answers it }
  if StartsStr('--', ParamStr(1)) then
    Exit(False);
  { a program with an archive behind it: it opens itself }
  if (ParamCount = 0) and TZipArchive.Recognize(ParamStr(0)) then
  begin
    ExtractWithDialog(TExtractRequest.Standard(ParamStr(0)));
    Exit(True);
  end;

  var Line := Default(TCommandLine);
  Line.Switches := TStringList.Create;
  try
    Line.Parse;
    Result := Line.Command <> '';
    if not Result then
    begin
      if Line.Paths <> nil then
        AOpen := Line.Paths[0];
      Exit;
    end;
    ProgressInBackground := Line.IsFromExplorer or Line.Has('y');
    AsJson := Line.Has('json');
    { nobody reads a window: what went wrong goes to the standard error, or into the answer }
    if AsJson or Line.Has('y') then
      OnJobProblems := procedure(AProblems: TArray<string>)
        begin
          Reported := Reported + AProblems;
          if not AsJson then
            WriteText(string.Join(#13#10, AProblems) + #13#10, STD_ERROR_HANDLE);
        end;
    try
      Execute(Line);
    except
      on Problem: Exception do
      begin
        ExitCode := 1;
        var Text := Problem.Message;
        RunJob('lumiZip',
          procedure(AState: TJobState)
          begin
            AState.AddProblem(Text);
          end, JobOf(Line), var Problems);
      end;
    end;
    if AsJson then
    begin
      var Problems: TArray<string> := nil;
      for var Text in Reported do
        Problems := Problems + [JsonText(Text)];
      WriteText('{"command":' + JsonText(Line.Command) + ',"exitCode":' + IntToStr(ExitCode) + ',"problems":' +
        JsonList(Problems) + JsonMembers + '}' + #13#10);
    end;
  finally
    OnJobProblems := nil;
    Line.Switches.Free;
  end;
end;

end.
