unit AboutForm;

interface

{$REGION 'uses'}
uses
  System.Classes,
  Vcl.Forms,
  Vcl.Labels,
  Vcl.Panel,
  Vcl.Buttons,
  LumiZip.DialogForms;
{$ENDREGION}

type
  TAboutWindow = class(TDialogForm)
  published
    NameLabel: TLabel;
    AuthorCaption: TLabel;
    AuthorLabel: TLabel;
    StudioCaption: TLabel;
    StudioLink: TLinkLabel;
    SourceCaption: TLabel;
    SourceLink: TLinkLabel;
    LicenseCaption: TLabel;
    LicenseLabel: TLabel;
    LibraryCaption: TLabel;
    LibraryLabel: TLabel;
    OkButton: TButton;
  end;

{ AProgram: its name and version }
procedure ShowAbout(const AProgram: string);

implementation

{$REGION 'uses'}
uses
  System.SysUtils,
  Winapi.Windows,
  Vcl.Color,
  Vcl.Themes;
{$ENDREGION}

{$R *.form}

procedure ShowAbout(const AProgram: string);
begin
  var Window := TAboutWindow.Create(nil);
  try
    Window.NameLabel.Caption := AProgram;
    { a link is grey until the mouse is over it, and token() in the form does not reach it }
    var Link := ColorToRGB(Theme('text.link'));
    var LinkStyle := Format('color: #%.2x%.2x%.2x', [GetRValue(Link), GetGValue(Link), GetBValue(Link)]);
    Window.StudioLink.Style := LinkStyle;
    Window.SourceLink.Style := LinkStyle;
    Window.ActiveControl := Window.OkButton;
    Window.ShowModal;
  finally
    Window.Free;
  end;
end;

end.
