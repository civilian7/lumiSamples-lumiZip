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
  Vcl.Divider,
  Vcl.Direct2D,
  Vcl.Style,
  Launcher.Prompt,
  LumiZip.Types,
  LumiZip.Zip,
  LumiZip.Operations,
  LumiZip.Preview,
  LumiZip.FileViews,
  LumiZip.StartView,
  ProgressForm,
  LumiZip.FormTexts,
  LumiZip.ItemRows,
  LumiZip.TitleTools;
{$ENDREGION}

type
  { a file from the archive that was opened in its program; when it is changed there, it can be put back }
  TOpenedFile = record
    DiskPath: string;
    ItemPath: string;
    Age: TDateTime;
  end;

  TMainWindow = class(TForm)
  published
    TitleBar: TTitleBar;
    LanguageButton: TButton;
    SchemeButton: TButton;
    StyleButton: TButton;
    CommandBar: TToolBar;
    SearchEdit: TEdit;
    PathBar: TPanel;
    HomeButton: TButton;
    UpButton: TButton;
    PathSplit: TDivider;
    PathLine: TDivider;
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
    ActConvert: TAction;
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
    ActNewFolder: TAction;
    ActDeleteFiles: TAction;
    ActEditComment: TAction;
    ActItemComment: TAction;
    ActPassword: TAction;
    ActCompare: TAction;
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
    ActRecovery: TAction;
    ActRepair: TAction;
    ActChecksum: TAction;
    ActDuplicates: TAction;
    ActUpdate: TAction;
    ActHelp: TAction;
    ActAbout: TAction;
    procedure OpenExecute(Sender: TObject);
    procedure CloseArchiveExecute(Sender: TObject);
    procedure NewExecute(Sender: TObject);
    procedure NewWindowExecute(Sender: TObject);
    procedure NewAdminExecute(Sender: TObject);
    procedure SaveAsExecute(Sender: TObject);
    procedure ConvertExecute(Sender: TObject);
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
    procedure NewFolderExecute(Sender: TObject);
    procedure DeleteFilesExecute(Sender: TObject);
    procedure EditCommentExecute(Sender: TObject);
    procedure ItemCommentExecute(Sender: TObject);
    procedure PasswordExecute(Sender: TObject);
    procedure CompareExecute(Sender: TObject);
    procedure CopyExecute(Sender: TObject);
    procedure PasteExecute(Sender: TObject);
    procedure CopyPathExecute(Sender: TObject);
    procedure SelectAllExecute(Sender: TObject);
    procedure FindExecute(Sender: TObject);
    procedure GoUpExecute(Sender: TObject);
    procedure HomeClick(Sender: TObject);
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
    procedure RecoveryExecute(Sender: TObject);
    procedure RepairExecute(Sender: TObject);
    procedure ChecksumExecute(Sender: TObject);
    procedure DuplicatesExecute(Sender: TObject);
    procedure UpdateExecute(Sender: TObject);
    procedure HelpExecute(Sender: TObject);
    procedure AboutExecute(Sender: TObject);
    procedure WindowCreate(Sender: TObject);
    procedure WindowClose(Sender: TObject; var Action: TCloseAction);
    procedure WindowActivate(Sender: TObject);
    procedure WindowCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure WindowDropFiles(Sender: TObject; const AFiles: TArray<string>; X, Y: Single);
    procedure ActionsUpdate(Action: TBasicAction; var Handled: Boolean);
    procedure MoreClick(Sender: TObject);
    procedure PageClick(Sender: TObject);
    procedure SponsorClick(Sender: TObject);
    procedure ListMenuPopup(Sender: TObject);
    procedure RecentMenuPopup(Sender: TObject);
    procedure PlaceTitleTools(Sender: TObject);
    procedure ViewExecute(Sender: TObject);
    procedure DetailsResize(Sender: TObject);
    procedure SearchChange(Sender: TObject);
    procedure SearchKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure SearchTick(Sender: TObject);
    procedure CrumbClick(ASender: TObject; AIndex: Integer; AItem: TBreadcrumbItem);
    procedure LanguageClick(Sender: TObject);
    procedure SchemeClick(Sender: TObject);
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
    procedure PathResize(Sender: TObject);
    procedure ListSelect(Sender: TObject);
    procedure ListDblClick(ASender: TObject; AIndex: Integer);
    procedure ListKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure ListMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure ListMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure ListMouseUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure OpenItemClick(Sender: TObject);
  protected
    procedure DoCreate; override;
  private
    { made in code: the designer does not know it }
    PathCrumbs: TBreadcrumb;
    FPreview: TFilePreview;
    FStart: TStartPage;
    FTitleTools: TTitleTools;
    FStudio: TStudioLink;
    { of the form file }
    FTexts: TFormTexts;
    { LanguageOf of what is shown }
    FLanguage: string;
    FLanguageMenu: TPopupMenu;
    FSchemeMenu: TPopupMenu;
    FProgram: TProgramChip;
    FTitlePath: TTitlePath;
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
    { without the archive itself: its name is in the path above }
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
    { what was copied to the clipboard last }
    FCopied: TArray<string>;
    FAskingBack: Boolean;
    function LanguageChoice(const ACode: string): TMenuClickEvent;
    function SchemeChoice(AScheme: Integer): TMenuClickEvent;
    procedure ShowSchemeButton;
    procedure ApplyLanguage;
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
    procedure ShowPath;
    { of the selected file; with none selected, of the archive }
    procedure ShowDetails;
    procedure PlaceDetails(Sender: TObject);
    procedure ShowTotals;
    procedure UpdateButtons;
    procedure AddTitleTools;
    procedure ShowUpdate(Sender: TObject);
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
    procedure ReleaseArchive;
    procedure KeepCopied;
    function Edit(AAdding: Boolean; const AEdit: TArchiveEdit): TJobOutcome;
    function NameFits(const AName: string): Boolean;
    function PathIsFree(const APath: string): Boolean;
    function AskBack(ALeaving: Boolean): Boolean;
    function PutBack(const AOpened: TOpenedFile): Boolean;
    function SaveElsewhere(const AFileName: string): Boolean;
    procedure AddPaths(const APaths: TArray<string>);
    procedure ExtractTo(ATarget: TExtractTarget);
    procedure AfterExtract(const ARequest: TExtractRequest);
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
  LumiZip.Lang,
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
  LumiZip.Files,
  LumiZip.Sources,
  LumiZip.Settings,
  LumiZip.Shell,
  LumiZip.StylePopup,
  CompressForm,
  ConvertForm,
  ViewerForm,
  ExtractForm,
  OptionsForm,
  PasswordListForm,
  AboutForm,
  CommentForm,
  PasswordForm,
  ChecksumForm,
  RepairForm,
  RecoveryForm,
  DuplicatesForm,
  CompareForm,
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

