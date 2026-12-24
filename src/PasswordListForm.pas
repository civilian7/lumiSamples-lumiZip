unit PasswordListForm;

{ The passwords the user keeps, stored encrypted for the Windows account (LumiZip.Settings). }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  Vcl.Forms,
  Vcl.ListView,
  Vcl.CheckControls,
  Vcl.Panel,
  Vcl.Buttons,
  LumiZip.Settings,
  LumiZip.DialogForms;
{$ENDREGION}

type
  TPasswordListWindow = class(TDialogForm)
  published
    List: TListView;
    AddButton: TButton;
    EditButton: TButton;
    DeleteButton: TButton;
    ShowCheck: TCheckBox;
    OkButton: TButton;
    CancelButton: TButton;
    procedure WindowShow(Sender: TObject);
    procedure ItemDblClick(ASender: TObject; AIndex: Integer);
    procedure ListSelect(Sender: TObject);
    procedure AddClick(Sender: TObject);
    procedure EditClick(Sender: TObject);
    procedure DeleteClick(Sender: TObject);
    procedure ShowClick(Sender: TObject);
    procedure OkClick(Sender: TObject);
  private
    FEntries: TPasswordEntries;
    procedure Fill(ASelect: Integer);
    function EditEntry(var AEntry: TPasswordEntry): Boolean;
  end;

procedure ManagePasswords;
function ChoosePassword(out APassword: string): Boolean;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  Vcl.InputDialog,
  PasswordForm;
{$ENDREGION}

{$R *.form}

procedure ManagePasswords;
begin
  ChoosePassword(var Ignored);
end;

function ChoosePassword(out APassword: string): Boolean;
begin
  var Window := TPasswordListWindow.Create(nil);
  try
    Window.FEntries := Settings.PasswordList;
    Result := Window.ShowModal = 1;
    if not Result then
      Exit;
    Settings.PasswordList := Window.FEntries;
    SaveSettings;
    var Index := Window.List.SelectedIndex;
    Result := (Index >= 0) and (Index < Length(Window.FEntries));
    if Result then
      APassword := Window.FEntries[Index].Password;
  finally
    Window.Free;
  end;
end;

procedure TPasswordListWindow.WindowShow(Sender: TObject);
begin
  List.HeaderSort := False;
  Fill(0);
end;

procedure TPasswordListWindow.Fill(ASelect: Integer);
begin
  List.BeginUpdate;
  try
    List.ClearItems;
    for var Entry in FEntries do
      List.AddItem(Entry.Caption).SubItems.Add(
        if ShowCheck.Checked then Entry.Password else StringOfChar(#9679, 8));
  finally
    List.EndUpdate;
  end;
  if ASelect < Length(FEntries) then
    List.SelectedIndex := ASelect;
  ListSelect(nil);
end;

procedure TPasswordListWindow.ListSelect(Sender: TObject);
begin
  EditButton.Enabled := List.SelectedIndex >= 0;
  DeleteButton.Enabled := EditButton.Enabled;
end;

function TPasswordListWindow.EditEntry(var AEntry: TPasswordEntry): Boolean;
begin
  Result := InputQuery(Tr('암호 관리자'), Tr('이름:'), AEntry.Caption) and (AEntry.Caption.Trim <> '') and
    SetPassword(AEntry.Password) and (AEntry.Password <> '');
end;

procedure TPasswordListWindow.AddClick(Sender: TObject);
begin
  var Entry := Default(TPasswordEntry);
  if not EditEntry(Entry) then
    Exit;
  FEntries := FEntries + [Entry];
  Fill(High(FEntries));
end;

procedure TPasswordListWindow.EditClick(Sender: TObject);
begin
  var Index := List.SelectedIndex;
  if Index < 0 then
    Exit;
  var Entry := FEntries[Index];
  if not EditEntry(Entry) then
    Exit;
  FEntries[Index] := Entry;
  Fill(Index);
end;

procedure TPasswordListWindow.DeleteClick(Sender: TObject);
begin
  if List.SelectedIndex < 0 then
    Exit;
  Delete(FEntries, List.SelectedIndex, 1);
  Fill(0);
end;

procedure TPasswordListWindow.ShowClick(Sender: TObject);
begin
  Fill(List.SelectedIndex);
end;

procedure TPasswordListWindow.OkClick(Sender: TObject);
begin
  ModalResult := 1;
end;

procedure TPasswordListWindow.ItemDblClick(ASender: TObject; AIndex: Integer);
begin
  ModalResult := 1;
end;

end.
