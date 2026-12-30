unit CompressForm;

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.Generics.Collections,
  System.Async,
  Vcl.Forms,
  Vcl.Labels,
  Vcl.Edit,
  Vcl.Memo,
  Vcl.ComboBox,
  Vcl.ListView,
  Vcl.CheckControls,
  Vcl.Panel,
  Vcl.Buttons,
  LumiZip.Engine,
  LumiZip.Files,
  LumiZip.Sources,
  Vcl.Shell.ShellCtrls,
  LumiZip.FileViews,
  LumiZip.DialogForms;
{$ENDREGION}

type
  TCompressWindow = class(TDialogForm)
  published
    List: TListView;
    AddFilesButton: TButton;
    AddFolderButton: TButton;
    RemoveButton: TButton;
    TotalLabel: TLabel;
    NameLabel: TLabel;
    NameEdit: TEdit;
    BrowseButton: TButton;
    FormatLabel: TLabel;
    FormatCombo: TComboBox;
    PasswordButton: TButton;
    PasswordState: TLabel;
    AdvancedButton: TButton;
    VolumeLabel: TLabel;
    VolumeCombo: TComboBox;
    RecoveryLabel: TLabel;
    RecoveryCombo: TComboBox;
    LevelLabel: TLabel;
    LevelCombo: TComboBox;
    MailCheck: TCheckBox;
    SecretsCheck: TCheckBox;
    ExcludeLabel: TLabel;
    ExcludeEdit: TEdit;
    CommentLabel: TLabel;
    CommentMemo: TMemo;
    CommentButton: TButton;
    TestCheck: TCheckBox;
    DeleteCheck: TCheckBox;
    EachCheck: TCheckBox;
    ProfileCombo: TComboBox;
    SaveProfileButton: TButton;
    DeleteProfileButton: TButton;
    StartButton: TButton;
    CancelButton: TButton;
    Footer: TPanel;
    procedure WindowShow(Sender: TObject);
    procedure WindowDropFiles(Sender: TObject; const AFiles: TArray<string>; X, Y: Single);
    procedure ListSelect(Sender: TObject);
    procedure AddFilesClick(Sender: TObject);
    procedure AddFolderClick(Sender: TObject);
    procedure RemoveClick(Sender: TObject);
    procedure BrowseClick(Sender: TObject);
    procedure FormatChange(Sender: TObject);
    procedure PasswordClick(Sender: TObject);
    procedure EachClick(Sender: TObject);
    procedure ExcludeExit(Sender: TObject);
    procedure CommentClick(Sender: TObject);
    procedure AdvancedClick(Sender: TObject);
    procedure StartClick(Sender: TObject);
    procedure ProfileChange(Sender: TObject);
    procedure SaveProfileClick(Sender: TObject);
    procedure DeleteProfileClick(Sender: TObject);
  private
    FPaths: TArray<string>;
    FPassword: string;
    { the name is still the one made from the files: it follows them }
    FSuggestedName: string;
    { which count of the sizes is wanted: an older one stops }
    FCounting: Integer;
    FCreated: string;
    procedure AddPaths(const APaths: TArray<string>);
    procedure ShowFiles;
    procedure ShowTotal;
    procedure SuggestName;
    procedure ShowAdvanced;
    procedure ShowProfiles(const AChosen: string);
    procedure ShowLevel(ALevel: Integer);
    function Kind: TArchiveKind;
    function VolumeSize: Int64;
    { what is left out, and which names the files get }
    function Filter: TSourceFilter;
  end;

{ the archive that was made; '' when cancelled }
function CompressFiles(const APaths: TArray<string>): string;

{ False: there are files with these names, and they are to stay }
function ConfirmReplacing(const AOptions: TCreateOptions): Boolean;

{ '10MB', '25MB (Gmail)', '분할하지 않음' or nothing: 0; raises when it is not a size }
function VolumeOfText(const AText: string): Int64;

