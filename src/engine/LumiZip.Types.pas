unit LumiZip.Types;

{ What every part of the engine shares: an archive's items, the state of a running job (progress, pause, cancel, the
  questions it asks) and where extracted data goes. Nothing here knows the user interface: the windows and the command
  line answer the questions through TJobState's events. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.SyncObjs,
  System.Generics.Collections;
{$ENDREGION}

const
  { what is written has this at the end of its name until it is whole }
  TemporaryExtension = '.lumizip.tmp';

type
  EArchiveProblem = class(Exception);
  { the password is missing or wrong }
  EPasswordProblem = class(EArchiveProblem);
  { the user stopped the job }
  EJobCancelled = class(EArchiveProblem);

  TItemKind = (ikFile, ikFolder, ikLink);

  { one entry of an archive. Path: '/' between folders, none at the end }
  TArchiveItem = class
  public
    Position: Integer;
    Path: string;
    { as the archive has it (libarchive puts some together before we see them): Path is put together (ComposedName) }
    GivenPath: string;
    Kind: TItemKind;
    Size: Int64;          { -1: not known before it is read }
    PackedSize: Int64;    { -1: the format does not tell }
    Modified: TDateTime;  { local time, 0: none }
    Crc: Cardinal;
    HasCrc: Boolean;
    Encrypted: Boolean;
    Method: string;
    Encryption: string;
    Attributes: Cardinal;
    Comment: string;
    procedure SetPath(const AGiven: string);
    function Name: string;
    function Folder: string;
  end;

  TArchiveItems = TArray<TArchiveItem>;

  { caNewer: overwrite when the one in the archive is newer, else skip }
  TConflictAction = (caAsk, caSkip, caOverwrite, caRename, caNewer);
  { when the disk refuses something that may go well the next time: a file in use, a full disk }
  TErrorAction = (eaRetry, eaSkip, eaStop);
  { saReclaim: the archive's own space is given back meanwhile, and the archive is gone at the end }
  TSpaceAction = (saPlain, saReclaim, saStop);
  TSpaceQuestion = record
    Need, Free: Int64;
    { why saReclaim is no answer; '': it is }
    Reason: string;
    { called when the answer is saReclaim, in the thread of the windows: nothing may have the archive open }
    Release: TProc;
  end;

  TConflictQuestion = record
    ExistingPath: string;
    ExistingSize: Int64;
    ExistingModified: TDateTime;
    ItemPath: string;
    ItemSize: Int64;
    ItemModified: TDateTime;
    RenamedTo: string;
    { into an archive, not out of one }
    Adding: Boolean;
  end;

  { the answers; AForAll: the same for every later question of the job }
  TConflictEvent = reference to function(const AQuestion: TConflictQuestion; out AForAll: Boolean): TConflictAction;
  { AForAll: later errors are skipped too }
  TSpaceEvent = reference to function(const AQuestion: TSpaceQuestion): TSpaceAction;
  TErrorEvent = reference to function(const APath, AReason: string; out AForAll: Boolean): TErrorAction;
  { False: the user gave none, the job stops. ARetry: the last one was wrong }
  TPasswordEvent = reference to function(const AArchive: string; ARetry: Boolean; var APassword: string): Boolean;

  { a running job, seen from both sides: the engine counts and checks, a window reads and commands }
  TJobState = class
  private
    FLock: TCriticalSection;
    FResume: TEvent;
    FCancelled: Boolean;
    FPaused: Boolean;
    FStopped: TFunc<Boolean>;
    FDone: Int64;
    FTotal: Int64;
    FItems: Integer;
    FItemsDone: Integer;
    FTail: Int64;
    FTailDone: Int64;
    FStage: Integer;
    FTitle: string;
    FSubject: string;
    FCurrent: string;
    FProblems: TStringList;
    FNotes: TStringList;
    FOnConflict: TConflictEvent;
    FOnError: TErrorEvent;
    FOnSpace: TSpaceEvent;
    FOnPassword: TPasswordEvent;
    FKnownPasswords: TArray<string>;
    function GetCurrent: string;
    procedure SetCurrent(const AValue: string);
    function GetTitle: string;
    procedure SetTitle(const AValue: string);
    procedure SetPaused(AValue: Boolean);
  public
    constructor Create;
    destructor Destroy; override;
    { the engine's side: waits while paused, raises EJobCancelled once cancelled }
    procedure Check;
    procedure Advance(ABytes: Int64);
    { a new stage of the job. AItems: how many files and folders there are to it, 0: that says nothing here. ATail: bytes
      that are moved once more when all has been read }
    procedure Start(ATotal: Int64; AItems: Integer = 0; ATail: Int64 = 0);
    { over with it, whether it went well or not }
    procedure ItemDone;
    procedure AdvanceTail(ABytes: Int64);
    procedure AddProblem(const AText: string);
    { nothing went wrong, but the user should know }
    procedure AddNote(const AText: string);
    { the window's side }
    procedure Cancel;
    { asked at every Check, for a job that somebody else may end }
    property Stopped: TFunc<Boolean> read FStopped write FStopped;
    function Problems: TArray<string>;
    { to be read when the job has ended }
    function Notes: TArray<string>;
    function ProblemCount: Integer;
    { 0 .. 1; a small file takes its time too, so files count beside their bytes }
    function Fraction: Double;
    { never 100: only its end tells that a job is done }
    function Percent: Integer;
    { False: nobody knows how much there is to do }
    function Measured: Boolean;
    property Cancelled: Boolean read FCancelled;
    property Paused: Boolean read FPaused write SetPaused;
    property Done: Int64 read FDone;
    property Total: Int64 read FTotal;
    property Items: Integer read FItems;
    property ItemsDone: Integer read FItemsDone;
    { another number with every Start }
    property Stage: Integer read FStage;
    property Title: string read GetTitle write SetTitle;
    property Current: string read GetCurrent write SetCurrent;
    { of several archives the one that problems and notes are about: their texts begin with it }
    property Subject: string read FSubject write FSubject;
    property OnConflict: TConflictEvent read FOnConflict write FOnConflict;
    property OnError: TErrorEvent read FOnError write FOnError;
    { nil: nobody can be asked }
    property OnSpace: TSpaceEvent read FOnSpace write FOnSpace;
    property OnPassword: TPasswordEvent read FOnPassword write FOnPassword;
    { tried before OnPassword asks }
    property KnownPasswords: TArray<string> read FKnownPasswords write FKnownPasswords;
  end;

  { where extracted data goes. Called from several threads at once, each item by one }
  TExtractSink = class abstract
  public
    { the stream to write the item to; nil: this item is not wanted }
    function Open(AItem: TArchiveItem): TStream; virtual; abstract;
    { AComplete False: it failed half way }
    procedure Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean); virtual; abstract;
  end;

  { an archive that is open for reading }
  TArchive = class abstract
  protected
    FFileName: string;
    FItems: TObjectList<TArchiveItem>;
    FComment: string;
    FPassword: string;
    FCodePage: Integer;
    FHasEncrypted: Boolean;
    function GetFormatName: string; virtual; abstract;
    function GetCanModify: Boolean; virtual;
    function GetCanComment: Boolean; virtual;
    procedure SetCodePage(AValue: Integer); virtual;
  public
    constructor Create(const AFileName: string);
    destructor Destroy; override;
    { AItems nil: every item. An item that fails is a problem of AState, the others go on }
    procedure Extract(const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState); virtual; abstract;
    { does the password open this archive (True too when it cannot be told without extracting) }
    function PasswordFits(const APassword: string): Boolean; virtual;
    { False: PasswordFits may take a wrong one here. The user is asked, no password is tried without a word }
    function PasswordIsSure: Boolean; virtual;
    { a password that fits, asking AState until there is one; no question when nothing is encrypted }
    procedure NeedPassword(AState: TJobState; const AItems: TArchiveItems);
    function PackedTotal: Int64;
    function Find(const APath: string): TArchiveItem;
    property FileName: string read FFileName;
    property FormatName: string read GetFormatName;
    property Items: TObjectList<TArchiveItem> read FItems;
    property Comment: string read FComment;
    property Password: string read FPassword write FPassword;
    { the code page of names that do not say theirs; 0: found out from the names }
    property CodePage: Integer read FCodePage write SetCodePage;
    property CanModify: Boolean read GetCanModify;
    { the format has a place for a text about the archive, and it can be written }
    property CanComment: Boolean read GetCanComment;
    property HasEncrypted: Boolean read FHasEncrypted;
  end;

{ '1.23MB' as Explorer rounds it }
function SizeText(ABytes: Int64): string;
{ '1.23MB (1,289,748바이트)' }
function FullSizeText(ABytes: Int64): string;
{ '1,234' }
function NumberText(ANumber: Int64): string;
{ an absolute path Windows takes beyond 260 characters }
function LongPath(const APath: string): string;
{ archive paths: '\' to '/', no './' in front, no '/' at the end }
function NormalizeItemPath(const APath: string): string;
{ letters that macOS took apart ('ㅎㅏㄴ' for '한', NFD) put together again (NFC) }
function ComposedName(const AName: string): string;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  Win32.Globalization;
{$ENDREGION}

function NumberText(ANumber: Int64): string;
begin
  Result := FormatFloat('#,##0', ANumber);
end;

function FullSizeText(ABytes: Int64): string;
begin
  Result := SizeText(ABytes);
  if ABytes >= 1024 then
    Result := Result + ' (' + NumberText(ABytes) + Tr('바이트)');
end;

function SizeText(ABytes: Int64): string;
const
  Units: array[0..4] of string = ('B', 'KB', 'MB', 'GB', 'TB');
begin
  if ABytes < 0 then
    Exit('');
  if ABytes < 1024 then
    Exit(NumberText(ABytes) + 'B');

  var Value: Double := ABytes;
  var Step := 0;
  while (Value >= 1024) and (Step < High(Units)) do
  begin
    Value := Value / 1024;
    Inc(Step);
  end;
  var Digits := if Value >= 100 then 0 else if Value >= 10 then 1 else 2;
  Result := FormatFloat(if Digits = 0 then '#,##0' else if Digits = 1 then '0.0' else '0.00', Value) + Units[Step];
end;

function LongPath(const APath: string): string;
begin
  Result := APath;
  if (Length(APath) < 240) or APath.StartsWith('\\?\') then
    Exit;
  Result := if APath.StartsWith('\\') then '\\?\UNC\' + Copy(APath, 3, MaxInt) else '\\?\' + APath;
end;

function NormalizeItemPath(const APath: string): string;
begin
  Result := StringReplace(APath, '\', '/', [rfReplaceAll]);
  while Result.StartsWith('./') do
    Delete(Result, 1, 2);
  while Result.StartsWith('/') do
    Delete(Result, 1, 1);
  while Result.EndsWith('/') do
    SetLength(Result, Length(Result) - 1);
end;

function ComposedName(const AName: string): string;

  { these would become other characters, though nobody took them apart: macOS leaves them alone too.
    U+F900 on are the hanja with a second reading in Korean code pages }
  function IsKept(AChar: Char): Boolean;
  begin
    Result := ((AChar >= #$2000) and (AChar <= #$2FFF)) or ((AChar >= #$F900) and (AChar <= #$FAFF));
  end;

  function Composed(const APart: string): string;
  begin
    { what one character becomes is never longer than three }
    SetLength(Result, Length(APart) * 3);
    var Count := NormalizeString(NormalizationC, PWideChar(APart), Length(APart), PWideChar(Result), Length(Result));
    if Count <= 0 then
      Exit(APart);
    SetLength(Result, Count);
  end;

begin
  if (AName = '') or IsNormalizedString(NormalizationC, PWideChar(AName), Length(AName)) then
    Exit(AName);
  Result := '';
  var Start := 1;
  while Start <= Length(AName) do
  begin
    var Stop := Start;
    while (Stop <= Length(AName)) and (IsKept(AName[Stop]) = IsKept(AName[Start])) do
      Inc(Stop);
    var Part := Copy(AName, Start, Stop - Start);
    Result := Result + (if IsKept(AName[Start]) then Part else Composed(Part));
    Start := Stop;
  end;
end;

{ TArchiveItem }

procedure TArchiveItem.SetPath(const AGiven: string);
begin
  GivenPath := AGiven;
  Path := ComposedName(AGiven);
end;

function TArchiveItem.Name: string;
begin
  Result := Copy(Path, Path.LastIndexOf('/') + 2, MaxInt);
end;

function TArchiveItem.Folder: string;
begin
  Result := Copy(Path, 1, Path.LastIndexOf('/'));
end;

{ TJobState }

constructor TJobState.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FResume := TEvent.Create(nil, True, True, '');
  FProblems := TStringList.Create;
  FNotes := TStringList.Create;
end;

destructor TJobState.Destroy;
begin
  FNotes.Free;
  FProblems.Free;
  FResume.Free;
  FLock.Free;
  inherited;
end;

procedure TJobState.Check;
begin
  if Assigned(FStopped) and FStopped() then
    Cancel;
  if FPaused and not FCancelled then
    FResume.WaitFor(INFINITE);
  if FCancelled then
    raise EJobCancelled.Create(Tr('사용자가 작업을 중지했습니다.'));
end;

procedure TJobState.Advance(ABytes: Int64);
begin
  TInterlocked.Add(FDone, ABytes);
  Check;
end;

procedure TJobState.Start(ATotal: Int64; AItems: Integer; ATail: Int64);
begin
  FTotal := ATotal;
  FItems := AItems;
  FTail := ATail;
  TInterlocked.Exchange(FDone, 0);
  TInterlocked.Exchange(FItemsDone, 0);
  TInterlocked.Exchange(FTailDone, 0);
  TInterlocked.Increment(FStage);
end;

procedure TJobState.ItemDone;
begin
  TInterlocked.Increment(FItemsDone);
end;

procedure TJobState.AdvanceTail(ABytes: Int64);
begin
  TInterlocked.Add(FTailDone, ABytes);
  Check;
end;

procedure TJobState.AddProblem(const AText: string);
begin
  FLock.Enter;
  try
    FProblems.Add((if FSubject = '' then '' else FSubject + ': ') + AText);
  finally
    FLock.Leave;
  end;
end;

procedure TJobState.AddNote(const AText: string);
begin
  FLock.Enter;
  try
    FNotes.Add((if FSubject = '' then '' else FSubject + ': ') + AText);
  finally
    FLock.Leave;
  end;
end;

function TJobState.Notes: TArray<string>;
begin
  FLock.Enter;
  try
    Result := FNotes.ToStringArray;
  finally
    FLock.Leave;
  end;
end;

procedure TJobState.Cancel;
begin
  FCancelled := True;
  FResume.SetEvent;
end;

procedure TJobState.SetPaused(AValue: Boolean);
begin
  FPaused := AValue;
  if AValue then
    FResume.ResetEvent
  else
    FResume.SetEvent;
end;

function TJobState.Problems: TArray<string>;
begin
  FLock.Enter;
  try
    Result := FProblems.ToStringArray;
  finally
    FLock.Leave;
  end;
end;

function TJobState.ProblemCount: Integer;
begin
  FLock.Enter;
  try
    Result := FProblems.Count;
  finally
    FLock.Leave;
  end;
end;

function TJobState.Measured: Boolean;
begin
  Result := (FTotal > 0) or (FItems > 0);
end;

function TJobState.Fraction: Double;
const
  { opening and closing a file takes about as long as this many bytes }
  ItemWeight = 64 * 1024;
begin
  if not Measured then
    Exit(0);
  var Whole: Double := FTotal + FTail + Int64(FItems) * ItemWeight;
  var Over: Double := Min(FDone, FTotal) + Min(FTailDone, FTail) + Int64(Min(FItemsDone, FItems)) * ItemWeight;
  Result := Over / Whole;
end;

function TJobState.Percent: Integer;
begin
  Result := Min(Trunc(Fraction * 100), 99);
end;

function TJobState.GetCurrent: string;
begin
  FLock.Enter;
  try
    Result := FCurrent;
  finally
    FLock.Leave;
  end;
end;

procedure TJobState.SetCurrent(const AValue: string);
begin
  FLock.Enter;
  try
    FCurrent := AValue;
  finally
    FLock.Leave;
  end;
end;

function TJobState.GetTitle: string;
begin
  FLock.Enter;
  try
    Result := FTitle;
  finally
    FLock.Leave;
  end;
end;

procedure TJobState.SetTitle(const AValue: string);
begin
  FLock.Enter;
  try
    FTitle := AValue;
  finally
    FLock.Leave;
  end;
end;

{ TArchive }

constructor TArchive.Create(const AFileName: string);
begin
  inherited Create;
  FFileName := AFileName;
  FItems := TObjectList<TArchiveItem>.Create(True);
end;

destructor TArchive.Destroy;
begin
  FItems.Free;
  inherited;
end;

function TArchive.GetCanComment: Boolean;
begin
  Result := False;
end;

function TArchive.GetCanModify: Boolean;
begin
  Result := False;
end;

procedure TArchive.SetCodePage(AValue: Integer);
begin
  FCodePage := AValue;
end;

function TArchive.PasswordFits(const APassword: string): Boolean;
begin
  Result := True;
end;

function TArchive.PasswordIsSure: Boolean;
begin
  Result := True;
end;

procedure TArchive.NeedPassword(AState: TJobState; const AItems: TArchiveItems);
begin
  if not FHasEncrypted then
    Exit;
  if AItems <> nil then
  begin
    var Needed := False;
    for var Item in AItems do
      Needed := Needed or Item.Encrypted;
    if not Needed then
      Exit;
  end;

  var Given := FPassword;
  var Retry := Given <> '';
  if Retry and PasswordFits(Given) then
    Exit;
  if (AState.KnownPasswords <> nil) and PasswordIsSure then
  begin
    AState.Current := Tr('저장한 암호를 확인하고 있습니다.');
    for var Known in AState.KnownPasswords do
    begin
      AState.Check;
      if PasswordFits(Known) then
      begin
        FPassword := Known;
        Exit;
      end;
    end;
  end;
  repeat
    if not Assigned(AState.OnPassword) then
      raise EPasswordProblem.Create(if Retry then Tr('암호가 틀렸습니다.') else Tr('암호가 필요합니다.'));
    if not AState.OnPassword(FFileName, Retry, Given) then
      raise EJobCancelled.Create(Tr('암호를 입력하지 않아 작업을 중지했습니다.'));
    Retry := True;
  until (Given <> '') and PasswordFits(Given);
  FPassword := Given;
end;

function TArchive.PackedTotal: Int64;
begin
  Result := 0;
  for var Item in FItems do
    if Item.PackedSize > 0 then
      Inc(Result, Item.PackedSize);
end;

function TArchive.Find(const APath: string): TArchiveItem;
begin
  for var Item in FItems do
    if SameText(Item.Path, APath) then
      Exit(Item);
  Result := nil;
end;

end.
