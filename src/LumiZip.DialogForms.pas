unit LumiZip.DialogForms;

{ The form of the dialogs: a fixed size, and a strip for the buttons (Footer) at the bottom. }

interface

{$REGION 'uses'}
uses
  System.Classes,
  Vcl.WinForms,
  Vcl.Forms,
  Vcl.Panel,
  Vcl.Themes;
{$ENDREGION}

type
  TDialogForm = class(TForm)
  published
    Footer: TPanel;
  protected
    procedure InitializeNewForm; override;
    procedure DoCreate; override;
    procedure DoShow; override;
  end;

  { options with which files can be lost }
  TRisk = (rkDeleteSources, rkDeleteArchive, rkOverwrite, rkNewer, rkNoRecycleBin);
  TRisks = set of TRisk;

{ says what AChosen, the options that are about to be saved and were not on before, do. False: they are not to be saved }
function ConfirmRisks(AChosen: TRisks): Boolean;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  LumiZip.FormTexts,
  System.SysUtils,
  System.UITypes,
  Vcl.Dialogs;
{$ENDREGION}

const
  RiskTexts: array[TRisk] of string = (
    '압축 후 원본 파일 삭제: 압축이 끝나면 원본 파일과 폴더를 삭제합니다.',
    '압축 파일 삭제: 압축을 모두 풀면 압축 파일을 삭제합니다.',
    '덮어쓰기: 같은 이름의 파일을 묻지 않고 바꿉니다. 이전 파일은 휴지통에 남지 않습니다.',
    '더 새로운 파일만 덮어쓰기: 압축 파일에 든 것이 더 새로우면 묻지 않고 바꿉니다. 이전 파일은 휴지통에 남지 않습니다.',
    '휴지통 사용 안 함: 삭제한 파일을 되돌릴 수 없습니다.');

function ConfirmRisks(AChosen: TRisks): Boolean;
begin
  if AChosen = [] then
    Exit(True);
  var Text := '';
  for var Risk := Low(TRisk) to High(TRisk) do
    if Risk in AChosen then
      Text := Text + #13#10#13#10 + Tr(RiskTexts[Risk]);
  Result := MessageDlg(Tr('파일이 삭제되거나 바뀔 수 있는 옵션을 선택했습니다.') + Text + #13#10#13#10 +
    Tr('이대로 저장하시겠습니까?'), mtWarning, [mbYes, mbNo], 0, mbNo) = mrYes;
end;

procedure TDialogForm.InitializeNewForm;
begin
  inherited;
  BorderStyle := bsDialog;
end;

procedure TDialogForm.DoCreate;
begin
  { before OnCreate }
  TranslateForm(Self);
  inherited;
end;

procedure TDialogForm.DoShow;
begin
  { a panel takes the colour of a page: the strip is to be part of the window }
  Footer.Color := Theme('panel.bg');
  inherited;
end;

end.
