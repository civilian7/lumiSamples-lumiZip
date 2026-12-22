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
    OnTopCheck: TCheckBox;
    FullPathCheck: TCheckBox;
    RecentCheck: TCheckBox;
    UpdateCheck: TCheckBox;
    ClearRecentButton: TButton;
    AssociationPage: TPanel;
    AssociationList: TListView;
    AllButton: TButton;
    NoneButton: TButton;
    ExplorerPage: TPanel;
    ExplorerCheck: TCheckBox;
    VerbList: TListView;
    StoreLabel: TLabel;
    StoreEdit: TEdit;
    StoreButton: TButton;
    ExtractPage: TPanel;
    ConflictLabel: TLabel;
    ConflictCombo: TComboBox;
    OwnFolderCheck: TCheckBox;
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
    ExcludeLabel: TLabel;
    ExcludeEdit: TEdit;
    ThreadsLabel: TLabel;
    ThreadsEdit: TSpinEdit;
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
    procedure AllClick(Sender: TObject);
    procedure NoneClick(Sender: TObject);
    procedure PasswordsClick(Sender: TObject);
    procedure TempClick(Sender: TObject);
    procedure StoreClick(Sender: TObject);
    procedure OkClick(Sender: TObject);
  private
    FClearRecent: Boolean;
    FExplorerMenu: Boolean;
    function Pages: TArray<TPanel>;
  end;

{ True: something may have changed }
function EditOptions: Boolean;

implementation

{$REGION 'uses'}
uses
  System.Math,
  System.StrUtils,
  Vcl.SelectDirectory,
  LumiZip.Engine,
  LumiZip.Settings,
  LumiZip.Shell,
  PasswordListForm;
{$ENDREGION}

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
    CompressPage, ColorPage, SecurityPage, AdvancedPage];
end;

procedure TOptionsWindow.WindowShow(Sender: TObject);
begin
  PageList.SelectedIndex := 0;
  OnTopCheck.Checked := Settings.AlwaysOnTop;
  FullPathCheck.Checked := Settings.FullPathInTitle;
  RecentCheck.Checked := Settings.KeepRecent;
  UpdateCheck.Checked := Settings.CheckUpdates;

  AssociationList.HeaderSort := False;
  for var Extension in ArchiveExtensions do
    { programs and parts of split archives are not ours to take }
    if not MatchText(Extension, ['.exe', '.001', '.z01', '.jar', '.apk', '.xpi']) then
    begin
      var Item := AssociationList.AddItem(Extension);
      Item.SubItems.Add(FileTypeName('file' + Extension, False));
      Item.Checked := IsAssociated(Extension);
    end;

  FExplorerMenu := IsInExplorerMenu;
  ExplorerCheck.Checked := FExplorerMenu;
  VerbList.HeaderSort := False;
  for var Verb in ShellVerbs do
    VerbList.AddItem(Verb.Caption).SubItems.Add(if Verb.ForArchives then '압축 파일' else '파일, 폴더');
  VerbList.AddItem(StoreCaption).SubItems.Add('폴더');
  StoreEdit.Text := Settings.StoreFolder;

  ConflictCombo.ItemIndex := EnsureRange(Settings.ConflictAction, 0, ConflictCombo.Items.Count - 1);
  OwnFolderCheck.Checked := Settings.ExtractToOwnFolder;
  OpenFolderCheck.Checked := Settings.ExtractOpenFolder;
  DeleteArchiveCheck.Checked := Settings.ExtractDeleteArchive;
  CloseProgramCheck.Checked := Settings.ExtractCloseProgram;

  for var Kind := Low(TArchiveKind) to High(TArchiveKind) do
    FormatCombo.Items.Add(KindInfo(Kind).Caption);
  FormatCombo.ItemIndex := EnsureRange(Settings.Format, 0, FormatCombo.Items.Count - 1);
  StoreCheck.Checked := Settings.StoreCompressed;
  Utf8Check.Checked := Settings.Utf8Names;
  TestAfterCheck.Checked := Settings.TestAfter;
  ExcludeEdit.Text := Settings.Excludes;
  ThreadsEdit.Value := Settings.Threads;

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

procedure TOptionsWindow.ClearRecentClick(Sender: TObject);
begin
  FClearRecent := True;
  ClearRecentButton.Enabled := False;
end;

procedure TOptionsWindow.AllClick(Sender: TObject);
begin
  AssociationList.CheckAll(True);
end;

procedure TOptionsWindow.NoneClick(Sender: TObject);
begin
  AssociationList.CheckAll(False);
end;

procedure TOptionsWindow.PasswordsClick(Sender: TObject);
begin
  ManagePasswords;
end;

procedure TOptionsWindow.TempClick(Sender: TObject);
begin
  if SCSelectDir('임시 폴더', TempEdit.Text, var Folder) then
    TempEdit.Text := Folder;
end;

procedure TOptionsWindow.StoreClick(Sender: TObject);
begin
  if SCSelectDir('폴더 보관 위치', StoreEdit.Text, var Folder) then
    StoreEdit.Text := Folder;
end;

procedure TOptionsWindow.OkClick(Sender: TObject);
begin
  Settings.AlwaysOnTop := OnTopCheck.Checked;
  Settings.FullPathInTitle := FullPathCheck.Checked;
  Settings.KeepRecent := RecentCheck.Checked;
  Settings.CheckUpdates := UpdateCheck.Checked;
  if FClearRecent or not RecentCheck.Checked then
    Settings.RecentFiles := '';
  Settings.ConflictAction := ConflictCombo.ItemIndex;
  Settings.ExtractToOwnFolder := OwnFolderCheck.Checked;
  Settings.ExtractOpenFolder := OpenFolderCheck.Checked;
  Settings.ExtractDeleteArchive := DeleteArchiveCheck.Checked;
  Settings.ExtractCloseProgram := CloseProgramCheck.Checked;
  Settings.Format := FormatCombo.ItemIndex;
  Settings.StoreCompressed := StoreCheck.Checked;
  Settings.Utf8Names := Utf8Check.Checked;
  Settings.TestAfter := TestAfterCheck.Checked;
  Settings.Excludes := ExcludeEdit.Text;
  Settings.Threads := Round(ThreadsEdit.Value);
  Settings.ColorScheme := SchemeCombo.ItemIndex;
  Settings.CopyZone := ZoneCheck.Checked;
  Settings.ScanBeforeExtract := ScanCheck.Checked;
  Settings.UseRecycleBin := RecycleCheck.Checked;
  Settings.TempFolder := TempEdit.Text;
  Settings.StoreFolder := StoreEdit.Text;
  SaveSettings;

  for var Item in AssociationList.Items do
    Associate(Item.Caption, Item.Checked);
  if ExplorerCheck.Checked <> FExplorerMenu then
    SetExplorerMenu(ExplorerCheck.Checked);
  ModalResult := 1;
end;

end.