type
  { what is under the pointer is not public }
  TListAccess = class(TListView);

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
  Result := MessageDlg(AText, mtConfirmation, [mbYes, mbNo], 0, mbNo) = mrYes;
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
  { for the status bar's link to the sponsors: the platform has no heart }
  TSvgIconRegistry.Add('heart', 'M12 21.35l-1.45-1.32C5.4 15.36 2 12.28 2 8.5 2 5.42 4.42 3 7.5 3c1.74 0 3.41.81 4.5 2.09' +
    'C13.09 3.81 14.76 3 16.5 3 19.58 3 22 5.42 22 8.5c0 3.78-3.4 6.86-8.55 11.54L12 21.35z');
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
  PathCrumbs.ShowHint := True;
  PathCrumbs.OnItemClick := CrumbClick;
  PathResize(nil);
  { its first line is level with the header of the list, which is higher by 4 (PlaceDetails does the same) }
  Tree.AlignWithMargins := True;
  Tree.Margins.SetBounds(0, 2, 0, 0);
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
  AddTitleTools;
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

procedure TMainWindow.DoCreate;
begin
  { before OnCreate }
  FTexts := TFormTexts.Create(Self);
  FTexts.Translate;
  FLanguage := LanguageOf(Settings.Language);
  inherited;
end;

destructor TMainWindow.Destroy;
begin
  { its thread reads the archive }
  StopPreview;
  KeepCopied;
  FArchive.Free;
  FNodes.Free;
  FOpened.Free;
  FTexts.Free;
  inherited;
end;

procedure TMainWindow.WindowClose(Sender: TObject; var Action: TCloseAction);
begin
  Settings.TreeWidth := Round(Tree.Width);
  SaveSettings;
end;

{ with the window open: what is written once is written again }
procedure TMainWindow.ApplyLanguage;
begin
  var Language := LanguageOf(Settings.Language);
  if Language = FLanguage then
    Exit;
  FLanguage := Language;
  UseLanguage(Settings.Language);
  FTexts.Translate;
  FStudio.Hint := Tr(StudioHint);
  ShowUpdate(nil);
  FStart.RenewTexts;
  FillRecent;
  for var I := 0 to High(FColumns) do
    List.Columns[I].Caption := Tr(ColumnNames[FColumns[I]]);
  if FArchive <> nil then
  begin
    ShowPath;
    ShowTotals;
    ShowDetails;
  end;
  { without its menu the program is still of use }
  try
    RenewExplorerMenu;
  except
    on Exception do ;
  end;
end;

procedure TMainWindow.ApplySettings;
begin
  ApplyLanguage;
  Application.ColorScheme := TColorScheme(EnsureRange(Settings.ColorScheme, 0, 2));
  ShowSchemeButton;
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
  { without folders it would be empty }
  Tree.Visible := Settings.ShowTree and (FNodes.Count > 0);
  TreeSplitter.Visible := Tree.Visible;
  DetailsPanel.Visible := Settings.ShowDetails;
  DetailsSplitter.Visible := Settings.ShowDetails;
  StatusBar.Visible := Settings.ShowStatusBar and Working;
  List.ViewStyle := TListViewStyle(EnsureRange(Settings.ViewStyle, 0, 3));
  var InTitle := Working and Settings.FullPathInTitle;
  FTitlePath.Text := if InTitle then FArchive.FileName else '';
  { for the taskbar and Alt+Tab, which need the archive's name to tell windows apart; in the title bar the chip and the path
    are over it }
  Caption := if Working then (if InTitle then FArchive.FileName else ExtractFileName(FArchive.FileName)) + ' - ' + ProgramName
    else ProgramName + ' ' + OwnVersion;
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
  HomeButton.Enabled := UpButton.Enabled;
  var ExtractItem := CommandBar.FindByName('extract');
  ExtractItem.Caption := if List.SelectedCount > 0 then Tr('선택 항목 풀기') else Tr('압축 풀기');
  ExtractItem.SubItems[1].Caption := Tr('"%s" 폴더에 풀기', [ArchiveStem(FArchive.FileName)]);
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
  else if (Item = ActTest) or (Item = ActCompare) or (Item = ActScan) or (Item = ActExtract) or (Item = ActExtractNow) then
    Item.Enabled := Working and (FArchive.Items.Count > 0)
  else if Item = ActSelectAll then
    Item.Enabled := Working and (List.Items.Count > 0)
  else if Item = ActPaste then
    Item.Enabled := Working and FArchive.CanModify and Clipboard.HasFormat(CF_HDROP)
  else if Item = ActUpdate then
    Item.Enabled := FCanUpdate
  else if Item = ActColumns then
    Item.Enabled := Working and (List.ViewStyle = lvsReport)
  else if (Item = ActAddFiles) or (Item = ActAddFolder) or (Item = ActNewFolder) then
    Item.Enabled := Working and FArchive.CanModify
  else if Item = ActPassword then
    Item.Enabled := Working and FArchive.CanModify and (FArchive.Items.Count > 0)
  else if Item = ActEditComment then
    Item.Enabled := Working and FArchive.CanComment
  { a folder that is only in the paths of its files has no place for one }
  else if Item = ActItemComment then
    Item.Enabled := (Selected = 1) and FArchive.CanComment and (TRow(List.Items[List.SelectedIndices[0]].Data).Item <> nil)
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
  RunJob(Tr('%s 열기', [ExtractFileName(Name)]),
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
  { there is nothing to list in it }
  if SameText(ExtractFileExt(AFileName), '.par2') then
  begin
    RepairWithDialog(ExpandFileName(AFileName));
    Exit;
  end;
  if not AskBack(True) then
    Exit;
  FCodePage := 0;
  if LoadArchive(ExpandFileName(AFileName), '', '') then
  begin
    ChangeSettings(
      procedure
      begin
        Settings.AddRecent(FArchive.FileName);
      end);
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
    Dialog.Filter := Tr('압축 파일|*') + string.Join(';*', ArchiveExtensions) + Tr('|모든 파일|*.*');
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
  Menu.AddItem(Tr('없는 파일 제거(&M)'), RecentMissingClick).Enabled := FStart.MissingFiles <> nil;
  Menu.AddItem(Tr('목록 지우기(&C)'), RecentClearClick);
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
    scDuplicates: DuplicatesExecute(nil);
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
  else if Confirm(Tr('파일이 없습니다. 최근 파일 목록에서 제거할까요?') + sLineBreak + sLineBreak + AFileName) then
    ForgetRecent(AFileName);
end;

procedure TMainWindow.ForgetRecent(const AFileName: string);
begin
  Settings.RemoveRecent(AFileName);
  SaveSettings;
  FillRecent;
end;

{ the look of the start page }
function TMainWindow.LanguageChoice(const ACode: string): TMenuClickEvent;
begin
  var Code := ACode;
  Result := procedure(Sender: TObject)
    begin
      Settings.Language := Code;
      SaveSettings;
      { before ApplyLanguage, which writes the menu again }
      SetMenuOptions(Settings.Language, Settings.MenuHidden, Settings.MenuCascade);
      ApplyLanguage;
    end;
end;

procedure TMainWindow.LanguageClick(Sender: TObject);
begin
  if FLanguageMenu = nil then
    FLanguageMenu := TPopupMenu.Create(Self);
  FLanguageMenu.Items.Clear;
  FLanguageMenu.AddItem(Tr('Windows 설정에 따름'), LanguageChoice('')).Checked := Settings.Language = '';
  FLanguageMenu.AddItem('-');
  { each in itself }
  FLanguageMenu.AddItem(Tr('한국어(&K)'), LanguageChoice('ko')).Checked := Settings.Language = 'ko';
  FLanguageMenu.AddItem('English', LanguageChoice('en')).Checked := Settings.Language = 'en';
  var Place := LanguageButton.ClientToScreen(Point(0, Round(LanguageButton.Height)));
  FLanguageMenu.Popup(Place.X, Place.Y);
end;

function TMainWindow.SchemeChoice(AScheme: Integer): TMenuClickEvent;
begin
  var Scheme := AScheme;
  Result := procedure(Sender: TObject)
    begin
      Settings.ColorScheme := Scheme;
      SaveSettings;
      Application.ColorScheme := TColorScheme(Scheme);
      ShowSchemeButton;
    end;
end;

{ the same three as in the options, one click away }
procedure TMainWindow.SchemeClick(Sender: TObject);
begin
  if FSchemeMenu = nil then
    FSchemeMenu := TPopupMenu.Create(Self);
  FSchemeMenu.Items.Clear;
  var Current := EnsureRange(Settings.ColorScheme, 0, 2);
  FSchemeMenu.AddItem(Tr('Windows 설정에 따름'), SchemeChoice(0)).Checked := Current = 0;
  FSchemeMenu.AddItem('-');
  FSchemeMenu.AddItem(Tr('밝게'), SchemeChoice(1)).Checked := Current = 1;
  FSchemeMenu.AddItem(Tr('어둡게'), SchemeChoice(2)).Checked := Current = 2;
  var Place := SchemeButton.ClientToScreen(Point(0, Round(SchemeButton.Height)));
  FSchemeMenu.Popup(Place.X, Place.Y);
end;

{ the button shows what the window looks like now: the moon in the dark, the sun in the light }
procedure TMainWindow.ShowSchemeButton;
begin
  SchemeButton.IconName := if IsDarkTheme then 'moon' else 'sun';
end;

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
  PictureMenu.AddItem(Tr('로고 파일 고르기(&F)...'), LogoClick);
  PictureMenu.AddItem('-');
  PictureMenu.AddItem(Tr('남산 (기본)(&N)'), PictureChoice(spNamsan)).Checked := Settings.StartPicture = Ord(spNamsan);
  var Own := PictureMenu.AddItem(Tr('내 로고(&L)'), PictureChoice(spLogo));
  Own.Enabled := FileExists(LogoFile);
  Own.Checked := Settings.StartPicture = Ord(spLogo);
  PictureMenu.AddItem(Tr('없음(&X)'), PictureChoice(spNone)).Checked := Settings.StartPicture = Ord(spNone);
  var Button := FStart.PictureButton;
  var Place := Button.ClientToScreen(Point(0, Round(Button.Height)));
  PictureMenu.Popup(Place.X, Place.Y);
end;

procedure TMainWindow.LogoClick(Sender: TObject);
begin
  var Dialog := TOpenDialog.Create(Self);
  try
    Dialog.Filter := Tr(LogoFilter);
    if not Dialog.Execute then
      Exit;
    if not KeepLogo(Dialog.FileName) then
    begin
      MessageDlg(Tr(LogoUnreadable) + Dialog.FileName, mtWarning, [mbOK], 0);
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
    Pages.AddItem(Tr(PageNames[I]), ReadWithPage(PageCodes[I])).Checked := FCodePage = PageCodes[I];
  var NewVersion := FProgram.NewVersion;
  MoreMenu.FindByName('newVersion').Caption := Tr('새 버전 v%s 받기(&G)...', [NewVersion]);
  MoreMenu.FindByName('newVersion').Visible := NewVersion <> '';
  MoreMenu.FindByName('newVersionLine').Visible := NewVersion <> '';
  var Place := FProgram.ClientToScreen(Point(0, Round(FProgram.Height)));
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
  var Above := ParentOf(AFolder);
  Result := if Above = '' then Tree.RootNodes.Add(AFolder)
    else NodeOf(Above).AddChild(Copy(AFolder, LastDelimiter('/', AFolder) + 1));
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
          Result := CompareNames(ALeft, ARight);
        end));
      for var Folder in Sorted do
        NodeOf(Folder);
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
    { at the top no folder is the one that is shown }
    if FFolder = '' then
    begin
      Tree.SelectedIndex := -1;
      Exit;
    end;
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

