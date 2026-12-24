unit CommentForm;

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  Vcl.Forms,
  Vcl.Memo,
  Vcl.Panel,
  Vcl.Buttons,
  LumiZip.DialogForms;
{$ENDREGION}

type
  TCommentWindow = class(TDialogForm)
  published
    Editor: TMemo;
    LoadButton: TButton;
    OkButton: TButton;
    CancelButton: TButton;
    procedure LoadClick(Sender: TObject);
  end;

{ ACaption: of the window }
function EditComment(const ACaption: string; var AText: string): Boolean;

{ from a text file the user chooses; False when cancelled }
function LoadComment(var AText: string): Boolean;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.IOUtils,
  Vcl.Dialogs;
{$ENDREGION}

{$R *.form}

function EditComment(const ACaption: string; var AText: string): Boolean;
begin
  var Window := TCommentWindow.Create(nil);
  try
    Window.Caption := ACaption;
    Window.Editor.Text := AText;
    Result := Window.ShowModal = 1;
    if Result then
      { the text of a memo ends with a line break }
      AText := Window.Editor.Text.TrimRight;
  finally
    Window.Free;
  end;
end;

function LoadComment(var AText: string): Boolean;
begin
  var Dialog := TOpenDialog.Create(nil);
  try
    Dialog.Filter := Tr('텍스트 문서 (*.txt)|*.txt|모든 파일 (*.*)|*.*');
    Result := Dialog.Execute;
    if Result then
      AText := TFile.ReadAllText(Dialog.FileName);
  finally
    Dialog.Free;
  end;
end;

procedure TCommentWindow.LoadClick(Sender: TObject);
begin
  var Text := '';
  if LoadComment(Text) then
    Editor.Text := Text;
end;

end.
