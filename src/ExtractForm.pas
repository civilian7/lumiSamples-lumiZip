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
    RestoreCheck: TCheckBox;
    OkButton: TButton;
    CancelButton: TButton;
    procedure WindowShow(Sender: TObject);
    procedure BrowseClick(Sender: TObject);
    procedure RadioClick(Sender: TObject);
    procedure OkClick(Sender: TObject);
  private
    FRequest: TExtractRequest;
    { several: with FRequest for each of them }
    FNames: TArray<string>;
  end;

{ asks where to, and extracts. ARequest.Paths: the selection the user may take instead of all files.
  True: extracted, and the program is to close then }
function ExtractWithDialog(const ARequest: TExtractRequest): Boolean; overload;
{ asks once for all of them }
function ExtractWithDialog(const ANames: TArray<string>; const ARequest: TExtractRequest): Boolean; overload;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  Vcl.Dialogs,
  Vcl.SelectDirectory,
  System.UITypes,
  LumiZip.Types,
  LumiZip.Engine,
  LumiZip.Files,
  LumiZip.Settings,
  LumiZip.Shell,
  ProgressForm;
{$ENDREGION}

{$R *.form}

function ExtractWithDialog(const ARequest: TExtractRequest): Boolean;
begin
  Result := ExtractWithDialog([ARequest.ArchiveName], ARequest);
end;

function ExtractWithDialog(const ANames: TArray<string>; const ARequest: TExtractRequest): Boolean;
begin
  var Window := TExtractWindow.Create(nil);
  try
    Window.FRequest := ARequest;
    Window.FNames := ANames;
    if Window.ShowModal <> 1 then
      Exit(False);
    var Request := Window.FRequest;
    var Folder := '';
    Result := (if Length(ANames) > 1 then ExtractArchives(ANames, Request, Default(TJobOptions), Folder)
      else ExtractArchive(Request, Default(TJobOptions), Folder)) = joDone;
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
  if Length(FNames) > 1 then
    Caption := Format(Tr('압축 파일 %s개 풀기'), [NumberText(Length(FNames))]);
  FolderEdit.Text := if FRequest.Folder = '' then ExtractFileDir(FNames[0]) else FRequest.Folder;
  SelectedRadio.Enabled := FRequest.Paths <> nil;
  SelectedRadio.Checked := FRequest.Paths <> nil;
  AllRadio.Checked := FRequest.Paths = nil;
  OwnFolderCheck.Checked := Settings.ExtractToOwnFolder;
  ConflictCombo.ItemIndex := EnsureRange(Settings.ConflictAction, 0, ConflictCombo.Items.Count - 1);
  OpenCheck.Checked := Settings.ExtractOpenFolder;
  DeleteCheck.Checked := Settings.ExtractDeleteArchive;
  CloseCheck.Checked := Settings.ExtractCloseProgram;
  RestoreCheck.Checked := Settings.RestoreNames or FRequest.RestoreNames;
  RadioClick(nil);
end;

procedure TExtractWindow.RadioClick(Sender: TObject);
begin
  { the archive has more than was chosen }
  DeleteCheck.Enabled := AllRadio.Checked;
end;

procedure TExtractWindow.BrowseClick(Sender: TObject);
begin
  if SelectDir(Tr('압축 풀 폴더 선택'), FolderEdit.Text, var Folder) then
    FolderEdit.Text := Folder;
end;

procedure TExtractWindow.OkClick(Sender: TObject);
begin
  if FolderEdit.Text.Trim = '' then
  begin
    MessageDlg(Tr('대상 폴더를 입력하세요.'), mtWarning, [mbOK], 0);
    Exit;
  end;
  var DeleteArchive := DeleteCheck.Checked and AllRadio.Checked;
  if DeleteArchive and Settings.UseRecycleBin and not CanRecycle(FNames) and
    (MessageDlg(Tr('휴지통이 없는 위치입니다. 압축을 푼 뒤 압축 파일을 완전히 삭제하시겠습니까?'), mtWarning, [mbYes, mbNo], 0, mbNo) <> mrYes) then
    Exit;
  var Risks: TRisks := [];
  if DeleteCheck.Checked and not Settings.ExtractDeleteArchive then
    Include(Risks, rkDeleteArchive);
  if (ConflictCombo.ItemIndex = Ord(caOverwrite)) and (Settings.ConflictAction <> Ord(caOverwrite)) then
    Include(Risks, rkOverwrite);
  if (ConflictCombo.ItemIndex = Ord(caNewer)) and (Settings.ConflictAction <> Ord(caNewer)) then
    Include(Risks, rkNewer);
  if not ConfirmRisks(Risks) then
    Exit;
  Settings.ExtractToOwnFolder := OwnFolderCheck.Checked;
  Settings.ConflictAction := ConflictCombo.ItemIndex;
  Settings.ExtractOpenFolder := OpenCheck.Checked;
  Settings.ExtractDeleteArchive := DeleteCheck.Checked;
  Settings.ExtractCloseProgram := CloseCheck.Checked;
  Settings.RestoreNames := RestoreCheck.Checked;
  Settings.ExtractFolder := FolderEdit.Text;
  SaveSettings;

  FRequest.Folder := ExpandFileName(FolderEdit.Text);
  FRequest.Target := if OwnFolderCheck.Checked then etNameFolder else etFolder;
  FRequest.Conflict := TConflictAction(ConflictCombo.ItemIndex);
  FRequest.DeleteArchive := DeleteArchive;
  FRequest.RestoreNames := RestoreCheck.Checked;
  if AllRadio.Checked then
  begin
    FRequest.Paths := nil;
    FRequest.Base := '';
  end;
  ModalResult := 1;
end;

end.