{ the name of the archive, and the path in it right behind. A long name leaves room for the path }
procedure TMainWindow.PathResize(Sender: TObject);
const
  PathLeft = 72;
begin
  if PathCrumbs <> nil then
    PathCrumbs.SetBounds(PathLeft, 3, Max(PathBar.Width - PathLeft - 12, 0), 28);
end;

procedure TMainWindow.ShowPath;
begin
  PathCrumbs.Items.Clear;
  PathCrumbs.Items.Add(ExtractFileName(FArchive.FileName)).Key := '';
  if FFinding then
  begin
    PathCrumbs.Items.Add(Tr('찾기: ') + FFindText).Key := FFolder;
    Exit;
  end;
  var Path := '';
  for var Part in FFolder.Split(['/']) do
    if Part <> '' then
    begin
      Path := (if Path = '' then '' else Path + '/') + Part;
      PathCrumbs.Items.Add(Part).Key := Path;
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

procedure TMainWindow.HomeClick(Sender: TObject);
begin
  SearchEdit.Text := '';
  GoToFolder('');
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
      List.Columns.Add(Tr(ColumnNames[I]), ColumnWidths[I],
        if I in [ColumnPacked, ColumnSize, ColumnRatio] then taRightJustify else taLeftJustify);
      FColumns := FColumns + [I];
    end;
