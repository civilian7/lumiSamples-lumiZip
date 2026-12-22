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
    procedure DoShow; override;
  end;

implementation

procedure TDialogForm.InitializeNewForm;
begin
  inherited;
  BorderStyle := bsDialog;
end;

procedure TDialogForm.DoShow;
begin
  { a panel takes the colour of a page: the strip is to be part of the window }
  Footer.Color := Theme('panel.bg');
  inherited;
end;

end.
