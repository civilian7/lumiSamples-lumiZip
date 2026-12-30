unit LumiZip.Preview;

{ What is in a file of an archive, without extracting it to a folder: pictures, text and code, tables (CSV, Excel), the
  files of an archive in the archive, and for anything else its bytes. Only as much as is shown is decompressed, by a
  thread of its own. Documents (PDF, Word ...) are shown by the preview handler Windows has for them, as in Explorer:
  those run a foreign program on the file, so only when the user asks for it (Documents). }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  Win32.Core.Shell,
  Winapi.Windows,
  Vcl.Panel,
  Vcl.ImageBox,
  Vcl.HexViewer,
  Vcl.ListView,
  Vcl.TextEditor.CodeEditor,
  LumiZip.Types,
  Vcl.Shell.ShellCtrls,
  LumiZip.FileViews;
{$ENDREGION}

type
  TPreviewKind = (pkNone, pkPicture, pkText, pkTable, pkFiles, pkBytes, pkDocument);

  TPreviewContent = record
    Kind: TPreviewKind;
    Bytes: TBytes;
    Text: string;
    { the first is the header }
    Rows: TArray<TArray<string>>;
    { there is more than is shown }
    Partial: Boolean;
    Problem: string;
  end;

  TFilePreview = class(TPanel)
  private
    FPicture: TImageBox;
    FEditor: TCodeEditor;
    FTable: TListView;
    FBytes: THexViewer;
    FKind: TPreviewKind;
    FPartial: Boolean;
    FProblem: string;
    FLarge: Boolean;
    FOnLoaded: TNotifyEvent;
    FHandler: IPreviewHandler;
    FHost: HWND;
    procedure Render(const AName: string; const AContent: TPreviewContent);
    procedure RenderTable(const AContent: TPreviewContent);
    procedure CloseDocument;
    function DocumentRect: TRect;
  protected
    procedure Resize; override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure Clear;
    { OnLoaded tells when it is there; the one before stays until then }
    procedure ShowItem(AArchive: TArchive; AItem: TArchiveItem);
    { False: Windows has no handler for it, or that failed }
    function ShowDocument(const AFileName: string): Boolean;
    { its keys are not for the window's commands }
    function HasFocus: Boolean;
    property Kind: TPreviewKind read FKind;
    property Partial: Boolean read FPartial;
    property Problem: string read FProblem;
    { in a window of its own: more of the file, line numbers }
    property Large: Boolean read FLarge write FLarge;
    property OnLoaded: TNotifyEvent read FOnLoaded write FOnLoaded;
  end;

{ the file is no longer read: before anything else uses the archive }
procedure StopPreview;
{ a document that only a preview handler of Windows can show }
function IsDocument(const AFileName: string): Boolean;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.StrUtils,
  System.IOUtils,
  System.SyncObjs,
  System.Generics.Collections,
  System.Csv,
  System.EncodingDetect,
  Data.Excel.Xlsx.Api,
  Winapi.ActiveX,
  Win32.UI.Shell,
  Vcl.Forms,
  Vcl.Controls,
  LumiZip.Engine,
  LumiZip.Settings;
{$ENDREGION}

const
  WholeLimit = 64 shl 20;
  SmallText = 256 shl 10;
  LargeText = 4 shl 20;
  SmallBytes = 16 shl 10;
  LargeBytes = 1 shl 20;
  SniffLength = 8192;
  MaxRows = 2000;
  MaxColumns = 60;

  PictureExtensions: array of string = ['.jpg', '.jpeg', '.png', '.gif', '.bmp', '.webp', '.svg', '.ico', '.tif',
    '.tiff', '.heic', '.avif', '.jxr'];
  DocumentExtensions: array of string = ['.pdf', '.doc', '.docx', '.docm', '.rtf', '.ppt', '.pptx', '.pptm', '.pps',
    '.ppsx', '.xls', '.xlsb', '.odt', '.odp', '.ods', '.hwp', '.hwpx', '.vsd', '.vsdx', '.msg'];

type
  TLanguageName = record
    Extensions, Name: string;
  end;

const
  { the names are those of the files in Highlighters }
  Languages: array[0..27] of TLanguageName = (
    (Extensions: '.pas;.dpr;.dpk;.fpr;.fpk;.pp;.inc;.lpr'; Name: 'Object Pascal'),
    (Extensions: '.form'; Name: 'Lumi Form'), (Extensions: '.dfm;.fmx;.lfm'; Name: 'Delphi Form Module'),
    (Extensions: '.c;.h'; Name: 'C'), (Extensions: '.cpp;.hpp;.cc;.cxx;.hxx'; Name: 'C++'),
    (Extensions: '.cs'; Name: 'C#'), (Extensions: '.java'; Name: 'Java'), (Extensions: '.kt;.kts'; Name: 'Kotlin'),
    (Extensions: '.js;.mjs;.cjs;.jsx'; Name: 'JavaScript'), (Extensions: '.ts;.tsx'; Name: 'TypeScript'),
    (Extensions: '.json;.lumiproj;.map'; Name: 'JSON'), (Extensions: '.html;.htm;.xhtml'; Name: 'HTML with Scripts'),
    (Extensions: '.xml;.xaml;.xsd;.dproj;.csproj;.vcxproj;.props;.config;.plist;.resx'; Name: 'XML'),
    (Extensions: '.css;.scss;.less'; Name: 'CSS'), (Extensions: '.py;.pyw'; Name: 'Python'),
    (Extensions: '.rb'; Name: 'Ruby'), (Extensions: '.go'; Name: 'Go'), (Extensions: '.rs'; Name: 'Rust'),
    (Extensions: '.php'; Name: 'PHP'), (Extensions: '.sql'; Name: 'SQL - Standard'),
    (Extensions: '.ps1;.psm1;.psd1'; Name: 'PowerShell'), (Extensions: '.bat;.cmd'; Name: 'Batch'),
    (Extensions: '.sh;.bash'; Name: 'Bash'), (Extensions: '.ini;.cfg;.conf;.properties'; Name: 'INI'),
    (Extensions: '.yml;.yaml'; Name: 'YAML'), (Extensions: '.toml'; Name: 'TOML'),
    (Extensions: '.md;.markdown'; Name: 'Markdown'), (Extensions: '.lua'; Name: 'Lua'));

type
  { the beginning of a file; the job ends when it has it }
  THeadStream = class(TStream)
  private
    FState: TJobState;
    FBytes: TBytes;
    FLength: Integer;
    FLimit: Integer;
    FFull: Boolean;
  public
    constructor Create(AState: TJobState; ALimit: Integer);
    function Read(var ABuffer; ACount: Longint): Longint; override;
    function Write(const ABuffer; ACount: Longint): Longint; override;
    function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
    function Bytes: TBytes;
  end;

  THeadSink = class(TExtractSink)
  private
    FStream: THeadStream;
  public
    constructor Create(AStream: THeadStream);
    function Open(AItem: TArchiveItem): TStream; override;
    procedure Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean); override;
  end;

  { a file that is read in a thread of its own }
  TReading = class
  public
    State: TJobState;
    Worker: TThread;
    { set once the archive is no longer needed }
    Read: TEvent;
    constructor Create;
    { waits for the thread }
    destructor Destroy; override;
  end;