end;

procedure TMainWindow.FillList;
begin
  if FArchive = nil then
    Exit;
  List.BeginUpdate;
  { else every added row looks at all of them }
  List.Items.BeginUpdate;
  try
    List.ClearSelection;
    List.Items.Clear;
    for var Row in (if FFinding then RowsFound(FArchive, FFindText) else RowsIn(FArchive, FFolder)) do
    begin
      var Line := List.Items.Add(if FFinding then Row.Path else Row.Name);
      Line.Data := Row;
      Line.OwnsData := True;
      Line.ImageIndex := FileIconIndex(Row.Name, Row.Folder);
      for var I := 1 to High(FColumns) do
        Line.SubItems.Add(Row.ColumnText(FColumns[I]));
    end;
    SortList;
  finally
    List.Items.EndUpdate;
    List.EndUpdate;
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
      Result := TRow(ALeft.Data).CompareTo(TRow(ARight.Data), Column, Down);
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
  StatusBar.Panels.Find('items').Text := Format(Tr('항목 %s개'), [NumberText(List.Items.Count)]) +
    (if Indices = nil then '' else Format(Tr('   선택 %s개'), [NumberText(Length(Indices))]) +
      (if Size > 0 then ', ' + SizeText(Size) else ''));
  Show('files', Format(Tr('파일 %s개, 폴더 %s개'), [NumberText(FFileCount), NumberText(FNodes.Count)]));
  var Ratio := RatioText(FFileSize, FDiskSize);
  Show('size', SizeText(FFileSize) + ' → ' + SizeText(FDiskSize) + (if Ratio = '' then '' else ' (' + Ratio + ')'));
  Show('page', if not HasPages then ''
    else Tr('파일 이름: ') + Tr(PageNames[TArray.IndexOf<Integer>(PageCodes, FCodePage)]));
  var States: TArray<string> := nil;
  if FArchive.HasEncrypted then
    States := States + [Tr('암호')];
  if FVolumeCount > 1 then
    States := States + [Format(Tr('분할 %s개'), [NumberText(FVolumeCount)])];
  if not FArchive.CanModify then
    States := States + [Tr('읽기 전용')];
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
    Add(Tr('종류'), Row.ColumnText(ColumnType));
    if FFinding then
      Add(Tr('폴더'), ParentOf(Row.Path));
    for var Column in [ColumnSize, ColumnPacked, ColumnRatio, ColumnModified, ColumnMethod, ColumnEncryption,
      ColumnCrc] do
      if (Column in [ColumnSize, ColumnPacked]) and not Row.Folder and (Row.Item <> nil) then
        Add(Tr(ColumnNames[Column]), FullSizeText(if Column = ColumnSize then Row.Item.Size else Row.Item.PackedSize))
      else
        Add(Tr(ColumnNames[Column]), Row.ColumnText(Column));
    if Row.Item <> nil then
      Comment := Row.Item.Comment;
  end
  else
  begin
    DetailName.Caption := MenuText(ExtractFileName(FArchive.FileName));
    Add(Tr('형식'), FArchive.FormatName);
    Add(Tr('파일'), NumberText(FFileCount) + Tr('개'));
    { with the space it is how many }
    Add(Tr('폴더 '), NumberText(FNodes.Count) + Tr('개'));
    Add(Tr('원본 크기'), FullSizeText(FFileSize));
    Add(Tr('파일 크기'), FullSizeText(FDiskSize));
    Add(Tr('압축률'), RatioText(FFileSize, FDiskSize));
    if FArchive.HasEncrypted then
      Add(Tr('암호'), Tr('있음'));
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
  FPreview.SetBounds(16, 4, Room, Height);

  var Top := if FPreview.Visible then Height + 16 else 2;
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
  Result.Release := ReleaseArchive;
