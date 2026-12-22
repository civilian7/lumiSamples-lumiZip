unit PasswordForm;

{ The password of an archive: asked for when it is opened, set (typed twice) when it is made. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  Vcl.Forms,
  Vcl.Labels,
  Vcl.Edit,
  Vcl.CheckControls,
  Vcl.Panel,
  Vcl.Buttons,
  LumiZip.DialogForms;
{$ENDREGION}

type
  TPasswordWindow = class(TDialogForm)
  published
    Message: TLabel;
    PasswordLabel: TLabel;
    PasswordEdit: TEdit;
    ConfirmLabel: TLabel;
    ConfirmEdit: TEdit;
    ShowCheck: TCheckBox;
    ManagerButton: TButton;
    OkButton: TButton;
    CancelButton: TButton;
    procedure PasswordChange(Sender: TObject);
    procedure ShowClick(Sender: TObject);
    procedure ManagerClick(Sender: TObject);
  private
    FSetting: Boolean;
  end;

function AskPassword(const AArchiveName: string; ARetry: Boolean; out APassword: string): Boolean;
{ '' : no password }
function SetPassword(var APassword: string): Boolean;

implementation

{$REGION 'uses'}
uses
  PasswordListForm;
{$ENDREGION}

{$R *.form}

const
  Bullet = #9679;

function AskPassword(const AArchiveName: string; ARetry: Boolean; out APassword: string): Boolean;
begin
  var Window := TPasswordWindow.Create(nil);
  try
    Window.Message.Caption := (if ARetry then '암호가 틀렸습니다. ' else '') +
      Format('"%s"의 암호를 입력하세요.', [AArchiveName]);
    Window.ConfirmLabel.Visible := False;
    Window.ConfirmEdit.Visible := False;
    Window.Height := Window.Height - (Window.ShowCheck.Top - Window.ConfirmEdit.Top);
    Window.ShowCheck.Top := Window.ConfirmEdit.Top;
    Window.PasswordChange(nil);
    Result := Window.ShowModal = 1;
    APassword := Window.PasswordEdit.Text;
  finally
    Window.Free;
  end;
end;

function SetPassword(var APassword: string): Boolean;
begin
  var Window := TPasswordWindow.Create(nil);
  try
    Window.FSetting := True;
    Window.Caption := '암호 설정';
    Window.Message.Caption := 'AES-256으로 암호화합니다. 암호를 비우면 암호 없이 압축합니다.';
    Window.PasswordEdit.Text := APassword;
    Window.ConfirmEdit.Text := APassword;
    Window.PasswordChange(nil);
    Result := Window.ShowModal = 1;
    if Result then
      APassword := Window.PasswordEdit.Text;
  finally
    Window.Free;
  end;
end;

procedure TPasswordWindow.PasswordChange(Sender: TObject);
begin
  OkButton.Enabled := if FSetting then ShowCheck.Checked or (PasswordEdit.Text = ConfirmEdit.Text)
    else PasswordEdit.Text <> '';
end;

procedure TPasswordWindow.ShowClick(Sender: TObject);
begin
  PasswordEdit.PasswordChar := if ShowCheck.Checked then #0 else Bullet;
  { what can be read needs no second time }
  ConfirmEdit.Enabled := not ShowCheck.Checked;
  PasswordChange(nil);
end;

procedure TPasswordWindow.ManagerClick(Sender: TObject);
begin
  if not ChoosePassword(var Password) then
    Exit;
  PasswordEdit.Text := Password;
  ConfirmEdit.Text := Password;
  PasswordChange(nil);
end;

end.
