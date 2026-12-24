unit RepairForm;

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  Vcl.Forms,
  Vcl.Labels,
  Vcl.Edit,
  Vcl.Panel,
  Vcl.Buttons,
  LumiZip.DialogForms;
{$ENDREGION}

type
  TRepairWindow = class(TDialogForm)
  published
    DamagedLabel: TLabel;
    DamagedEdit: TEdit;
    DamagedButton: TButton;
    RepairedLabel: TLabel;
    RepairedEdit: TEdit;
    RepairedButton: TButton;
    ResultLabel: TLabel;
    StartButton: TButton;
    CloseButton: TButton;
    procedure WindowDropFiles(Sender: TObject; const AFiles: TArray<string>; X, Y: Single);
    procedure DamagedClick(Sender: TObject);
    procedure RepairedClick(Sender: TObject);
    procedure StartClick(Sender: TObject);
  private
    procedure SetDamaged(const AFileName: string);
  end;

procedure RepairWithDialog(const AFileName: string);

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.UITypes,
  Vcl.Dialogs,
  LumiZip.Types,
  LumiZip.Recovery,
  LumiZip.Operations,
  ProgressForm;
{$ENDREGION}

{$R *.form}

const
  DamagedFilter = '모든 파일|*.*';

procedure RepairWithDialog(const AFileName: string);
begin
  var Window := TRepairWindow.Create(nil);
  try
    if AFileName <> '' then
      Window.SetDamaged(AFileName);
    Window.ShowModal;
  finally
    Window.Free;
  end;
end;

procedure TRepairWindow.SetDamaged(const AFileName: string);
begin
  DamagedEdit.Text := AFileName;
  RepairedEdit.Text := RepairedNameOf(AFileName);
  var Recovery := FindRecovery(AFileName);
  ResultLabel.Caption := if Recovery = '' then Tr('복구 파일이 없습니다. ZIP에서 남아 있는 파일을 찾아냅니다.')
    else Tr('복구 파일로 되살립니다: ') + ExtractFileName(Recovery);
end;

procedure TRepairWindow.WindowDropFiles(Sender: TObject; const AFiles: TArray<string>; X, Y: Single);
begin
  SetDamaged(AFiles[0]);
end;

procedure TRepairWindow.DamagedClick(Sender: TObject);
begin
  var Dialog := TOpenDialog.Create(nil);
  try
    Dialog.Filter := Tr(DamagedFilter);
    if Dialog.Execute then
      SetDamaged(Dialog.FileName);
  finally
    Dialog.Free;
  end;
end;

procedure TRepairWindow.RepairedClick(Sender: TObject);
begin
  var Dialog := TSaveDialog.Create(nil);
  try
    Dialog.Filter := Tr(DamagedFilter);
    Dialog.FileName := RepairedEdit.Text;
    { asked when the work starts }
    Dialog.Options := Dialog.Options - [ofOverwritePrompt];
    if Dialog.Execute then
      RepairedEdit.Text := Dialog.FileName;
  finally
    Dialog.Free;
  end;
end;

procedure TRepairWindow.StartClick(Sender: TObject);
begin
  var Damaged := DamagedEdit.Text.Trim;
  var Repaired := RepairedEdit.Text.Trim;
  if (Damaged = '') or (Repaired = '') then
    Exit;
  if SameText(ExpandFileName(Damaged), ExpandFileName(Repaired)) then
    raise EArchiveProblem.Create(Tr('복구된 파일은 다른 이름으로 저장해야 합니다.'));
  if FileExists(Repaired) and (MessageDlg(Tr('이미 있는 파일입니다. 덮어쓰겠습니까?') + #13#10 + Repaired, mtConfirmation,
    [mbYes, mbNo], 0, mbNo) <> mrYes) then
    Exit;
  RepairArchive(Damaged, Repaired, Default(TJobOptions), var Text);
  ResultLabel.Caption := if Text = '' then Tr('복구하지 못했습니다.') else Text;
end;

end.
