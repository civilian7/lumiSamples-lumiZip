unit MainForm;

{ The main window: the start screen, and an open archive as a tree of folders and a list of files. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.Types,
  System.UITypes,
  System.Actions,
  System.Generics.Collections,
  Winapi.Messages,
  Vcl.Base.Forms,
  Vcl.WinControls,
  Vcl.Controls,
  Vcl.Forms,
  Vcl.ActionList,
  Vcl.Bar,
  Vcl.StatusBar,
  Vcl.Panel,
  Vcl.Buttons,
  Vcl.TreeView,
  Vcl.ListView,
  Vcl.Splitter,
  Vcl.Memo,
  Vcl.Labels,
  Vcl.Edit,
  Vcl.Timers,
  Vcl.Breadcrumb,
  Vcl.Direct2D,
  Vcl.Style,
  Launcher.Prompt,
  LumiZip.Types,
  LumiZip.Zip,
  LumiZip.Operations,
  LumiZip.Preview,
  LumiZip.FileViews,
  LumiZip.StartView,
  ProgressForm;
{$ENDREGION}

type
  { a line of the list. A folder need not have an item of its own in the archive }
  TRow = class
    Path: string;
    Item: TArchiveItem;
    Folder: Boolean;
    function Name: string;
  end;

  { a file from the archive that was opened in its program; when it is changed there, it can be put back }
  TOpenedFile = record
    DiskPath: string;
    ItemPath: string;
    Age: TDateTime;
  end;

  { what the application has in its title bar, on a ground of its own: a long caption ends before it }
  TTitleTools = class(TCustomControl)
  protected
    function PaintedBgColor: TColor; override;
    procedure DoPaintD2D(ACanvas: TD2DCanvas); override;
  end;

  { to what this program was made with. A link of the platform has no line under it }
  TStudioLink = class(TLinkLabel)
  private
    FHot: Boolean;
    procedure CMMouseEnter(var Message: TMessage); message CM_MOUSEENTER;
    procedure CMMouseLeave(var Message: TMessage); message CM_MOUSELEAVE;
  protected
    procedure DoPaintD2D(ACanvas: TD2DCanvas); override;
  public
    constructor Create(AOwner: TComponent); override;
  end;

  TMainWindow = class(TForm)
  published
    TitleBar: TTitleBar;
    StyleButton: TButton;
    MoreButton: TButton;
    CommandBar: TToolBar;
    SearchEdit: TEdit;
    PathBar: TPanel;
    UpButton: TButton;
    StatusBar: TStatusBar;
    StartPanel: TPanel;
    WorkPanel: TPanel;
    Tree: TTreeView;
    TreeSplitter: TSplitter;
    DetailsPanel: TPanel;
    DetailsSplitter: TSplitter;
    DetailName: TLabel;
    Key1: TLabel;
    Value1: TLabel;
    Key2: TLabel;
    Value2: TLabel;
    Key3: TLabel;
    Value3: TLabel;
    Key4: TLabel;
    Value4: TLabel;
    Key5: TLabel;
    Value5: TLabel;
    Key6: TLabel;
    Value6: TLabel;
    Key7: TLabel;
    Value7: TLabel;
    Key8: TLabel;
    Value8: TLabel;
    CommentMemo: TMemo;
    List: TListView;
    SearchTimer: TTimer;
    ListMenu: TPopupMenu;
    PageMenu: TPopupMenu;
    PictureMenu: TPopupMenu;
    MoreMenu: TPopupMenu;
    RecentMenu: TPopupMenu;
    Actions: TActionList;
    ActOpen: TAction;
    ActView: TAction;
    ActCloseArchive: TAction;
    ActNew: TAction;
    ActNewWindow: TAction;
    ActNewAdmin: TAction;
    ActSaveAs: TAction;
    ActDeleteArchive: TAction;
    ActEraseArchive: TAction;
    ActShowFolder: TAction;
    ActTest: TAction;
    ActScan: TAction;
    ActExtractNow: TAction;
    ActExtract: TAction;
    ActExit: TAction;
    ActRename: TAction;
    ActAddFiles: TAction;
    ActAddFolder: TAction;
    ActDeleteFiles: TAction;
    ActEditComment: TAction;
    ActCopy: TAction;
    ActPaste: TAction;
    ActCopyPath: TAction;
    ActSelectAll: TAction;
    ActFind: TAction;
    ActGoUp: TAction;
    ActOptions: TAction;
    ActPasswords: TAction;
    ActShowTree: TAction;
    ActShowDetails: TAction;
    ActShowStatus: TAction;
    ActViewLargeIcon: TAction;
    ActViewSmallIcon: TAction;
    ActViewList: TAction;
    ActViewReport: TAction;
    ActColumns: TAction;
    ActOnTop: TAction;
    ActRepair: TAction;
    ActChecksum: TAction;
    ActUpdate: TAction;
    ActHelp: TAction;
    ActAbout: TAction;
    procedure OpenExecute(Sender: TObject);
    procedure CloseArchiveExecute(Sender: TObject);
    procedure NewExecute(Sender: TObject);
    procedure NewWindowExecute(Sender: TObject);
    procedure NewAdminExecute(Sender: TObject);
    procedure SaveAsExecute(Sender: TObject);
    procedure DeleteArchiveExecute(Sender: TObject);
    procedure EraseArchiveExecute(Sender: TObject);
    procedure ShowFolderExecute(Sender: TObject);
    procedure TestExecute(Sender: TObject);
    procedure ScanExecute(Sender: TObject);
    procedure ExtractNowExecute(Sender: TObject);
    procedure ExtractExecute(Sender: TObject);
    procedure ExitExecute(Sender: TObject);
    procedure RenameExecute(Sender: TObject);
    procedure AddFilesExecute(Sender: TObject);
    procedure AddFolderExecute(Sender: TObject);
    procedure DeleteFilesExecute(Sender: TObject);
    procedure EditCommentExecute(Sender: TObject);
    procedure CopyExecute(Sender: TObject);
    procedure PasteExecute(Sender: TObject);
    procedure CopyPathExecute(Sender: TObject);
    procedure SelectAllExecute(Sender: TObject);
    procedure FindExecute(Sender: TObject);
    procedure GoUpExecute(Sender: TObject);
    procedure OptionsExecute(Sender: TObject);
    procedure PasswordsExecute(Sender: TObject);
    procedure ShowTreeExecute(Sender: TObject);
    procedure ShowDetailsExecute(Sender: TObject);
    procedure ShowStatusExecute(Sender: TObject);
    procedure ViewLargeIconExecute(Sender: TObject);
    procedure ViewSmallIconExecute(Sender: TObject);
    procedure ViewListExecute(Sender: TObject);
    procedure ViewReportExecute(Sender: TObject);
    procedure ColumnsExecute(Sender: TObject);
    procedure OnTopExecute(Sender: TObject);
    procedure RepairExecute(Sender: TObject);
    procedure ChecksumExecute(Sender: TObject);
    procedure UpdateExecute(Sender: TObject);
    procedure HelpExecute(Sender: TObject);
    procedure AboutExecute(Sender: TObject);
    procedure WindowCreate(Sender: TObject);
    procedure WindowClose(Sender: TObject);
    procedure WindowActivate(Sender: TObject);
    procedure WindowCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure WindowDropFiles(Sender: TObject; const AFiles: TArray<string>; X, Y: Single);
    procedure ActionsUpdate(Action: TBasicAction; var Handled: Boolean);
    procedure MoreClick(Sender: TObject);
    procedure PageClick(Sender: TObject);
    procedure ListMenuPopup(Sender: TObject);
    procedure RecentMenuPopup(Sender: TObject);
    procedure PlaceTitleTools(Sender: TObject);
    procedure ViewExecute(Sender: TObject);
    procedure DetailsResize(Sender: TObject);
    procedure SearchChange(Sender: TObject);
    procedure SearchKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure SearchTick(Sender: TObject);
    procedure CrumbClick(ASender: TObject; AIndex: Integer; AItem: TBreadcrumbItem);
    procedure StyleClick(Sender: TObject);
    procedure PictureClick(Sender: TObject);
    procedure LogoClick(Sender: TObject);
    function PictureChoice(APicture: TStartPicture): TMenuClickEvent;
    procedure ShowStartPicture;
    procedure RecentOpenClick(Sender: TObject);
    procedure RecentExtractClick(Sender: TObject);
    procedure RecentFolderClick(Sender: TObject);
    procedure RecentRemoveClick(Sender: TObject);
    procedure RecentMissingClick(Sender: TObject);
    procedure RecentClearClick(Sender: TObject);
    procedure ListDrawCell(ASender: TObject; AD2D: TD2DCanvas; ARow, AColumn: Integer; const ARect: TRect;
      const AText: string; AAlignment: TAlignment; AColor: TColor; var AHandled: Boolean);
    procedure ExtractHereClick(Sender: TObject);
    procedure ExtractNamedClick(Sender: TObject);
    procedure TreeSelected(ANode: TTreeNode);
    procedure ListSelect(Sender: TObject);
    procedure ListDblClick(ASender: TObject; AIndex: Integer);
    procedure ListKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure ListMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure ListMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure ListMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure OpenItemClick(Sender: TObject);
  private
    { made in code: the designer does not know it }
    PathCrumbs: TBreadcrumb;
    FPreview: TFilePreview;
    FStart: TStartPage;
    FTitleTools: TTitleTools;
    FStudio: TStudioLink;
    FChip: TUpdateChip;
    { lines of ShowDetails }
    FDetailCount: Integer;
    FArchive: TArchive;
    FFolder: string;
    { find results in place of a folder }
    FFinding: Boolean;
    FFindText: string;
    FCodePage: Integer;
    { of the open archive: its files, their size, and that of the archive in all its volumes }
    FFileCount: Integer;
    FFileSize: Int64;
    FDiskSize: Int64;
    FVolumeCount: Integer;
    { without a launcher there is nothing to update }
    FCanUpdate: Boolean;
    FNodes: TDictionary<string, TTreeNode>;
    FFilling: Boolean;
    { the column of each place in the list }
    FColumns: TArray<Integer>;
    FSortColumn: Integer;
    FSortDown: Boolean;
    { the selection before the button went down: a click makes it a single item, but a drag takes all of it }
    FSettled: TArray<string>;
    FPressed: string;
    FPressPoint: TPointF;
    FDragging: Boolean;
    FOpened: TList<TOpenedFile>;
    FAskingBack: Boolean;
    procedure ApplySettings;
    procedure ApplyColumns;
    procedure ApplyView;
    procedure FillRecent;
    procedure StartCommand(ACommand: TStartCommand);
    procedure ForgetRecent(const AFileName: string);
    { from the start page or the menu: it may be gone since }
    procedure OpenKnownFile(const AFileName: string);
    procedure ExtractFile(const AFileName: string);
    function RecentClick(const AFileName: string): TMenuClickEvent;
    function HasPages: Boolean;
    function ReadWithPage(ACodePage: Integer): TMenuClickEvent;
    { once for each archive: it reads the disk and every item }
    procedure CountArchive;
    procedure FillTree;
    function NodeOf(const AFolder: string): TTreeNode;
    procedure GoToFolder(const AFolder: string);
    procedure FillList;
    procedure SortList;
    function ColumnText(ARow: TRow; AColumn: Integer): string;
    procedure ShowPath;
    { of the selected file; with none selected, of the archive }
    procedure ShowDetails;
    procedure PlaceDetails(Sender: TObject);
    procedure ShowTotals;
    procedure UpdateButtons;
    procedure AddUpdateChip;
    procedure WMNCHitTest(var Message: TWMNCHitTest); message WM_NCHITTEST;
    procedure ShowProblem(Sender: TObject; E: Exception);
    procedure ExtractWith(const ARequest: TExtractRequest);
    function RequestFor(ATarget: TExtractTarget): TExtractRequest;
    procedure CloseArchive;
    function LoadArchive(const AFileName, APassword, AFolder: string): Boolean;
    procedure Reload(const AName, APassword: string);
    function Selection: TArray<string>;
    { of the items of ABase that were selected; '' while finding }
    function SelectionBase: string;
    procedure OpenRow(ARow: TRow);
    function Edit(AAdding: Boolean; const AEdit: TZipEdit): TJobOutcome;
    function AskBack(ALeaving: Boolean): Boolean;
    function PutBack(const AOpened: TOpenedFile): Boolean;
    function SaveElsewhere(const AFileName: string): Boolean;
    procedure AddPaths(const APaths: TArray<string>);
    procedure ExtractTo(ATarget: TExtractTarget);
    procedure DeleteWholeArchive(ARecycle: Boolean);
    procedure SetViewStyle(AStyle: TListViewStyle);
  public
    destructor Destroy; override;
    procedure OpenFile(const AFileName: string);
  end;

var
  MainWindow: TMainWindow;

implementation

{$REGION 'uses'}
uses
  System.StrUtils,
  System.Math,
  System.IOUtils,
  System.Generics.Defaults,
  Winapi.Windows,
  Winapi.ShellAPI,
  Vcl.Styles,
  Vcl.Themes,
  Vcl.Svg,
  Vcl.Clipbrd,
  Vcl.Dialogs,
  Vcl.InputDialog,
  Vcl.SelectDirectory,
  Vcl.Shell.DragFiles,
  Launcher.Client,
  LumiZip.Volumes,
  LumiZip.Engine,
  LumiZip.Settings,
  LumiZip.Shell,
  LumiZip.StylePopup,
  CompressForm,
  ViewerForm,
  ExtractForm,
  OptionsForm,
  PasswordListForm,
  AboutForm,
  CommentForm,
  ChecksumForm,
  RepairForm,
  ItemsForm,
  DropForm;
{$ENDREGION}

{$R *.form}

const
  ProgramName = 'lumiZip';
  PageCodes: array[0..7] of Integer = (0, 65001, 949, 932, 936, 950, 1252, 1251);
  PageNames: array[0..7] of string = ('자동', '유니코드 (UTF-8)', '한국어 (949)', '일본어 (932)', '중국어 간체 (936)',
    '중국어 번체 (950)', '서유럽어 (1252)', '키릴 문자 (1251)');
  { the largest picture the preview reads }

  ColumnName = 0;
  ColumnSize = 1;
  ColumnPacked = 2;
  ColumnRatio = 3;
  ColumnType = 4;
  ColumnModified = 5;
  ColumnMethod = 6;
  ColumnEncryption = 7;
  ColumnCrc = 8;
  ColumnAttributes = 9;
  ColumnComment = 10;
  ColumnFolder = 11;
  ColumnNames: array[0..11] of string = ('이름', '크기', '압축 크기', '압축률', '종류', '수정한 날짜', '압축 방식',
    '암호 방식', 'CRC', '속성', '파일 설명', '폴더');
  ColumnWidths: array[0..11] of Integer = (236, 80, 80, 64, 104, 126, 90, 90, 80, 60, 140, 160);

type
  { what is under the pointer is not public }
  TListAccess = class(TListView);

function TRow.Name: string;
begin
  Result := Copy(Path, LastDelimiter('/', Path) + 1);
end;

function ParentOf(const APath: string): string;
begin
  Result := Copy(APath, 1, LastDelimiter('/', APath) - 1);
end;

procedure StartProgram(const AVerb, AParameters: string);
begin
  ShellExecute(0, PChar(AVerb), PChar(ParamStr(0)), PChar(AParameters), nil, SW_SHOWNORMAL);
end;

procedure Tell(const AText: string);
begin
  MessageDlg(AText, mtInformation, [mbOK], 0);
end;

function Confirm(const AText: string): Boolean;
begin
  Result := MessageDlg(AText, mtConfirmation, [mbYes, mbNo], 0) = mrYes;
end;

{ ---- the window ---- }

{ what the user can do something about, without the stack trace }
procedure TMainWindow.ShowProblem(Sender: TObject; E: Exception);
begin
  if E is EArchiveProblem then
  begin
    MessageDlg(E.Message, mtError, [mbOK], 0);
    Exit;
  end;
  { the usual report is only for errors nobody handles }
  Application.OnException := nil;
  try
    Application.HandleException(E);
  finally
    Application.OnException := ShowProblem;
  end;
end;

procedure TMainWindow.WindowCreate(Sender: TObject);
begin
  Application.OnException := ShowProblem;
  ActUpdate.Visible := LauncherFile <> '';
  FNodes := TDictionary<string, TTreeNode>.Create;
  FOpened := TList<TOpenedFile>.Create;
  FSortColumn := ColumnName;
  CommandBar.Padding.Left := 4;
  CommandBar.Padding.Top := 6;
  CommandBar.Padding.Right := 4;
  CommandBar.Padding.Bottom := 6;
  CommandBar.AddControlHost(SearchEdit).Index := CommandBar.FindByName('details').Index;
  { OnExecute, not OnClick: with it the bar draws the line before the arrow }
  CommandBar.FindByName('extract').OnExecute :=
    procedure
    begin
      ExtractNowExecute(nil);
    end;
  FPreview := TFilePreview.Create(Self);
  FPreview.Parent := DetailsPanel;
  FPreview.OnLoaded := PlaceDetails;
  DetailsPanel.Width := EnsureRange(Settings.DetailsWidth, 200, 900);
  PathCrumbs := TBreadcrumb.Create(Self);
  PathCrumbs.Parent := PathBar;
  PathCrumbs.SetBounds(32, 3, Round(PathBar.Width) - 44, 28);
  PathCrumbs.Anchors := [akLeft, akTop, akRight];
  PathCrumbs.OnItemClick := CrumbClick;
  Tree.Width := EnsureRange(Settings.TreeWidth, 80, 600);
  FStart := TStartPage.Create(Self);
  FStart.Menu := RecentMenu;
  FCanUpdate := LauncherFile <> '';
  FStart.OnCommand := StartCommand;
  FStart.OnOpenFile := OpenKnownFile;
  FStart.OnExtractFile := ExtractFile;
  FStart.OnForget := ForgetRecent;
  FStart.PictureButton.OnClick := PictureClick;
  FStart.Align := alClient;
  FStart.Parent := StartPanel;
  FStart.Style := TStartStyle(EnsureRange(Settings.StartStyle, 0, 2));
  FillRecent;
  AddUpdateChip;
  ApplySettings;
  FStart.TakeFocus;
  { once the window is there }
  TThread.ForceQueue(nil,
    procedure
    begin
      WatchForUpdate(Settings.CheckUpdates);
      { without its menu the program is still of use }
      try
        RenewExplorerMenu;
      except
        on Exception do ;
      end;
    end);
end;

destructor TMainWindow.Destroy;
begin
  FArchive.Free;
  FNodes.Free;
  FOpened.Free;
  inherited;
end;

procedure TMainWindow.WindowClose(Sender: TObject);
begin
  Settings.TreeWidth := Round(Tree.Width);
  SaveSettings;
end;

procedure TMainWindow.ApplySettings;
begin
  Application.ColorScheme := TColorScheme(EnsureRange(Settings.ColorScheme, 0, 2));
  FormStyle := if Settings.AlwaysOnTop then fsStayOnTop else fsNormal;
  ShowStartPicture;
  ApplyColumns;
  ApplyView;
  if FArchive <> nil then
    FillList;
end;

procedure TMainWindow.ApplyView;
begin
  var Working := FArchive <> nil;
  StartPanel.Visible := not Working;
  StyleButton.Visible := not Working;
  PlaceTitleTools(nil);
  if Working then
    FStart.Leave
  else
    FStart.Refresh;
  WorkPanel.Visible := Working;
  PathBar.Visible := Working;
  CommandBar.Visible := Working;
  CommandBar.FindByName('details').Checked := Settings.ShowDetails;
  Tree.Visible := Settings.ShowTree;
  TreeSplitter.Visible := Settings.ShowTree;
  DetailsPanel.Visible := Settings.ShowDetails;
  DetailsSplitter.Visible := Settings.ShowDetails;
  StatusBar.Visible := Settings.ShowStatusBar and Working;
  List.ViewStyle := TListViewStyle(EnsureRange(Settings.ViewStyle, 0, 3));
  var InTitle := Working and Settings.FullPathInTitle;
  Caption := (if InTitle then FArchive.FileName + ' - ' else '') + ProgramName + ' ' + OwnVersion;
  { the path bar shows the name; the taskbar and Alt+Tab need it to tell windows apart }
  if Working and not InTitle then
    SetWindowText(Handle, PChar(ExtractFileName(FArchive.FileName) + ' - ' + ProgramName));
  ShowTotals;
end;

{ ---- what can be done now ---- }

{ of the buttons: they have no action, for theirs are shorter captions }
procedure TMainWindow.UpdateButtons;
begin
  if FArchive = nil then
    Exit;
  CommandBar.FindByName('extract').Enabled := FArchive.Items.Count > 0;
  CommandBar.FindByName('test').Enabled := FArchive.Items.Count > 0;
  CommandBar.FindByName('add').Enabled := FArchive.CanModify;
  CommandBar.FindByName('delete').Enabled := FArchive.CanModify and (List.SelectedCount > 0);
  UpButton.Enabled := FFinding or (FFolder <> '');
  var ExtractItem := CommandBar.FindByName('extract');
  ExtractItem.Caption := if List.SelectedCount > 0 then '선택 항목 풀기' else '압축 풀기';
  ExtractItem.SubItems[1].Caption := '"' + ArchiveStem(FArchive.FileName) + '" 폴더에 풀기';
end;

procedure TMainWindow.ActionsUpdate(Action: TBasicAction; var Handled: Boolean);
begin
  Handled := True;
  var Working := FArchive <> nil;
  var Selected := if Working then List.SelectedCount else 0;
  var Item := TAction(Action);
  { these keys are those of the preview while it has the focus }
  if FPreview.HasFocus and ((Item = ActDeleteFiles) or (Item = ActCopy) or (Item = ActPaste) or
    (Item = ActSelectAll)) then
    Item.Enabled := False
  else if (Item = ActCloseArchive) or (Item = ActSaveAs) or (Item = ActDeleteArchive) or (Item = ActEraseArchive) or
    (Item = ActShowFolder) or (Item = ActFind) then
    Item.Enabled := Working
  else if (Item = ActTest) or (Item = ActScan) or (Item = ActExtract) or (Item = ActExtractNow) then
    Item.Enabled := Working and (FArchive.Items.Count > 0)
  else if Item = ActSelectAll then
    Item.Enabled := Working and (List.Items.Count > 0)
  else if Item = ActPaste then
    Item.Enabled := Working and FArchive.CanModify and Clipboard.HasFormat(CF_HDROP)
  else if Item = ActUpdate then
    Item.Enabled := FCanUpdate
  else if Item = ActColumns then
    Item.Enabled := Working and (List.ViewStyle = lvsReport)
  else if (Item = ActAddFiles) or (Item = ActAddFolder) or (Item = ActEditComment) then
    Item.Enabled := Working and FArchive.CanModify
  else if Item = ActDeleteFiles then
    Item.Enabled := Working and FArchive.CanModify and (Selected > 0)
  else if Item = ActRename then
    Item.Enabled := Working and FArchive.CanModify and (Selected = 1)
  else if Item = ActView then
    Item.Enabled := (Selected = 1) and not TRow(List.Items[List.SelectedIndices[0]].Data).Folder
  else if (Item = ActCopy) or (Item = ActCopyPath) then
    Item.Enabled := Selected > 0
  else if Item = ActGoUp then
    Item.Enabled := Working and (FFinding or (FFolder <> ''))
  else if Item = ActOnTop then
    Item.Checked := Settings.AlwaysOnTop
  else if (Item = ActShowTree) or (Item = ActShowDetails) or (Item = ActShowStatus) or (Item = ActViewLargeIcon) or
    (Item = ActViewSmallIcon) or (Item = ActViewList) or (Item = ActViewReport) then
    Item.Enabled := Working;

  if Item = ActShowTree then
    Item.Checked := Settings.ShowTree
  else if Item = ActShowDetails then
    Item.Checked := Settings.ShowDetails
  else if Item = ActShowStatus then
    Item.Checked := Settings.ShowStatusBar
  else if Item = ActViewLargeIcon then
    Item.Checked := List.ViewStyle = lvsLargeIcon
  else if Item = ActViewSmallIcon then
    Item.Checked := List.ViewStyle = lvsSmallIcon
  else if Item = ActViewList then
    Item.Checked := List.ViewStyle = lvsList
  else if Item = ActViewReport then
    Item.Checked := List.ViewStyle = lvsReport;
end;

{ ---- opening ---- }

procedure TMainWindow.CloseArchive;
begin
  StopPreview;
  { the rows and nodes point into it }
  List.Items.Clear;
  Tree.RootNodes.Clear;
  FNodes.Clear;
  FPreview.Clear;
  FreeAndNil(FArchive);
  FFolder := '';
  FFinding := False;
  FFindText := '';
  SearchTimer.Enabled := False;
  SearchEdit.Text := '';
  SearchTimer.Enabled := False;
  FSettled := nil;
  FOpened.Clear;
end;

function TMainWindow.LoadArchive(const AFileName, APassword, AFolder: string): Boolean;
begin
  var Name := AFileName;
  var CodePage := FCodePage;
  var Password := APassword;
  var Loaded: TArchive := nil;
  RunJob(ExtractFileName(Name) + ' 열기',
    procedure(AState: TJobState)
    begin
      Loaded := OpenArchive(Name, CodePage, AState, Password);
    end);
  Result := Loaded <> nil;
  if not Result then
    Exit;
  var Opened := FOpened.ToArray;
  var Same := (FArchive <> nil) and SameText(FArchive.FileName, Loaded.FileName);
  CloseArchive;
  FArchive := Loaded;
  if Same then
    FOpened.AddRange(Opened);
  CountArchive;
  FillTree;
  ApplyView;
  GoToFolder(AFolder);
  if Visible then
    List.SetFocus;
end;

procedure TMainWindow.CountArchive;
begin
  FFileCount := 0;
  FFileSize := 0;
  for var Item in FArchive.Items do
    if Item.Kind <> ikFolder then
    begin
      Inc(FFileCount);
      Inc(FFileSize, Max(0, Item.Size));
    end;
  FDiskSize := 0;
  FVolumeCount := 0;
  for var Part in TVolumes.PartsOf(FArchive.FileName) do
    if FileExists(Part) then
    begin
      Inc(FVolumeCount);
      Inc(FDiskSize, TFile.GetSize(Part));
    end;
end;

procedure TMainWindow.OpenFile(const AFileName: string);
begin
  if not AskBack(True) then
    Exit;
  FCodePage := 0;
  if LoadArchive(ExpandFileName(AFileName), '', '') then
  begin
    Settings.AddRecent(FArchive.FileName);
    SaveSettings;
    FillRecent;
  end;
end;

{ after the archive was changed on disk }
procedure TMainWindow.Reload(const AName, APassword: string);
begin
  var Folder := FFolder;
  var Opened := FOpened.ToArray;
  if not LoadArchive(AName, APassword, Folder) then
  begin
    CloseArchive;
    ApplyView;
  end
  else if FOpened.Count = 0 then
    FOpened.AddRange(Opened);
end;

procedure TMainWindow.OpenExecute(Sender: TObject);
begin
  var Dialog := TOpenDialog.Create(Self);
  try
    Dialog.Filter := '압축 파일|*' + string.Join(';*', ArchiveExtensions) + '|모든 파일|*.*';
    if Dialog.Execute then
      OpenFile(Dialog.FileName);
  finally
    Dialog.Free;
  end;
end;

function TMainWindow.RecentClick(const AFileName: string): TMenuClickEvent;
begin
  var Name := AFileName;
  Result := procedure(Sender: TObject)
    begin
      OpenKnownFile(Name);
    end;
end;

procedure TMainWindow.FillRecent;
begin
  var Menu := MoreMenu.FindByName('recent');
  Menu.Items.Clear;
  for var Name in Settings.Recent do
    Menu.AddItem(MenuText(Name), RecentClick(Name));

  FStart.ShowRecent(Settings.Recent);
  if Settings.Recent = nil then
    Exit;
  Menu.AddItem('-');
  Menu.AddItem('없는 파일 제거(&M)', RecentMissingClick).Enabled := FStart.MissingFiles <> nil;
  Menu.AddItem('목록 지우기(&C)', RecentClearClick);
end;

procedure TMainWindow.RecentOpenClick(Sender: TObject);
begin
  var Name := FStart.SelectedFile;
  if Name <> '' then
    OpenFile(Name);
end;

procedure TMainWindow.RecentExtractClick(Sender: TObject);
begin
  var Name := FStart.SelectedFile;
  if Name <> '' then
    ExtractFile(Name);
end;

procedure TMainWindow.ExtractFile(const AFileName: string);
begin
  var Request := TExtractRequest.Standard(AFileName);
  Request.Target := etSmart;
  ExtractWith(Request);
end;

procedure TMainWindow.StartCommand(ACommand: TStartCommand);
begin
  case ACommand of
    scOpen: OpenExecute(nil);
    scNew: NewExecute(nil);
    scRepair: RepairExecute(nil);
    scChecksum: ChecksumExecute(nil);
    scPasswords: PasswordsExecute(nil);
    scOptions: OptionsExecute(nil);
  end;
end;

procedure TMainWindow.RecentFolderClick(Sender: TObject);
begin
  var Name := FStart.SelectedFile;
  if Name <> '' then
    ShowInFolder(Name);
end;

procedure TMainWindow.RecentRemoveClick(Sender: TObject);
begin
  if FStart.SelectedIsRecent then
    ForgetRecent(FStart.SelectedFile);
end;

procedure TMainWindow.RecentMissingClick(Sender: TObject);
begin
  for var Name in FStart.MissingFiles do
    Settings.RemoveRecent(Name);
  SaveSettings;
  FillRecent;
end;

procedure TMainWindow.RecentClearClick(Sender: TObject);
begin
  Settings.RecentFiles := '';
  SaveSettings;
  FillRecent;
end;

procedure TMainWindow.OpenKnownFile(const AFileName: string);
begin
  if FileExists(AFileName) or (IndexText(AFileName, Settings.Recent) < 0) then
    OpenFile(AFileName)
  else if Confirm('파일이 없습니다. 최근 파일 목록에서 제거할까요?' + sLineBreak + sLineBreak + AFileName) then
    ForgetRecent(AFileName);
end;

procedure TMainWindow.ForgetRecent(const AFileName: string);
begin
  Settings.RemoveRecent(AFileName);
  SaveSettings;
  FillRecent;
end;

{ the look of the start page }
procedure TMainWindow.StyleClick(Sender: TObject);
begin
  var Style := FStart.Style;
  if not ChooseStartStyle(StyleButton, Style) then
    Exit;
  Settings.StartStyle := Ord(Style);
  SaveSettings;
  FStart.Style := Style;
end;

procedure TMainWindow.ShowStartPicture;
begin
  FStart.ShowPicture(TStartPicture(EnsureRange(Settings.StartPicture, 0, Ord(High(TStartPicture)))), LogoFile);
end;

function TMainWindow.PictureChoice(APicture: TStartPicture): TMenuClickEvent;
begin
  var Picture := APicture;
  Result := procedure(Sender: TObject)
    begin
      Settings.StartPicture := Ord(Picture);
      SaveSettings;
      ShowStartPicture;
    end;
end;

procedure TMainWindow.PictureClick(Sender: TObject);
begin
  PictureMenu.Items.Clear;
  PictureMenu.AddItem('로고 파일 고르기(&F)...', LogoClick);
  PictureMenu.AddItem('-');
  PictureMenu.AddItem('남산 (기본)(&N)', PictureChoice(spNamsan)).Checked := Settings.StartPicture = Ord(spNamsan);
  var Own := PictureMenu.AddItem('내 로고(&L)', PictureChoice(spLogo));
  Own.Enabled := FileExists(LogoFile);
  Own.Checked := Settings.StartPicture = Ord(spLogo);
  PictureMenu.AddItem('없음(&X)', PictureChoice(spNone)).Checked := Settings.StartPicture = Ord(spNone);
  var Button := FStart.PictureButton;
  var Place := Button.ClientToScreen(Point(0, Round(Button.Height)));
  PictureMenu.Popup(Place.X, Place.Y);
end;

procedure TMainWindow.LogoClick(Sender: TObject);
begin
  var Dialog := TOpenDialog.Create(Self);
  try
    Dialog.Filter := LogoFilter;
    if not Dialog.Execute then
      Exit;
    if not KeepLogo(Dialog.FileName) then
    begin
      MessageDlg(LogoUnreadable + Dialog.FileName, mtWarning, [mbOK], 0);
      Exit;
    end;
    Settings.StartPictureFile := Dialog.FileName;
  finally
    Dialog.Free;
  end;
  Settings.StartPicture := Ord(spLogo);
  SaveSettings;
  ShowStartPicture;
end;

procedure TMainWindow.MoreClick(Sender: TObject);
begin
  { files come and go meanwhile }
  FillRecent;
  MoreMenu.FindByName('recent').Enabled := Length(Settings.Recent) > 0;
  MoreMenu.FindByName('edit').Enabled := FArchive <> nil;
  var Pages := MoreMenu.FindByName('pages');
  Pages.Enabled := HasPages;
  Pages.Items.Clear;
  for var I := 0 to High(PageCodes) do
    Pages.AddItem(PageNames[I], ReadWithPage(PageCodes[I])).Checked := FCodePage = PageCodes[I];
  var Place := MoreButton.ClientToScreen(Point(0, Round(MoreButton.Height)));
  MoreMenu.Popup(Place.X, Place.Y);
end;

procedure TMainWindow.CloseArchiveExecute(Sender: TObject);
begin
  if not AskBack(True) then
    Exit;
  CloseArchive;
  ApplyView;
end;

procedure TMainWindow.NewWindowExecute(Sender: TObject);
begin
  StartProgram('open', '');
end;

procedure TMainWindow.NewAdminExecute(Sender: TObject);
begin
  StartProgram('runas', if FArchive = nil then '' else '"' + FArchive.FileName + '"');
end;

procedure TMainWindow.ExitExecute(Sender: TObject);
begin
  Close;
end;

procedure TMainWindow.WindowDropFiles(Sender: TObject; const AFiles: TArray<string>; X, Y: Single);
begin
  if FDragging or (AFiles = nil) then
    Exit;
  var CanOpen := (Length(AFiles) = 1) and FileExists(AFiles[0]) and IsArchiveName(AFiles[0]);
  var CanAdd := (FArchive <> nil) and FArchive.CanModify;
  var Answer := if CanOpen and not CanAdd then daOpen
    else if not CanOpen and not CanAdd then daCreate
    else AskDrop(AFiles, CanOpen, CanAdd);
  case Answer of
    daOpen: OpenFile(AFiles[0]);
    daAdd: AddPaths(AFiles);
    daCreate:
      begin
        var Made := CompressFiles(AFiles);
        if (Made <> '') and (FArchive = nil) then
          OpenFile(Made);
      end;
    daNone: ;
  end;
end;

{ ---- the tree ---- }

function TMainWindow.NodeOf(const AFolder: string): TTreeNode;
begin
  if FNodes.TryGetValue(AFolder, Result) then
    Exit;
  Result := NodeOf(ParentOf(AFolder)).AddChild(Copy(AFolder, LastDelimiter('/', AFolder) + 1));
  Result.ImageIndex := FileIconIndex('', True);
  FNodes.Add(AFolder, Result);
end;

procedure TMainWindow.FillTree;
begin
  FFilling := True;
  Tree.BeginUpdate;
  try
    Tree.RootNodes.Clear;
    FNodes.Clear;
    var Folders := THashSet<string>.Create;
    try
      for var Item in FArchive.Items do
      begin
        var Folder := if Item.Kind = ikFolder then Item.Path else ParentOf(Item.Path);
        while (Folder <> '') and Folders.Add(Folder) do
          Folder := ParentOf(Folder);
      end;
      var Sorted := Folders.ToArray;
      TArray.Sort<string>(Sorted, TComparer<string>.Construct(
        function(const ALeft, ARight: string): Integer
        begin
          Result := CompareText(ALeft, ARight);
        end));
      var Root := Tree.RootNodes.Add(ExtractFileName(FArchive.FileName));
      Root.ImageIndex := FileIconIndex(FArchive.FileName, False);
      FNodes.Add('', Root);
      for var Folder in Sorted do
        NodeOf(Folder);
      Root.Expanded := True;
    finally
      Folders.Free;
    end;
  finally
    Tree.EndUpdate;
    FFilling := False;
  end;
end;

procedure TMainWindow.TreeSelected(ANode: TTreeNode);
begin
  if FFilling or (ANode = nil) then
    Exit;
  for var Pair in FNodes do
    if Pair.Value = ANode then
    begin
      if (Pair.Key <> FFolder) or FFinding then
        GoToFolder(Pair.Key);
      Exit;
    end;
end;

procedure TMainWindow.GoToFolder(const AFolder: string);
begin
  FFinding := False;
  FFolder := AFolder;
  { a folder that is gone }
  while (FFolder <> '') and not FNodes.ContainsKey(FFolder) do
    FFolder := ParentOf(FFolder);
  FillList;
  ShowPath;
  FFilling := True;
  try
    var Node := FNodes[FFolder];
    var Above := Node.Parent;
    while Above <> nil do
    begin
      Above.Expanded := True;
      Above := Above.Parent;
    end;
    Tree.SelectNode(Node);
  finally
    FFilling := False;
  end;
end;

procedure TMainWindow.ShowPath;
begin
  PathCrumbs.Items.Clear;
  PathCrumbs.Items.Add(MenuText(ExtractFileName(FArchive.FileName))).Key := '';
  if FFinding then
  begin
    PathCrumbs.Items.Add('찾기: ' + MenuText(FFindText)).Key := FFolder;
    Exit;
  end;
  var Path := '';
  for var Part in FFolder.Split(['/']) do
    if Part <> '' then
    begin
      Path := (if Path = '' then '' else Path + '/') + Part;
      PathCrumbs.Items.Add(MenuText(Part)).Key := Path;
    end;
end;

procedure TMainWindow.CrumbClick(ASender: TObject; AIndex: Integer; AItem: TBreadcrumbItem);
begin
  { the items are made anew by it }
  var Folder := AItem.Key;
  RunOnUi(
    procedure
    begin
      SearchEdit.Text := '';
      GoToFolder(Folder);
    end);
end;

procedure TMainWindow.GoUpExecute(Sender: TObject);
begin
  if FFinding then
  begin
    SearchEdit.Text := '';
    GoToFolder(FFolder);
  end
  else
    GoToFolder(ParentOf(FFolder));
end;

{ ---- the list ---- }

procedure TMainWindow.ApplyColumns;
begin
  List.Items.Clear;
  List.Columns.Clear;
  FColumns := nil;
  for var I := 0 to High(ColumnNames) do
    if (I = ColumnName) or (I < Length(Settings.Columns)) and (Settings.Columns[I + 1] = '1') then
    begin
      List.Columns.Add(ColumnNames[I], ColumnWidths[I],
        if I in [ColumnPacked, ColumnSize, ColumnRatio] then taRightJustify else taLeftJustify);
      FColumns := FColumns + [I];
    end;
end;

{ how much smaller it got }
function RatioText(ASize, APackedSize: Int64): string;
begin
  Result := if (ASize <= 0) or (APackedSize < 0) then ''
    else IntToStr(Max(0, Round(100 - APackedSize * 100 / ASize))) + '%';
end;

function AttributeText(AAttributes: Cardinal): string;
begin
  Result := '';
  if AAttributes and FILE_ATTRIBUTE_READONLY <> 0 then
    Result := Result + 'R';
  if AAttributes and FILE_ATTRIBUTE_HIDDEN <> 0 then
    Result := Result + 'H';
  if AAttributes and FILE_ATTRIBUTE_SYSTEM <> 0 then
    Result := Result + 'S';
  if AAttributes and FILE_ATTRIBUTE_ARCHIVE <> 0 then
    Result := Result + 'A';
end;

function TMainWindow.ColumnText(ARow: TRow; AColumn: Integer): string;
begin
  Result := '';
  if AColumn = ColumnType then
    Exit(FileTypeName(ARow.Name, ARow.Folder));
  var Item := ARow.Item;
  if Item = nil then
    Exit;
  case AColumn of
    ColumnPacked:
      if not ARow.Folder and (Item.PackedSize >= 0) then
        Result := SizeText(Item.PackedSize);
    ColumnSize:
      if not ARow.Folder and (Item.Size >= 0) then
        Result := SizeText(Item.Size);
    ColumnRatio: Result := RatioText(Item.Size, if ARow.Folder then -1 else Item.PackedSize);
    ColumnModified:
      if Item.Modified > 0 then
        Result := FormatDateTime('yyyy-mm-dd hh:nn', Item.Modified);
    ColumnMethod: Result := Item.Method;
    ColumnEncryption: Result := Item.Encryption;
    ColumnCrc:
      if Item.HasCrc and not ARow.Folder then
        Result := IntToHex(Item.Crc, 8);
    ColumnAttributes: Result := AttributeText(Item.Attributes);
    ColumnComment: Result := Item.Comment;
    ColumnFolder: Result := ParentOf(Item.Path);
  end;
end;

procedure TMainWindow.FillList;
var
  Folders: THashSet<string>;

  procedure AddRow(const APath: string; AItem: TArchiveItem; AFolder: Boolean);
  begin
    var Row := TRow.Create;
    Row.Path := APath;
    Row.Item := AItem;
    Row.Folder := AFolder;
    var Line := List.Items.Add(if FFinding then APath else Row.Name);
    Line.Data := Row;
    Line.OwnsData := True;
    Line.ImageIndex := FileIconIndex(Row.Name, AFolder);
    for var I := 1 to High(FColumns) do
      Line.SubItems.Add(ColumnText(Row, FColumns[I]));
  end;

begin
  if FArchive = nil then
    Exit;
  Folders := THashSet<string>.Create;
  List.BeginUpdate;
  try
    List.ClearSelection;
    List.Items.Clear;
    if FFinding then
    begin
      for var Item in FArchive.Items do
        if ContainsText(Item.Name, FFindText) then
          AddRow(Item.Path, Item, Item.Kind = ikFolder);
    end
    else
    begin
      var Prefix := if FFolder = '' then '' else FFolder + '/';
      var Waiting := TDictionary<string, TArchiveItem>.Create;
      try
        for var Item in FArchive.Items do
        begin
          if (Prefix <> '') and not StartsStr(Prefix, Item.Path) then
            Continue;
          var Slash := Pos('/', Item.Path, Length(Prefix) + 1);
          if Slash > 0 then
            Folders.Add(Copy(Item.Path, 1, Slash - 1))
          else if Item.Kind = ikFolder then
          begin
            Folders.Add(Item.Path);
            Waiting.AddOrSetValue(Item.Path, Item);
          end
          else
            AddRow(Item.Path, Item, False);
        end;
        for var Folder in Folders do
        begin
          var Item: TArchiveItem := nil;
          Waiting.TryGetValue(Folder, Item);
          AddRow(Folder, Item, True);
        end;
      finally
        Waiting.Free;
      end;
    end;
    SortList;
  finally
    List.EndUpdate;
    Folders.Free;
  end;
  FSettled := nil;
  ListSelect(nil);
  ShowTotals;
end;

{ a lock at the end of the name of an encrypted file }
procedure TMainWindow.ListDrawCell(ASender: TObject; AD2D: TD2DCanvas; ARow, AColumn: Integer; const ARect: TRect;
  const AText: string; AAlignment: TAlignment; AColor: TColor; var AHandled: Boolean);
begin
  if AColumn <> 0 then
    Exit;
  var Row := TRow(List.Items[ARow].Data);
  if (Row.Item = nil) or not Row.Item.Encrypted then
    Exit;
  AHandled := True;
  var Size := MulDiv(14, CurrentPPI, 96);
  var TextRect := ARect;
  TextRect.Right := ARect.Right - Size - 6;
  TSvgIconRegistry.Draw('lock', AD2D, ARect.Right - Size - 2, ARect.Top + (ARect.Height - Size) div 2, Size, AColor,
    0.6);
  AD2D.DrawTextRect(TextRect, AText, AAlignment, AColor);
end;

procedure TMainWindow.SortList;
begin
  var Column := FSortColumn;
  var Down := FSortDown;
  List.Items.Sort(TComparer<TListItem>.Construct(
    function(const ALeft, ARight: TListItem): Integer
    begin
      var Left := TRow(ALeft.Data);
      var Right := TRow(ARight.Data);
      if Left.Folder <> Right.Folder then
        Exit(if Left.Folder then -1 else 1);
      Result := 0;
      if (Left.Item <> nil) and (Right.Item <> nil) then
        case Column of
          ColumnPacked: Result := CompareValue(Left.Item.PackedSize, Right.Item.PackedSize);
          ColumnSize: Result := CompareValue(Left.Item.Size, Right.Item.Size);
          ColumnRatio: Result := CompareValue(Left.Item.PackedSize / Max(1, Left.Item.Size),
            Right.Item.PackedSize / Max(1, Right.Item.Size));
          ColumnModified: Result := CompareValue(Left.Item.Modified, Right.Item.Modified);
          ColumnName: ;
        else
          Result := CompareText(ColumnText(Left, Column), ColumnText(Right, Column));
        end;
      if Result = 0 then
        Result := CompareText(Left.Path, Right.Path);
      if Down then
        Result := -Result;
    end));
end;

procedure TMainWindow.ShowTotals;

  { a panel with nothing to say is not there }
  procedure Show(const AName, AText: string);
  begin
    var Panel := StatusBar.Panels.Find(AName);
    Panel.Text := AText;
    Panel.Visible := AText <> '';
  end;

begin
  if FArchive = nil then
    Exit;
  UpdateButtons;
  var Indices := List.SelectedIndices;
  var Size: Int64 := 0;
  for var Index in Indices do
  begin
    var Row := TRow(List.Items[Index].Data);
    if (Row.Item <> nil) and (Row.Item.Size > 0) then
      Inc(Size, Row.Item.Size);
  end;
  StatusBar.Panels.Find('items').Text := Format('항목 %d개', [List.Items.Count]) +
    (if Indices = nil then '' else Format('   선택 %d개', [Length(Indices)]) +
      (if Size > 0 then ', ' + SizeText(Size) else ''));
  Show('files', Format('파일 %d개, 폴더 %d개', [FFileCount, FNodes.Count - 1]));
  var Ratio := RatioText(FFileSize, FDiskSize);
  Show('size', SizeText(FFileSize) + ' → ' + SizeText(FDiskSize) + (if Ratio = '' then '' else ' (' + Ratio + ')'));
  Show('page', if not HasPages then ''
    else '파일 이름: ' + PageNames[TArray.IndexOf<Integer>(PageCodes, FCodePage)]);
  var States: TArray<string> := nil;
  if FArchive.HasEncrypted then
    States := States + ['암호'];
  if FVolumeCount > 1 then
    States := States + [Format('분할 %d개', [FVolumeCount])];
  if not FArchive.CanModify then
    States := States + ['읽기 전용'];
  Show('state', string.Join(', ', States));
  Show('total', FArchive.FormatName);
end;

function TMainWindow.Selection: TArray<string>;
begin
  Result := nil;
  if FArchive = nil then
    Exit;
  var Indices := List.SelectedIndices;
  SetLength(Result, Length(Indices));
  for var I := 0 to High(Indices) do
    Result[I] := TRow(List.Items[Indices[I]].Data).Path;
end;

function TMainWindow.SelectionBase: string;
begin
  Result := if FFinding then '' else FFolder;
end;

procedure TMainWindow.ListSelect(Sender: TObject);
begin
  if FArchive = nil then
    Exit;
  { not while the button is down: a press on one of several may begin to drag them all }
  if GetKeyState(VK_LBUTTON) >= 0 then
    FSettled := Selection;
  ShowTotals;
  ShowDetails;
end;

procedure TMainWindow.ShowDetails;
var
  Line: Integer;

  procedure Add(const AKey, AValue: string);
  begin
    if (AValue = '') or (Line > 8) then
      Exit;
    TLabel(FindComponent('Key' + IntToStr(Line))).Caption := AKey;
    var Value := TLabel(FindComponent('Value' + IntToStr(Line)));
    Value.Caption := MenuText(AValue);
    Value.Hint := AValue;
    Inc(Line);
  end;

begin
  if not Settings.ShowDetails or (FArchive = nil) then
    Exit;
  Line := 1;
  var Comment := '';
  var Shown: TArchiveItem := nil;
  if List.SelectedCount = 1 then
  begin
    var Row := TRow(List.Items[List.SelectedIndices[0]].Data);
    DetailName.Caption := MenuText(Row.Name);
    Shown := Row.Item;
    Add('종류', ColumnText(Row, ColumnType));
    if FFinding then
      Add('폴더', ParentOf(Row.Path));
    for var Column in [ColumnSize, ColumnPacked, ColumnRatio, ColumnModified, ColumnMethod, ColumnEncryption,
      ColumnCrc] do
      Add(ColumnNames[Column], ColumnText(Row, Column));
    if Row.Item <> nil then
      Comment := Row.Item.Comment;
  end
  else
  begin
    DetailName.Caption := MenuText(ExtractFileName(FArchive.FileName));
    Add('형식', FArchive.FormatName);
    Add('파일', IntToStr(FFileCount) + '개');
    Add('폴더', IntToStr(FNodes.Count - 1) + '개');
    Add('원본 크기', SizeText(FFileSize));
    Add('파일 크기', SizeText(FDiskSize));
    Add('압축률', RatioText(FFileSize, FDiskSize));
    if FArchive.HasEncrypted then
      Add('암호', '있음');
    Comment := FArchive.Comment;
  end;
  { what the last one had more }
  for var I := Line to 8 do
  begin
    TLabel(FindComponent('Key' + IntToStr(I))).Caption := '';
    TLabel(FindComponent('Value' + IntToStr(I))).Caption := '';
  end;

  FDetailCount := Line - 1;
  CommentMemo.Text := Comment;
  { PlaceDetails follows }
  FPreview.ShowItem(FArchive, Shown);
end;

{ the preview above, as high as the lines and the comment leave room for; without one they begin at the top }
procedure TMainWindow.PlaceDetails(Sender: TObject);
begin
  if (FArchive = nil) or not Settings.ShowDetails then
    Exit;
  var Room := Round(DetailsPanel.Width) - 32;
  var HasComment := CommentMemo.Text <> '';
  var Below := 60 + FDetailCount * 24 + (if HasComment then 110 else 0);
  var Height := Max(120, Round(DetailsPanel.Height) - Below - 16);
  if FPreview.Kind = pkPicture then
    Height := Min(Height, Room * 3 div 4 + 20);
  FPreview.Visible := FPreview.Kind <> pkNone;
  FPreview.SetBounds(16, 12, Room, Height);

  var Top := if FPreview.Visible then Height + 24 else 16;
  DetailName.SetBounds(12, Top, Room + 4, 22);
  for var I := 1 to 8 do
  begin
    TLabel(FindComponent('Key' + IntToStr(I))).Top := Top + 10 + I * 24;
    var Value := TLabel(FindComponent('Value' + IntToStr(I)));
    Value.Top := Top + 10 + I * 24;
    Value.Width := Room - 72;
  end;
  CommentMemo.Visible := HasComment;
  CommentMemo.SetBounds(16, Top + 44 + FDetailCount * 24, Room, 90);
end;

procedure TMainWindow.DetailsResize(Sender: TObject);
begin
  if FPreview = nil then
    Exit;
  Settings.DetailsWidth := Round(DetailsPanel.Width);
  PlaceDetails(nil);
end;

procedure TMainWindow.ViewExecute(Sender: TObject);
begin
  if (FArchive = nil) or (List.SelectedCount <> 1) then
    Exit;
  var Chosen := TRow(List.Items[List.SelectedIndices[0]].Data);
  if Chosen.Folder then
    Exit;
  { the password is asked for before: the viewer only reads }
  if Chosen.Item.Encrypted and (FArchive.Password = '') then
    if not ExtractForUse(FArchive, [Chosen.Path], ParentOf(Chosen.Path), var Files) then
      Exit;

  var Items: TArray<TArchiveItem> := nil;
  var Lines: TArray<Integer> := nil;
  SetLength(Items, List.Items.Count);
  SetLength(Lines, List.Items.Count);
  var Count := 0;
  var Index := 0;
  for var I := 0 to List.Items.Count - 1 do
  begin
    var Row := TRow(List.Items[I].Data);
    if Row.Folder then
      Continue;
    if Row = Chosen then
      Index := Count;
    Items[Count] := Row.Item;
    Lines[Count] := I;
    Inc(Count);
  end;
  SetLength(Items, Count);
  SetLength(Lines, Count);
  var OpenIt := ViewFiles(FArchive, Items, Index);
  List.ClearSelection;
  List.SelectedIndex := Lines[Index];
  ListSelect(nil);
  if OpenIt then
    OpenRow(TRow(List.Items[Lines[Index]].Data));
end;

procedure TMainWindow.OpenRow(ARow: TRow);
begin
  if ARow.Folder then
  begin
    GoToFolder(ARow.Path);
    Exit;
  end;
  var Path := ARow.Path;
  if not ExtractForUse(FArchive, [Path], ParentOf(Path), var Files) or (Files = nil) then
    Exit;
  var Opened: TOpenedFile;
  Opened.DiskPath := Files[0];
  Opened.ItemPath := Path;
  FileAge(Files[0], Opened.Age);
  FOpened.Add(Opened);
  NoteOpened(Files[0]);
  { this program shows an archive in an archive, and may change it }
  if IsArchiveName(Files[0]) and not EndsText('.exe', Files[0]) then
    StartProgram('open', '"' + Files[0] + '"')
  else
    OpenWithShell(Files[0]);
end;

procedure TMainWindow.ListDblClick(ASender: TObject; AIndex: Integer);
begin
  if (AIndex >= 0) and (AIndex < List.Items.Count) then
    OpenRow(TRow(List.Items[AIndex].Data));
end;

procedure TMainWindow.OpenItemClick(Sender: TObject);
begin
  if List.SelectedCount > 0 then
    OpenRow(TRow(List.Items[List.SelectedIndices[0]].Data));
end;

procedure TMainWindow.ListKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if FArchive = nil then
    Exit;
  if Key = VK_SPACE then
  begin
    Key := 0;
    ViewExecute(nil);
    Exit;
  end;
  if Key <> VK_BACK then
    Exit;
  Key := 0;
  if FFinding or (FFolder <> '') then
    GoUpExecute(nil);
end;

procedure TMainWindow.ListMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  FPressed := '';
  if (Button = mbMiddle) or (ssDouble in Shift) then
    Exit;
  var Index := TListAccess(List).IndexAt(Round(X), Round(Y));
  { the menu is for what is under the pointer, or for all that is selected when that is part of it }
  if Button = mbRight then
  begin
    if (Index >= 0) and List.Items[Index].Selected then
      Exit;
    List.ClearSelection;
    if Index >= 0 then
      List.Items[Index].Selected := True;
    ListSelect(List);
    Exit;
  end;
  if Index < 0 then
    Exit;
  FPressed := TRow(List.Items[Index].Data).Path;
  FPressPoint := TPointF.Create(X, Y);
end;

procedure TMainWindow.ListMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
begin
  if (FPressed = '') or not (ssLeft in Shift) or FDragging or
    (Abs(X - FPressPoint.X) + Abs(Y - FPressPoint.Y) < 6) then
    Exit;
  var Paths := if IndexStr(FPressed, FSettled) >= 0 then FSettled else [FPressed];
  FPressed := '';
  FDragging := True;
  try
    if ExtractForUse(FArchive, Paths, SelectionBase, var Files) and (Files <> nil) then
      DragFilesOut(Files);
  finally
    FDragging := False;
  end;
end;

{ the list has sorted itself by the text of the column that was clicked: sizes and folders need more }
procedure TMainWindow.ListMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  FPressed := '';
  if FArchive = nil then
    Exit;
  FSettled := Selection;
  var Column := if (List.SortDirection = lsdNone) or (List.SortColumn < 0) or (List.SortColumn > High(FColumns))
    then ColumnName else FColumns[List.SortColumn];
  var Down := List.SortDirection = lsdDescending;
  if (Column = FSortColumn) and (Down = FSortDown) and (Y > TListAccess(List).GetHeaderHeight) then
    Exit;
  FSortColumn := Column;
  FSortDown := Down;
  SortList;
end;

{ ---- making and extracting ---- }

procedure TMainWindow.NewExecute(Sender: TObject);
begin
  var Made := CompressFiles(nil);
  if (Made <> '') and (FArchive = nil) then
    OpenFile(Made);
end;

{ the selection, or everything }
function TMainWindow.RequestFor(ATarget: TExtractTarget): TExtractRequest;
begin
  Result := TExtractRequest.Standard(FArchive.FileName);
  Result.CodePage := FCodePage;
  Result.Password := FArchive.Password;
  Result.Target := ATarget;
  Result.Paths := Selection;
  if Result.Paths <> nil then
    Result.Base := SelectionBase;
end;

procedure TMainWindow.ExtractWith(const ARequest: TExtractRequest);
begin
  if (ExtractArchive(ARequest, Default(TJobOptions), var Folder) = joDone) and Settings.ExtractOpenFolder then
    OpenWithShell(Folder);
end;

{ at once, beside the archive: everything where it belongs, a selection into a folder of the archive's name }
procedure TMainWindow.ExtractNowExecute(Sender: TObject);
begin
  if FArchive <> nil then
    ExtractWith(RequestFor(if List.SelectedCount > 0 then etNameFolder else etSmart));
end;

procedure TMainWindow.ExtractExecute(Sender: TObject);
begin
  if FArchive = nil then
    Exit;
  if ExtractWithDialog(RequestFor(etFolder)) then
    Close
  else if not FileExists(FArchive.FileName) then
    CloseArchiveExecute(nil);
end;

procedure TMainWindow.ExtractTo(ATarget: TExtractTarget);
begin
  ExtractWith(RequestFor(ATarget));
end;

procedure TMainWindow.ExtractHereClick(Sender: TObject);
begin
  ExtractTo(etFolder);
end;

procedure TMainWindow.ExtractNamedClick(Sender: TObject);
begin
  ExtractTo(etNameFolder);
end;

procedure TMainWindow.TestExecute(Sender: TObject);
begin
  var Job := Default(TJobOptions);
  Job.KeepOpen := True;
  Job.Password := FArchive.Password;
  TestArchives([FArchive.FileName], Job);
end;

procedure TMainWindow.ScanExecute(Sender: TObject);
begin
  ScanArchive(FArchive);
end;

procedure TMainWindow.SaveAsExecute(Sender: TObject);
begin
  if not AskBack(True) then
    Exit;
  var Parts := TVolumes.PartsOf(FArchive.FileName);
  if Length(Parts) > 1 then
  begin
    Tell('분할 압축된 파일은 다른 이름으로 저장할 수 없습니다.');
    Exit;
  end;
  var Dialog := TSaveDialog.Create(Self);
  try
    Dialog.FileName := ExtractFileName(FArchive.FileName);
    Dialog.Options := Dialog.Options + [ofOverwritePrompt];
    if not Dialog.Execute or SameText(Dialog.FileName, FArchive.FileName) then
      Exit;
    var Password := FArchive.Password;
    TFile.Copy(FArchive.FileName, Dialog.FileName, True);
    LoadArchive(Dialog.FileName, Password, FFolder);
  finally
    Dialog.Free;
  end;
end;

procedure TMainWindow.DeleteWholeArchive(ARecycle: Boolean);
begin
  var Parts := TVolumes.PartsOf(FArchive.FileName);
  var Recycle := ARecycle and CanRecycle(Parts);
  if not Confirm(ExtractFileName(FArchive.FileName) + (if Recycle then ' 파일을 삭제하시겠습니까?'
    else ' 파일을 완전히 삭제하시겠습니까? 되돌릴 수 없습니다.')) then
    Exit;
  CloseArchive;
  ApplyView;
  RemoveFiles(Parts, Recycle);
end;

procedure TMainWindow.DeleteArchiveExecute(Sender: TObject);
begin
  DeleteWholeArchive(True);
end;

procedure TMainWindow.EraseArchiveExecute(Sender: TObject);
begin
  DeleteWholeArchive(False);
end;

procedure TMainWindow.ShowFolderExecute(Sender: TObject);
begin
  ShowInFolder(FArchive.FileName);
end;

{ ---- changing the archive ---- }

function TMainWindow.Edit(AAdding: Boolean; const AEdit: TZipEdit): TJobOutcome;
begin
  var Name := FArchive.FileName;
  var Password := FArchive.Password;
  var Options := TZipOptions.Standard;
  Options.Level := Settings.Level;
  Options.Utf8Names := Settings.Utf8Names;
  Options.StoreCompressed := Settings.StoreCompressed;
  { the file is replaced, so it must not be open }
  List.Items.Clear;
  FreeAndNil(FArchive);
  Result := EditZip(Name, Password, FCodePage, AAdding, Options, AEdit, Default(TJobOptions));
  Reload(Name, Password);
end;

procedure TMainWindow.AddPaths(const APaths: TArray<string>);
begin
  var Paths := APaths;
  var Base := FFolder;
  Edit(True,
    procedure(AArchive: TZipArchive; var AChanges: TZipChanges; AState: TJobState)
    begin
      AChanges.Add := AskReplacing(AArchive,
        CollectSources(Paths, Base, ChosenFilter(Settings.Excludes), True, True, AState), AState);
    end);
end;

procedure TMainWindow.AddFilesExecute(Sender: TObject);
begin
  var Dialog := TOpenDialog.Create(Self);
  try
    Dialog.Filter := '모든 파일|*.*';
    Dialog.Options := Dialog.Options + [ofAllowMultiSelect];
    if Dialog.Execute then
      AddPaths(Dialog.Files.ToStringArray);
  finally
    Dialog.Free;
  end;
end;

procedure TMainWindow.AddFolderExecute(Sender: TObject);
begin
  if SCSelectDir('추가할 폴더 선택', '', var Folder) then
    AddPaths([Folder]);
end;

procedure TMainWindow.PasteExecute(Sender: TObject);
begin
  var Files := FilesOnClipboard;
  if Files <> nil then
    AddPaths(Files);
end;

procedure TMainWindow.DeleteFilesExecute(Sender: TObject);
begin
  var Paths := Selection;
  if (Paths = nil) or not Confirm(if Length(Paths) = 1 then Paths[0] + ' 파일을 압축 파일에서 삭제하시겠습니까?'
    else Format('선택한 %d개 항목을 압축 파일에서 삭제하시겠습니까?', [Length(Paths)])) then
    Exit;
  Edit(False,
    procedure(AArchive: TZipArchive; var AChanges: TZipChanges; AState: TJobState)
    begin
      AChanges.Delete := ItemsUnder(AArchive, Paths);
    end);
end;

procedure TMainWindow.RenameExecute(Sender: TObject);
begin
  var OldPath := Selection[0];
  var Name := Copy(OldPath, LastDelimiter('/', OldPath) + 1);
  var OldName := Name;
  if not SCInputQuery('이름 바꾸기', '새 이름', Name) then
    Exit;
  Name := Name.Trim;
  if (Name = '') or (Name = OldName) then
    Exit;
  if Name.IndexOfAny(['/', '\', ':', '*', '?', '"', '<', '>', '|']) >= 0 then
  begin
    Tell('파일 이름에는 다음 문자를 사용할 수 없습니다.'#13#10'\ / : * ? " < > |');
    Exit;
  end;
  var Parent := ParentOf(OldPath);
  var NewPath := (if Parent = '' then '' else Parent + '/') + Name;
  if not SameText(NewPath, OldPath) then
    for var Item in FArchive.Items do
      if SameText(Item.Path, NewPath) or StartsText(NewPath + '/', Item.Path) then
      begin
        Tell('같은 이름의 파일이 이미 있습니다: ' + Name);
        Exit;
      end;
  Edit(False,
    procedure(AArchive: TZipArchive; var AChanges: TZipChanges; AState: TJobState)
    begin
      for var Item in ItemsUnder(AArchive, [OldPath]) do
        AChanges.Rename.Add(Item, NewPath + Copy(Item.Path, Length(OldPath) + 1));
    end);
end;

procedure TMainWindow.EditCommentExecute(Sender: TObject);
begin
  var Text := FArchive.Comment;
  if not EditComment(Text) then
    Exit;
  Edit(False,
    procedure(AArchive: TZipArchive; var AChanges: TZipChanges; AState: TJobState)
    begin
      AChanges.SetComment := True;
      AChanges.Comment := Text;
    end);
end;

{ files that were opened from the archive and have changed. ALeaving: the archive is about to be closed, this is the
  last time to ask. False: it is to stay open }
function TMainWindow.AskBack(ALeaving: Boolean): Boolean;
begin
  Result := True;
  if FAskingBack or FDragging or (FArchive = nil) then
    Exit;
  FAskingBack := True;
  try
    var Index := 0;
    while (FArchive <> nil) and (Index < FOpened.Count) do
    begin
      var Opened := FOpened[Index];
      Inc(Index);
      var Age: TDateTime;
      if not FileAge(Opened.DiskPath, Age) or (Age = Opened.Age) then
        Continue;
      var Name := ExtractFileName(Opened.DiskPath);
      var CanModify := FArchive.CanModify;
      var Buttons: TMsgDlgButtons := [mbYes, mbNo];
      if ALeaving then
        Include(Buttons, mbCancel);
      var Answer := MessageDlg(Name + (if CanModify then ' 파일이 수정되었습니다. 압축 파일에 반영하시겠습니까?'
        else ' 파일이 수정되었습니다. 이 압축 파일은 수정할 수 없습니다. 다른 곳에 저장하시겠습니까?'),
        mtConfirmation, Buttons, 0);
      if (Answer <> mrYes) and (Answer <> mrNo) then
        Exit(not ALeaving);
      var Done := Answer = mrNo;
      if not Done then
        Done := if CanModify then PutBack(Opened) else SaveElsewhere(Opened.DiskPath);
      { asked again at the next time }
      if not Done then
        Exit(not ALeaving);
      NoteOpened(Opened.DiskPath);
      for var I := 0 to FOpened.Count - 1 do
        if FOpened[I].DiskPath = Opened.DiskPath then
        begin
          Opened.Age := Age;
          FOpened[I] := Opened;
        end;
    end;
  finally
    FAskingBack := False;
  end;
end;

function TMainWindow.PutBack(const AOpened: TOpenedFile): Boolean;
begin
  var Opened := AOpened;
  Result := Edit(True,
    procedure(AArchive: TZipArchive; var AChanges: TZipChanges; AState: TJobState)
    begin
      AChanges.Add := CollectSources([Opened.DiskPath], ParentOf(Opened.ItemPath), TSourceFilter.Make(''));
    end) = joDone;
end;

function TMainWindow.SaveElsewhere(const AFileName: string): Boolean;
begin
  var Dialog := TSaveDialog.Create(Self);
  try
    Dialog.FileName := ExtractFileName(AFileName);
    Dialog.Options := Dialog.Options + [ofOverwritePrompt];
    Result := Dialog.Execute;
    if Result then
      TFile.Copy(AFileName, Dialog.FileName, True);
  finally
    Dialog.Free;
  end;
end;

{ back from the program a file was opened in }
procedure TMainWindow.WindowActivate(Sender: TObject);
begin
  { an archive may have been downloaded meanwhile }
  if (FStart <> nil) and (FArchive = nil) then
    FStart.Refresh;
  AskBack(False);
end;

procedure TMainWindow.WindowCloseQuery(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := AskBack(True);
end;

{ ---- clipboard and finding ---- }

procedure TMainWindow.CopyExecute(Sender: TObject);
begin
  if ExtractForUse(FArchive, Selection, SelectionBase, var Files) and (Files <> nil) then
    CopyFilesToClipboard(Files);
end;

procedure TMainWindow.CopyPathExecute(Sender: TObject);
begin
  Clipboard.AsText := string.Join(sLineBreak, Selection);
end;

procedure TMainWindow.SelectAllExecute(Sender: TObject);
begin
  { the list says nothing of it }
  List.SelectAll;
  ListSelect(List);
end;

procedure TMainWindow.FindExecute(Sender: TObject);
begin
  SearchEdit.SetFocus;
end;

procedure TMainWindow.SearchChange(Sender: TObject);
begin
  { after the last key, not at each }
  SearchTimer.Enabled := False;
  SearchTimer.Enabled := FArchive <> nil;
end;

procedure TMainWindow.SearchTick(Sender: TObject);
begin
  SearchTimer.Enabled := False;
  var Text := SearchEdit.Text.Trim;
  if (FArchive = nil) or (Text = FFindText) and FFinding or (Text = '') and not FFinding then
    Exit;
  FFindText := Text;
  if Text = '' then
  begin
    GoToFolder(FFolder);
    Exit;
  end;
  FFinding := True;
  FillList;
  ShowPath;
end;

procedure TMainWindow.SearchKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key <> VK_ESCAPE then
    Exit;
  Key := 0;
  SearchTimer.Enabled := False;
  SearchEdit.Text := '';
  if FFinding then
    GoToFolder(FFolder);
  List.SetFocus;
end;

{ ---- names in another code page ---- }

procedure TMainWindow.ListMenuPopup(Sender: TObject);
begin
  ListMenu.FindByName('openItem').Enabled := List.SelectedCount = 1;
  ListMenu.FindByName('extractItem').Enabled := List.SelectedCount > 0;
end;

procedure TMainWindow.RecentMenuPopup(Sender: TObject);
begin
  var Name := FStart.SelectedFile;
  { a recent file may be gone: its folder and the entry itself are still of use }
  var Here := (Name <> '') and FileExists(Name);
  RecentMenu.FindByName('openRecent').Enabled := Here;
  RecentMenu.FindByName('extractRecent').Enabled := Here;
  RecentMenu.FindByName('folderRecent').Enabled := (Name <> '') and DirectoryExists(ExtractFilePath(Name));
  RecentMenu.FindByName('forget').Enabled := (Name <> '') and FStart.SelectedIsRecent;
  RecentMenu.FindByName('forgetMissing').Enabled := FStart.MissingFiles <> nil;
  RecentMenu.FindByName('forgetAll').Enabled := Length(Settings.Recent) > 0;
end;

{ the names in a 7Z are always Unicode }
function TMainWindow.HasPages: Boolean;
begin
  Result := (FArchive <> nil) and not StartsText('7-Zip', FArchive.FormatName);
end;

function TMainWindow.ReadWithPage(ACodePage: Integer): TMenuClickEvent;
begin
  var Page := ACodePage;
  Result := procedure(Sender: TObject)
    begin
      FCodePage := Page;
      LoadArchive(FArchive.FileName, FArchive.Password, '');
    end;
end;

procedure TMainWindow.PageClick(Sender: TObject);
begin
  PageMenu.Items.Clear;
  for var I := 0 to High(PageCodes) do
    PageMenu.AddItem(PageNames[I], ReadWithPage(PageCodes[I])).Checked := FCodePage = PageCodes[I];
  var Place := StatusBar.ClientToScreen(Point(StatusBar.Panels.Find('page').Bounds.Left, Round(StatusBar.Height)));
  PageMenu.Popup(Place.X, Place.Y);
end;

{ ---- settings, view, tools ---- }

procedure TMainWindow.OptionsExecute(Sender: TObject);
begin
  if not EditOptions then
    Exit;
  CheckRegularly(Settings.CheckUpdates);
  ApplySettings;
  FillRecent;
end;

procedure TMainWindow.PasswordsExecute(Sender: TObject);
begin
  ManagePasswords;
end;

procedure TMainWindow.ShowTreeExecute(Sender: TObject);
begin
  Settings.ShowTree := not Settings.ShowTree;
  ApplyView;
end;

procedure TMainWindow.ShowDetailsExecute(Sender: TObject);
begin
  Settings.ShowDetails := not Settings.ShowDetails;
  ApplyView;
  ShowDetails;
end;

procedure TMainWindow.ShowStatusExecute(Sender: TObject);
begin
  Settings.ShowStatusBar := not Settings.ShowStatusBar;
  ApplyView;
end;

procedure TMainWindow.SetViewStyle(AStyle: TListViewStyle);
begin
  Settings.ViewStyle := Ord(AStyle);
  List.ViewStyle := AStyle;
  FillList;
end;

procedure TMainWindow.ViewLargeIconExecute(Sender: TObject);
begin
  SetViewStyle(lvsLargeIcon);
end;

procedure TMainWindow.ViewSmallIconExecute(Sender: TObject);
begin
  SetViewStyle(lvsSmallIcon);
end;

procedure TMainWindow.ViewListExecute(Sender: TObject);
begin
  SetViewStyle(lvsList);
end;

procedure TMainWindow.ViewReportExecute(Sender: TObject);
begin
  SetViewStyle(lvsReport);
end;

procedure TMainWindow.ColumnsExecute(Sender: TObject);
begin
  var Shown := Settings.Columns;
  if not ChooseItems('열 설정', ColumnNames, Shown) then
    Exit;
  Settings.Columns := Shown;
  SaveSettings;
  ApplyColumns;
  FillList;
end;

procedure TMainWindow.OnTopExecute(Sender: TObject);
begin
  Settings.AlwaysOnTop := not Settings.AlwaysOnTop;
  FormStyle := if Settings.AlwaysOnTop then fsStayOnTop else fsNormal;
end;

procedure TMainWindow.RepairExecute(Sender: TObject);
begin
  RepairWithDialog(if FArchive = nil then '' else FArchive.FileName);
end;

procedure TMainWindow.ChecksumExecute(Sender: TObject);
begin
  var Names: TArray<string> := nil;
  if FArchive <> nil then
    Names := [FArchive.FileName];
  ShowChecksums(Names);
end;

procedure TMainWindow.UpdateExecute(Sender: TObject);
begin
  AskForUpdate;
end;

procedure TMainWindow.AddUpdateChip;
begin
  FTitleTools := TTitleTools.Create(Self);
  FTitleTools.Parent := TitleBar;
  StyleButton.Parent := FTitleTools;
  MoreButton.Parent := FTitleTools;
  FStudio := TStudioLink.Create(Self);
  FStudio.Parent := FTitleTools;
  FChip := TUpdateChip.Create(Self);
  FChip.Parent := FTitleTools;
  { as the window's own buttons: they take no focus (WMNCHitTest) }
  FChip.TabStop := False;
  FChip.OnChange := PlaceTitleTools;
  PlaceTitleTools(nil);
  UpdateParameters :=
    function: string
    begin
      Result := if FArchive = nil then '' else '"' + FArchive.FileName + '"';
    end;
end;

function TTitleTools.PaintedBgColor: TColor;
begin
  Result := Theme('bg.secondary');
  if Parent is TTitleBar then
  begin
    { $RRGGBB }
    var Ground := TTitleBar(Parent).ComputedStyle.Background.Rgb;
    Result := TColor(RGB(Byte(Ground shr 16), Byte(Ground shr 8), Byte(Ground)));
  end;
end;

procedure TTitleTools.DoPaintD2D(ACanvas: TD2DCanvas);
begin
  D2D.Clear(PaintedBgColor);
end;

constructor TStudioLink.Create(AOwner: TComponent);
begin
  inherited;
  AutoSize := False;
  Alignment := taCenter;
  Width := 76;
  Height := 24;
  { as the window's own buttons }
  TabStop := False;
  Caption := 'lumiStudio';
  URL := 'https://github.com/civilian7/lumiStudio';
  Hint := 'lumiZip을 만든 개발 도구, lumiStudio 홈페이지 열기';
  ShowHint := True;
end;

procedure TStudioLink.DoPaintD2D(ACanvas: TD2DCanvas);
begin
  D2D.Clear(ParentBgColor);
  StyleApplyFont(ResolvedStyle(if FHot then Vcl.Style.ssHover else Vcl.Style.ssNormal));
  D2D.DrawTextRect(ClientRect, Caption, Alignment, Theme(if FHot then 'accent' else 'text.secondary'), 1.0, 4, True, FHot);
end;

procedure TStudioLink.CMMouseEnter(var Message: TMessage);
begin
  inherited;
  FHot := True;
  Invalidate;
end;

procedure TStudioLink.CMMouseLeave(var Message: TMessage);
begin
  inherited;
  FHot := False;
  Invalidate;
end;

{ the title bar gives the mouse only to controls that take the focus: anywhere else it moves the window }
procedure TMainWindow.WMNCHitTest(var Message: TWMNCHitTest);

  function IsOver(AControl: TControl): Boolean;
  begin
    if (AControl = nil) or not AControl.Visible then
      Exit(False);
    var Place := AControl.ScreenToClient(Point(Message.XPos, Message.YPos));
    Result := (Place.X >= 0) and (Place.Y >= 0) and (Place.X < AControl.Width) and (Place.Y < AControl.Height);
  end;

begin
  inherited;
  if (Message.Result = HTCAPTION) and (IsOver(FChip) or IsOver(FStudio) or IsOver(StyleButton) or IsOver(MoreButton)) then
    Message.Result := HTCLIENT;
end;

{ before the window's own buttons, no wider than what is in it: the rest of the bar moves the window }
procedure TMainWindow.PlaceTitleTools(Sender: TObject);
const
  Gap = 6;
begin
  if FChip = nil then
    Exit;
  var ChipRoom := if FChip.Visible then FChip.Width + 2 * Gap else Gap;
  var StudioRoom := FStudio.Width + Gap;
  var StyleRoom := if StyleButton.Visible then StyleButton.Width + 2 else 0;
  var Room := ChipRoom + StudioRoom + StyleRoom + MoreButton.Width + Gap;
  FTitleTools.SetBounds(TitleBar.Button(cbMinimize).Left - Room, 0, Room, TitleBar.Height);
  FStudio.SetBounds(ChipRoom, (TitleBar.Height - FStudio.Height) / 2, FStudio.Width, FStudio.Height);
  StyleButton.SetBounds(ChipRoom + StudioRoom, (TitleBar.Height - StyleButton.Height) / 2, StyleButton.Width, StyleButton.Height);
  MoreButton.SetBounds(ChipRoom + StudioRoom + StyleRoom, (TitleBar.Height - MoreButton.Height) / 2, MoreButton.Width, MoreButton.Height);
  FChip.SetBounds(Gap, (TitleBar.Height - FChip.Height) / 2, FChip.Width, FChip.Height);
end;

procedure TMainWindow.HelpExecute(Sender: TObject);
const
  OnlineHelp = 'https://github.com/civilian7/lumiStudio-samples/blob/main/lumiZip/docs/manual.md';
begin
  { docs\make-help.ps1 makes it for a release: a build from the source may be without it }
  var FileName := ExtractFilePath(ParamStr(0)) + 'help.html';
  OpenInBrowser(if FileExists(FileName) then FileName else OnlineHelp);
end;

procedure TMainWindow.AboutExecute(Sender: TObject);
begin
  ShowAbout(ProgramName + ' ' + OwnVersion);
end;

end.