end;

procedure TMainWindow.ExtractWith(const ARequest: TExtractRequest);
begin
  if (ExtractArchive(ARequest, Default(TJobOptions), var Folder) = joDone) and Settings.ExtractOpenFolder then
    OpenWithShell(Folder);
  AfterExtract(ARequest);
end;

{ the archive was let go when its space was given back: it is gone, or a part of it is left }
procedure TMainWindow.AfterExtract(const ARequest: TExtractRequest);
begin
  if (FArchive = nil) and FileExists(ARequest.ArchiveName) then
    Reload(ARequest.ArchiveName, ARequest.Password)
  else if FArchive = nil then
  begin
    AskBack(True);
    CloseArchive;
    ApplyView;
  end
  else if not FileExists(ARequest.ArchiveName) then
    CloseArchiveExecute(nil);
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
  var Request := RequestFor(etFolder);
  if ExtractWithDialog(Request) then
    Close
  else
    AfterExtract(Request);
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

procedure TMainWindow.CompareExecute(Sender: TObject);
begin
  CompareWithDialog(FArchive.FileName, FArchive.Password, FCodePage);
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
    Tell(Tr('분할 압축된 파일은 다른 이름으로 저장할 수 없습니다.'));
    Exit;
  end;
  var Dialog := TSaveDialog.Create(Self);
  try
    Dialog.FileName := ExtractFileName(FArchive.FileName);
    Dialog.Options := Dialog.Options + [ofOverwritePrompt];
    if not Dialog.Execute or SameText(Dialog.FileName, FArchive.FileName) then
      Exit;
    var Password := FArchive.Password;
    if SaveCopy(FArchive.FileName, Dialog.FileName) then
      LoadArchive(Dialog.FileName, Password, FFolder);
  finally
    Dialog.Free;
  end;
end;