var
  { one file is read at a time }
  GReading: TReading;
  { stopped, but not at their end yet }
  GLeft: TObjectList<TReading>;
  { one workbook at a time: they take much memory }
  GBooks: TCriticalSection;
  { counts what was begun and stopped: what a thread left in the queue knows by it that it is late }
  GSerial: Integer;

{ THeadStream }

constructor THeadStream.Create(AState: TJobState; ALimit: Integer);
begin
  inherited Create;
  FState := AState;
  FLimit := ALimit;
end;

function THeadStream.Read(var ABuffer; ACount: Longint): Longint;
begin
  Result := 0;
end;

function THeadStream.Write(const ABuffer; ACount: Longint): Longint;
begin
  Result := ACount;
  var Taken := Min(ACount, FLimit - FLength);
  if Taken < ACount then
  begin
    FFull := True;
    FState.Cancel;
  end;
  if Taken <= 0 then
    Exit;
  if FLength + Taken > Length(FBytes) then
    SetLength(FBytes, Min(FLimit, Max(FLength + Taken, 2 * Length(FBytes))));
  Move(ABuffer, FBytes[FLength], Taken);
  Inc(FLength, Taken);
end;

function THeadStream.Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64;
begin
  Result := FLength;
end;

function THeadStream.Bytes: TBytes;
begin
  Result := Copy(FBytes, 0, FLength);
