unit DuplicatesForm;

{ Files with the same contents in some folders, and what to do with them. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  Vcl.Forms,
  Vcl.Base.Controls,
  Vcl.Labels,
  Vcl.Edit,
  Vcl.ComboBox,
  Vcl.ListView,
  Vcl.Panel,
  Vcl.Buttons,
  LumiZip.Duplicates,
  Vcl.Shell.ShellCtrls,
  LumiZip.FileViews,
  LumiZip.DialogForms;
{$ENDREGION}

type
  TDuplicatesWindow = class(TDialogForm)
  published
    FolderLabel: TLabel;
    FolderEdit: TEdit;
    AddFolderButton: TButton;
    SizeLabel: TLabel;
    SizeCombo: TComboBox;
    FindButton: TButton;
    List: TListView;
    RuleLabel: TLabel;
    RuleCombo: TComboBox;
    SummaryLabel: TLabel;
    ShowButton: TButton;
    DeleteButton: TButton;
    CloseButton: TButton;
    Footer: TPanel;
    procedure WindowShow(Sender: TObject);
    procedure WindowDropFiles(Sender: TObject; const AFiles: TArray<string>; X, Y: Single);
    procedure FolderChange(Sender: TObject);
    procedure AddFolderClick(Sender: TObject);
    procedure FindClick(Sender: TObject);
    procedure RuleChange(Sender: TObject);
    procedure ListSelect(Sender: TObject);
    procedure ListMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure ListKeyUp(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure ListDblClick(ASender: TObject; AIndex: Integer);
    procedure ShowClick(Sender: TObject);
    procedure DeleteClick(Sender: TObject);
  private
    FGroups: TArray<TDuplicateGroup>;
    { the row of each group's first file }
    FFirst: TArray<Integer>;
    FSearched: Boolean;
    procedure AddFolder(const AFolder: string);
    procedure ShowGroups;
    procedure ShowSummary;
    function FileOf(ARow: Integer): TFoundFile;
  end;

procedure FindDuplicatesWithDialog;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.StrUtils,
  System.DateUtils,
  System.UITypes,
  Winapi.Windows,
  Vcl.Dialogs,
  Vcl.SelectDirectory,
  LumiZip.Types,
  LumiZip.Engine,
  LumiZip.Files,
  LumiZip.Shell,
  ProgressForm;
{$ENDREGION}

{$R *.form}

type
  TSizeChoice = record
    Caption: string;
    Size: Int64;
  end;

  TKeepRule = (krNone, krOldest, krNewest, krShortest);

const
  Sizes: array[0..4] of TSizeChoice = (
    (Caption: '모든 크기'; Size: 1),
    (Caption: '100KB 이상'; Size: 100 * 1024),
    (Caption: '1MB 이상'; Size: 1024 * 1024),
    (Caption: '10MB 이상'; Size: 10 * 1024 * 1024),
    (Caption: '100MB 이상'; Size: 100 * 1024 * 1024));

  Rules: array[TKeepRule] of string = ('직접 고르기', '가장 오래된 파일 남기기', '가장 최근 파일 남기기',
    '경로가 가장 짧은 파일 남기기');

procedure FindDuplicatesWithDialog;
begin
  var Window := TDuplicatesWindow.Create(nil);
  try
    Window.ShowModal;
  finally
    Window.Free;
  end;
end;

procedure TDuplicatesWindow.WindowShow(Sender: TObject);
begin
  { the files of a group stay together }
  List.HeaderSort := False;
  List.ShowCheckBoxes := True;
  List.GroupColumn := 4;
  for var Choice in Sizes do
    SizeCombo.Items.Add(Tr(Choice.Caption));
  SizeCombo.ItemIndex := 0;
  for var Rule in Rules do
    RuleCombo.Items.Add(Tr(Rule));
  RuleCombo.ItemIndex := 0;
  FolderChange(nil);
  ShowSummary;
end;

function FoldersOf(const AText: string): TArray<string>;
begin
  Result := nil;
  for var Part in AText.Split([';']) do
    if Part.Trim <> '' then
      Result := Result + [Part.Trim];
end;

procedure TDuplicatesWindow.AddFolder(const AFolder: string);
begin
  if MatchText(AFolder, FoldersOf(FolderEdit.Text)) then
    Exit;
  FolderEdit.Text := if FolderEdit.Text.Trim = '' then AFolder else FolderEdit.Text.Trim.TrimRight([';']) + ';' + AFolder;
  FolderChange(nil);
end;

procedure TDuplicatesWindow.WindowDropFiles(Sender: TObject; const AFiles: TArray<string>; X, Y: Single);
begin
  for var Path in AFiles do
    if DirectoryExists(Path) then
      AddFolder(Path);
end;

procedure TDuplicatesWindow.AddFolderClick(Sender: TObject);
begin
  if SelectDir(Tr('찾을 폴더 선택'), '', var Folder) then
    AddFolder(Folder);
end;

procedure TDuplicatesWindow.FolderChange(Sender: TObject);
begin
  FindButton.Enabled := FoldersOf(FolderEdit.Text) <> nil;
end;

procedure TDuplicatesWindow.FindClick(Sender: TObject);
begin
  var Folders := FoldersOf(FolderEdit.Text);
  var Smallest := Sizes[SizeCombo.ItemIndex].Size;
  var Found: TArray<TDuplicateGroup> := nil;
  if RunJob(Tr('중복 파일 찾기'),
    procedure(AState: TJobState)
    begin
      Found := FindDuplicates(Folders, Smallest, AState);
    end) <> joDone then
    Exit;
  FGroups := Found;
  FSearched := True;
  ShowGroups;
  { what the rule says holds for what was found now }
  RuleChange(nil);
end;

function TimeText(ATime: Int64): string;
var
  Local: TFileTime;
  Parts: TSystemTime;
begin
  var Given: TFileTime;
  Given.dwLowDateTime := Cardinal(ATime and $FFFFFFFF);
  Given.dwHighDateTime := Cardinal(ATime shr 32);
  if not FileTimeToLocalFileTime(Given, Local) or not FileTimeToSystemTime(Local, Parts) then
    Exit('');
  Result := FormatDateTime('yyyy-mm-dd hh:nn', SystemTimeToDateTime(Parts));
end;

procedure TDuplicatesWindow.ShowGroups;
begin
  List.BeginUpdate;
  List.Items.BeginUpdate;
  try
    List.ClearItems;
    SetLength(FFirst, Length(FGroups));
    for var I := 0 to High(FGroups) do
    begin
      FFirst[I] := List.Items.Count;
      { the number keeps two groups that look the same apart }
      var Caption := Format(Tr('%s. 파일 %s개, 각 %s'), [NumberText(I + 1), NumberText(Length(FGroups[I])),
        SizeText(FGroups[I][0].Size)]);
      for var Entry in FGroups[I] do
      begin
        var Item := List.AddItem(ExtractFileName(Entry.Path));
        Item.ImageIndex := FileIconIndex(Entry.Path, False);
        Item.SubItems.Add(SizeText(Entry.Size));
        Item.SubItems.Add(TimeText(Entry.Time));
        Item.SubItems.Add(ExtractFileDir(Entry.Path));
        Item.SubItems.Add(Caption);
      end;
    end;
  finally
    List.Items.EndUpdate;
    List.EndUpdate;
  end;
  ShowSummary;
end;

{ in place of the first a better one is kept }
function IsBetter(const AFile, AThan: TFoundFile; ARule: TKeepRule): Boolean;
begin
  Result := if ARule = krOldest then AFile.Time < AThan.Time
    else if ARule = krNewest then AFile.Time > AThan.Time
    else Length(AFile.Path) < Length(AThan.Path);
end;

procedure TDuplicatesWindow.RuleChange(Sender: TObject);
begin
  var Rule := TKeepRule(RuleCombo.ItemIndex);
  List.BeginUpdate;
  try
    for var I := 0 to High(FGroups) do
    begin
      var Kept := 0;
      for var K := 1 to High(FGroups[I]) do
        if IsBetter(FGroups[I][K], FGroups[I][Kept], Rule) then
          Kept := K;
      for var K := 0 to High(FGroups[I]) do
        List.Items[FFirst[I] + K].Checked := (Rule <> krNone) and (K <> Kept);
    end;
  finally
    List.EndUpdate;
  end;
  ShowSummary;
end;

procedure TDuplicatesWindow.ShowSummary;
begin
  var Count := 0;
  var Size: Int64 := 0;
  for var I := 0 to High(FGroups) do
    for var K := 0 to High(FGroups[I]) do
      if List.Items[FFirst[I] + K].Checked then
      begin
        Inc(Count);
        Inc(Size, FGroups[I][0].Size);
      end;
  DeleteButton.Enabled := Count > 0;
  ShowButton.Enabled := List.SelectedIndex >= 0;
  SummaryLabel.Caption := if not FSearched then Tr('폴더를 고르고 찾기를 누르세요. 여러 폴더는 ;로 나눕니다.')
    else if FGroups = nil then Tr('내용이 같은 파일이 없습니다.')
    else if Count = 0 then Format(Tr('같은 파일 묶음 %s개, 줄일 수 있는 크기 %s'), [NumberText(Length(FGroups)),
      SizeText(WastedSize(FGroups))])
    else Format(Tr('지울 파일 %s개, %s'), [NumberText(Count), SizeText(Size)]);
end;

procedure TDuplicatesWindow.ListSelect(Sender: TObject);
begin
  ShowSummary;
end;

procedure TDuplicatesWindow.ListMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  ShowSummary;
end;

procedure TDuplicatesWindow.ListKeyUp(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  ShowSummary;
end;

function TDuplicatesWindow.FileOf(ARow: Integer): TFoundFile;
begin
  var Group := High(FFirst);
  while FFirst[Group] > ARow do
    Dec(Group);
  Result := FGroups[Group][ARow - FFirst[Group]];
end;

procedure TDuplicatesWindow.ListDblClick(ASender: TObject; AIndex: Integer);
begin
  if (AIndex >= 0) and (AIndex < List.Items.Count) then
    ShowInFolder(FileOf(AIndex).Path);
end;

procedure TDuplicatesWindow.ShowClick(Sender: TObject);
begin
  ListDblClick(nil, List.SelectedIndex);
end;

procedure TDuplicatesWindow.DeleteClick(Sender: TObject);
begin
  var Chosen: TArray<TDuplicateGroup> := nil;
  var Kept: TArray<TDuplicateGroup> := nil;
  var Paths: TArray<string> := nil;
  var Size: Int64 := 0;
  for var I := 0 to High(FGroups) do
  begin
    var Goes, Stays: TDuplicateGroup;
    Goes := nil;
    Stays := nil;
    for var K := 0 to High(FGroups[I]) do
      if List.Items[FFirst[I] + K].Checked then
        Goes := Goes + [FGroups[I][K]]
      else
        Stays := Stays + [FGroups[I][K]];
    if Goes = nil then
      Continue;
    if Stays = nil then
    begin
      List.SelectedIndex := FFirst[I];
      raise EArchiveProblem.Create(Tr('묶음마다 파일 하나는 남겨야 합니다: ') + ExtractFileName(Goes[0].Path));
    end;
    Insert(Goes, Chosen, Length(Chosen));
    Insert(Stays, Kept, Length(Kept));
    for var Entry in Goes do
    begin
      Paths := Paths + [Entry.Path];
      Inc(Size, Entry.Size);
    end;
  end;
  if Paths = nil then
    Exit;
  var Recycle := CanRecycle(Paths);
  if MessageDlg(Format(if Recycle then Tr('파일 %s개(%s)를 휴지통으로 보내시겠습니까?')
    else Tr('파일 %s개(%s)를 완전히 삭제하시겠습니까? 휴지통이 없는 드라이브가 있어 되돌릴 수 없습니다.'),
    [NumberText(Length(Paths)), SizeText(Size)]), if Recycle then mtConfirmation else mtWarning, [mbYes, mbNo], 0, mbNo) <> mrYes then
    Exit;

  RunJob(Tr('중복 파일 삭제'),
    procedure(AState: TJobState)
    begin
      var Sure: TArray<string> := nil;
      for var I := 0 to High(Chosen) do
      begin
        AState.Check;
        { the one that stays may have been changed or deleted since it was compared }
        var Safe := False;
        for var Entry in Kept[I] do
          Safe := Safe or IsUnchanged(Entry);
        for var Entry in Chosen[I] do
          if Safe and IsUnchanged(Entry) then
            Sure := Sure + [Entry.Path]
          else
            AState.AddProblem(Tr('찾은 뒤에 바뀌어 지우지 않았습니다: ') + Entry.Path);
      end;
      RemoveFiles(Sure, Recycle);
    end);

  { what is still there }
  var Rest: TArray<TDuplicateGroup> := nil;
  for var Group in FGroups do
  begin
    var Left: TDuplicateGroup := nil;
    for var Entry in Group do
      if IsUnchanged(Entry) then
        Left := Left + [Entry];
    if Length(Left) > 1 then
      Insert(Left, Rest, Length(Rest));
  end;
  FGroups := Rest;
  RuleCombo.ItemIndex := 0;
  ShowGroups;
end;

end.
