unit ConvertForm;

{ Archives of any format into new ones of another. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  Vcl.Forms,
  Vcl.Labels,
  Vcl.Edit,
  Vcl.ComboBox,
  Vcl.ListView,
  Vcl.CheckControls,
  Vcl.Panel,
  Vcl.Buttons,
  LumiZip.Engine,
  LumiZip.Files,
  Vcl.Shell.ShellCtrls,
  LumiZip.FileViews,
  LumiZip.Operations,
  LumiZip.DialogForms;
{$ENDREGION}

type
  TConvertWindow = class(TDialogForm)
  published
    List: TListView;
    AddButton: TButton;
    RemoveButton: TButton;
    FormatLabel: TLabel;
    FormatCombo: TComboBox;
    FormatNote: TLabel;
    FolderLabel: TLabel;
    FolderEdit: TEdit;
    BrowseButton: TButton;
    DeleteCheck: TCheckBox;
    StartButton: TButton;
    CancelButton: TButton;
    Footer: TPanel;
    procedure WindowShow(Sender: TObject);
    procedure WindowDropFiles(Sender: TObject; const AFiles: TArray<string>; X, Y: Single);
    procedure ListSelect(Sender: TObject);
    procedure AddClick(Sender: TObject);
    procedure RemoveClick(Sender: TObject);
    procedure BrowseClick(Sender: TObject);
    procedure StartClick(Sender: TObject);
  private
    FNames: TArray<string>;
    procedure AddNames(const ANames: TArray<string>);
    procedure ShowNames;
  end;

{ asks what ARequest.Names are to become. False: cancelled }
function ChooseConversion(var ARequest: TConvertRequest): Boolean;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.IOUtils,
  System.Generics.Collections,
  System.UITypes,
  Vcl.Dialogs,
  Vcl.SelectDirectory,
  LumiZip.Types,
  LumiZip.Volumes,
  LumiZip.Settings;
{$ENDREGION}

{$R *.form}

function ChooseConversion(var ARequest: TConvertRequest): Boolean;
begin
  var Window := TConvertWindow.Create(nil);
  try
    Window.AddNames(ARequest.Names);
    Result := Window.ShowModal = 1;
    if not Result then
      Exit;
    ARequest.Names := Window.FNames;
    ARequest.Kind := ConvertKinds[Window.FormatCombo.ItemIndex];
    ARequest.Folder := Window.FolderEdit.Text.Trim;
    ARequest.DeleteArchives := Window.DeleteCheck.Checked;
  finally
    Window.Free;
  end;
end;

procedure TConvertWindow.WindowShow(Sender: TObject);
begin
  List.HeaderSort := False;
  for var Kind in ConvertKinds do
    FormatCombo.Items.Add(KindInfo(Kind).Caption);
  FormatCombo.ItemIndex := EnsureRange(Settings.ConvertFormat, 0, High(ConvertKinds));
  ShowNames;
end;

procedure TConvertWindow.AddNames(const ANames: TArray<string>);
begin
  for var Name in ANames do
  begin
    var Main := TVolumes.MainPart(ExpandFileName(Name));
    var Known := not FileExists(Main);
    for var Other in FNames do
      Known := Known or SameText(Other, Main);
    if not Known then
      FNames := FNames + [Main];
  end;
end;

procedure TConvertWindow.ShowNames;
begin
  List.BeginUpdate;
  List.Items.BeginUpdate;
  try
    List.ClearItems;
    for var Name in FNames do
    begin
      var Item := List.AddItem(ExtractFileName(Name));
      Item.ImageIndex := DiskIconIndex(Name);
      Item.SubItems.Add(SizeText(TFile.GetSize(Name)));
      Item.SubItems.Add(ExtractFileDir(Name));
    end;
  finally
    List.Items.EndUpdate;
    List.EndUpdate;
  end;
  ListSelect(nil);
  StartButton.Enabled := FNames <> nil;
end;

procedure TConvertWindow.WindowDropFiles(Sender: TObject; const AFiles: TArray<string>; X, Y: Single);
begin
  AddNames(AFiles);
  ShowNames;
end;

procedure TConvertWindow.ListSelect(Sender: TObject);
begin
  RemoveButton.Enabled := List.SelectedCount > 0;
end;

procedure TConvertWindow.AddClick(Sender: TObject);
begin
  var Dialog := TOpenDialog.Create(nil);
  try
    Dialog.Filter := Tr('압축 파일|*') + string.Join(';*', ArchiveExtensions) + Tr('|모든 파일|*.*');
    Dialog.Options := Dialog.Options + [ofAllowMultiSelect, ofFileMustExist];
    if not Dialog.Execute then
      Exit;
    AddNames(Dialog.Files.ToStringArray);
    ShowNames;
  finally
    Dialog.Free;
  end;
end;

procedure TConvertWindow.RemoveClick(Sender: TObject);
begin
  var Selected := List.SelectedIndices;
  for var I := High(FNames) downto 0 do
    if TArray.IndexOf<Integer>(Selected, I) >= 0 then
      Delete(FNames, I, 1);
  ShowNames;
end;

procedure TConvertWindow.BrowseClick(Sender: TObject);
begin
  if SelectDir(Tr('저장할 폴더 선택'), FolderEdit.Text, var Folder) then
    FolderEdit.Text := Folder;
end;

procedure TConvertWindow.StartClick(Sender: TObject);
begin
  if DeleteCheck.Checked and not (Settings.UseRecycleBin and CanRecycle(FNames)) and
    (MessageDlg(Tr('변환한 뒤 원본 압축 파일을 완전히 삭제하시겠습니까? 되돌릴 수 없습니다.'), mtWarning, [mbYes, mbNo], 0, mbNo) <> mrYes) then
    Exit;
  Settings.ConvertFormat := FormatCombo.ItemIndex;
  SaveSettings;
  ModalResult := 1;
end;

end.