end;

{ THeadSink }

constructor THeadSink.Create(AStream: THeadStream);
begin
  inherited Create;
  FStream := AStream;
end;

function THeadSink.Open(AItem: TArchiveItem): TStream;
begin
  Result := FStream;
end;

procedure THeadSink.Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean);
begin
end;

{ ---- what a file is ---- }

function IsDocument(const AFileName: string): Boolean;
begin
  Result := MatchText(ExtractFileExt(AFileName), DocumentExtensions);
end;

function IsPicture(const AFileName: string): Boolean;
begin
  Result := MatchText(ExtractFileExt(AFileName), PictureExtensions);
end;

function IsWorkbook(const AFileName: string): Boolean;
begin
  Result := MatchText(ExtractFileExt(AFileName), ['.xlsx', '.xlsm']);
end;

function IsInnerArchive(const AFileName: string): Boolean;
begin
  Result := IsArchiveName(AFileName) and not MatchText(ExtractFileExt(AFileName), ['.exe', '.001', '.z01']);
end;

function LanguageOf(const AFileName: string): string;
begin
  var Extension := ExtractFileExt(AFileName).ToLower;
  if Extension <> '' then
    for var Language in Languages do
      if ContainsStr(Language.Extensions + ';', Extension + ';') then
        Exit(Language.Name);
  Result := 'Text';
end;

function IsText(const ABytes: TBytes): Boolean;
begin
  if TEncodingDetector.HasBom(ABytes, var Encoding) then
    Exit(True);
  var Odd := 0;
  var Count := Min(Length(ABytes), SniffLength);
  for var I := 0 to Count - 1 do
  begin
    if ABytes[I] = 0 then
      Exit(False);
    if (ABytes[I] < 32) and not (ABytes[I] in [9, 10, 12, 13, 27]) then
      Inc(Odd);
  end;
  Result := Odd * 100 <= Count;
end;

{ whole lines, so that no character is cut in two }
function DecodeText(const ABytes: TBytes; APartial: Boolean): string;
begin
  var Bytes := ABytes;
  if APartial then
  begin
    var Last := High(Bytes);
    while (Last >= 0) and (Bytes[Last] <> 10) do
      Dec(Last);
    { UTF-16: the zero after the line feed belongs to it }
    if (Last >= 0) and (Last < High(Bytes)) and (Bytes[Last + 1] = 0) then
      Inc(Last);
    if Last > 0 then
      SetLength(Bytes, Last + 1)
    else if not TEncodingDetector.IsValidUtf8(Bytes) and TEncodingDetector.IsValidUtf8(Bytes, True) then
      { one long line }
      repeat
        SetLength(Bytes, Length(Bytes) - 1);
      until TEncodingDetector.IsValidUtf8(Bytes);
  end;
  Result := TEncodingDetector.DecodeToString(Bytes);
end;

{ ---- reading, in the thread ---- }

procedure LimitRows(var AContent: TPreviewContent);
begin
  if Length(AContent.Rows) > MaxRows then
  begin
    SetLength(AContent.Rows, MaxRows);
    AContent.Partial := True;
  end;
end;

{ '' for an empty cell }
function CellText(ASheet: Pointer; ARow, AColumn: Integer): string;
const
  Longest = 32768;
begin
  Result := '';
  var Kind := XLSX_GetCellType(ASheet, ARow, AColumn);
  if Kind = XLSX_CELL_EMPTY then
    Exit;
  if Kind = XLSX_CELL_DATE then
  begin
    var Date := XLSX_GetCellAsDate(ASheet, ARow, AColumn);
    if Date > 0 then
      Exit(DateTimeToStr(TDateTime(Date)));
  end;
  var Size := 256;
  while Size <= Longest * 2 do
  begin
    var Buffer: TArray<WideChar>;
    { zeros: it ends with one, whatever is written }
    SetLength(Buffer, Size + 1);
    var Outcome := XLSX_GetCellAsString(ASheet, ARow, AColumn, @Buffer[0], Size);
    if Outcome >= 0 then
      Exit(PWideChar(@Buffer[0]));
    if Outcome <> XLSX_BUFFER_TOO_SMALL then
      Exit;
    Size := Size * 4;
  end;