{ from Settings: threads, names, what is stored }
function StandardOptions(const AFileName: string): TCreateOptions;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.StrUtils,
  System.IOUtils,
  System.UITypes,
  Vcl.InputDialog,
  Vcl.Dialogs,
  Vcl.SelectDirectory,
  LumiZip.Types,
  LumiZip.Settings,
  LumiZip.Shell,
  LumiZip.Operations,
  PasswordForm,
  CommentForm,
  RecoveryForm,
  SecretsForm,
  ProgressForm;
{$ENDREGION}

{$R *.form}

type
  TVolumeChoice = record
    Caption: string;
    Size: Int64;
  end;

  TLevelChoice = record
    Caption: string;
    Level: Integer;
  end;

const
  MegaByte = 1024 * 1024;

  Volumes: array[0..12] of TVolumeChoice = (
    (Caption: '분할하지 않음'; Size: 0),
    (Caption: '3MB'; Size: 3 * MegaByte),
    (Caption: '5MB'; Size: 5 * MegaByte),
    (Caption: '10MB'; Size: 10 * MegaByte),
    (Caption: '20MB'; Size: 20 * MegaByte),
    (Caption: '25MB (Gmail)'; Size: 25 * MegaByte),
    (Caption: '100MB'; Size: 100 * MegaByte),
    (Caption: '300MB'; Size: 300 * MegaByte),
    (Caption: '650MB (CD)'; Size: 650 * MegaByte),
    (Caption: '700MB (CD)'; Size: 700 * MegaByte),
    (Caption: '1GB'; Size: 1024 * MegaByte),
    (Caption: '4GB (FAT32)'; Size: Int64(4095) * MegaByte),
    (Caption: '4.7GB (DVD)'; Size: Int64(4482) * MegaByte));

  Levels: array[0..3] of TLevelChoice = (
    (Caption: '압축하지 않음'; Level: 0),
    (Caption: '빠르게'; Level: 1),
    (Caption: '보통'; Level: 5),
    (Caption: '압축률 최대'; Level: 9));

function StandardOptions(const AFileName: string): TCreateOptions;
begin
  Result := TCreateOptions.Standard(AFileName);
  Result.Level := Settings.Level;
  Result.Utf8Names := Settings.Utf8Names;
  Result.StoreCompressed := Settings.StoreCompressed;
  if Settings.Threads > 0 then
    Result.Threads := Settings.Threads;
end;

