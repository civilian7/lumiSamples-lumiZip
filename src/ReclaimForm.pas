unit ReclaimForm;

{ The warning before an archive is extracted while its own space is given back: the archive is gone afterwards. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  Vcl.Forms,
  Vcl.Labels,
  Vcl.CheckControls,
  Vcl.Panel,
  Vcl.Buttons,
  LumiZip.Types,
  LumiZip.DialogForms;
{$ENDREGION}

type
  TReclaimWindow = class(TDialogForm)
  published
    Message: TLabel;
    SpaceLabel: TLabel;
    WarningLabel: TLabel;
    DetailLabel: TLabel;
    AgreeCheck: TCheckBox;
    ReclaimButton: TButton;
    PlainButton: TButton;
    StopButton: TButton;
    procedure AgreeClick(Sender: TObject);
  end;

function AskSpace(const AQuestion: TSpaceQuestion): TSpaceAction;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang;
{$ENDREGION}

{$R *.form}

const
  { the buttons' ModalResult in the form file }
  ResultReclaim = 101;
  ResultPlain = 102;

function AskSpace(const AQuestion: TSpaceQuestion): TSpaceAction;
begin
  var Window := TReclaimWindow.Create(nil);
  try
    var Short := (AQuestion.Free >= 0) and (AQuestion.Free < AQuestion.Need);
    Window.Message.Caption := if Short then Tr('디스크 공간이 모자랍니다.') else Tr('원본을 지우면서 풉니다.');
    Window.SpaceLabel.Caption := Format(Tr('필요한 공간 %s, 남은 공간 %s'),
      [SizeText(AQuestion.Need), SizeText(AQuestion.Free)]);
    if AQuestion.Reason <> '' then
    begin
      Window.WarningLabel.Caption := Tr('원본을 지우면서 풀 수도 없습니다.');
      Window.DetailLabel.Caption := AQuestion.Reason;
      Window.AgreeCheck.Visible := False;
      Window.ReclaimButton.Visible := False;
      Window.PlainButton.Left := Window.ReclaimButton.Left;
    end
    else
    begin
      Window.WarningLabel.Caption := Tr('원본을 지우면서 풀면 압축 파일이 사라지고, 되돌릴 수 없습니다.');
      Window.DetailLabel.Caption :=
        Tr('• 먼저 압축 파일 전체를 검사합니다. 문제가 있으면 아무것도 지우지 않습니다.') + #13#10 +
        Tr('• 꺼낸 파일을 디스크에서 다시 읽어 확인한 뒤에만 압축 파일에서 그만큼 지웁니다.') + #13#10 +
        Tr('• 다 풀면 압축 파일을 삭제합니다. 휴지통에도 남지 않습니다.') + #13#10 +
        Tr('• 중간에 멈추면 나머지는 압축 파일에 남고, lumiZip으로 다시 풀면 이어서 합니다. 그때까지 압축 파일을 다른 디스크로 옮기지 마세요.') + #13#10 +
        Tr('• 중요한 파일이라면 먼저 다른 디스크에 복사해 두세요. 푸는 동안 컴퓨터를 끄지 마세요.');
    end;
    { Enter does nothing by mistake }
    Window.ActiveControl := Window.StopButton;
    case Window.ShowModal of
      ResultReclaim: Result := saReclaim;
      ResultPlain: Result := saPlain;
    else
      Result := saStop;
    end;
  finally
    Window.Free;
  end;
end;

procedure TReclaimWindow.AgreeClick(Sender: TObject);
begin
  ReclaimButton.Enabled := AgreeCheck.Checked;
end;

end.
