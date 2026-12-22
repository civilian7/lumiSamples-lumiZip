unit ChecksumForm;

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  Vcl.Forms,
  Vcl.Labels,
  Vcl.Edit,
  Vcl.ListView,
  Vcl.Panel,
  Vcl.Buttons,
  LumiZip.Engine,
  LumiZip.DialogForms;
{$ENDREGION}

type
  TChecksumWindow = class(TDialogForm)
  published
    FileLabel: TLabel;
    FileEdit: TEdit;
    BrowseButton: TButton;
    List: TListView;
    CompareLabel: TLabel;
    CompareEdit: TEdit;
    ResultLabel: TLabel;
    CopyButton: TButton;
    CloseButton: TButton;
    procedure WindowDropFiles(Sender: TObject; const AFiles: TArray<string>; X, Y: Single);
    procedure BrowseClick(Sender: TObject);
    procedure CompareChange(Sender: TObject);
    procedure CopyClick(Sender: TObject);
  private
    FSums: TArray<TChecksum>;
    procedure LoadFile(const AFileName: string);
  end;

procedure ShowChecksums(const AFileName: string);

implementation

{$REGION 'uses'}
uses
  Vcl.Dialogs,
  Vcl.Clipbrd,
  LumiZip.Types,
  ProgressForm;
{$ENDREGION}

{$R *.form}

procedure ShowChecksums(const AFileName: string);
begin
  var Window := TChecksumWindow.Create(nil);
  try
    Window.List.HeaderSort := False;
    if AFileName <> '' then
      Window.LoadFile(AFileName);
    Window.CompareChange(nil);
    Window.ShowModal;
  finally
    Window.Free;
  end;
end;

procedure TChecksumWindow.LoadFile(const AFileName: string);
begin
  var Name := AFileName;
  var Sums: TArray<TChecksum> := nil;
  if RunJob(ExtractFileName(Name) + ' 체크섬',
    procedure(AState: TJobState)
    begin
      Sums := Checksums(Name, AState);
    end) <> joDone then
    Exit;
  FileEdit.Text := Name;
  FSums := Sums;
  List.ClearItems;
  for var Sum in FSums do
    List.AddItem(Sum.Name).SubItems.Add(Sum.Value);
  CompareChange(nil);
end;

procedure TChecksumWindow.WindowDropFiles(Sender: TObject; const AFiles: TArray<string>; X, Y: Single);
begin
  LoadFile(AFiles[0]);
end;

procedure TChecksumWindow.BrowseClick(Sender: TObject);
begin
  var Dialog := TOpenDialog.Create(nil);
  try
    if Dialog.Execute then
      LoadFile(Dialog.FileName);
  finally
    Dialog.Free;
  end;
end;

procedure TChecksumWindow.CompareChange(Sender: TObject);
begin
  CopyButton.Enabled := FSums <> nil;
  var Wanted := CompareEdit.Text.Trim;
  ResultLabel.Caption := '';
  if (Wanted = '') or (FSums = nil) then
    Exit;
  ResultLabel.Caption := '일치하지 않음';
  for var Sum in FSums do
    if SameText(Sum.Value, Wanted) then
      ResultLabel.Caption := Sum.Name + ' 일치';
end;

procedure TChecksumWindow.CopyClick(Sender: TObject);
begin
  var Text := FileEdit.Text;
  for var Sum in FSums do
    if (List.SelectedIndex < 0) or (FSums[List.SelectedIndex].Name = Sum.Name) then
      Text := Text + sLineBreak + Sum.Name + ': ' + Sum.Value;
  Clipboard.AsText := if List.SelectedIndex >= 0 then FSums[List.SelectedIndex].Value else Text;
end;

end.
