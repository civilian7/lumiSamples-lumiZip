unit OptionsForm;

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  Vcl.Forms,
  Vcl.Panel,
  Vcl.Labels,
  Vcl.Edit,
  Vcl.ComboBox,
  Vcl.ListBox,
  Vcl.ListView,
  Vcl.CheckControls,
  Vcl.Samples.Spin,
  Vcl.Buttons,
  LumiZip.DialogForms;
{$ENDREGION}

type
  TOptionsWindow = class(TDialogForm)
  published
    PageList: TListBox;
    GeneralPage: TPanel;
    LanguageTitle: TLabel;
    LanguageLabel: TLabel;
    LanguageCombo: TComboBox;
    OnTopCheck: TCheckBox;
    FullPathCheck: TCheckBox;
    RecentCheck: TCheckBox;
    UpdateCheck: TCheckBox;
    ClearRecentButton: TButton;
    StartTitle: TLabel;
    PictureLabel: TLabel;
    PictureCombo: TComboBox;
    LogoLabel: TLabel;
    LogoEdit: TEdit;
    LogoButton: TButton;
    AssociationPage: TPanel;
    AssociationList: TListView;
    AllButton: TButton;
    NoneButton: TButton;
    DefaultsButton: TButton;
    ExplorerPage: TPanel;
    ExplorerCheck: TCheckBox;
    CascadeCheck: TCheckBox;
    VerbList: TListView;
    StoreLabel: TLabel;
    StoreEdit: TEdit;
    StoreButton: TButton;
    ExtractPage: TPanel;
    ConflictLabel: TLabel;
    ConflictCombo: TComboBox;
    SameCheck: TCheckBox;
    OwnFolderCheck: TCheckBox;
    ComposeCheck: TCheckBox;
    AfterTitle: TLabel;
    OpenFolderCheck: TCheckBox;
    DeleteArchiveCheck: TCheckBox;
    CloseProgramCheck: TCheckBox;
    CompressPage: TPanel;
    FormatLabel: TLabel;
    FormatCombo: TComboBox;
    StoreCheck: TCheckBox;
    Utf8Check: TCheckBox;
    TestAfterCheck: TCheckBox;
    ThreadsLabel: TLabel;
    ThreadsEdit: TSpinEdit;
    ExcludePage: TPanel;
    ExcludeTitle: TLabel;
    ExcludeList: TListView;
    ExcludeEdit: TEdit;
    ExcludeCombo: TComboBox;
    ExcludeAddButton: TButton;
    ExcludeGitButton: TButton;
    ExcludeDeleteButton: TButton;
    SkipLinksCheck: TCheckBox;
    GitIgnoreCheck: TCheckBox;
    GitHistoryCheck: TCheckBox;
    ColorPage: TPanel;
    SchemeLabel: TLabel;
    SchemeCombo: TComboBox;
    SecurityPage: TPanel;
    ZoneCheck: TCheckBox;
    ScanCheck: TCheckBox;
    PasswordsButton: TButton;
    AdvancedPage: TPanel;
    RecycleCheck: TCheckBox;
    TempLabel: TLabel;
    TempEdit: TEdit;
    TempButton: TButton;
    OkButton: TButton;
    CancelButton: TButton;
    procedure WindowShow(Sender: TObject);
    procedure PageSelect(Sender: TObject; AIndex: Integer);
    procedure ClearRecentClick(Sender: TObject);
    procedure PictureChange(Sender: TObject);
    procedure LogoClick(Sender: TObject);
    procedure AllClick(Sender: TObject);
    procedure NoneClick(Sender: TObject);
    procedure DefaultsClick(Sender: TObject);
    procedure PasswordsClick(Sender: TObject);
    procedure TempClick(Sender: TObject);
    procedure StoreClick(Sender: TObject);
    procedure ExplorerClick(Sender: TObject);
    procedure ExcludeSelect(Sender: TObject);
    procedure ExcludeAddClick(Sender: TObject);
    procedure ExcludeGitClick(Sender: TObject);
    procedure ExcludeDeleteClick(Sender: TObject);
    procedure OkClick(Sender: TObject);
  private
    FClearRecent: Boolean;
    { chosen now: it is read again, even from the same file }
    FNewLogo: Boolean;
    FExplorerMenu: Boolean;
    { masks; '/' at the end: folders only }
    FExcludes: TArray<string>;
    procedure AddExcludes(const AMasks: TArray<string>);
    procedure ShowExcludes;
    { the logo is kept, or none is wanted }
    function TakeLogo: Boolean;
    function Pages: TArray<TPanel>;
  end;

