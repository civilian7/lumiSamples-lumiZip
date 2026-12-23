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
  System.UITypes,
  Vcl.Dialogs,
  LumiZip.Types,
  LumiZip.Zip,
  LumiZip.Engine,
  ProgressForm;
{$ENDREGION}

{$R *.form}

const
  ZipFilter = 'ZIP (*.zip)|*.zip|모든 파일 (*.*)|*.*';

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
  RepairedEdit.Text := UnusedPath(ChangeFileExt(AFileName, '') + '_복구.zip');
end;

procedure TRepairWindow.WindowDropFiles(Sender: TObject; const AFiles: TArray<string>; X, Y: Single);
begin
  SetDamaged(AFiles[0]);
end;

procedure TRepairWindow.DamagedClick(Sender: TObject);
begin
  var Dialog := TOpenDialog.Create(nil);
  try
    Dialog.Filter := ZipFilter;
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
    Dialog.Filter := ZipFilter;
    Dialog.DefaultExt := 'zip';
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
    raise EArchiveProblem.Create('복구된 파일은 다른 이름으로 저장해야 합니다.');
  if FileExists(Repaired) and (MessageDlg('이미 있는 파일입니다. 덮어쓰겠습니까?'#13#10 + Repaired, mtConfirmation,
    [mbYes, mbNo], 0) <> mrYes) then
    Exit;
  var Saved := -1;
  RunJob(ExtractFileName(Damaged) + ' 복구',
    procedure(AState: TJobState)
    begin
      Saved := RepairZip(Damaged, Repaired, AState);
    end);
  ResultLabel.Caption := if Saved > 0 then Format('파일 %d개를 복구했습니다.', [Saved])
    else '복구할 수 있는 파일을 찾지 못했습니다.';
end;

end.