function ConfirmReplacing(const AOptions: TCreateOptions): Boolean;
begin
  var Existing := ExistingOutput(AOptions);
  if Existing = nil then
    Exit(True);
  var Names := Existing[0];
  if Length(Existing) > 1 then
    Names := Names + Format(Tr(' 외 %s개'), [NumberText(Length(Existing) - 1)]);
  Result := MessageDlg(Tr('이미 있는 파일입니다. 덮어쓰겠습니까?') + #13#10 + Names, mtConfirmation, [mbYes, mbNo], 0, mbNo) = mrYes;
end;

function CompressFiles(const APaths: TArray<string>): string;
begin
  var Window := TCompressWindow.Create(nil);
  try
    Window.FPaths := APaths;
    Window.ShowModal;
    Result := Window.FCreated;
  finally
    Window.Free;
  end;
end;

{ '10MB', '700 kb', '1.5g'; -1: not a size }
function ParseSize(const AText: string): Int64;
begin
  var Digits := '';
  var Text := AText.Trim.ToUpper;
  while (Text <> '') and (Text[1] in ['0'..'9', '.']) do
  begin
    Digits := Digits + Text[1];
    Delete(Text, 1, 1);
  end;
  var Number: Double;
  if not TryStrToFloat(Digits, Number, TFormatSettings.Invariant) then
    Exit(-1);
  { what follows the size is a remark: '25MB (Gmail)' }
  Text := Text.TrimLeft.Split([' '])[0].Replace('B', '');
  var Factor := Pos(Text, 'KMG');
  if Text = '' then
    Exit(Round(Number));
  if Factor = 0 then
    Exit(-1);
  Result := Round(Number * IntPower(1024, Factor));
end;

function VolumeOfText(const AText: string): Int64;
begin
  for var Volume in Volumes do
    if MatchText(AText, [Volume.Caption, Tr(Volume.Caption)]) then
      Exit(Volume.Size);
  if AText.Trim = '' then
    Exit(0);
  Result := ParseSize(AText);
  if Result < 0 then
    raise EArchiveProblem.Create(Tr('분할 크기를 알 수 없습니다: ') + AText);
end;

procedure TCompressWindow.WindowShow(Sender: TObject);
begin
  List.HeaderSort := False;
  for var ArchiveKind := Low(TArchiveKind) to High(TArchiveKind) do
    FormatCombo.Items.Add(KindInfo(ArchiveKind).Caption);
  for var Volume in Volumes do
    VolumeCombo.Items.Add(Tr(Volume.Caption));
  for var Choice in Levels do
    LevelCombo.Items.Add(Tr(Choice.Caption));
  FormatCombo.ItemIndex := EnsureRange(Settings.Format, 0, Ord(High(TArchiveKind)));
  VolumeCombo.ItemIndex := 0;
  FillRecoveryChoices(RecoveryCombo, True);
  ShowLevel(Settings.Level);
  ExcludeEdit.Text := Settings.Excludes;
  TestCheck.Checked := Settings.TestAfter;
  DeleteCheck.Checked := Settings.DeleteSources;
  MailCheck.Checked := Settings.MailNames;
  SecretsCheck.Checked := Settings.ScanSecrets;
  FormatChange(nil);
  ShowProfiles('');
  ShowFiles;
  ShowAdvanced;
end;

procedure TCompressWindow.ShowLevel(ALevel: Integer);
begin
  LevelCombo.ItemIndex := 2;
  for var I := 0 to High(Levels) do
    if Levels[I].Level = ALevel then
      LevelCombo.ItemIndex := I;
end;

{ AChosen: '' for none }
procedure TCompressWindow.ShowProfiles(const AChosen: string);
begin
  ProfileCombo.Items.Clear;
  for var Profile in Settings.ProfileList do
    ProfileCombo.Items.Add(Profile.Name);
  ProfileCombo.ItemIndex := Settings.ProfileIndex(AChosen);
  ProfileCombo.Enabled := ProfileCombo.Items.Count > 0;
  DeleteProfileButton.Enabled := ProfileCombo.ItemIndex >= 0;
end;

procedure TCompressWindow.ProfileChange(Sender: TObject);
begin
  DeleteProfileButton.Enabled := ProfileCombo.ItemIndex >= 0;
  if ProfileCombo.ItemIndex < 0 then
    Exit;
  var Profile := Settings.ProfileList[ProfileCombo.ItemIndex];
  FormatCombo.ItemIndex := EnsureRange(Profile.Format, 0, Ord(High(TArchiveKind)));
  ShowLevel(Profile.Level);
  VolumeCombo.Text := if Profile.Volume = '' then Tr(Volumes[0].Caption) else Profile.Volume;
  ExcludeEdit.Text := Profile.Excludes;
  ShowRecoveryChoice(RecoveryCombo, Profile.Recovery);
  MailCheck.Checked := Profile.MailNames;
  TestCheck.Checked := Profile.TestAfter;
  DeleteCheck.Checked := Profile.DeleteSources;
  EachCheck.Checked := Profile.Each;
  EachClick(nil);
  FormatChange(nil);
  ShowTotal;
  { what it switched on is not to stay out of sight }
  if not Settings.ShowAdvanced and (Profile.DeleteSources or Profile.Each or (VolumeSize > 0) or (Profile.Recovery > 0)) then
    AdvancedClick(nil);
end;

procedure TCompressWindow.SaveProfileClick(Sender: TObject);
begin
  { a size that is none is told now, not when the profile is used }
  VolumeOfText(VolumeCombo.Text);
  var Name := if ProfileCombo.ItemIndex >= 0 then ProfileCombo.Text else '';
  if not InputQuery(Tr('프로필 저장'), Tr('이름:'), Name) or (Name.Trim = '') then
    Exit;
  Name := Name.Trim;
  var Profile := Default(TCompressProfile);
  Profile.Name := Name;
  Profile.Format := Ord(Kind);
  Profile.Level := Levels[LevelCombo.ItemIndex].Level;
  { '' for a whole one, which is said differently in each language }
  Profile.Volume := if VolumeOfText(VolumeCombo.Text) = 0 then '' else VolumeCombo.Text;
  Profile.Excludes := ExcludeEdit.Text;
  Profile.Recovery := RecoveryChoice(RecoveryCombo);
  Profile.MailNames := MailCheck.Checked;
  Profile.TestAfter := TestCheck.Checked;
  Profile.DeleteSources := DeleteCheck.Checked;
  Profile.Each := EachCheck.Checked;
  var List := Settings.ProfileList;
  var Place := Settings.ProfileIndex(Name);
  if Place < 0 then
    List := List + [Profile]
  else if MessageDlg(Tr('같은 이름의 프로필이 있습니다. 지금 설정으로 바꾸시겠습니까?') + #13#10 + Name, mtConfirmation, [mbYes, mbNo], 0, mbNo) = mrYes then
    List[Place] := Profile
  else
    Exit;
  Settings.ProfileList := List;
  SaveSettings;
  ShowProfiles(Name);
end;

procedure TCompressWindow.DeleteProfileClick(Sender: TObject);
begin
  var Place := ProfileCombo.ItemIndex;
  if (Place < 0) or (MessageDlg(Tr('프로필을 삭제하시겠습니까?') + #13#10 + ProfileCombo.Text, mtConfirmation, [mbYes, mbNo], 0, mbNo) <> mrYes) then
    Exit;
  var List := Settings.ProfileList;
  Delete(List, Place, 1);
  Settings.ProfileList := List;
  SaveSettings;
  ShowProfiles('');
end;

procedure TCompressWindow.AdvancedClick(Sender: TObject);
begin
  Settings.ShowAdvanced := not Settings.ShowAdvanced;
  ShowAdvanced;
end;

procedure TCompressWindow.ShowAdvanced;
begin
  var Shown := Settings.ShowAdvanced;
  AdvancedButton.IconName := if Shown then 'chevron-up' else 'chevron-down';
  VolumeLabel.Visible := Shown;
  VolumeCombo.Visible := Shown;
  RecoveryLabel.Visible := Shown;
  RecoveryCombo.Visible := Shown;
  ExcludeLabel.Visible := Shown;
  ExcludeEdit.Visible := Shown;
  CommentLabel.Visible := Shown;
  CommentMemo.Visible := Shown;
  CommentButton.Visible := Shown;
  TestCheck.Visible := Shown;
  DeleteCheck.Visible := Shown;
  EachCheck.Visible := Shown;
  ClientHeight := AdvancedButton.Top + AdvancedButton.Height + (if Shown then 182 else 12) + Footer.Height;
end;

procedure TCompressWindow.WindowDropFiles(Sender: TObject; const AFiles: TArray<string>; X, Y: Single);
begin
  AddPaths(AFiles);
end;

function TCompressWindow.Kind: TArchiveKind;
begin
  Result := TArchiveKind(Max(FormatCombo.ItemIndex, 0));
end;

function TCompressWindow.VolumeSize: Int64;
begin
  Result := if VolumeCombo.Enabled then VolumeOfText(VolumeCombo.Text) else 0;
end;

function TCompressWindow.Filter: TSourceFilter;
begin
  Result := ChosenFilter(ExcludeEdit.Text);
  Result.MailNames := MailCheck.Enabled and MailCheck.Checked;
end;

procedure TCompressWindow.AddPaths(const APaths: TArray<string>);
begin
  { there may be very many: neither searched nor copied for each }
  var Known := TDictionary<string, Boolean>.Create;
  var Paths := TList<string>.Create;
  try
    for var Path in FPaths + APaths do
      if Known.TryAdd(Path.ToLower, True) then
        Paths.Add(Path);
    FPaths := Paths.ToArray;
  finally
    Paths.Free;
    Known.Free;
  end;
  ShowFiles;
end;

procedure TCompressWindow.ShowFiles;
begin
  List.BeginUpdate;
  List.Items.BeginUpdate;
  try
    List.ClearItems;
    for var Given in FPaths do
    begin
      var Path := ExpandFileName(Given);
      var Folder := DirectoryExists(Path);
      var Item := List.AddItem(ExtractFileName(ExcludeTrailingPathDelimiter(Path)));
      Item.ImageIndex := DiskIconIndex(Path);
      Item.SubItems.Add(if Folder or not FileExists(Path) then '' else SizeText(TFile.GetSize(Path)));
      Item.SubItems.Add(ExtractFileDir(ExcludeTrailingPathDelimiter(Path)));
    end;
  finally
    List.Items.EndUpdate;
    List.EndUpdate;
  end;
  SuggestName;
  ListSelect(nil);
  StartButton.Enabled := FPaths <> nil;
  ShowTotal;
end;

procedure TCompressWindow.ShowTotal;
begin
  { a folder may hold very many files: their sizes are added up behind the window }
  var Paths := FPaths;
  TotalLabel.Caption := Tr('압축할 파일 크기: ...');
  var Total: Int64 := 0;
  var LeftOut := 0;
  var Filter := ChosenFilter(ExcludeEdit.Text);
  Inc(FCounting);
  var Counting := FCounting;
  RunInBackground(
    procedure(AToken: ICancellationToken)
    begin
      var State := TJobState.Create;
      try
        State.Stopped := function: Boolean
          begin
            Result := AToken.IsCancelled or (Counting <> FCounting);
          end;
        Total := TotalSize(CollectSources(Paths, '', Filter, True, True, LeftOut, State));
      finally
        State.Free;
      end;
    end,
    procedure
    begin
      { the list has changed meanwhile: another count is on its way }
      if (Counting = FCounting) and (Paths = FPaths) and (string.Join(';', Filter.Masks) = ExcludeEdit.Text) then
        TotalLabel.Caption := Tr('압축할 파일 크기: ') + SizeText(Total) +
          (if LeftOut > 0 then Format(Tr(' (제외 %s개)'), [NumberText(LeftOut)]) else '');
    end,
    procedure(AProblem: Exception)
    begin
      if not (AProblem is EJobCancelled) then
        TotalLabel.Caption := AProblem.Message;
    end);
end;

procedure TCompressWindow.SuggestName;
begin
  if (NameEdit.Text <> '') and (NameEdit.Text <> FSuggestedName) then
    Exit;
  FSuggestedName := SuggestedArchiveName(FPaths, Kind);
  NameEdit.Text := FSuggestedName;
end;

procedure TCompressWindow.ListSelect(Sender: TObject);
begin
  RemoveButton.Enabled := List.SelectedCount > 0;
end;

procedure TCompressWindow.AddFilesClick(Sender: TObject);
begin
  var Dialog := TOpenDialog.Create(nil);
  try
    Dialog.Options := Dialog.Options + [ofAllowMultiSelect, ofFileMustExist];
    if Dialog.Execute then
      AddPaths(Dialog.Files.ToStringArray);
  finally
    Dialog.Free;
  end;
end;

procedure TCompressWindow.AddFolderClick(Sender: TObject);
begin
  if SelectDir(Tr('폴더 추가'), '', var Folder) then
    AddPaths([Folder]);
end;

procedure TCompressWindow.RemoveClick(Sender: TObject);
begin
  var Selected := List.SelectedIndices;
  for var I := High(FPaths) downto 0 do
    if TArray.IndexOf<Integer>(Selected, I) >= 0 then
      Delete(FPaths, I, 1);
  ShowFiles;
end;

procedure TCompressWindow.BrowseClick(Sender: TObject);
begin
  var Dialog := TSaveDialog.Create(nil);
  try
    var Info := KindInfo(Kind);
    Dialog.Filter := Format(Tr('%s (*%s)|*%s|모든 파일 (*.*)|*.*'), [Info.Caption, Info.Extension, Info.Extension]);
    Dialog.DefaultExt := Copy(Info.Extension, 2, MaxInt);
    Dialog.FileName := NameEdit.Text;
    { asked when the work starts }
    Dialog.Options := Dialog.Options - [ofOverwritePrompt];
    if Dialog.Execute then
      NameEdit.Text := Dialog.FileName;
  finally
    Dialog.Free;
  end;
end;

procedure TCompressWindow.FormatChange(Sender: TObject);
begin
  var Info := KindInfo(Kind);
  PasswordButton.Enabled := Info.Password;
  LevelCombo.Enabled := Info.Level;
  CommentMemo.Enabled := Info.Comment;
  CommentButton.Enabled := Info.Comment;
  VolumeCombo.Enabled := Kind <> akExe;
  { a program itself; and a .gz has the name outside }
  MailCheck.Enabled := (Kind <> akExe) and not Info.Single;
  PasswordState.Caption := if Info.Password and (FPassword <> '') then 'AES-256' else '';
  if (NameEdit.Text = '') or (NameEdit.Text = FSuggestedName) then
    SuggestName
  else if IsArchiveName(NameEdit.Text) or NameEdit.Text.ToLower.EndsWith('.exe') then
    NameEdit.Text := ExtractFilePath(NameEdit.Text) + ArchiveStem(NameEdit.Text) + Info.Extension;
end;

procedure TCompressWindow.PasswordClick(Sender: TObject);
begin
  if SetPassword(FPassword, Kind = ak7z) then
    FormatChange(nil);
end;

procedure TCompressWindow.ExcludeExit(Sender: TObject);
begin
  ShowTotal;
end;

procedure TCompressWindow.CommentClick(Sender: TObject);
begin
  var Text := '';
  if LoadComment(Text) then
    CommentMemo.Text := Text;
end;

procedure TCompressWindow.EachClick(Sender: TObject);
begin
  NameEdit.Enabled := not EachCheck.Checked;
  BrowseButton.Enabled := not EachCheck.Checked;
end;

procedure TCompressWindow.StartClick(Sender: TObject);
begin
  if DeleteCheck.Checked and Settings.UseRecycleBin and not CanRecycle(FPaths) and
    (MessageDlg(Tr('휴지통이 없는 위치입니다. 압축한 뒤 원본 파일을 완전히 삭제하시겠습니까?'), mtWarning, [mbYes, mbNo], 0, mbNo) <> mrYes) then
    Exit;
  if DeleteCheck.Checked and not Settings.DeleteSources and not ConfirmRisks([rkDeleteSources]) then
    Exit;
  Settings.Format := Ord(Kind);
  Settings.Level := Levels[LevelCombo.ItemIndex].Level;
  Settings.TestAfter := TestCheck.Checked;
  Settings.DeleteSources := DeleteCheck.Checked;
  Settings.Excludes := ExcludeEdit.Text;
  Settings.MailNames := MailCheck.Checked;
  Settings.ScanSecrets := SecretsCheck.Checked;
  SaveSettings;

  var Groups: TArray<TArray<string>> := nil;
  if EachCheck.Checked then
    for var Path in ChosenPaths(FPaths, ChosenFilter(ExcludeEdit.Text)) do
    begin
      var Group: TArray<string> := [Path];
      Insert(Group, Groups, Length(Groups));
    end
  else
    Insert(FPaths, Groups, 0);

  for var Group in Groups do
  begin
    var FileName := if EachCheck.Checked then SuggestedArchiveName(Group, Kind) else ExpandFileName(NameEdit.Text);
    if ExtractFileExt(FileName) = '' then
      FileName := FileName + KindInfo(Kind).Extension;
    var Options := StandardOptions(FileName);
    Options.Kind := Kind;
    Options.VolumeSize := VolumeSize;
    Options.TestAfter := TestCheck.Checked;
    Options.DeleteSources := DeleteCheck.Checked;
    Options.Recovery := RecoveryChoice(RecoveryCombo);
    if KindInfo(Kind).Password then
      Options.Password := FPassword;
    if KindInfo(Kind).Comment then
      { the text of a memo ends with a line break }
      Options.Comment := CommentMemo.Text.TrimRight;
    if not ConfirmReplacing(Options) then
      Exit;
    { before anything is written: who stops here has no archive to throw away }
    if SecretsCheck.Checked and not ConfirmSecrets(Group, Filter) then
      Exit;
    var Outcome := MakeArchive(Options, Group, Filter, Default(TJobOptions));
    if Outcome = joCancelled then
      Exit;
    var Made := if FileExists(FileName) then FileName else FileName + '.001';
    if FileExists(Made) then
      FCreated := Made
    else
      Exit;
  end;
  ModalResult := 1;
end;

end.
