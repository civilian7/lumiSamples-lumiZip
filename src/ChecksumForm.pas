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
  LumiZip.Files,
  LumiZip.Sources,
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
    procedure LoadFiles(const APaths: TArray<string>);
    procedure FillSums;
  end;

{ of several files, or of those in a folder: one checksum for each }
procedure ShowChecksums(const AFileNames: TArray<string>);

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  Vcl.Dialogs,
  Vcl.Clipbrd,
  LumiZip.Types,
  ProgressForm;
{$ENDREGION}

{$R *.form}

procedure ShowChecksums(const AFileNames: TArray<string>);
begin
  var Window := TChecksumWindow.Create(nil);
  try
    Window.List.HeaderSort := False;
    if (Length(AFileNames) > 1) or ((AFileNames <> nil) and DirectoryExists(AFileNames[0])) then
      Window.LoadFiles(AFileNames)
    else if AFileNames <> nil then
      Window.LoadFile(AFileNames[0]);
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
  if RunJob(Tr('%s 체크섬', [ExtractFileName(Name)]),
    procedure(AState: TJobState)
    begin
      Sums := Checksums(Name, AState);
    end) <> joDone then
    Exit;
  FileEdit.Text := Name;
  FSums := Sums;
  List.Columns[0].Caption := Tr('알고리즘');
  FillSums;
end;

procedure TChecksumWindow.FillSums;
begin
  List.Items.BeginUpdate;
  try
    List.ClearItems;
    for var Sum in FSums do
      List.AddItem(Sum.Name).SubItems.Add(Sum.Value);
  finally
    List.Items.EndUpdate;
  end;
  CompareChange(nil);
end;

procedure TChecksumWindow.LoadFiles(const APaths: TArray<string>);
const
  Algorithm = 'SHA-256';
begin
  var Paths := APaths;
  var Found: TArray<TChecksum> := nil;
  if RunJob(Tr('체크섬'),
    procedure(AState: TJobState)
    begin
      var Sums: TArray<TChecksum> := nil;
      for var Source in CollectSources(Paths, '', TSourceFilter.Make(''), True, True, AState) do
      begin
        if Source.Folder then
          Continue;
        for var Sum in Checksums(Source.FullPath, AState, [Algorithm]) do
          begin
            var Line := Sum;
            Line.Name := Source.ItemPath;
            Sums := Sums + [Line];
          end;
      end;
      Found := Sums;
    end) <> joDone then
    Exit;
  FileEdit.Text := ExtractFileDir(Paths[0]);
  FSums := Found;
  List.Columns[0].Caption := Tr('파일 (') + Algorithm + ')';
  List.Columns[0].Width := 220;
  List.Columns[1].Width := 440;
  FillSums;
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
  ResultLabel.Caption := Tr('일치하지 않음');
  for var Sum in FSums do
    if SameText(Sum.Value, Wanted) then
      ResultLabel.Caption := Sum.Name + Tr(' 일치');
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
