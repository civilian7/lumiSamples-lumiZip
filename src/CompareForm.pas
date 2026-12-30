unit CompareForm;

{ How an archive and a folder differ. Nothing is changed here. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  Vcl.Forms,
  Vcl.Base.Controls,
  Vcl.Labels,
  Vcl.CheckControls,
  Vcl.ListView,
  Vcl.Panel,
  Vcl.Buttons,
  LumiZip.Compare,
  Vcl.Shell.ShellCtrls,
  LumiZip.FileViews,
  LumiZip.DialogForms;
{$ENDREGION}

type
  TCompareWindow = class(TDialogForm)
  published
    ArchiveCaption: TLabel;
    ArchiveLabel: TLabel;
    FolderCaption: TLabel;
    FolderLabel: TLabel;
    SummaryLabel: TLabel;
    SameBox: TCheckBox;
    List: TListView;
    ShowButton: TButton;
    CloseButton: TButton;
    Footer: TPanel;
    procedure WindowShow(Sender: TObject);
    procedure SameClick(Sender: TObject);
    procedure ListSelect(Sender: TObject);
    procedure ListDblClick(ASender: TObject; AIndex: Integer);
    procedure ShowClick(Sender: TObject);
  private
    { the same ones are at the end: a row is the place in it }
    FFiles: TArray<TComparedFile>;
    procedure ShowFiles;
  end;

{ asks for the folder; APassword: what is known of it }
procedure CompareWithDialog(const AArchive, APassword: string; ACodePage: Integer);

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  Vcl.SelectDirectory,
  LumiZip.Types,
  LumiZip.Engine,
  LumiZip.Shell,
  ProgressForm;
{$ENDREGION}

{$R *.form}

const
  Captions: array[TDifference] of string = ('내용이 다른 파일', '압축 파일에만 있는 파일', '폴더에만 있는 파일',
    '비교하지 못한 파일', '같은 파일');

procedure CompareWithDialog(const AArchive, APassword: string; ACodePage: Integer);
begin
  { mostly it is beside the archive }
  var Start := ExtractFilePath(AArchive) + ArchiveStem(AArchive);
  if not DirectoryExists(Start) then
    Start := ExtractFileDir(AArchive);
  if not SelectDir(Tr('비교할 폴더 선택'), Start, var Folder) then
    Exit;
  var Files: TArray<TComparedFile> := nil;
  var Compared := False;
  var Options := Default(TJobOptions);
  Options.Password := APassword;
  RunJob(Tr('폴더와 비교'),
    procedure(AState: TJobState)
    begin
      var Archive := OpenArchive(AArchive, ACodePage, AState, APassword);
      try
        Files := CompareWithFolder(Archive, Folder, AState);
        Compared := True;
      finally
        Archive.Free;
      end;
    end, Options, var Problems);
  { files that could not be read are in the list too }
  if not Compared then
    Exit;
  var Window := TCompareWindow.Create(nil);
  try
    Window.FFiles := Files;
    Window.ArchiveLabel.Caption := AArchive;
    Window.FolderLabel.Caption := Folder;
    Window.ShowModal;
  finally
    Window.Free;
  end;
end;

procedure TCompareWindow.WindowShow(Sender: TObject);
begin
  List.HeaderSort := False;
  List.GroupColumn := 5;
  var Same := CountOf(FFiles, dfSame);
  SameBox.Enabled := Same > 0;
  var Parts := '';
  for var Difference := Low(TDifference) to High(TDifference) do
  begin
    var Count := CountOf(FFiles, Difference);
    if Count > 0 then
      Parts := Parts + (if Parts = '' then '' else ', ') + Format(Tr('%s %s개'), [Tr(Captions[Difference]), NumberText(Count)]);
  end;
  SummaryLabel.Caption := if FFiles = nil then Tr('비교할 파일이 없습니다.')
    else if Same = Length(FFiles) then Format(Tr('파일 %s개가 모두 같습니다.'), [NumberText(Same)])
    else Parts;
  ShowFiles;
end;

function DateText(ATime: TDateTime): string;
begin
  Result := if ATime > 0 then FormatDateTime('yyyy-mm-dd hh:nn', ATime) else '';
end;

function KnownSize(ASize: Int64): string;
begin
  Result := if ASize >= 0 then SizeText(ASize) else '';
end;

procedure TCompareWindow.ShowFiles;
begin
  List.BeginUpdate;
  List.Items.BeginUpdate;
  try
    List.ClearItems;
    for var Entry in FFiles do
    begin
      if (Entry.Difference = dfSame) and not SameBox.Checked then
        Break;
      var Item := List.AddItem(Entry.Path);
      Item.ImageIndex := FileIconIndex(Entry.Path, False);
      Item.SubItems.Add(KnownSize(Entry.ArchiveSize));
      Item.SubItems.Add(DateText(Entry.ArchiveTime));
      Item.SubItems.Add(KnownSize(Entry.DiskSize));
      Item.SubItems.Add(DateText(Entry.DiskTime));
      Item.SubItems.Add(Tr(Captions[Entry.Difference]));
    end;
  finally
    List.Items.EndUpdate;
    List.EndUpdate;
  end;
  ListSelect(nil);
end;

procedure TCompareWindow.SameClick(Sender: TObject);
begin
  ShowFiles;
end;

procedure TCompareWindow.ListSelect(Sender: TObject);
begin
  var Row := List.SelectedIndex;
  ShowButton.Enabled := (Row >= 0) and (Row <= High(FFiles)) and (FFiles[Row].DiskPath <> '');
end;

procedure TCompareWindow.ListDblClick(ASender: TObject; AIndex: Integer);
begin
  if (AIndex >= 0) and (AIndex <= High(FFiles)) and (FFiles[AIndex].DiskPath <> '') then
    ShowInFolder(FFiles[AIndex].DiskPath);
end;

procedure TCompareWindow.ShowClick(Sender: TObject);
begin
  ListDblClick(nil, List.SelectedIndex);
end;

end.
