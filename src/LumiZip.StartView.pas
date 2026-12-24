unit LumiZip.StartView;

{ The start page, in three styles the user chooses from: places and a list, a place for dropped files with cards below,
  or folders as Explorer has them. All of them show archives: the recent ones, or those in a folder.
  A line or a card is a control of its own, so Tab, the hint, the menu and a screen reader have it as they have a button }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.Types,
  System.UITypes,
  Winapi.Windows,
  Vcl.Base.Controls,
  Vcl.WinControls,
  Vcl.Controls,
  Vcl.Direct2D,
  Vcl.Panel,
  Vcl.Buttons,
  Vcl.ButtonTypes,
  Vcl.Labels,
  Vcl.Edit,
  Vcl.Bar,
  Vcl.ScrollBox,
  Vcl.Shell.ShellCtrls,
  LumiZip.Types;
{$ENDREGION}

type
  TStartStyle = (ssPlaces, ssCards, ssFolders);
  TStartPicture = (spNamsan, spLogo, spNone);
  TStartCommand = (scOpen, scNew, scRepair, scChecksum, scDuplicates, scPasswords, scOptions);
  TStartCommandEvent = procedure(ACommand: TStartCommand) of object;
  TStartFileEvent = procedure(const AFileName: string) of object;

  TArchiveLine = record
    FileName: string;
    Size: Int64;
    Age: TDateTime;
    { a file in the network is not looked at: one that is away would hold up the window }
    Known: Boolean;
    Missing: Boolean;
    class function Read(const AFileName: string): TArchiveLine; static;
  end;
  TArchiveLines = TArray<TArchiveLine>;

  { what is pressed as a button is, with the mouse or a key }
  TStartItem = class(TCustomControl)
  private
    FHot: Boolean;
    FIcons: TShellIconCache;
    FDevice: Cardinal;
    FOnPress: TNotifyEvent;
  protected
    procedure DrawIcon(AIndex, AX, AY, ASize: Integer; AAlpha: Single = 1);
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseEnter; override;
    procedure MouseLeave; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure Press; virtual;
    property Hot: Boolean read FHot;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    function AutomationKind: TAutomationKind; override;
    function AutomationCanInvoke: Boolean; override;
    procedure AutomationInvoke; override;
    property OnPress: TNotifyEvent read FOnPress write FOnPress;
  end;

  { a place or a tool }
  TNavItem = class(TStartItem)
  private
    FText: string;
    FNote: string;
    FIconName: string;
    FImageIndex: Integer;
    FChosen: Boolean;
    procedure SetNote(const AValue: string);
    procedure SetChosen(AValue: Boolean);
  protected
    procedure DoPaintD2D(ACanvas: TD2DCanvas); override;
    procedure Click; override;
  public
    function AutomationName: string; override;
    function FitWidth: Integer;
    property Note: string read FNote write SetNote;
    property Chosen: Boolean read FChosen write SetChosen;
  end;

  { an archive: as a card a click opens it, as a line a click only selects }
  TArchiveCard = class(TStartItem)
  private
    FLine: TArchiveLine;
    FFolder: string;
    FWide: Boolean;
    FHeading: string;
    FExtract: TButton;
    { it can be taken off the list: a cross for that under the pointer, and always when the file is gone }
    FRecent: Boolean;
    FOnCross: Boolean;
    FPressedCross: Boolean;
    FOnRemove: TNotifyEvent;
    function CrossArea: TRect;
    function HasCross: Boolean;
    function LineTop: Integer;
    procedure PlaceExtract;
  protected
    procedure DoPaintD2D(ACanvas: TD2DCanvas); override;
    procedure Click; override;
    procedure DblClick; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseLeave; override;
    procedure DoEnter; override;
    procedure DoExit; override;
    procedure Resize; override;
  public
    procedure Show(const ALine: TArchiveLine; AWide: Boolean; const AHeading: string);
    function AutomationName: string; override;
    property FileName: string read FLine.FileName;
  end;

  { what the places lie on, in the color of the title bar }
  TSideGround = class(TCustomControl)
  protected
    procedure DoPaintD2D(ACanvas: TD2DCanvas); override;
    function PaintedBgColor: TColor; override;
  end;

  { a dashed frame with the program's icon above the buttons }
  TDropArea = class(TCustomControl)
  private
    FIcon: HICON;
    FIconTop: Integer;
    FPicture: TStartPicture;
    { of the user's own: its points, and where the room beside the buttons begins }
    FLogo: TArray<Cardinal>;
    FLogoWidth: Integer;
    FLogoHeight: Integer;
    FLogoLeft: Integer;
    procedure DrawBackdrop(const AArea: TRect);
    procedure DrawLogo(const AArea: TRect);
  protected
    procedure DoPaintD2D(ACanvas: TD2DCanvas); override;
    function PaintedBgColor: TColor; override;
  public
    destructor Destroy; override;
  end;

  { the chosen archive of the third style: what it is and what is at its top }
  TArchiveSummary = class(TStartItem)
  private
    FFileName: string;
    FKeys: TArray<string>;
    FValues: TArray<string>;
    FTops: TArray<string>;
    FTopValues: TArray<string>;
    FExtract: TButton;
    procedure ShowFile(const AFileName: string);
    procedure Read(AArchive: TArchive);
  protected
    procedure DoPaintD2D(ACanvas: TD2DCanvas); override;
  public
    function AutomationKind: TAutomationKind; override;
    function AutomationCanInvoke: Boolean; override;
    function AutomationName: string; override;
  end;

  TStartPage = class(TPanel)
  private
    FStyle: TStartStyle;
    FRecent: TArchiveLines;
    { of the places after the first, which is the recent files }
    FFolders: array[1..3] of string;
    FFound: array[1..3] of TArchiveLines;
    FPlace: Integer;
    { the lines shown, without those the search leaves out }
    FCards: TArray<TArchiveCard>;
    FCard: TArchiveCard;
    FDropArea: TDropArea;
    FSide: TSideGround;
    FOpen: TButton;
    FNew: TButton;
    { at the corner of the place for files: changes the picture there }
    FChange: TButton;
    FPlaces: array[0..3] of TNavItem;
    FTools: array[scRepair..scOptions] of TNavItem;
    FToolsLabel: TLabel;
    FTitle: TLabel;
    FSearch: TEdit;
    FBox: TScrollBox;
    FTree: TShellTreeView;
    FFiles: TShellListView;
    FSummary: TArchiveSummary;
    FOnCommand: TStartCommandEvent;
    FOnOpen: TStartFileEvent;
    FOnExtract: TStartFileEvent;
    procedure ShowTexts;
    procedure SetStyle(AValue: TStartStyle);
    procedure SetPlace(AValue: Integer);
    procedure MakeFolders;
    procedure ShowCards;
    procedure DropCard(ACard: TArchiveCard);
    procedure Arrange;
    procedure ArrangePlaces;
    procedure ArrangeCards;
    procedure ArrangeFolders;
    procedure ArrangeLines(const AArea: TRect);
    procedure ButtonClick(Sender: TObject);
    procedure ToolPress(Sender: TObject);
    procedure PlacePress(Sender: TObject);
    procedure CardPress(Sender: TObject);
    procedure CardRemove(Sender: TObject);
    procedure CardEnter(Sender: TObject);
    procedure CardKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure ExtractClick(Sender: TObject);
    procedure SearchChange(Sender: TObject);
    procedure TreeChange(Sender: TObject);
    procedure FilesFolderChange(Sender: TObject);
    procedure FilesSelect(Sender: TObject);
    procedure FilesOpen(ASender: TObject; AIndex: Integer);
    procedure FilesMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
  protected
    procedure DoExit; override;
    procedure Resize; override;
  public
    { on an archive }
    Menu: TPopupMenu;
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    { on nothing that shows it: Tab goes on from here }
    procedure TakeFocus;
    procedure ShowRecent(const ANames: TArray<string>);
    { behind the place for files. A logo that cannot be read: the program's own picture }
    procedure ShowPicture(APicture: TStartPicture; const ALogoFile: string);
    { after a change of the language }
    procedure RenewTexts;
    { looks again at the folders, in a thread }
    procedure Refresh;
    { nothing is read any more: before the archive is opened }
    procedure Leave;
    { the archive the menu is for; '' for none }
    function SelectedFile: string;
    function SelectedIsRecent: Boolean;
    { of the recent files }
    function MissingFiles: TArray<string>;
    property PictureButton: TButton read FChange;
    property Style: TStartStyle read FStyle write SetStyle;
    property OnCommand: TStartCommandEvent read FOnCommand write FOnCommand;
    property OnOpenFile: TStartFileEvent read FOnOpen write FOnOpen;
    property OnExtractFile: TStartFileEvent read FOnExtract write FOnExtract;
    { Delete on a recent file }
    var OnForget: TStartFileEvent;
  end;

const
  StartStyleNames: array[TStartStyle] of string = ('위치와 목록', '카드', '탐색기');

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Lang,
  System.Math,
  System.StrUtils,
  System.DateUtils,
  System.IOUtils,
  System.Generics.Collections,
  System.Generics.Defaults,
  Winapi.ShellAPI,
  Vcl.Canvas,
  Vcl.Themes,
  Vcl.Svg,
  Vcl.TreeView,
  Vcl.ListView,
  LumiZip.FileViews,
  LumiZip.Shell,
  LumiZip.Engine;
{$ENDREGION}

const
  { all sizes are for 96 dots per inch: Sc makes them the screen's own }
  DropIconSize = 72;
  CardIcon = 36;
  CardPadding = 12;
  CardHeight = 106;
  LineIcon = 32;
  LineHeight = 50;
  HeadingHeight = 30;
  NavHeight = 32;
  Rounding = 6;
  Gap = 12;
  { a folder with more shows its newest }
  LinesMax = 300;
  ToolNames: array[scRepair..scOptions] of string = ('압축 파일 복구', '체크섬', '중복 파일 찾기', '암호 관리자', '환경 설정');
  ToolIcons: array[scRepair..scOptions] of string = ('rotate-left', 'check-outline', 'copy', 'key', 'settings');
  PlaceNames: array[0..3] of string = ('최근 파일', '다운로드', '바탕 화면', '문서');

var
  { what a thread brings is for this page, if it is still there }
  GPage: TStartPage;
  GReading: Integer;
  { of the archive that is being read for the summary }
  GSummaryState: TJobState;

{ as Explorer shows it: known folders have a name in the user's language }
function FolderText(const AFolder: string): string;
var
  Info: TSHFileInfo;
begin
  if not IsNetworkPath(AFolder) then
  begin
    FillChar(Info, SizeOf(Info), 0);
    if SHGetFileInfo(PChar(IncludeTrailingPathDelimiter(AFolder)), 0, Info, SizeOf(Info), SHGFI_DISPLAYNAME) <> 0 then
      Exit(Info.szDisplayName);
  end;
  Result := ExtractFileName(ExcludeTrailingPathDelimiter(AFolder));
  if Result = '' then
    Result := AFolder;
end;

function AgeText(AAge: TDateTime): string;
begin
  Result := if IsToday(AAge) then FormatDateTime('hh:nn', AAge)
    else if SameDate(AAge, Yesterday) then Tr('어제')
    else if YearOf(AAge) = YearOf(Now) then FormatDateTime(Tr('m"월" d"일"'), AAge)
    else FormatDateTime('yyyy-mm-dd', AAge);
end;

function AgeGroup(AAge: TDateTime): string;
begin
  Result := if IsToday(AAge) then Tr('오늘')
    else if SameDate(AAge, Yesterday) then Tr('어제')
    else if AAge > Date - 7 then Tr('지난 7일')
    else if AAge > Date - 30 then Tr('지난 30일')
    else Tr('이전');
end;

function ArchivesIn(const AFolder: string): TArchiveLines;
var
  Search: TSearchRec;
begin
  Result := nil;
  if (AFolder = '') or (FindFirst(IncludeTrailingPathDelimiter(AFolder) + '*', faAnyFile, Search) <> 0) then
    Exit;
  var Lines := TList<TArchiveLine>.Create;
  try
    repeat
      if (Search.Attr and faDirectory <> 0) or not IsArchiveName(Search.Name) then
        Continue;
      var Line := Default(TArchiveLine);
      Line.FileName := TPath.Combine(AFolder, Search.Name);
      Line.Size := Search.Size;
      Line.Age := Search.TimeStamp;
      Line.Known := True;
      Lines.Add(Line);
    until FindNext(Search) <> 0;
    System.SysUtils.FindClose(Search);
    Lines.Sort(TComparer<TArchiveLine>.Construct(
      function(const ALeft, ARight: TArchiveLine): Integer
      begin
        Result := CompareValue(ARight.Age, ALeft.Age);
      end));
    Result := Lines.ToArray;
  finally
    Lines.Free;
  end;
end;

function SameLines(const ALeft, ARight: TArchiveLines): Boolean;
begin
  Result := Length(ALeft) = Length(ARight);
  for var I := 0 to High(ALeft) do
    if (ALeft[I].FileName <> ARight[I].FileName) or (ALeft[I].Size <> ARight[I].Size) or
      (ALeft[I].Age <> ARight[I].Age) then
      Exit(False);
end;

class function TArchiveLine.Read(const AFileName: string): TArchiveLine;
var
  Info: TWin32FileAttributeData;
begin
  Result := Default(TArchiveLine);
  Result.FileName := AFileName;
  if IsNetworkPath(AFileName) then
    Exit;
  Result.Missing := not GetFileAttributesEx(PChar(AFileName), GetFileExInfoStandard, @Info);
  if Result.Missing then
    Exit;
  Result.Size := Int64(Info.nFileSizeHigh) shl 32 or Info.nFileSizeLow;
  Result.Known := FileAge(AFileName, Result.Age);
end;

{ ---- TStartItem ---- }

constructor TStartItem.Create(AOwner: TComponent);
begin
  inherited;
  TabStop := True;
end;

destructor TStartItem.Destroy;
begin
  FIcons.Free;
  inherited;
end;

procedure TStartItem.DrawIcon(AIndex, AX, AY, ASize: Integer; AAlpha: Single);
begin
  if FIcons = nil then
    FIcons := TShellIconCache.Create;
  { bitmaps of a lost device do not draw on the next }
  if FDevice <> D2D.DeviceGeneration then
  begin
    FDevice := D2D.DeviceGeneration;
    FIcons.Invalidate;
  end;
  var Icon := FIcons.IconBitmap(AIndex, ASize, D2D);
  if Icon <> nil then
    D2D.DrawBitmap(Icon, Bounds(AX, AY, ASize, ASize), AAlpha);
end;

{ the right button too: the menu is for the one with the focus }
procedure TStartItem.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if CanFocus and not Focused then
    SetFocus;
  inherited;
end;

procedure TStartItem.MouseEnter;
begin
  inherited;
  FHot := True;
  Invalidate;
end;

procedure TStartItem.MouseLeave;
begin
  inherited;
  FHot := False;
  Invalidate;
end;

procedure TStartItem.Press;
begin
  if Assigned(FOnPress) then
    FOnPress(Self);
end;

procedure TStartItem.KeyDown(var Key: Word; Shift: TShiftState);
begin
  inherited;
  if (Key = VK_RETURN) or (Key = VK_SPACE) then
  begin
    Key := 0;
    Press;
  end;
end;

function TStartItem.AutomationKind: TAutomationKind;
begin
  Result := akButton;
end;

function TStartItem.AutomationCanInvoke: Boolean;
begin
  Result := True;
end;

procedure TStartItem.AutomationInvoke;
begin
  Press;
end;

{ ---- TNavItem ---- }

procedure TNavItem.SetNote(const AValue: string);
begin
  if FNote = AValue then
    Exit;
  FNote := AValue;
  Invalidate;
end;

procedure TNavItem.SetChosen(AValue: Boolean);
begin
  if FChosen = AValue then
    Exit;
  FChosen := AValue;
  Invalidate;
end;

function TNavItem.AutomationName: string;
begin
  Result := FText;
end;

function TNavItem.FitWidth: Integer;
begin
  { it has no canvas before it is painted }
  var Measured := MeasureBegin(CurrentPPI);
  try
    Measured.SetFont(Font.Name, 10);
    Result := Measured.TextWidth(FText) + Sc(48);
  finally
    MeasureEnd;
  end;
end;

procedure TNavItem.Click;
begin
  inherited;
  Press;
end;

procedure TNavItem.DoPaintD2D(ACanvas: TD2DCanvas);
begin
  D2D.Clear(ParentBgColor);
  if FChosen or FHot then
    D2D.FillRoundRect(ClientRect, Sc(4), if FChosen then Theme('selection') else Theme('bg.tertiary'));
  if Focused then
    D2D.DrawRoundRectOutline(ClientRect, Sc(4), Theme('accent'));
  var Ink := if FChosen then Theme('selection.text') else Theme('text');
  if FIconName = '' then
    DrawIcon(FImageIndex, Sc(10), (ClientHeight - Sc(16)) div 2, Sc(16))
  else
    TSvgIconRegistry.Draw(FIconName, D2D, Sc(10), (ClientHeight - Sc(16)) div 2, Sc(16), Ink);
  D2D.SetFont(Font.Name, 10, FChosen);
  D2D.DrawTextRect(Rect(Sc(36), 0, ClientWidth - Sc(8), ClientHeight), FText, taLeftJustify, Ink, 1, 0);
  if FNote = '' then
    Exit;
  D2D.SetFont(Font.Name, 9);
  D2D.DrawTextRect(Rect(ClientWidth - Sc(50), 0, ClientWidth - Sc(10), ClientHeight), FNote, taRightJustify,
    if FChosen then Ink else Theme('text.secondary'), 1, 0);
end;

{ ---- TArchiveCard ---- }

procedure TArchiveCard.Show(const ALine: TArchiveLine; AWide: Boolean; const AHeading: string);
begin
  FLine := ALine;
  FFolder := FolderText(ExtractFileDir(ALine.FileName));
  FWide := AWide;
  FHeading := AHeading;
  Hint := ALine.FileName;
  ShowHint := True;
  Cursor := if AWide then crDefault else crHandPoint;
  Height := if AWide then Sc(LineHeight) + LineTop else Sc(CardHeight);
  PlaceExtract;
  Invalidate;
end;

function TArchiveCard.LineTop: Integer;
begin
  Result := if FHeading = '' then 0 else Sc(HeadingHeight);
end;

procedure TArchiveCard.PlaceExtract;
begin
  if FExtract = nil then
    Exit;
  FExtract.Visible := FWide and Focused and not FLine.Missing;
  FExtract.SetBounds(ClientWidth - Sc(280), LineTop + Sc(10), Sc(104), Sc(30));
end;

procedure TArchiveCard.Resize;
begin
  inherited;
  PlaceExtract;
end;

procedure TArchiveCard.DoEnter;
begin
  inherited;
  PlaceExtract;
  Invalidate;
end;

procedure TArchiveCard.DoExit;
begin
  inherited;
  PlaceExtract;
  Invalidate;
end;

function TArchiveCard.HasCross: Boolean;
begin
  Result := FRecent and (Hot or FLine.Missing);
end;

function TArchiveCard.CrossArea: TRect;
begin
  var Side := Sc(22);
  var Top := if FWide then LineTop + (Sc(LineHeight) - Side) div 2 else Sc(CardPadding) - Sc(3);
  Result := Rect(ClientWidth - Sc(CardPadding) - Side + Sc(3), Top, ClientWidth - Sc(CardPadding) + Sc(3), Top + Side);
end;

procedure TArchiveCard.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  FPressedCross := (Button = mbLeft) and HasCross and CrossArea.Contains(Point(Round(X), Round(Y)));
  inherited;
end;

procedure TArchiveCard.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited;
  var OnCross := HasCross and CrossArea.Contains(Point(Round(X), Round(Y)));
  if OnCross = FOnCross then
    Exit;
  FOnCross := OnCross;
  Invalidate;
end;

procedure TArchiveCard.MouseLeave;
begin
  FOnCross := False;
  inherited;
end;

function TArchiveCard.AutomationName: string;
begin
  Result := ExtractFileName(FLine.FileName);
end;

procedure TArchiveCard.Click;
begin
  inherited;
  if FPressedCross then
    FOnRemove(Self)
  else if not FWide then
    Press;
end;

procedure TArchiveCard.DblClick;
begin
  inherited;
  if FWide and not FPressedCross then
    Press;
end;

procedure TArchiveCard.DoPaintD2D(ACanvas: TD2DCanvas);

  procedure DrawCross(AColor: TColor);
  begin
    if not HasCross then
      Exit;
    var Area := CrossArea;
    if FOnCross then
      D2D.FillRoundRect(Area, Sc(4), Theme('bg.tertiary'));
    var Side := Sc(14);
    TSvgIconRegistry.Draw('close', D2D, Area.Left + (Area.Width - Side) div 2, Area.Top + (Area.Height - Side) div 2,
      Side, if FOnCross then Theme('text') else AColor);
  end;

  procedure Write(ALeft, ATop, ARight, ABottom: Integer; const AText: string; AColor: TColor;
    AAlignment: TAlignment = taLeftJustify);
  begin
    D2D.DrawTextRect(Rect(ALeft, ATop, ARight, ABottom), AText, AAlignment, AColor, 1, 0);
  end;

begin
  D2D.Clear(ParentBgColor);
  var Strong := if FLine.Missing then Theme('text.disabled') else Theme('text');
  var Quiet := if FLine.Missing then Theme('text.disabled') else Theme('text.secondary');
  var Size := if FLine.Known then SizeText(FLine.Size) else '';
  var Age := if FLine.Known then AgeText(FLine.Age) else '';
  var Name := ExtractFileName(FLine.FileName);
  var Pale: Single := if FLine.Missing then 0.4 else 1;
  var Icon := FileIconIndex(FLine.FileName, False);
  var Padding := Sc(CardPadding);
  var Right := ClientWidth - Padding;
  { in the place of the date }
  if HasCross then
    Age := '';

  if FWide then
  begin
    if FHeading <> '' then
    begin
      D2D.SetFont(Font.Name, 9, True);
      Write(Padding, Sc(6), ClientWidth, Sc(HeadingHeight), FHeading, Theme('text.secondary'));
    end;
    var Top := LineTop;
    if Focused or FHot then
      D2D.FillRoundRect(Rect(0, Top, ClientWidth, ClientHeight), Sc(Rounding),
        if Focused then Theme('selection') else Theme('bg.secondary'));
    if Focused then
    begin
      Strong := Theme('selection.text');
      Quiet := Strong;
    end;
    var TextLeft := Sc(56);
    var TextRight := if (FExtract <> nil) and FExtract.Visible then ClientWidth - Sc(290) else Right - Sc(170);
    DrawIcon(Icon, Padding, Top + Sc(LineHeight - LineIcon) div 2, Sc(LineIcon), Pale);
    D2D.SetFont(Font.Name, 10, True);
    Write(TextLeft, Top + Sc(6), TextRight, Top + Sc(26), Name, Strong);
    D2D.SetFont(Font.Name, 9);
    Write(TextLeft, Top + Sc(26), TextRight, Top + Sc(44), FFolder, Quiet);
    Write(Right - Sc(165), Top, Right - Sc(90), ClientHeight, Size, Strong, taRightJustify);
    Write(Right - Sc(85), Top, Right, ClientHeight, Age, Quiet, taRightJustify);
    DrawCross(if Focused then Quiet else Theme('text.secondary'));
    Exit;
  end;

  var Area := ClientRect;
  Area.Inflate(-1, -1);
  D2D.FillRoundRect(Area, Sc(Rounding), if FHot then Theme('bg.secondary') else Theme('bg.card'));
  if Focused then
    D2D.DrawRoundRectOutline(Area, Sc(Rounding), Theme('accent'), 1, 2)
  else
    D2D.DrawRoundRectOutline(Area, Sc(Rounding), if FHot then Theme('border.emphasis') else Theme('border'));
  DrawIcon(Icon, Padding, Padding, Sc(CardIcon), Pale);
  D2D.SetFont(Font.Name, 9);
  Write(Padding + Sc(CardIcon), Padding, Right, Padding + Sc(20), Age, Quiet, taRightJustify);
  DrawCross(Theme('text.secondary'));
  D2D.SetFont(Font.Name, 10, True);
  Write(Padding, Sc(56), Right, Sc(76), Name, Strong);
  D2D.SetFont(Font.Name, 9);
  Write(Padding, Sc(76), Right, Sc(94), if Size = '' then FFolder else FFolder + ' · ' + Size, Quiet);
end;

{ ---- TSideGround ---- }

function TSideGround.PaintedBgColor: TColor;
begin
  Result := Theme('bg.secondary');
end;

procedure TSideGround.DoPaintD2D(ACanvas: TD2DCanvas);
begin
  D2D.Clear(PaintedBgColor);
end;

{ ---- TDropArea ---- }

destructor TDropArea.Destroy;
begin
  if FIcon <> 0 then
    DestroyIcon(FIcon);
  inherited;
end;

function TDropArea.PaintedBgColor: TColor;
begin
  Result := Theme('bg.secondary');
end;

{ at the bottom right, over all of the width: what does not fit is cut at the left or the top }
procedure TDropArea.DrawBackdrop(const AArea: TRect);
const
  Fade = 0.2;
begin
  var Picture := D2D.CreateBitmapFromResource('STARTBACKDROP');
  if Picture = nil then
    Exit;
  var Size: TD2D1SizeU;
  Picture.GetPixelSize(Size);
  var Ratio := Max(AArea.Width / Size.width, AArea.Height / Size.height);
  D2D.PushLayer(AArea, Sc(Rounding) + 2);
  try
    D2D.DrawBitmap(Picture, Rect(AArea.Right - Round(Size.width * Ratio), AArea.Bottom - Round(Size.height * Ratio),
      AArea.Right, AArea.Bottom), Fade, bqHighCubic);
  finally
    D2D.PopClip;
  end;
end;

{ in its own colors, at the bottom right beside the buttons, whole }
procedure TDropArea.DrawLogo(const AArea: TRect);
const
  Margin = 24;
  MaxWidth = 420;
  MaxHeight = 260;
begin
  var Width := Min(AArea.Right - Sc(Margin) - FLogoLeft, Sc(MaxWidth));
  { the button that changes it is above }
  var Height := Min(AArea.Height - Sc(2 * Margin + 20), Sc(MaxHeight));
  if (Width <= 0) or (Height <= 0) then
    Exit;
  { a small one is not blown up }
  var Ratio := Min(Min(Width / FLogoWidth, Height / FLogoHeight), CurrentPPI / USER_DEFAULT_SCREEN_DPI);
  var Picture := D2D.CreateBitmapFromBuffer(@FLogo[0], FLogoWidth, FLogoHeight);
  if Picture = nil then
    Exit;
  var Right := AArea.Right - Sc(Margin);
  var Bottom := AArea.Bottom - Sc(Margin);
  D2D.DrawBitmap(Picture, Rect(Right - Max(Round(FLogoWidth * Ratio), 1), Bottom - Max(Round(FLogoHeight * Ratio), 1),
    Right, Bottom), 1, bqHighCubic);
end;

procedure TDropArea.DoPaintD2D(ACanvas: TD2DCanvas);
begin
  D2D.Clear(ParentBgColor);
  var Area := ClientRect;
  Area.Inflate(-1, -1);
  D2D.FillRoundRect(Area, Sc(Rounding) + 2, PaintedBgColor);
  case FPicture of
    spNamsan: DrawBackdrop(Area);
    spLogo: DrawLogo(Area);
  end;
  D2D.DrawRoundRectOutlineEx(Area, Sc(Rounding) + 2, Theme('accent'), DashStroke([4, 3]), 0.8, 1.5);
  if FIcon = 0 then
  begin
    var Pixels := Sc(DropIconSize);
    FIcon := LoadImage(HInstance, 'MAINICON', IMAGE_ICON, Pixels, Pixels, 0);
  end;
  var Picture := D2D.CreateBitmapFromHIcon(FIcon);
  if Picture <> nil then
    D2D.DrawBitmap(Picture, Bounds((ClientWidth - Sc(DropIconSize)) div 2, FIconTop, Sc(DropIconSize),
      Sc(DropIconSize)));
end;

{ ---- TArchiveSummary ---- }

function TArchiveSummary.AutomationKind: TAutomationKind;
begin
  Result := akPane;
end;

function TArchiveSummary.AutomationCanInvoke: Boolean;
begin
  Result := False;
end;

function TArchiveSummary.AutomationName: string;
begin
  Result := ExtractFileName(FFileName);
end;

procedure StopSummary;
begin
  { it is freed when its thread has told that it is done }
  if GSummaryState <> nil then
    GSummaryState.Cancel;
  GSummaryState := nil;
end;

procedure TArchiveSummary.ShowFile(const AFileName: string);
begin
  if FFileName = AFileName then
    Exit;
  StopSummary;
  FFileName := AFileName;
  FKeys := nil;
  FValues := nil;
  FTops := nil;
  FTopValues := nil;
  FExtract.Visible := AFileName <> '';
  Invalidate;
  if AFileName = '' then
    Exit;

  var Name := AFileName;
  var State := TJobState.Create;
  GSummaryState := State;
  TThread.CreateAnonymousThread(
    procedure
    begin
      var Archive: TArchive := nil;
      try
        Archive := OpenArchive(Name, 0, State);
      except
        { cancelled, broken, or its names need the password: there is only the file to tell about }
        on Exception do ;
      end;
      TThread.Queue(nil,
        procedure
        begin
          if (GSummaryState = State) and (GPage <> nil) then
          begin
            GSummaryState := nil;
            if Archive <> nil then
              GPage.FSummary.Read(Archive);
          end;
          Archive.Free;
          State.Free;
        end);
    end).Start;
end;

procedure TArchiveSummary.Read(AArchive: TArchive);

  procedure Add(const AKey, AValue: string);
  begin
    FKeys := FKeys + [AKey];
    FValues := FValues + [AValue];
  end;

begin
  var Files := 0;
  var Total: Int64 := 0;
  var Tops := TStringList.Create;
  var Counts := TDictionary<string, Integer>.Create;
  var Sizes := TDictionary<string, Int64>.Create;
  try
    for var Item in AArchive.Items do
    begin
      var Slash := Pos('/', Item.Path);
      var Top := if Slash = 0 then Item.Path else Copy(Item.Path, 1, Slash - 1);
      var Count: Integer;
      if not Counts.TryGetValue(Top, Count) then
      begin
        Count := 0;
        Tops.Add(Top);
      end;
      if Item.Kind = ikFolder then
      begin
        Counts.AddOrSetValue(Top, Count);
        Continue;
      end;
      Counts.AddOrSetValue(Top, Count + 1);
      Inc(Files);
      Total := if (Total < 0) or (Item.Size < 0) then -1 else Total + Item.Size;
      if Slash = 0 then
        Sizes.AddOrSetValue(Top, Item.Size);
    end;
    Add(Tr('형식'), AArchive.FormatName);
    Add(Tr('파일'), NumberText(Files) + Tr('개'));
    if Total >= 0 then
      Add(Tr('원본 크기'), SizeText(Total));
    if AArchive.HasEncrypted then
      Add(Tr('암호'), Tr('있음'));
    for var Top in Tops do
    begin
      var Size: Int64;
      FTops := FTops + [Top];
      FTopValues := FTopValues + [if Sizes.TryGetValue(Top, Size) then SizeText(Size)
        else NumberText(Counts[Top]) + Tr('개')];
      if Length(FTops) = 50 then
        Break;
    end;
  finally
    Tops.Free;
    Counts.Free;
    Sizes.Free;
  end;
  Invalidate;
end;

procedure TArchiveSummary.DoPaintD2D(ACanvas: TD2DCanvas);

  procedure Write(ALeft, ATop, ARight, AHeight: Integer; const AText: string; AColor: TColor;
    AAlignment: TAlignment = taLeftJustify);
  begin
    D2D.DrawTextRect(Rect(ALeft, ATop, ARight, ATop + AHeight), AText, AAlignment, AColor, 1, 0);
  end;

begin
  D2D.Clear(ParentBgColor);
  D2D.FillRect(Rect(0, 0, 1, ClientHeight), Theme('border'));
  if FFileName = '' then
    Exit;
  var Left := Sc(16);
  var Right := ClientWidth - Left;
  var TextHeight := Sc(22);
  DrawIcon(FileIconIndex(FFileName, False), Left, Left, Sc(48));
  D2D.SetFont(Font.Name, 11, True);
  Write(Left, Sc(74), Right, Sc(24), ExtractFileName(FFileName), Theme('text'));
  D2D.SetFont(Font.Name, 9);
  var Top := Sc(106);
  for var I := 0 to High(FKeys) do
  begin
    Write(Left, Top, Left + Sc(70), TextHeight, FKeys[I], Theme('text.secondary'));
    Write(Left + Sc(74), Top, Right, TextHeight, FValues[I], Theme('text'));
    Inc(Top, TextHeight);
  end;
  if FTops = nil then
    Exit;
  Inc(Top, Sc(8));
  D2D.FillRect(Rect(Left, Top, Right, Top + 1), Theme('border'));
  Inc(Top, Sc(8));
  for var I := 0 to High(FTops) do
  begin
    if Top + TextHeight > ClientHeight - Sc(60) then
      Break;
    Write(Left, Top, Right - Sc(66), TextHeight, FTops[I], Theme('text'));
    Write(Right - Sc(62), Top, Right, TextHeight, FTopValues[I], Theme('text.secondary'), taRightJustify);
    Inc(Top, TextHeight);
  end;
end;

{ ---- TStartPage ---- }

type
  { what is under the pointer is not public }
  TListAccess = class(TCustomListView);

constructor TStartPage.Create(AOwner: TComponent);

  function NewButton(const ACaption, AIcon: string; AOnClick: TNotifyEvent): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Caption := ACaption;
    Result.IconName := AIcon;
    Result.Display := bdIconText;
    Result.OnClick := AOnClick;
    Result.Parent := Self;
  end;

  function NewItem(const AText: string; AOnPress: TNotifyEvent): TNavItem;
  begin
    Result := TNavItem.Create(Self);
    Result.FText := AText;
    Result.OnPress := AOnPress;
    Result.Parent := Self;
  end;

begin
  inherited;
  GPage := Self;
  Caption := '';
  FFolders[1] := TPath.GetDownloadsPath;
  FFolders[2] := TPath.GetDesktopPath;
  FFolders[3] := TPath.GetDocumentsPath;

  FDropArea := TDropArea.Create(Self);
  FDropArea.Parent := Self;
  FSide := TSideGround.Create(Self);
  FSide.Parent := Self;
  FOpen := NewButton('', 'folder-open', ButtonClick);
  FOpen.Variant := bvPrimary;
  FNew := NewButton('', 'file-new', ButtonClick);
  { flat, and without the focus: Ctrl+O and Ctrl+N do the same }
  for var Button in [FOpen, FNew] do
  begin
    Button.Style := 'border: none';
    Button.TabStop := False;
  end;
  FChange := NewButton('', 'image', nil);
  FChange.Parent := FDropArea;
  FChange.Display := bdIcon;
  FChange.Variant := bvGhost;
  FChange.Style := 'padding: 0px; border: none';
  FChange.TabStop := False;
  FChange.ShowHint := True;
  for var I := 0 to High(FPlaces) do
  begin
    FPlaces[I] := NewItem('', PlacePress);
    FPlaces[I].Tag := I;
    if I = 0 then
      FPlaces[I].FIconName := 'history'
    else
      FPlaces[I].FImageIndex := DiskIconIndex(FFolders[I]);
  end;
  FToolsLabel := TLabel.Create(Self);
  FToolsLabel.Style := 'color: token(text.secondary); font-size: 12px';
  FToolsLabel.Parent := FSide;
  FTitle := TLabel.Create(Self);
  FTitle.Parent := Self;
  FSearch := TEdit.Create(Self);
  FSearch.OnChange := SearchChange;
  FSearch.Parent := Self;
  FBox := TScrollBox.Create(Self);
  FBox.ScrollBarWindowed := False;
  FBox.Style := 'border: none';
  FBox.Parent := Self;
  for var Command := scRepair to scOptions do
  begin
    FTools[Command] := NewItem('', ToolPress);
    FTools[Command].FIconName := ToolIcons[Command];
    FTools[Command].Tag := Ord(Command);
  end;
  FStyle := ssCards;
  ShowTexts;
end;

{ Arrange has those that depend on the style }
procedure TStartPage.ShowTexts;
begin
  FOpen.Caption := Tr('압축 파일 열기');
  FNew.Caption := Tr('새로 압축');
  FChange.Caption := Tr('배경 그림 바꾸기');
  FChange.Hint := FChange.Caption;
  for var I := 0 to High(FPlaces) do
  begin
    FPlaces[I].FText := Tr(PlaceNames[I]);
    FPlaces[I].Invalidate;
  end;
  for var Tool in FTools do
  begin
    Tool.FText := Tr(ToolNames[TStartCommand(Tool.Tag)]);
    Tool.Invalidate;
  end;
  FToolsLabel.Caption := Tr('도구');
  FSearch.Placeholder := Tr('찾기');
  if FSummary <> nil then
    FSummary.FExtract.Caption := Tr('압축 풀기');
end;

procedure TStartPage.RenewTexts;
const
  FileColumns: array[0..3] of string = ('name', 'size', 'type', 'modified');
begin
  ShowTexts;
  { the list writes them only when it is made }
  if FFiles <> nil then
    for var I := 0 to Min(High(FileColumns), FFiles.Columns.Count - 1) do
      FFiles.Columns[I].Caption := SLang('shelllistview.col.' + FileColumns[I]);
  if FSummary <> nil then
  begin
    { read again: its lines are written while it is }
    var Shown := FSummary.FFileName;
    FSummary.ShowFile('');
    FSummary.ShowFile(Shown);
  end;
  ShowCards;
end;

destructor TStartPage.Destroy;
begin
  GPage := nil;
  StopSummary;
  inherited;
end;

{ only when they are wanted: Explorer's tree takes its time }
procedure TStartPage.MakeFolders;
begin
  if FTree <> nil then
    Exit;
  FTree := TShellTreeView.Create(Self);
  FTree.Style := 'border: none';
  FTree.OnChange := TreeChange;
  FTree.Parent := Self;
  FFiles := TShellListView.Create(Self);
  FFiles.Style := 'border: none';
  FFiles.PopupMenu := Menu;
  var Mask := '';
  for var Extension in ArchiveExtensions do
    if not SameText(Extension, '.exe') then
      Mask := Mask + '*' + Extension + ';';
  FFiles.FileMask := Mask;
  FFiles.OnFolderChanged := FilesFolderChange;
  FFiles.OnSelect := FilesSelect;
  FFiles.OnItemDblClick := FilesOpen;
  FFiles.OnMouseDown := FilesMouseDown;
  FFiles.Parent := Self;
  FSummary := TArchiveSummary.Create(Self);
  FSummary.TabStop := False;
  FSummary.Parent := Self;
  FSummary.FExtract := TButton.Create(Self);
  FSummary.FExtract.Caption := Tr('압축 풀기');
  FSummary.FExtract.IconName := 'export';
  FSummary.FExtract.Display := bdIconText;
  FSummary.FExtract.Variant := bvPrimary;
  FSummary.FExtract.OnClick := ExtractClick;
  FSummary.FExtract.Visible := False;
  FSummary.FExtract.Parent := FSummary;
  FTree.RootFolder := '';
  FFiles.RootFolder := FFolders[1];
end;

procedure TStartPage.ShowPicture(APicture: TStartPicture; const ALogoFile: string);
begin
  FDropArea.FLogo := nil;
  if APicture = spLogo then
  begin
    var Bytes: TBytes;
    if not LoadImageSource(ALogoFile, Bytes) or
      not DecodeImageToBuffer(Bytes, FDropArea.FLogoWidth, FDropArea.FLogoHeight, FDropArea.FLogo) or
      (FDropArea.FLogo = nil) then
    begin
      FDropArea.FLogo := nil;
      APicture := spNamsan;
    end;
  end;
  FDropArea.FPicture := APicture;
  FDropArea.Invalidate;
end;

procedure TStartPage.SetStyle(AValue: TStartStyle);
begin
  if FStyle = AValue then
    Exit;
  FStyle := AValue;
  FCard := nil;
  if FStyle = ssFolders then
  begin
    MakeFolders;
    { a place of its own there: a folder, unless the recent files are asked for }
    FPlace := 1;
  end
  else
    FPlace := 0;
  FSearch.Text := '';
  for var I := 0 to High(FPlaces) do
    FPlaces[I].Chosen := I = FPlace;
  ShowCards;
  Refresh;
end;

procedure TStartPage.SetPlace(AValue: Integer);
begin
  FPlace := AValue;
  FSearch.Text := '';
  for var I := 0 to High(FPlaces) do
    FPlaces[I].Chosen := I = FPlace;
  FBox.ScrollTop := 0;
  ShowCards;
  if (FStyle = ssFolders) and (FSummary <> nil) then
    FSummary.ShowFile('');
end;

procedure TStartPage.ShowRecent(const ANames: TArray<string>);
begin
  FRecent := nil;
  for var Name in ANames do
    FRecent := FRecent + [TArchiveLine.Read(Name)];
  if FPlace = 0 then
    ShowCards;
end;

procedure TStartPage.Refresh;
begin
  if FStyle <> ssPlaces then
    Exit;
  Inc(GReading);
  var Reading := GReading;
  var Folder1 := FFolders[1];
  var Folder2 := FFolders[2];
  var Folder3 := FFolders[3];
  TThread.CreateAnonymousThread(
    procedure
    begin
      var Lines1 := ArchivesIn(Folder1);
      var Lines2 := ArchivesIn(Folder2);
      var Lines3 := ArchivesIn(Folder3);
      TThread.Queue(nil,
        procedure
        begin
          var Page := GPage;
          if (Page = nil) or (Reading <> GReading) then
            Exit;
          var Found: TArray<TArchiveLines> := [Lines1, Lines2, Lines3];
          for var I := 1 to 3 do
          begin
            Page.FPlaces[I].Note := if Found[I - 1] = nil then '' else Length(Found[I - 1]).ToString;
            if SameLines(Page.FFound[I], Found[I - 1]) then
              Continue;
            Page.FFound[I] := Found[I - 1];
            if Page.FPlace = I then
              Page.ShowCards;
          end;
        end);
    end).Start;
end;

procedure TStartPage.Leave;
begin
  if FSummary <> nil then
    FSummary.ShowFile('');
end;

{ later: it may be in its own event. Not inside a loop, where all closures would have the last card }
procedure TStartPage.DropCard(ACard: TArchiveCard);
begin
  if FCard = ACard then
    FCard := nil;
  ACard.Visible := False;
  TThread.ForceQueue(nil,
    procedure
    begin
      if GPage <> nil then
        ACard.Free;
    end);
end;

{ one card for each archive that is to be seen }
procedure TStartPage.ShowCards;
begin
  var Lines: TArchiveLines := if FStyle = ssCards then FRecent
    else if FPlace = 0 then FRecent
    else if FStyle = ssPlaces then FFound[FPlace]
    else nil;
  var Wanted := FSearch.Text.Trim;
  if (Wanted <> '') and (FStyle <> ssCards) then
  begin
    var Matching: TArchiveLines := nil;
    for var Line in Lines do
      if ContainsText(ExtractFileName(Line.FileName), Wanted) then
        Matching := Matching + [Line];
    Lines := Matching;
  end;
  if Length(Lines) > LinesMax then
    SetLength(Lines, LinesMax);

  while Length(FCards) > Length(Lines) do
  begin
    DropCard(FCards[High(FCards)]);
    SetLength(FCards, High(FCards));
  end;
  while Length(FCards) < Length(Lines) do
  begin
    var Card := TArchiveCard.Create(Self);
    Card.PopupMenu := Menu;
    Card.OnPress := CardPress;
    Card.FOnRemove := CardRemove;
    Card.OnEnter := CardEnter;
    Card.OnKeyDown := CardKeyDown;
    Card.FExtract := TButton.Create(Card);
    Card.FExtract.IconName := 'export';
    Card.FExtract.Display := bdIconText;
    { the line keeps the focus, and with it this button }
    Card.FExtract.TabStop := False;
    Card.FExtract.Visible := False;
    Card.FExtract.OnClick := ExtractClick;
    Card.FExtract.Parent := Card;
    FCards := FCards + [Card];
  end;
  var Before := '';
  for var I := 0 to High(Lines) do
  begin
    { recent files are in the order they were opened, so their dates make no groups }
    var Group := if (FStyle = ssPlaces) and (FPlace > 0) then AgeGroup(Lines[I].Age) else '';
    FCards[I].Parent := if FStyle = ssCards then TWinControl(Self) else TWinControl(FBox);
    FCards[I].FRecent := FPlace = 0;
    FCards[I].FExtract.Caption := Tr('압축 풀기');
    FCards[I].Show(Lines[I], FStyle <> ssCards, if Group = Before then '' else Group);
    Before := Group;
  end;
  Arrange;
end;

procedure TStartPage.Resize;
begin
  inherited;
  if FTools[scOptions] <> nil then
    Arrange;
end;

procedure TStartPage.Arrange;
begin
  if (ClientWidth < 100) or (ClientHeight < 100) then
    Exit;
  DisableAlign;
  try
    FDropArea.Visible := FStyle = ssCards;
    FSide.Visible := FStyle = ssPlaces;
    FToolsLabel.Visible := FStyle = ssPlaces;
    FSearch.Visible := FStyle <> ssCards;
    FBox.Visible := (FStyle = ssPlaces) or ((FStyle = ssFolders) and (FPlace = 0));
    for var I := 0 to High(FPlaces) do
      FPlaces[I].Visible := (FStyle = ssPlaces) or ((FStyle = ssFolders) and (I = 0));
    if FTree <> nil then
    begin
      FTree.Visible := FStyle = ssFolders;
      FFiles.Visible := (FStyle = ssFolders) and (FPlace > 0);
      FSummary.Visible := FStyle = ssFolders;
    end;
    { on what they lie on, for the ground behind them }
    var Ground := if FStyle = ssPlaces then TWinControl(FSide) else TWinControl(Self);
    FOpen.Parent := if FStyle = ssCards then TWinControl(FDropArea) else Ground;
    FNew.Parent := FOpen.Parent;
    for var Place in FPlaces do
      Place.Parent := Ground;
    for var Tool in FTools do
    begin
      Tool.Parent := Ground;
      Tool.FText := Tr(ToolNames[TStartCommand(Tool.Tag)]);
    end;
    case FStyle of
      ssPlaces: ArrangePlaces;
      ssCards: ArrangeCards;
      ssFolders: ArrangeFolders;
    end;
  finally
    EnableAlign;
  end;
  Invalidate;
end;

procedure TStartPage.ArrangePlaces;
const
  SideWidth = 200;
  Edge = 8;
begin
  FSide.SetBounds(0, 0, Sc(SideWidth), ClientHeight);
  var Inner := Sc(SideWidth) - 2 * Sc(Edge);
  FOpen.SetBounds(Sc(Edge), Sc(8), Inner, Sc(36));
  FNew.SetBounds(Sc(Edge), Sc(52), Inner, Sc(36));
  var Top := Sc(104);
  for var Place in FPlaces do
  begin
    Place.SetBounds(Sc(Edge), Top, Inner, Sc(NavHeight));
    Inc(Top, Sc(NavHeight) + 2);
  end;
  Inc(Top, Sc(14));
  FToolsLabel.SetBounds(Sc(Edge) + Sc(6), Top, Inner, Sc(20));
  Inc(Top, Sc(24));
  for var Command := scRepair to scPasswords do
  begin
    FTools[Command].SetBounds(Sc(Edge), Top, Inner, Sc(NavHeight));
    Inc(Top, Sc(NavHeight) + 2);
  end;
  FTools[scOptions].SetBounds(Sc(Edge), Max(Top + Sc(8), ClientHeight - Sc(NavHeight) - Sc(10)), Inner, Sc(NavHeight));

  var SearchWidth := EnsureRange((ClientWidth - Sc(SideWidth)) div 3, Sc(120), Sc(224));
  FTitle.Visible := True;
  FTitle.Style := 'font-size: 20px; font-weight: bold';
  FTitle.Caption := Tr(PlaceNames[FPlace]);
  FTitle.SetBounds(Sc(SideWidth) + Sc(20), Sc(14), Sc(200), Sc(32));
  FSearch.SetBounds(ClientWidth - SearchWidth - Sc(24), Sc(18), SearchWidth, Sc(26));
  ArrangeLines(Rect(Sc(SideWidth) + Sc(12), Sc(58), ClientWidth - Sc(4), ClientHeight));
end;

procedure TStartPage.ArrangeLines(const AArea: TRect);
begin
  FBox.SetBounds(AArea.Left, AArea.Top, AArea.Width, AArea.Height);
  { the box moves what is in it by what is scrolled }
  var Top := -FBox.ScrollTop;
  for var Card in FCards do
  begin
    Card.Visible := True;
    Card.SetBounds(0, Top, AArea.Width - Sc(20), Card.Height);
    Top := Top + Round(Card.Height);
  end;
end;

{ the tools at the bottom, above them as many rows of cards as there is room for, and the rest is to drop files on }
procedure TStartPage.ArrangeCards;
const
  MinCardWidth = 180;
  MinDropHeight = 200;
  LabelHeight = 34;
  ButtonGap = 28;
  { the buttons are so much under the middle }
  ButtonDrop = 24;
  ButtonWidth = 168;
  ButtonHeight = 40;
  ChangeSize = 30;
begin
  var Margin := if ClientWidth < Sc(700) then Sc(16) else Sc(28);
  var Width := ClientWidth - 2 * Margin;
  var Bottom := ClientHeight - Sc(8) - Sc(NavHeight);

  var Left := Margin - Sc(10);
  for var Command := scRepair to scPasswords do
  begin
    FTools[Command].SetBounds(Left, Bottom, FTools[Command].FitWidth, Sc(NavHeight));
    Left := Left + FTools[Command].FitWidth + Sc(4);
  end;
  var OptionsWidth := FTools[scOptions].FitWidth;
  FTools[scOptions].SetBounds(Margin + Width + Sc(10) - OptionsWidth, Bottom, OptionsWidth, Sc(NavHeight));
  Bottom := Bottom - Sc(Gap);

  var Columns := EnsureRange((Width + Sc(Gap)) div (Sc(MinCardWidth) + Sc(Gap)), 1, 6);
  var Room := (Bottom - Margin div 2 - Sc(MinDropHeight) - Sc(LabelHeight)) div (Sc(CardHeight) + Sc(Gap));
  var Rows := EnsureRange((Length(FCards) + Columns - 1) div Columns, 0, EnsureRange(Room, 0, 3));
  var CardWidth := (Width - (Columns - 1) * Sc(Gap)) div Columns;
  var Top := Bottom - Rows * (Sc(CardHeight) + Sc(Gap)) + Sc(Gap);
  for var I := 0 to High(FCards) do
  begin
    FCards[I].Visible := I < Rows * Columns;
    FCards[I].SetBounds(Margin + I mod Columns * (CardWidth + Sc(Gap)), Top + I div Columns * Sc(CardHeight + Gap),
      CardWidth, Sc(CardHeight));
  end;
  FTitle.Visible := Rows > 0;
  if Rows > 0 then
  begin
    FTitle.Style := 'font-size: 15px; font-weight: bold';
    FTitle.Caption := Tr(PlaceNames[0]);
    { a label has a margin of 4 }
    FTitle.SetBounds(Margin - Sc(4), Top - Sc(LabelHeight) + Sc(4), Sc(200), Sc(24));
    Bottom := Top - Sc(LabelHeight) - Sc(Gap) div 2;
  end;

  FDropArea.SetBounds(Margin, Margin div 2, Width, Bottom - Margin div 2);
  FDropArea.FIconTop := Max(Sc(12), (Round(FDropArea.Height) - Sc(DropIconSize + ButtonGap + ButtonHeight)) div 2);
  var ButtonTop := Min(FDropArea.FIconTop + Sc(DropIconSize + ButtonGap + ButtonDrop),
    Round(FDropArea.Height) - Sc(ButtonHeight + 12));
  FOpen.SetBounds(Width div 2 - Sc(ButtonWidth) - Sc(5), ButtonTop, Sc(ButtonWidth), Sc(ButtonHeight));
  FNew.SetBounds(Width div 2 + Sc(5), ButtonTop, Sc(ButtonWidth), Sc(ButtonHeight));
  FDropArea.FLogoLeft := Width div 2 + Sc(5 + ButtonWidth + Gap);
  FChange.SetBounds(Width - Sc(ChangeSize + 8), Sc(8), Sc(ChangeSize), Sc(ChangeSize));
  FDropArea.Invalidate;
end;

procedure TStartPage.ArrangeFolders;
const
  BarHeight = 46;
  TreeWidth = 220;
begin
  FOpen.SetBounds(Sc(8), Sc(7), Sc(132), Sc(32));
  FNew.SetBounds(Sc(146), Sc(7), Sc(132), Sc(32));
  { the search needs its place: without room the tools are only icons }
  var Right := ClientWidth - Sc(8);
  var Short := ClientWidth < Sc(1024);
  var Left := Sc(286);
  for var Tool in FTools do
  begin
    if Short then
      Tool.FText := '';
    Tool.Hint := if Short then Tr(ToolNames[TStartCommand(Tool.Tag)]) else '';
    Tool.ShowHint := Short;
    var Width := if Short then Sc(36) else Tool.FitWidth;
    if Tool = FTools[scOptions] then
    begin
      Right := Right - Width;
      Tool.SetBounds(Right, Sc(7), Width, Sc(NavHeight));
    end
    else
    begin
      Tool.SetBounds(Left, Sc(7), Width, Sc(NavHeight));
      Left := Left + Width + 2;
    end;
  end;
  var SearchWidth := EnsureRange(Right - Left - Sc(24), Sc(60), Sc(224));
  FSearch.SetBounds(Right - SearchWidth - Sc(8), Sc(10), SearchWidth, Sc(26));

  var Height := ClientHeight - Sc(BarHeight);
  var SummaryWidth := if ClientWidth < Sc(800) then 0 else Sc(236);
  FPlaces[0].SetBounds(Sc(4), Sc(BarHeight), Sc(TreeWidth) - Sc(8), Sc(NavHeight));
  FTree.SetBounds(Sc(4), Sc(BarHeight) + Sc(NavHeight) + Sc(4), Sc(TreeWidth) - Sc(8), Height - Sc(NavHeight) - Sc(4));
  FTitle.Visible := True;
  FTitle.Style := 'font-size: 13px; font-weight: bold';
  FTitle.Caption := if FPlace = 0 then Tr(PlaceNames[0]) else FolderText(FFiles.RootFolder);
  FTitle.SetBounds(Sc(TreeWidth) + Sc(8), Sc(BarHeight) + Sc(4), Sc(260), Sc(24));
  var Area := Rect(Sc(TreeWidth) + Sc(4), Sc(BarHeight) + Sc(32), ClientWidth - SummaryWidth - Sc(4), ClientHeight);
  FFiles.SetBounds(Area.Left, Area.Top, Area.Width, Area.Height);
  { the name takes what the size and the date leave; the kind is told by the icon }
  FFiles.Columns[1].Width := 80;
  FFiles.Columns[2].Width := 0;
  FFiles.Columns[3].Width := 130;
  { these are not in the screen's dots }
  FFiles.Columns[0].Width := Max(120, MulDiv(Area.Width, USER_DEFAULT_SCREEN_DPI, CurrentPPI) - 230);
  ArrangeLines(Area);
  FSummary.Visible := SummaryWidth > 0;
  FSummary.SetBounds(ClientWidth - SummaryWidth, Sc(BarHeight), SummaryWidth, Height);
  FSummary.FExtract.SetBounds(Sc(16), Height - Sc(48), SummaryWidth - Sc(32), Sc(36));
end;

procedure TStartPage.TakeFocus;
begin
  TabStop := True;
  SetFocus;
end;

{ Tab does not come back to the page itself }
procedure TStartPage.DoExit;
begin
  inherited;
  TabStop := False;
end;

function TStartPage.SelectedFile: string;
begin
  if (FStyle = ssFolders) and (FPlace > 0) then
  begin
    Result := FFiles.SelectedPath;
    if (Result <> '') and TDirectory.Exists(Result) then
      Result := '';
    Exit;
  end;
  Result := if FCard = nil then '' else FCard.FileName;
end;

function TStartPage.MissingFiles: TArray<string>;
begin
  Result := nil;
  for var Line in FRecent do
    if Line.Missing then
      Result := Result + [Line.FileName];
end;

function TStartPage.SelectedIsRecent: Boolean;
begin
  Result := (FPlace = 0) and (FCard <> nil);
end;

procedure TStartPage.ButtonClick(Sender: TObject);
begin
  FOnCommand(if Sender = FOpen then scOpen else scNew);
end;

procedure TStartPage.ToolPress(Sender: TObject);
begin
  FOnCommand(TStartCommand((Sender as TComponent).Tag));
end;

procedure TStartPage.PlacePress(Sender: TObject);
begin
  FCard := nil;
  SetPlace((Sender as TComponent).Tag);
  Refresh;
end;

procedure TStartPage.CardPress(Sender: TObject);
begin
  { the cards change when the archive is opened: not in the click of one of them }
  var Name := (Sender as TArchiveCard).FileName;
  TThread.ForceQueue(nil,
    procedure
    begin
      if GPage <> nil then
        GPage.OnOpenFile(Name);
    end);
end;

procedure TStartPage.CardRemove(Sender: TObject);
begin
  var Name := (Sender as TArchiveCard).FileName;
  TThread.ForceQueue(nil,
    procedure
    begin
      if GPage <> nil then
        GPage.OnForget(Name);
    end);
end;

procedure TStartPage.CardEnter(Sender: TObject);
begin
  FCard := Sender as TArchiveCard;
  if FStyle = ssFolders then
    FSummary.ShowFile(if FCard.FLine.Missing then '' else FCard.FileName);
  if FStyle = ssCards then
    Exit;
  { all of it in sight }
  if FCard.Top < 0 then
    FBox.ScrollTop := FBox.ScrollTop + Round(FCard.Top)
  else if FCard.Top + FCard.Height > FBox.ClientHeight then
    FBox.ScrollTop := FBox.ScrollTop + Round(FCard.Top + FCard.Height) - FBox.ClientHeight;
end;

procedure TStartPage.CardKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Key = VK_DELETE) and SelectedIsRecent then
  begin
    Key := 0;
    var Index := TArray.IndexOf<TArchiveCard>(FCards, FCard);
    OnForget(FCard.FileName);
    if (Index >= 0) and (Index <= High(FCards)) and FCards[Index].Visible then
      FCards[Index].SetFocus
    else if (FCards <> nil) and FCards[High(FCards)].Visible then
      FCards[High(FCards)].SetFocus;
    Exit;
  end;
  var Columns := 1;
  if FStyle = ssCards then
    while (Columns <= High(FCards)) and (FCards[Columns].Top = FCards[0].Top) do
      Inc(Columns);
  var Step := 0;
  case Key of
    VK_LEFT: Step := if FStyle = ssCards then -1 else 0;
    VK_RIGHT: Step := if FStyle = ssCards then 1 else 0;
    VK_UP: Step := -Columns;
    VK_DOWN: Step := Columns;
  end;
  if Step = 0 then
    Exit;
  Key := 0;
  var Next := TArray.IndexOf<TArchiveCard>(FCards, Sender as TArchiveCard) + Step;
  if (Next >= 0) and (Next <= High(FCards)) and FCards[Next].Visible then
    FCards[Next].SetFocus;
end;

procedure TStartPage.ExtractClick(Sender: TObject);
begin
  var Name := if (FSummary <> nil) and (Sender = FSummary.FExtract) then FSummary.FFileName else SelectedFile;
  if Name <> '' then
    FOnExtract(Name);
end;

procedure TStartPage.SearchChange(Sender: TObject);
begin
  if (FStyle = ssFolders) and (FFiles <> nil) then
  begin
    FFiles.NameFilter := FSearch.Text;
    { the list does not say that the selected file has gone from it }
    if FPlace > 0 then
      FilesSelect(FFiles);
  end;
  if (FStyle = ssPlaces) or (FPlace = 0) then
  begin
    FBox.ScrollTop := 0;
    ShowCards;
  end;
end;

procedure TStartPage.TreeChange(Sender: TObject);
begin
  var Folder := FTree.SelectedPath;
  if Folder = '' then
    Exit;
  if FPlace = 0 then
    SetPlace(1);
  { a ZIP in the tree: there it is like a folder }
  if FileExists(Folder) then
    FSummary.ShowFile(Folder)
  else
    FFiles.RootFolder := Folder;
end;

procedure TStartPage.FilesFolderChange(Sender: TObject);
begin
  FSearch.Text := '';
  FSummary.ShowFile('');
  if not SameText(FTree.SelectedPath, FFiles.RootFolder) then
    FTree.SelectPath(FFiles.RootFolder);
  if FStyle = ssFolders then
    Arrange;
end;

procedure TStartPage.FilesSelect(Sender: TObject);
begin
  FSummary.ShowFile(SelectedFile);
end;

procedure TStartPage.FilesOpen(ASender: TObject; AIndex: Integer);
begin
  var Name := FFiles.SelectedPath;
  if Name = '' then
    Exit;
  if TDirectory.Exists(Name) then
    FFiles.RootFolder := Name
  else
    FOnOpen(Name);
end;

procedure TStartPage.FilesMouseDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if Button = mbRight then
    FFiles.SelectedIndex := TListAccess(FFiles).IndexAt(X, Y);
end;

end.
