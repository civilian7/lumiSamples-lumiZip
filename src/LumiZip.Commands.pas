unit LumiZip.Commands;

{ The command line. Without a command the first file is opened in the main window.
  x bx t bt c cd bc a u s d rn l h; the switches are those of Bandizip's command line. h shows checksums. }

interface

{ True: a command was given and has been carried out (the exit code is set), there is no main window.
  AOpen: the archive to open in it }
function RunCommandLine(out AOpen: string): Boolean;

implementation

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.StrUtils,
  System.IOUtils,
  System.Generics.Collections,
  Winapi.Windows,
  LumiZip.Types,
  LumiZip.Zip,
  LumiZip.Engine,
  LumiZip.Settings,
  LumiZip.Shell,
  LumiZip.Operations,
  ProgressForm,
  CompressForm,
  ExtractForm,
  ChecksumForm;
{$ENDREGION}

const
  Commands: array[0..13] of string = ('x', 'bx', 't', 'bt', 'c', 'cd', 'bc', 'a', 'u', 's', 'd', 'rn', 'l', 'h');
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
        Switches.Values[Copy(Text, 2, Colon - 2).ToLower] := Copy(Text, Colon + 1);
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
    raise EArchiveProblem.Create('분할 크기를 알 수 없습니다: ' + AText);
  Result := Result * Factor;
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
  if ALine.Has('links') then
    case ALine.Value('links').ToLower of
      'skip': Result.Links := lrSkip;
      'follow': Result.Links := lrFollow;
    else
      raise EArchiveProblem.Create('-links:skip 또는 -links:follow');
    end;
end;

procedure SetOutcome(AOutcome: TJobOutcome);
begin
  if AOutcome <> joDone then
    ExitCode := if AOutcome = joCancelled then 2 else 1;
end;

function KindOfName(const AName: string): TArchiveKind;
begin
  if SameText(AName, 'zstdzip') then
    Exit(akZipZstd);
  for var Kind := Low(TArchiveKind) to High(TArchiveKind) do
    if SameText('.' + AName, KindInfo(Kind).Extension) then
      Exit(Kind);
  raise EArchiveProblem.Create('알 수 없는 압축 형식입니다: ' + AName);
end;

procedure RunExtract(const ALine: TCommandLine; const AArchives, AItems: TArray<string>);
begin
  for var Name in AArchives do
  begin
    var Request := TExtractRequest.Standard(Name);
    Request.Paths := nil;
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
    if ALine.Has('same') then
      Request.SkipSame := not SameText(ALine.Value('same'), 'keep');
    var Target := ALine.Value('target');
    if SameText(Target, 'dlg') then
    begin
      ExtractWithDialog(Request);
      Continue;
    end;
    Request.Target := if SameText(Target, 'auto') then etSmart else if SameText(Target, 'name') then etNameFolder
      else etFolder;
    var Outcome := ExtractArchive(Request, JobOf(ALine), var Folder);
    SetOutcome(Outcome);
    if (Outcome = joDone) and ALine.IsFromExplorer and not ALine.Has('y') and Settings.ExtractOpenFolder then
      OpenWithShell(Folder);
  end;
end;

function LevelOf(const ALine: TCommandLine; ADefault: Integer): Integer;
begin
  Result := StrToIntDef(ALine.Value('l'), ADefault);
  if (Result < 0) or (Result > 9) then
    raise EArchiveProblem.Create('압축 수준은 0에서 9까지입니다.');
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
  Options.Threads := StrToIntDef(ALine.Value('t'), Options.Threads);
  Options.Comment := if ALine.Has('cmtfile') then TFile.ReadAllText(ALine.Value('cmtfile')) else ALine.Value('cmt');
  if not ALine.Has('y') and not ConfirmReplacing(Options) then
    Exit(joCancelled);
  var Paths := APaths;
  var Filter := FilterOf(ALine);
  var Root := NormalizeItemPath(ALine.Value('root'));
  var KeepRoot := not SameText(ALine.Value('storeroot'), 'no');
  var Recurse := not ALine.Has('r-');
  Result := RunJob(ExtractFileName(Options.FileName) + ' 압축',
    procedure(AState: TJobState)
    begin
      CreateArchive(Options, CollectSources(Paths, Root, Filter, KeepRoot, Recurse, AState), AState);
    end, JobOf(ALine), var Problems);
end;

procedure RunStore(const ALine: TCommandLine; const AFolders: TArray<string>);
begin
  var Job := JobOf(ALine);
  Job.KeepOpen := ALine.IsFromExplorer and not Job.Silent;
  { a backup: what .gitignore leaves out is wanted in it, unless one says so }
  var Filter := FilterOf(ALine);
  Filter.GitIgnore := ALine.Has('gitignore');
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

procedure RunEdit(const ALine: TCommandLine; const AArchive: string; AAdding: Boolean; const AEdit: TZipEdit);
begin
  var Options := TZipOptions.Standard;
  Options.Level := StrToIntDef(ALine.Value('l'), Settings.Level);
  Options.Password := ALine.Value('p');
  Options.Utf8Names := Settings.Utf8Names;
  Options.StoreCompressed := Settings.StoreCompressed;
  SetOutcome(EditZip(ExpandFileName(AArchive), ALine.Value('p'), StrToIntDef(ALine.Value('cp'), 0), AAdding, Options,
    AEdit, JobOf(ALine)));
end;

{ to the console the program was started from, or to where its output was sent }
procedure RunList(const ALine: TCommandLine; const AArchive: string);
begin
  var Text := '';
  var Name := AArchive;
  var Page := StrToIntDef(ALine.Value('cp'), 0);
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
      finally
        Builder.Free;
        Archive.Free;
      end;
    end, JobOf(ALine), var Problems);
  SetOutcome(Outcome);
  var Output := GetStdHandle(STD_OUTPUT_HANDLE);
  if (Output = 0) or (GetFileType(Output) = FILE_TYPE_UNKNOWN) then
  begin
    AttachConsole(ATTACH_PARENT_PROCESS);
    Output := GetStdHandle(STD_OUTPUT_HANDLE);
  end;
  var Written: DWORD;
  var Mode: DWORD;
  if GetConsoleMode(Output, Mode) then
    WriteConsole(Output, PChar(Text), Length(Text), Written, nil)
  else
  begin
    var Bytes := TEncoding.UTF8.GetBytes(Text);
    if Bytes <> nil then
      WriteFile(Output, Bytes[0], Length(Bytes), Written, nil);
  end;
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
  if (Paths = nil) and (ALine.Command <> 'cd') then
    raise EArchiveProblem.Create('파일 이름이 없습니다.');
  var Rest := Copy(Paths, 1, Length(Paths));

  case ALine.Command of
    'x':
      if ALine.IsFromExplorer then
        RunExtract(ALine, Paths, nil)
      else
        RunExtract(ALine, [Paths[0]], Rest);
    'h': ShowChecksums(Paths);
    'bx': RunExtract(ALine, Paths, nil);
    't', 'bt':
      begin
        var Job := JobOf(ALine);
        Job.KeepOpen := not Job.Silent;
        SetOutcome(TestArchives(Paths, Job));
      end;
    'cd': CompressFiles(Paths);
    'c':
      if ALine.IsFromExplorer then
        SetOutcome(CreateOne(ALine, SuggestedArchiveName(Paths, KindOfName(ALine.Value('fmt', 'zip'))), Paths))
      else
        SetOutcome(CreateOne(ALine, Paths[0], Rest));
    'bc':
      for var Path in ChosenPaths(Paths, FilterOf(ALine)) do
        SetOutcome(CreateOne(ALine, SuggestedArchiveName([Path], KindOfName(ALine.Value('fmt', 'zip'))), [Path]));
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
          procedure(AArchive: TZipArchive; var AChanges: TZipChanges; AState: TJobState)
          begin
            AChanges.Add := CollectSources(Rest, Root, Filter, KeepRoot, Recurse, AState);
          end);
      end;
    'd':
      begin
        for var I := 0 to High(Rest) do
          Rest[I] := NormalizeItemPath(Rest[I]);
        RunEdit(ALine, Paths[0], False,
          procedure(AArchive: TZipArchive; var AChanges: TZipChanges; AState: TJobState)
          begin
            AChanges.Delete := ItemsUnder(AArchive, Rest);
            if AChanges.Delete = nil then
              raise EArchiveProblem.Create('압축 파일에 없는 파일입니다: ' + string.Join(', ', Rest));
          end);
      end;
    'rn':
      begin
        if Length(Rest) <> 2 then
          raise EArchiveProblem.Create('rn <압축 파일> <이전 이름> <새 이름>');
        var OldPath := NormalizeItemPath(Rest[0]);
        var NewPath := NormalizeItemPath(Rest[1]);
        RunEdit(ALine, Paths[0], False,
          procedure(AArchive: TZipArchive; var AChanges: TZipChanges; AState: TJobState)
          begin
            if not SameText(OldPath, NewPath) and (ItemsUnder(AArchive, [NewPath]) <> nil) then
              raise EArchiveProblem.Create('같은 이름의 파일이 이미 있습니다: ' + NewPath);
            for var Item in ItemsUnder(AArchive, [OldPath]) do
              AChanges.Rename.Add(Item, NewPath + Copy(Item.Path, Length(OldPath) + 1));
            if AChanges.Rename.Count = 0 then
              raise EArchiveProblem.Create('압축 파일에 없는 파일입니다: ' + OldPath);
          end);
      end;
    'l': RunList(ALine, Paths[0]);
  end;
end;

function RunCommandLine(out AOpen: string): Boolean;
begin
  AOpen := '';
  { the installer's (launcher\installer.iss) }
  if StartsStr('--register=', ParamStr(1)) then
  begin
    RegisterProgram(Copy(ParamStr(1), Length('--register=') + 1).Split([',']));
    Exit(True);
  end;
  if ParamStr(1) = '--unregister' then
  begin
    UnregisterProgram;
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
  finally
    Line.Switches.Free;
  end;
end;

end.
