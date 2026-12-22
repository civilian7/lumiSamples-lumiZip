unit ItemsForm;

{ Chooses which of some things are shown: the list's columns, the toolbar's buttons. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  Vcl.Forms,
  Vcl.ListView,
  Vcl.Panel,
  Vcl.Buttons,
  LumiZip.DialogForms;
{$ENDREGION}

type
  TItemsWindow = class(TDialogForm)
  published
    List: TListView;
    OkButton: TButton;
    CancelButton: TButton;
  end;

{ AShown: '1' or '0' for each name }
function ChooseItems(const ACaption: string; const ANames: array of string; var AShown: string): Boolean;

implementation

{$R *.form}

function ChooseItems(const ACaption: string; const ANames: array of string; var AShown: string): Boolean;
begin
  var Window := TItemsWindow.Create(nil);
  try
    Window.Caption := ACaption;
    Window.List.HeaderSort := False;
    for var I := 0 to High(ANames) do
      Window.List.AddItem(ANames[I]).Checked := (I >= Length(AShown)) or (AShown[I + 1] = '1');
    Result := Window.ShowModal = 1;
    if not Result then
      Exit;
    AShown := '';
    for var I := 0 to High(ANames) do
      AShown := AShown + (if Window.List.Items[I].Checked then '1' else '0');
  finally
    Window.Free;
  end;
end;

end.