end;

{ as much of the first sheet as is shown: TXlsxImport reads all of it, and cannot be stopped }
procedure ReadWorkbook(const AFileName: string; var AContent: TPreviewContent; AState: TJobState);
begin
  GBooks.Enter;
  try
    AState.Check;
    var Book := XLSX_Open(PWideChar(AFileName));
    if Book = nil then
      raise EArchiveProblem.Create(AFileName);
    try
      AState.Check;
      var Sheet := XLSX_OpenSheet(Book, 0);
      if Sheet = nil then
        raise EArchiveProblem.Create(AFileName);
      try
        var Rows := 0;
        var Columns := 0;
        if XLSX_GetSheetDimension(Sheet, Rows, Columns) <> XLSX_OK then
          Exit;
        { one more: LimitRows sees by it that there are more }
        Rows := Min(Rows, MaxRows + 1);
        Columns := Min(Columns, MaxColumns);
        for var Row := 1 to Rows do
        begin
          AState.Check;
          var Cells: TArray<string> := nil;
          SetLength(Cells, Max(Columns, 0));
          for var Column := 1 to Columns do
            Cells[Column - 1] := CellText(Sheet, Row, Column);
          Insert(Cells, AContent.Rows, Length(AContent.Rows));
        end;
      finally
        XLSX_CloseSheet(Sheet);
      end;
    finally
      XLSX_Close(Book);
    end;
  finally
    GBooks.Leave;
  end;
end;

{ the readers of these want a file }
procedure ReadThroughFile(const AName: string; var AContent: TPreviewContent; AState: TJobState);
begin
  var Folder := TPath.Combine(WorkFolder, TGUID.NewGuid.ToString.Trim(['{', '}']));
  ForceDirectories(Folder);
  try
    var FileName := TPath.Combine(Folder, 'preview' + ExtractFileExt(AName));
    { .tar.gz: the name says what is in it }
    if EndsText('.tar' + ExtractFileExt(AName), AName) then
      FileName := TPath.Combine(Folder, 'preview.tar' + ExtractFileExt(AName));
    TFile.WriteAllBytes(FileName, AContent.Bytes);
    if IsWorkbook(AName) then
    begin
      ReadWorkbook(FileName, AContent, AState);
      AContent.Kind := pkTable;
    end
    else
    begin
      var Archive := OpenArchive(FileName, 0, AState);
      try
        AContent.Rows := [[Tr('이름'), Tr('크기')]];
        for var Item in Archive.Items do
        begin
          if Length(AContent.Rows) > MaxRows then
            Break;
          var Row: TArray<string> := [if Item.Kind = ikFolder then Item.Path + '/' else Item.Path,
            if (Item.Kind = ikFolder) or (Item.Size < 0) then '' else SizeText(Item.Size)];
          Insert(Row, AContent.Rows, Length(AContent.Rows));
        end;
      finally
        Archive.Free;
      end;
      AContent.Kind := pkFiles;
    end;
    LimitRows(AContent);
  finally
    try
      TDirectory.Delete(Folder, True);
    except
      { the work folder goes when the program ends }
      on Exception do;
    end;
  end;
end;

