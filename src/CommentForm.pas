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

function EditComment(var AText: string): Boolean;

implementation

{$REGION 'uses'}
uses
  System.IOUtils,
  Vcl.Dialogs;
{$ENDREGION}

{$R *.form}

function EditComment(var AText: string): Boolean;
begin
  var Window := TCommentWindow.Create(nil);
  try
    Window.Editor.Text := AText;
    Result := Window.ShowModal = 1;
    if Result then
      AText := Window.Editor.Text;
  finally
    Window.Free;
  end;
end;

procedure TCommentWindow.LoadClick(Sender: TObject);
begin
  var Dialog := TOpenDialog.Create(nil);
  try
    Dialog.Filter := '텍스트 문서 (*.txt)|*.txt|모든 파일 (*.*)|*.*';
    if Dialog.Execute then
      Editor.Text := TFile.ReadAllText(Dialog.FileName);
  finally
    Dialog.Free;
  end;
end;

end.