procedure TMainWindow.ConvertExecute(Sender: TObject);
begin
  if (FArchive <> nil) and not AskBack(True) then
    Exit;
  var Name := if FArchive = nil then '' else FArchive.FileName;
  var Password := if FArchive = nil then '' else FArchive.Password;
  var Names: TArray<string> := nil;
  if Name <> '' then
    Names := [Name];
  var Request := TConvertRequest.Standard(Names);
  if not ChooseConversion(Request) then
    Exit;
  { it may be deleted then, so it must not be open }
  if Name <> '' then
    ReleaseArchive;
  var Job := Default(TJobOptions);
  Job.KeepOpen := True;
  Job.Password := Password;
  ConvertArchives(Request, Job, var Made);
  if Name = '' then
  begin
    if Length(Made) = 1 then
      OpenFile(Made[0]);
  end
  else if FileExists(Name) then
    Reload(Name, Password)
  else if Made <> nil then
    Reload(Made[0], Password)
  else
  begin
    CloseArchive;
    ApplyView;
  end;
end;

procedure TMainWindow.DeleteWholeArchive(ARecycle: Boolean);
begin
  var Parts := TVolumes.PartsOf(FArchive.FileName);
  var Recycle := ARecycle and CanRecycle(Parts);
  if not Confirm(Format(if Recycle then Tr('%s 파일을 삭제하시겠습니까?')
    else Tr('%s 파일을 완전히 삭제하시겠습니까? 되돌릴 수 없습니다.'), [ExtractFileName(FArchive.FileName)])) then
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

{ closes the file, for a job that replaces or deletes it }
procedure TMainWindow.ReleaseArchive;
begin
  List.Items.Clear;
  StopPreview;
  FreeAndNil(FArchive);
end;

function TMainWindow.Edit(AAdding: Boolean; const AEdit: TArchiveEdit): TJobOutcome;
begin
  var Name := FArchive.FileName;
  var Password := FArchive.Password;
  var Options := TZipOptions.Standard;
  Options.Level := Settings.Level;
  Options.Utf8Names := Settings.Utf8Names;
  Options.StoreCompressed := Settings.StoreCompressed;
  { nothing in it says any more that it was encrypted }
  if FArchive.Items.Count = 0 then
    Options.Password := Password;
  { the file is replaced, so it must not be open }
  ReleaseArchive;
  Result := EditArchive(Name, Password, FCodePage, AAdding, Options, AEdit, Default(TJobOptions));
  Reload(Name, Password);
end;

procedure TMainWindow.AddPaths(const APaths: TArray<string>);
begin
  var Paths := APaths;
  var Base := FFolder;
  Edit(True,
    procedure(AArchive: TArchive; var AChanges: TArchiveChanges; AState: TJobState)
    begin
      AChanges.Add := AskReplacing(AArchive,
        CollectSources(Paths, Base, ChosenFilter(Settings.Excludes), True, True, AState), AState);
    end);
end;

procedure TMainWindow.AddFilesExecute(Sender: TObject);
begin
  var Dialog := TOpenDialog.Create(Self);
  try
    Dialog.Filter := Tr('모든 파일|*.*');
    Dialog.Options := Dialog.Options + [ofAllowMultiSelect];
    if Dialog.Execute then
      AddPaths(Dialog.Files.ToStringArray);
  finally
    Dialog.Free;
  end;
end;

procedure TMainWindow.AddFolderExecute(Sender: TObject);
begin
  if SelectDir(Tr('추가할 폴더 선택'), '', var Folder) then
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
  if (Paths = nil) or not Confirm(if Length(Paths) = 1 then Tr('%s 파일을 압축 파일에서 삭제하시겠습니까?', [Paths[0]])
    else Format(Tr('선택한 %s개 항목을 압축 파일에서 삭제하시겠습니까?'), [NumberText(Length(Paths))])) then
    Exit;
  Edit(False,
    procedure(AArchive: TArchive; var AChanges: TArchiveChanges; AState: TJobState)
    begin
      AChanges.Delete := ItemsUnder(AArchive, Paths);
    end);
end;