function ReadContent(AArchive: TArchive; AItem: TArchiveItem; ALarge: Boolean; AReading: TReading): TPreviewContent;
begin
  var AState := AReading.State;
  Result := Default(TPreviewContent);
  var Name := AItem.Name;
  var ReadsFile := IsWorkbook(Name) or IsInnerArchive(Name);
  var Whole := (ReadsFile or IsPicture(Name)) and (AItem.Size <= WholeLimit);
  var Stream := THeadStream.Create(AState,
    if Whole then WholeLimit else if ALarge then LargeText else SmallText);
  var Sink := THeadSink.Create(Stream);
  try
    try
      ExtractItems(AArchive, [AItem], Sink, AState);
    except
      on Exception do
        if not Stream.FFull then
          raise;
    end;
    if AState.Cancelled and not Stream.FFull then
      Exit;
    Result.Bytes := Stream.Bytes;
    Result.Partial := Stream.FFull;
  finally
    Sink.Free;
    Stream.Free;
  end;
  { from here on without the archive }
  AReading.Read.SetEvent;
  if AState.ProblemCount > 0 then
    Result.Problem := AState.Problems[0];
  if (Result.Problem <> '') and (Result.Bytes = nil) then
    Exit;

  if Whole and not Result.Partial then
  begin
    if IsPicture(Name) then
    begin
      Result.Kind := pkPicture;
      Exit;
    end;
    try
      ReadThroughFile(Name, Result, AState);
      Exit;
    except
      on EJobCancelled do
        raise;
      { only its name is one's: shown as what it is }
      on Exception do
        Result.Rows := nil;
    end;
  end;

  if IsText(Result.Bytes) then
  begin
    Result.Text := DecodeText(Result.Bytes, Result.Partial);
    Result.Kind := pkText;
    if MatchText(ExtractFileExt(Name), ['.csv', '.tsv']) then
      try
        var Options := if SameText(ExtractFileExt(Name), '.tsv') then TCsvOptions.Tsv else TCsvOptions.Default;
        if SameText(ExtractFileExt(Name), '.csv') then
          Options.Delimiter := TCsv.DetectDelimiter(Result.Text);
        Result.Rows := TCsv.ReadAll(Result.Text, Options);
        Result.Kind := pkTable;
        LimitRows(Result);
      except
        { not well formed: the text says more }
        on Exception do
          Result.Kind := pkText;
      end;
    Exit;
  end;

  Result.Kind := pkBytes;
  var Limit := if ALarge then LargeBytes else SmallBytes;
  if Length(Result.Bytes) > Limit then
  begin
    SetLength(Result.Bytes, Limit);
    Result.Partial := True;
  end;
end;

constructor TReading.Create;
begin
  inherited Create;
  State := TJobState.Create;
  Read := TEvent.Create(nil, True, False, '');
end;

destructor TReading.Destroy;
begin
  if Worker <> nil then
    Worker.WaitFor;
  Worker.Free;
  Read.Free;
  State.Free;
  inherited;
end;

{ those that have come to their end; AAll: waits for them }
procedure FreeLeft(AAll: Boolean);
begin
  for var I := GLeft.Count - 1 downto 0 do
    if AAll or GLeft[I].Worker.Finished then
      GLeft.Delete(I);
end;

procedure StopPreview;
begin
  if GReading = nil then
    Exit;
  Inc(GSerial);
  var Reading := GReading;
  GReading := nil;
  Reading.State.Cancel;
  Reading.Read.WaitFor(INFINITE);
  { a workbook is opened in one go, which may take seconds: nobody has to wait for that }
  FreeLeft(False);
  GLeft.Add(Reading);
end;

{ TFilePreview }

constructor TFilePreview.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  Caption := '';
end;

destructor TFilePreview.Destroy;
begin
  StopPreview;
  CloseDocument;
  inherited;
end;

function TFilePreview.HasFocus: Boolean;
begin
  Result := (Assigned(FEditor) and FEditor.Focused) or (Assigned(FTable) and FTable.Focused) or
    (Assigned(FBytes) and FBytes.Focused) or (Assigned(FPicture) and FPicture.Focused);
end;

procedure TFilePreview.Clear;
begin
  StopPreview;
  Render('', Default(TPreviewContent));
end;

procedure TFilePreview.ShowItem(AArchive: TArchive; AItem: TArchiveItem);
begin
  StopPreview;
  { what is inside a document says nothing to a reader }
  if (AItem = nil) or (AItem.Kind = ikFolder) or (AItem.Encrypted and (AArchive.Password = '')) or
    (IsDocument(AItem.Name) and not FLarge) then
  begin
    Render('', Default(TPreviewContent));
    if Assigned(FOnLoaded) then
      FOnLoaded(Self);
    Exit;
  end;

  var Archive := AArchive;
  var Item := AItem;
  { the item may be gone when the reading was stopped }
  var Name := AItem.Name;
  Inc(GSerial);
  var Serial := GSerial;
  var IsLarge := FLarge;
  var Reading := TReading.Create;
  GReading := Reading;
  Reading.Worker := TThread.CreateAnonymousThread(
    procedure
    begin
      var Content: TPreviewContent;
      try
        Content := ReadContent(Archive, Item, IsLarge, Reading);
      except
        on Problem: Exception do
        begin
          Content := Default(TPreviewContent);
          Content.Problem := Problem.Message;
        end;
      end;
      Reading.Read.SetEvent;
      TThread.Queue(nil,
        procedure
        begin
          { another was asked for meanwhile, or the view is gone (its archive too) }
          if Serial <> GSerial then
            Exit;
          StopPreview;
          Render(Name, Content);
          if Assigned(FOnLoaded) then
            FOnLoaded(Self);
        end);
    end);
  Reading.Worker.FreeOnTerminate := False;
  Reading.Worker.Start;
end;

procedure TFilePreview.Render(const AName: string; const AContent: TPreviewContent);

  procedure Place(AControl: TControl);
  begin
    AControl.Parent := Self;
    AControl.Align := alClient;
  end;

begin
  CloseDocument;
  FKind := AContent.Kind;
  FPartial := AContent.Partial;
  FProblem := AContent.Problem;
  if FKind = pkPicture then
    try
      if FPicture = nil then
      begin
        FPicture := TImageBox.Create(Self);
        FPicture.ReadOnly := True;
        FPicture.ShowZoomBar := FLarge;
        Place(FPicture);
      end;
      FPicture.Data := AContent.Bytes;
      if FPicture.ImageWidth = 0 then
        FKind := pkBytes;
    except
      { a file that only has a picture's name }
      on Exception do
        FKind := pkBytes;
    end;

  case FKind of
    pkText:
      begin
        if FEditor = nil then
        begin
          FEditor := TCodeEditor.Create(Self);
          Place(FEditor);
          FEditor.ReadOnly := True;
          FEditor.MinimapVisible := False;
          FEditor.LeftMargin.Visible := FLarge;
          FEditor.WordWrapActive := not FLarge;
          FEditor.Font.Size := if FLarge then 10 else 8;
        end;
        { colours as the first screens of it are drawn; long lines of data cost too much }
        FEditor.SetLanguage(LanguageOf(AName));
        FEditor.Text := AContent.Text;
      end;
    pkTable, pkFiles:
      begin
        if FTable = nil then
        begin
          FTable := TListView.Create(Self);
          FTable.ViewStyle := lvsReport;
          FTable.HeaderSort := False;
          Place(FTable);
        end;
        RenderTable(AContent);
      end;
    pkBytes:
      begin
        if FBytes = nil then
        begin
          FBytes := THexViewer.Create(Self);
          Place(FBytes);
        end;
        FBytes.Data := AContent.Bytes;
      end;
  end;
  if Assigned(FPicture) then
  begin
    FPicture.Visible := FKind = pkPicture;
    if FKind <> pkPicture then
      FPicture.Clear;
  end;
  if Assigned(FEditor) then
    FEditor.Visible := FKind = pkText;
  if Assigned(FTable) then
    FTable.Visible := FKind in [pkTable, pkFiles];
  if Assigned(FBytes) then
    FBytes.Visible := FKind = pkBytes;
end;

procedure TFilePreview.RenderTable(const AContent: TPreviewContent);
begin
  FTable.Items.BeginUpdate;
  try
    FTable.Items.Clear;
    FTable.Columns.Clear;
    if AContent.Rows = nil then
      Exit;
    var ColumnCount := 0;
    for var Row in AContent.Rows do
      ColumnCount := Max(ColumnCount, Min(MaxColumns, Length(Row)));
    var Header := AContent.Rows[0];
    for var I := 0 to ColumnCount - 1 do
    begin
      var Column := FTable.Columns.Add;
      Column.Caption := if I < Length(Header) then Header[I] else '';
      { by its first rows }
      var Longest := 0;
      for var J := 0 to Min(30, High(AContent.Rows)) do
        if I < Length(AContent.Rows[J]) then
          Longest := Max(Longest, Length(AContent.Rows[J][I]));
      Column.Width := EnsureRange(Longest * 9 + 24, 48, if FLarge then 420 else 200);
    end;
    if AContent.Kind = pkFiles then
      FTable.Columns[1].Alignment := taRightJustify;
    for var I := 1 to High(AContent.Rows) do
    begin
      var Row := AContent.Rows[I];
      var Line := FTable.Items.Add(if Row = nil then '' else Row[0]);
      for var J := 1 to Min(High(Row), ColumnCount - 1) do
        Line.SubItems.Add(Row[J]);
      Line.ImageIndex := if AContent.Kind = pkFiles then
        FileIconIndex(Row[0].TrimRight(['/']), Row[0].EndsWith('/')) else -1;
    end;
  finally
    FTable.Items.EndUpdate;
  end;
end;

{ ---- the preview handlers of Windows ---- }

function TFilePreview.DocumentRect: TRect;
begin
  Result := TRect.Create(0, 0, MulDiv(Round(Width), CurrentPPI, 96), MulDiv(Round(Height), CurrentPPI, 96));
end;

function TFilePreview.ShowDocument(const AFileName: string): Boolean;
var
  Name: array[0..63] of Char;
  Handler: TGUID;
begin
  Result := False;
  StopPreview;
  Render('', Default(TPreviewContent));
  var Length: Cardinal := System.Length(Name);
  if Failed(AssocQueryStringW(4 { ASSOCF_INIT_DEFAULTTOSTAR }, 16 { ASSOCSTR_SHELLEXTENSION },
    PChar(ExtractFileExt(AFileName)), PChar('{8895B1C6-B41F-4C1C-A562-0D564250836F}'), @Name[0], @Length)) or
    Failed(CLSIDFromString(@Name[0], Handler)) then
    Exit;
  if Failed(CoCreateInstance(Handler, nil, CLSCTX_LOCAL_SERVER, IPreviewHandler, FHandler)) or (FHandler = nil) then
    Exit;

  var Started := False;
  var FromStream: IInitializeWithStream := nil;
  var FromFile: IInitializeWithFile := nil;
  if Supports(FHandler, IInitializeWithStream, FromStream) then
  begin
    var Source: IStream := nil;
    Started := Succeeded(SHCreateStreamOnFileEx(PChar(AFileName), STGM_READ or STGM_SHARE_DENY_WRITE, 0, False, nil,
      Source)) and Succeeded(FromStream.Initialize(Source, STGM_READ));
  end;
  if not Started and Supports(FHandler, IInitializeWithFile, FromFile) then
    Started := Succeeded(FromFile.Initialize(PChar(AFileName), STGM_READ));

  if Started then
  begin
    var Window := GetParentForm(Self);
    var Origin := ClientToScreen(TPoint.Create(0, 0));
    Winapi.Windows.ScreenToClient(Window.Handle, Origin);
    var Area := DocumentRect;
    FHost := CreateWindowEx(0, 'STATIC', nil, WS_CHILD or WS_VISIBLE or WS_CLIPCHILDREN, Origin.X, Origin.Y,
      Area.Width, Area.Height, Window.Handle, 0, HInstance, nil);
    Started := (FHost <> 0) and Succeeded(FHandler.SetWindow(FHost, Area)) and Succeeded(FHandler.DoPreview);
  end;
  if not Started then
  begin
    CloseDocument;
    Exit;
  end;
  FHandler.SetRect(DocumentRect);
  FKind := pkDocument;
  Result := True;
end;

procedure TFilePreview.CloseDocument;
begin
  if Assigned(FHandler) then
    FHandler.Unload;
  FHandler := nil;
  if FHost <> 0 then
    DestroyWindow(FHost);
  FHost := 0;
end;

procedure TFilePreview.Resize;
begin
  inherited;
  if FHost = 0 then
    Exit;
  var Area := DocumentRect;
  SetWindowPos(FHost, 0, 0, 0, Area.Width, Area.Height, SWP_NOMOVE or SWP_NOZORDER or SWP_NOACTIVATE);
  if Assigned(FHandler) then
    FHandler.SetRect(Area);
end;

initialization
  GLeft := TObjectList<TReading>.Create(True);
  GBooks := TCriticalSection.Create;

finalization
  StopPreview;
  FreeLeft(True);
  GLeft.Free;
  GBooks.Free;

end.