{ True: something may have changed }
function EditOptions: Boolean;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.StrUtils,
  System.UITypes,
  Vcl.Dialogs,
  Vcl.SelectDirectory,
  LumiZip.Types,
  LumiZip.Engine,
  LumiZip.Settings,
  LumiZip.Shell,
  LumiZip.StartView,
  PasswordListForm;
{$ENDREGION}

const
  { of LanguageCombo }
  Languages: TArray<string> = ['', 'ko', 'en'];

{$R *.form}

function EditOptions: Boolean;
begin
  var Window := TOptionsWindow.Create(nil);
  try
    Result := Window.ShowModal = 1;
  finally
    Window.Free;
  end;
end;

function TOptionsWindow.Pages: TArray<TPanel>;
begin
  Result := [GeneralPage, AssociationPage, ExplorerPage, ExtractPage,
    CompressPage, ExcludePage, ColorPage, SecurityPage, AdvancedPage];
end;

procedure TOptionsWindow.WindowShow(Sender: TObject);
begin
  PageList.SelectedIndex := 0;
  LanguageCombo.ItemIndex := Max(0, IndexText(Settings.Language, Languages));
  OnTopCheck.Checked := Settings.AlwaysOnTop;
  FullPathCheck.Checked := Settings.FullPathInTitle;
  RecentCheck.Checked := Settings.KeepRecent;
  UpdateCheck.Checked := Settings.CheckUpdates;
  PictureCombo.ItemIndex := EnsureRange(Settings.StartPicture, 0, PictureCombo.Items.Count - 1);
  LogoEdit.Text := Settings.StartPictureFile;
  PictureChange(nil);

  AssociationList.HeaderSort := False;
  for var Extension in AssociableExtensions do
  begin
    var Item := AssociationList.AddItem(Extension);
    Item.SubItems.Add(FileTypeName('file' + Extension, False));
    Item.Checked := IsAssociated(Extension);
  end;
  if IsPackaged then
  begin
    { the Store updates the program, and only Windows' own page changes what opens a file }
    UpdateCheck.Enabled := False;
    UpdateCheck.Checked := False;
    UpdateCheck.Caption := Tr('업데이트 자동 확인 (Microsoft Store가 업데이트합니다)');
    AssociationList.ShowCheckBoxes := False;
    AllButton.Visible := False;
    NoneButton.Visible := False;
    DefaultsButton.Visible := True;
  end;

  FExplorerMenu := IsInExplorerMenu;
  ExplorerCheck.Checked := FExplorerMenu;
  VerbList.HeaderSort := False;
  for var Verb in ShellVerbs do
  begin
    var Item := VerbList.AddItem(Tr(Verb.Caption));
    Item.SubItems.Add(Tr(Verb.Place));
    Item.Checked := not IsVerbHidden(Settings.MenuHidden, Verb.Code);
  end;
  CascadeCheck.Checked := Settings.MenuCascade;
  if IsPackaged then
  begin
    { the menu of Windows 11 always has them so }
    CascadeCheck.Visible := False;
    VerbList.SetBounds(VerbList.Left, CascadeCheck.Top, VerbList.Width, VerbList.Top + VerbList.Height - CascadeCheck.Top);
  end;
  ExplorerClick(nil);
  StoreEdit.Text := Settings.StoreFolder;

  ConflictCombo.ItemIndex := EnsureRange(Settings.ConflictAction, 0, ConflictCombo.Items.Count - 1);
  SameCheck.Checked := Settings.SkipSameFiles;
  OwnFolderCheck.Checked := Settings.ExtractToOwnFolder;
  ComposeCheck.Checked := Settings.ComposeNames;
  OpenFolderCheck.Checked := Settings.ExtractOpenFolder;
  DeleteArchiveCheck.Checked := Settings.ExtractDeleteArchive;
  CloseProgramCheck.Checked := Settings.ExtractCloseProgram;

  for var Kind := Low(TArchiveKind) to High(TArchiveKind) do
    FormatCombo.Items.Add(KindInfo(Kind).Caption);
  FormatCombo.ItemIndex := EnsureRange(Settings.Format, 0, FormatCombo.Items.Count - 1);
  StoreCheck.Checked := Settings.StoreCompressed;
  Utf8Check.Checked := Settings.Utf8Names;
  TestAfterCheck.Checked := Settings.TestAfter;
  ThreadsEdit.Value := Settings.Threads;

  ExcludeList.HeaderSort := False;
  ExcludeCombo.ItemIndex := 0;
  AddExcludes(Settings.Excludes.Split([';']));
  SkipLinksCheck.Checked := Settings.SkipLinks;
  GitIgnoreCheck.Checked := Settings.UseGitIgnore;
  GitHistoryCheck.Checked := Settings.SkipGitHistory;

  SchemeCombo.ItemIndex := EnsureRange(Settings.ColorScheme, 0, SchemeCombo.Items.Count - 1);
  ZoneCheck.Checked := Settings.CopyZone;
  ScanCheck.Checked := Settings.ScanBeforeExtract;
  RecycleCheck.Checked := Settings.UseRecycleBin;
  TempEdit.Text := Settings.TempFolder;
end;

procedure TOptionsWindow.PageSelect(Sender: TObject; AIndex: Integer);
begin
  var Panels := Pages;
  for var I := 0 to High(Panels) do
    Panels[I].Visible := I = PageList.SelectedIndex;
end;

procedure TOptionsWindow.AddExcludes(const AMasks: TArray<string>);
begin
  for var Given in AMasks do
  begin
    var Mask := Given.Trim.Replace('\', '/');
    if (Mask.Trim(['/']) <> '') and not MatchText(Mask, FExcludes) then
      FExcludes := FExcludes + [Mask];
  end;
  ShowExcludes;
end;

procedure TOptionsWindow.ShowExcludes;
begin
  ExcludeList.BeginUpdate;
  try
    ExcludeList.ClearItems;
    for var Mask in FExcludes do
      ExcludeList.AddItem(Mask.TrimRight(['/'])).SubItems.Add(
        if Mask.EndsWith('/') then Tr('폴더') else Tr('파일과 폴더'));
  finally
    ExcludeList.EndUpdate;
  end;
  ExcludeSelect(nil);
end;

procedure TOptionsWindow.ExcludeSelect(Sender: TObject);
begin
  ExcludeDeleteButton.Enabled := ExcludeList.SelectedIndex >= 0;
end;

procedure TOptionsWindow.ExcludeAddClick(Sender: TObject);
begin
  var Masks := ExcludeEdit.Text.Split([';']);
  if ExcludeCombo.ItemIndex = 1 then
    for var I := 0 to High(Masks) do
      Masks[I] := Masks[I].Trim.TrimRight(['/', '\']) + '/';
  AddExcludes(Masks);
  ExcludeEdit.Text := '';
end;

procedure TOptionsWindow.ExcludeGitClick(Sender: TObject);
begin
  { .git is a file in a submodule }
  AddExcludes(['.git', '.gitignore', '.gitattributes', '.gitmodules']);
end;

procedure TOptionsWindow.ExcludeDeleteClick(Sender: TObject);
begin
  if ExcludeList.SelectedIndex < 0 then
    Exit;
  Delete(FExcludes, ExcludeList.SelectedIndex, 1);
  ShowExcludes;
end;

procedure TOptionsWindow.ClearRecentClick(Sender: TObject);
begin
  FClearRecent := True;
  ClearRecentButton.Enabled := False;
end;

procedure TOptionsWindow.PictureChange(Sender: TObject);
begin
  var Own := PictureCombo.ItemIndex = Ord(spLogo);
  LogoLabel.Enabled := Own;
  LogoEdit.Enabled := Own;
  LogoButton.Enabled := Own;
end;

procedure TOptionsWindow.LogoClick(Sender: TObject);
begin
  var Dialog := TOpenDialog.Create(nil);
  try
    Dialog.Filter := Tr(LogoFilter);
    if not Dialog.Execute then
      Exit;
    LogoEdit.Text := Dialog.FileName;
    FNewLogo := True;
  finally
    Dialog.Free;
  end;
end;

function TOptionsWindow.TakeLogo: Boolean;
begin
  var Name := LogoEdit.Text.Trim(['"', ' ']);
  if (PictureCombo.ItemIndex <> Ord(spLogo)) or
    (not FNewLogo and SameText(Name, Settings.StartPictureFile) and FileExists(LogoFile)) then
    Exit(True);
  Result := (Name <> '') and KeepLogo(Name);
  if Result then
    Settings.StartPictureFile := Name
  else
  begin
    PageList.SelectedIndex := 0;
    PageSelect(nil, 0);
    MessageDlg(if Name = '' then Tr('로고로 쓸 그림 파일을 고르세요.')
      else Tr(LogoUnreadable) + Name, mtWarning, [mbOK], 0);
  end;
end;

procedure TOptionsWindow.AllClick(Sender: TObject);
begin
  AssociationList.CheckAll(True);
end;

procedure TOptionsWindow.NoneClick(Sender: TObject);
begin
  AssociationList.CheckAll(False);
end;

procedure TOptionsWindow.DefaultsClick(Sender: TObject);
begin
  OpenDefaultPrograms;
end;

procedure TOptionsWindow.PasswordsClick(Sender: TObject);
begin
  ManagePasswords;
end;

procedure TOptionsWindow.TempClick(Sender: TObject);
begin
  if SelectDir(Tr('임시 폴더'), TempEdit.Text, var Folder) then
    TempEdit.Text := Folder;
end;

procedure TOptionsWindow.StoreClick(Sender: TObject);
begin
  if SelectDir(Tr('폴더 보관 위치'), StoreEdit.Text, var Folder) then
    StoreEdit.Text := Folder;
end;

procedure TOptionsWindow.ExplorerClick(Sender: TObject);
begin
  CascadeCheck.Enabled := ExplorerCheck.Checked;
  VerbList.Enabled := ExplorerCheck.Checked;
end;

procedure TOptionsWindow.OkClick(Sender: TObject);
begin
  var Risks: TRisks := [];
  if DeleteArchiveCheck.Checked and not Settings.ExtractDeleteArchive then
    Include(Risks, rkDeleteArchive);
  if (ConflictCombo.ItemIndex = Ord(caOverwrite)) and (Settings.ConflictAction <> Ord(caOverwrite)) then
    Include(Risks, rkOverwrite);
  if (ConflictCombo.ItemIndex = Ord(caNewer)) and (Settings.ConflictAction <> Ord(caNewer)) then
    Include(Risks, rkNewer);
  if not RecycleCheck.Checked and Settings.UseRecycleBin then
    Include(Risks, rkNoRecycleBin);
  if not ConfirmRisks(Risks) or not TakeLogo then
    Exit;
  { Enter in the box closes the window: what was typed counts }
  ExcludeAddClick(nil);
  Settings.AlwaysOnTop := OnTopCheck.Checked;
  Settings.FullPathInTitle := FullPathCheck.Checked;
  Settings.KeepRecent := RecentCheck.Checked;
  if not IsPackaged then
    Settings.CheckUpdates := UpdateCheck.Checked;
  Settings.StartPicture := PictureCombo.ItemIndex;
  if FClearRecent or not RecentCheck.Checked then
    Settings.RecentFiles := '';
  Settings.ConflictAction := ConflictCombo.ItemIndex;
  Settings.SkipSameFiles := SameCheck.Checked;
  Settings.ExtractToOwnFolder := OwnFolderCheck.Checked;
  Settings.ComposeNames := ComposeCheck.Checked;
  Settings.ExtractOpenFolder := OpenFolderCheck.Checked;
  Settings.ExtractDeleteArchive := DeleteArchiveCheck.Checked;
  Settings.ExtractCloseProgram := CloseProgramCheck.Checked;
  Settings.Format := FormatCombo.ItemIndex;
  Settings.StoreCompressed := StoreCheck.Checked;
  Settings.Utf8Names := Utf8Check.Checked;
  Settings.TestAfter := TestAfterCheck.Checked;
  Settings.Excludes := string.Join(';', FExcludes);
  Settings.SkipLinks := SkipLinksCheck.Checked;
  Settings.UseGitIgnore := GitIgnoreCheck.Checked;
  Settings.SkipGitHistory := GitHistoryCheck.Checked;
  Settings.Threads := Round(ThreadsEdit.Value);
  Settings.ColorScheme := SchemeCombo.ItemIndex;
  Settings.CopyZone := ZoneCheck.Checked;
  Settings.ScanBeforeExtract := ScanCheck.Checked;
  Settings.UseRecycleBin := RecycleCheck.Checked;
  Settings.TempFolder := TempEdit.Text;
  Settings.StoreFolder := StoreEdit.Text;
  { the main window changes to it (ApplySettings), and the menu with it }
  Settings.Language := Languages[LanguageCombo.ItemIndex];
  var Hidden := ';';
  for var I := 0 to High(ShellVerbs) do
    if not VerbList.Items[I].Checked then
      Hidden := Hidden + ShellVerbs[I].Code + ';';
  Settings.MenuHidden := if Hidden = ';' then '' else Hidden;
  Settings.MenuCascade := CascadeCheck.Checked;
  SaveSettings;

  for var Item in AssociationList.Items do
    Associate(Item.Caption, Item.Checked);
  SetMenuOptions(Settings.Language, Settings.MenuHidden, Settings.MenuCascade);
  if ExplorerCheck.Checked <> FExplorerMenu then
    SetExplorerMenu(ExplorerCheck.Checked)
  else
    RenewExplorerMenu;
  ModalResult := 1;
end;

end.