{ says what is wrong with it }
function TMainWindow.NameFits(const AName: string): Boolean;
begin
  Result := AName.IndexOfAny(['/', '\', ':', '*', '?', '"', '<', '>', '|']) < 0;
  if not Result then
    Tell(Tr('파일 이름에는 다음 문자를 사용할 수 없습니다.') + #13#10'\ / : * ? " < > |');
end;

function TMainWindow.PathIsFree(const APath: string): Boolean;
begin
  Result := True;
  for var Item in FArchive.Items do
    if SameText(Item.Path, APath) or StartsText(APath + '/', Item.Path) then
    begin
      Tell(Tr('같은 이름의 파일이 이미 있습니다: ') + Copy(APath, LastDelimiter('/', APath) + 1));
      Exit(False);
    end;
end;

procedure TMainWindow.NewFolderExecute(Sender: TObject);
begin
  var Name := Tr('새 폴더');
  if not InputQuery(Tr('새 폴더 만들기'), Tr('이름:'), Name) then
    Exit;
  Name := Name.Trim;
  if (Name = '') or not NameFits(Name) then
    Exit;
  var Path := (if FFolder = '' then '' else FFolder + '/') + Name;
  if not PathIsFree(Path) then
    Exit;
  Edit(False,
    procedure(AArchive: TArchive; var AChanges: TArchiveChanges; AState: TJobState)
    begin
      AChanges.Add := [NewFolderEntry(Path)];
    end);
end;

procedure TMainWindow.RenameExecute(Sender: TObject);
begin
  var OldPath := Selection[0];
  var Name := Copy(OldPath, LastDelimiter('/', OldPath) + 1);
  var OldName := Name;
  if not InputQuery(Tr('이름 바꾸기'), Tr('새 이름'), Name) then
    Exit;
  Name := Name.Trim;
  if (Name = '') or (Name = OldName) then
    Exit;
  if not NameFits(Name) then
    Exit;
  var Parent := ParentOf(OldPath);
  var NewPath := (if Parent = '' then '' else Parent + '/') + Name;
  if not SameText(NewPath, OldPath) and not PathIsFree(NewPath) then
    Exit;
  Edit(False,
    procedure(AArchive: TArchive; var AChanges: TArchiveChanges; AState: TJobState)
    begin
      for var Item in ItemsUnder(AArchive, [OldPath]) do
        AChanges.Rename.Add(Item, NewPath + Copy(Item.Path, Length(OldPath) + 1));
    end);
end;

procedure TMainWindow.EditCommentExecute(Sender: TObject);
begin
  var Text := FArchive.Comment;
  if not EditComment(Tr('압축 파일 설명 편집'), Text) then
    Exit;
  Edit(False,
    procedure(AArchive: TArchive; var AChanges: TArchiveChanges; AState: TJobState)
    begin
      AChanges.SetComment := True;
      AChanges.Comment := Text;
    end);
end;

procedure TMainWindow.ItemCommentExecute(Sender: TObject);
begin
  var Item := TRow(List.Items[List.SelectedIndices[0]].Data).Item;
  var Path := Item.Path;
  var Text := Item.Comment;
  if not EditComment(Tr('%s 설명 편집', [Copy(Path, LastDelimiter('/', Path) + 1)]), Text) or (Text = Item.Comment) then
    Exit;
  Edit(False,
    procedure(AArchive: TArchive; var AChanges: TArchiveChanges; AState: TJobState)
    begin
      SetItemComment(AArchive, Path, Text, AChanges);
    end);
end;

procedure TMainWindow.PasswordExecute(Sender: TObject);
begin
  var Locked := FArchive.HasEncrypted;
  if not ChangePassword(var NewPassword, not (FArchive is TZipArchive)) then
    Exit;
  if NewPassword = '' then
  begin
    if not Locked then
    begin
      Tell(Tr('암호가 걸려 있지 않은 압축 파일입니다.'));
      Exit;
    end;
    if MessageDlg(Tr('암호를 없애면 누구나 압축 파일을 풀 수 있습니다. 계속하시겠습니까?'), mtWarning, [mbYes, mbNo], 0, mbNo) <> mrYes then
      Exit;
  end;
  { files that were opened from it go back with the password it has now }
  if not AskBack(True) then
    Exit;
  var Name := FArchive.FileName;
  var Password := FArchive.Password;
  var Options := TZipOptions.Standard;
  Options.Level := Settings.Level;
  ReleaseArchive;
  if EditArchive(Name, Password, FCodePage, False, Options,
    procedure(AArchive: TArchive; var AChanges: TArchiveChanges; AState: TJobState)
    begin
      AChanges.SetPassword := True;
      AChanges.NewPassword := NewPassword;
    end, Default(TJobOptions)) = joDone then
    Password := NewPassword;
  Reload(Name, Password);
end;

{ files that were opened from the archive and have changed. ALeaving: the archive is about to be closed, this is the
  last time to ask. False: it is to stay open }
function TMainWindow.AskBack(ALeaving: Boolean): Boolean;
begin
  Result := True;
  { without an archive: it went while it was extracted, the changed files did not }
  if FAskingBack or FDragging or (FArchive = nil) and not ALeaving then
    Exit;
  FAskingBack := True;
  try
    var Index := 0;
    while Index < FOpened.Count do
    begin
      var Opened := FOpened[Index];
      Inc(Index);
      var Age: TDateTime;
      if not FileAge(Opened.DiskPath, Age) or (Age = Opened.Age) then
        Continue;
      var Name := ExtractFileName(Opened.DiskPath);
      var CanModify := (FArchive <> nil) and FArchive.CanModify;
      var Buttons: TMsgDlgButtons := [mbYes, mbNo];
      if ALeaving then
        Include(Buttons, mbCancel);
      var Answer := MessageDlg(Format(if CanModify then Tr('%s 파일이 수정되었습니다. 압축 파일에 반영하시겠습니까?')
        else Tr('%s 파일이 수정되었습니다. 이 압축 파일은 수정할 수 없습니다. 다른 곳에 저장하시겠습니까?'), [Name]),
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
    procedure(AArchive: TArchive; var AChanges: TArchiveChanges; AState: TJobState)
    begin
      AChanges.Add := CollectSources([Opened.DiskPath], ParentOf(Opened.ItemPath), TSourceFilter.Make(''));
      { on the disk it may have another name: program.ex_ }
      if Length(AChanges.Add) = 1 then
        AChanges.Add[0].ItemPath := Opened.ItemPath;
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
      Result := SaveCopy(AFileName, Dialog.FileName);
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

{ the clipboard has only their names: they stay after the program has ended, for pasting }
procedure TMainWindow.KeepCopied;
begin
  if FCopied = nil then
    Exit;
  try
    if TArray.IndexOf<string>(FilesOnClipboard, FCopied[0]) < 0 then
      Exit;
  except
    { another program has the clipboard open: they may be on it }
    on Exception do ;
  end;
  for var Name in FCopied do
    NoteOpened(Name);
end;

procedure TMainWindow.CopyExecute(Sender: TObject);
begin
  if ExtractForUse(FArchive, Selection, SelectionBase, var Files) and (Files <> nil) then
  begin
    CopyFilesToClipboard(Files);
    FCopied := Files;
  end;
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
    PageMenu.AddItem(Tr(PageNames[I]), ReadWithPage(PageCodes[I])).Checked := FCodePage = PageCodes[I];
  var Place := StatusBar.ClientToScreen(Point(StatusBar.Panels.Find('page').Bounds.Left, Round(StatusBar.Height)));
  PageMenu.Popup(Place.X, Place.Y);
end;

procedure TMainWindow.SponsorClick(Sender: TObject);
const
  Sponsors = 'https://github.com/sponsors/civilian7';
begin
  OpenInBrowser(Sponsors);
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
  if not ChooseItems(Tr('열 설정'), ColumnNames, Shown) then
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

procedure TMainWindow.RecoveryExecute(Sender: TObject);
begin
  MakeRecoveryWithDialog(if FArchive = nil then '' else FArchive.FileName);
end;

procedure TMainWindow.RepairExecute(Sender: TObject);
begin
  RepairWithDialog(if FArchive = nil then '' else FArchive.FileName);
end;

procedure TMainWindow.DuplicatesExecute(Sender: TObject);
begin
  FindDuplicatesWithDialog;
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

procedure TMainWindow.AddTitleTools;
begin
  FTitleTools := TTitleTools.Create(Self);
  FTitleTools.Parent := TitleBar;
  LanguageButton.Parent := FTitleTools;
  SchemeButton.Parent := FTitleTools;
  StyleButton.Parent := FTitleTools;
  ShowSchemeButton;
  FStudio := TStudioLink.Create(Self);
  FStudio.Parent := FTitleTools;
  FTitlePath := TTitlePath.Create(Self);
  FTitlePath.Parent := TitleBar;
  FProgram := TProgramChip.Create(Self);
  FProgram.Parent := TitleBar;
  FProgram.OnClick := MoreClick;
  FProgram.ShowText(ProgramName + ' v' + OwnVersion);
  OnUpdateChange := ShowUpdate;
  ShowUpdate(nil);
  PlaceTitleTools(nil);
  UpdateParameters :=
    function: string
    begin
      Result := if FArchive = nil then '' else '"' + FArchive.FileName + '"';
    end;
end;

{ also when the language changes }
procedure TMainWindow.ShowUpdate(Sender: TObject);
begin
  if FProgram = nil then
    Exit;
  FProgram.NewVersion := UpdateVersion;
  FProgram.Hint := if FProgram.NewVersion = '' then Tr('메뉴') else Tr('새 버전: v%s', [FProgram.NewVersion]);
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
  if (Message.Result = HTCAPTION) and (IsOver(FProgram) or IsOver(FStudio) or IsOver(LanguageButton) or
    IsOver(SchemeButton) or IsOver(StyleButton)) then
    Message.Result := HTCLIENT;
end;

{ at the left the program's chip after the icon, then the path; the tools before the window's own buttons, no wider than
  what is in them: the rest of the bar moves the window }
procedure TMainWindow.PlaceTitleTools(Sender: TObject);
const
  Gap = 6;
  IconRoom = 16 + 8;
var
  Next: Single;

  procedure Place(AControl: TControl; ASpace: Single);
  begin
    if not AControl.Visible then
      Exit;
    AControl.SetBounds(Next, (TitleBar.Height - AControl.Height) / 2, AControl.Width, AControl.Height);
    Next := Next + AControl.Width + ASpace;
  end;

begin
  if FProgram = nil then
    Exit;
  Next := Gap;
  Place(FStudio, Gap);
  Place(LanguageButton, 2);
  Place(SchemeButton, 2);
  Place(StyleButton, 2);
  var Room := Next + Gap;
  FTitleTools.SetBounds(TitleBar.Button(cbMinimize).Left - Room, 0, Room, TitleBar.Height);
  FProgram.SetBounds(TitleBar.ComputedStyle('caption').Padding + IconRoom, (TitleBar.Height - FProgram.Height) / 2, FProgram.Width,
    FProgram.Height);
  var PathLeft := FProgram.Left + FProgram.Width;
  FTitlePath.SetBounds(PathLeft, 0, Max(0, FTitleTools.Left - PathLeft), TitleBar.Height);
end;

procedure TMainWindow.HelpExecute(Sender: TObject);
const
  OnlineHelp = 'https://github.com/civilian7/lumiSamples-lumiZip/blob/main/docs/manual.md';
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
