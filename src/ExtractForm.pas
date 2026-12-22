unit ExtractForm;

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  Vcl.Forms,
  Vcl.Labels,
  Vcl.Edit,
  Vcl.ComboBox,
  Vcl.CheckControls,
  Vcl.Panel,
  Vcl.Buttons,
  LumiZip.Operations,
  LumiZip.DialogForms;
{$ENDREGION}

type
  TExtractWindow = class(TDialogForm)
  published
    FolderLabel: TLabel;
    FolderEdit: TEdit;
    BrowseButton: TButton;
    FilesTitle: TLabel;
    AllRadio: TRadioButton;
    SelectedRadio: TRadioButton;
    OwnFolderCheck: TCheckBox;
    ConflictLabel: TLabel;
    ConflictCombo: TComboBox;
    AfterTitle: TLabel;
    OpenCheck: TCheckBox;
    DeleteCheck: TCheckBox;
    CloseCheck: TCheckBox;
    OkButton: TButton;
    CancelButton: TButton;
    procedure WindowShow(Sender: TObject);
    procedure BrowseClick(Sender: TObject);
    procedure OkClick(Sender: TObject);
  private
    FRequest: TExtractRequest;
  end;

{ asks where to, and extracts. ARequest.Paths: the selection the user may take instead of all files.
  True: extracted, and the program is to close then }
function ExtractWithDialog(const ARequest: TExtractRequest): Boolean;

implementation

{$REGION 'uses'}
uses
  System.Math,
  Vcl.Dialogs,
  Vcl.SelectDirectory,
  LumiZip.Types,
  LumiZip.Settings,
  LumiZip.Shell,
  ProgressForm;
{$ENDREGION}

{$R *.form}

function ExtractWithDialog(const ARequest: TExtractRequest): Boolean;
begin
  var Window := TExtractWindow.Create(nil);
  try
    Window.FRequest := ARequest;
    if Window.ShowModal <> 1 then
      Exit(False);
    var Request := Window.FRequest;
    Result := ExtractArchive(Request, Default(TJobOptions), var Folder) = joDone;
    if not Result then
      Exit;
    if Settings.ExtractOpenFolder then
      OpenWithShell(Folder);
    Result := Settings.ExtractCloseProgram;
  finally
    Window.Free;
  end;
end;

procedure TExtractWindow.WindowShow(Sender: TObject);
begin
  FolderEdit.Text := FRequest.Folder;
  SelectedRadio.Enabled := FRequest.Paths <> nil;
  SelectedRadio.Checked := FRequest.Paths <> nil;
  AllRadio.Checked := FRequest.Paths = nil;
  OwnFolderCheck.Checked := Settings.ExtractToOwnFolder;
  ConflictCombo.ItemIndex := EnsureRange(Settings.ConflictAction, 0, ConflictCombo.Items.Count - 1);
  OpenCheck.Checked := Settings.ExtractOpenFolder;
  DeleteCheck.Checked := Settings.ExtractDeleteArchive;
  CloseCheck.Checked := Settings.ExtractCloseProgram;
end;

procedure TExtractWindow.BrowseClick(Sender: TObject);
begin
  if SCSelectDir('압축 풀 폴더 선택', FolderEdit.Text, var Folder) then
    FolderEdit.Text := Folder;
end;

procedure TExtractWindow.OkClick(Sender: TObject);
begin
  if FolderEdit.Text.Trim = '' then
  begin
    MessageDlg('대상 폴더를 입력하세요.', mtWarning, [mbOK], 0);
    Exit;
  end;
  Settings.ExtractToOwnFolder := OwnFolderCheck.Checked;
  Settings.ConflictAction := ConflictCombo.ItemIndex;
  Settings.ExtractOpenFolder := OpenCheck.Checked;
  Settings.ExtractDeleteArchive := DeleteCheck.Checked;
  Settings.ExtractCloseProgram := CloseCheck.Checked;
  Settings.ExtractFolder := FolderEdit.Text;
  SaveSettings;

  FRequest.Folder := ExpandFileName(FolderEdit.Text);
  FRequest.Target := if OwnFolderCheck.Checked then etNameFolder else etFolder;
  FRequest.Conflict := TConflictAction(ConflictCombo.ItemIndex);
  FRequest.DeleteArchive := DeleteCheck.Checked;
  if AllRadio.Checked then
  begin
    FRequest.Paths := nil;
    FRequest.Base := '';
  end;
  ModalResult := 1;
end;

end.
