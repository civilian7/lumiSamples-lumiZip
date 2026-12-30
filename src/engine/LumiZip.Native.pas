unit LumiZip.Native;

{ The formats lumiZip does not write or read itself: tar and its compressed kinds, iso, rar, cab, lzh, cpio ... and 7z,
  which LumiZip.SevenZip writes, through lumiarc.dll (libarchive; native\ has its source). The DLL sees files only
  through the callbacks here, so split volumes, progress and cancelling work as they do for ZIP. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  LumiZip.Types,
  LumiZip.Volumes,
  LumiZip.Decoders,
  LumiZip.Locked,
  LumiZip.LockedParts,
  LumiZip.Zip;
{$ENDREGION}

type
  TNativeFormat = (nf7z, nfTar, nfIso, nfRaw);
  TNativeFilter = (nlNone, nlGzip, nlXz, nlZstd);

  TNativeArchive = class(TArchive)
  private
    FFormatName: string;
    { a single compressed file (name.gz): no names or folders inside }
    FRaw: Boolean;
    { the page the names were read with }
    FNamePage: Integer;
    FMissingNames: Boolean;
    { 7z and RAR with a password, else nil }
    FLocked: TLockedArchive;
    { a .7z in one part }
    FCanModify: Boolean;
    { the list is not read yet }
    FDeferred: Boolean;
    { a name the library could not convert is in this computer's page }
    FNamesByPage: Boolean;
    function IsTop(const AEntry): Boolean;
    function AddItem(const AEntry; ABridge: TObject): TArchiveItem;
    function ReadList(ABridge: TObject; AState: TJobState): Integer;
    procedure LoadList(AState: TJobState);
    { everything, the list being read on the way. False: nothing is out, this way does not read the file }
    function TakeAll(ASink: TExtractSink; AState: TJobState): Boolean;
    function ItemName(const AEntry; AIndex: Integer): string;
    { Extract, when the password is known or not needed }
    procedure Take(const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState);
    { takes out the file that is reached soonest }
    function TryPassword(const APassword: string): Boolean;
  protected
    function GetFormatName: string; override;
    function GetCanModify: Boolean; override;
  public
    { reads the list of files: for a compressed tar that means reading all of it, so AState can stop it.
      APassword: needed here only when the names are encrypted too; AState is asked for it when it does not fit }
    constructor Create(const AFileName: string; ACodePage: Integer; AState: TJobState; const APassword: string = '');
    { for a file that is only packed (a tar in gzip, xz, zstd or bzip2), when everything is to be extracted: the list
      is read while that is done. Reading it first unpacks all of the file once more. Until then Items is empty }
    constructor CreateDeferred(const AFileName: string; ACodePage: Integer);
    destructor Destroy; override;
    function PasswordFits(const APassword: string): Boolean; override;
    function PasswordIsSure: Boolean; override;
    procedure Extract(const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState); override;
    { the items of a ZIP whose compression method only the library knows, by their paths }
    class procedure ExtractPaths(const AFileName: string; const AItems: TArchiveItems; ASink: TExtractSink;
      AState: TJobState); static;
  end;

{ writes an archive; the raw format takes one file }
procedure WriteNative(AOutput: TVolumeWriter; AFormat: TNativeFormat; AFilter: TNativeFilter; ALevel, AThreads: Integer;
  const APassword: string; const ASources: TSourceEntries; AState: TJobState);

function NativeAvailable: Boolean;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.DateUtils,
  System.StrUtils,
  System.Generics.Collections,
  System.Compress.Codec,
  System.Compress.Blocks,
  System.Compress.Lzma2,
  System.Compress.ReadAhead,
  System.Compress.StreamPacker,
  Winapi.Windows,
  LumiZip.SevenZip;
{$ENDREGION}

const
  LibraryName = 'lumiarc.dll';
  BufferSize = 1 shl 18;
  NoTime = Low(Int64);

  KindFile = 0;
  KindFolder = 1;

type
  TNativeEntry = record
    Name: PWideChar;
    RawName: PAnsiChar;
    LinkTarget: PWideChar;
    Size: Int64;
    Modified: Int64;
    Kind: Integer;
    Encrypted: Integer;
    Attributes: Cardinal;
  end;

  TReadCallback = function(AContext, ABuffer: Pointer; ASize: Int64): Int64; stdcall;
  TSeekCallback = function(AContext: Pointer; AOffset: Int64; AOrigin: Integer): Int64; stdcall;
  TWriteCallback = function(AContext, ABuffer: Pointer; ASize: Int64): Int64; stdcall;

var
  LibraryHandle: HMODULE;
  { why it is not loaded }
  LoadProblem: Cardinal;
  LaOpenRead: function(ARead: TReadCallback; ASeek: TSeekCallback; AContext: Pointer; ACharset: PAnsiChar;
    ARaw: Integer): Pointer; stdcall;
  LaNext: function(AHandle: Pointer; var AEntry: TNativeEntry): Integer; stdcall;
  LaRead: function(AHandle, ABuffer: Pointer; ASize: Int64): Int64; stdcall;
  LaFormatName: function(AHandle: Pointer): PWideChar; stdcall;
  LaOpenWrite: function(AWrite: TWriteCallback; AContext: Pointer; AFormat, AFilter, ALevel,
    AThreads: Integer): Pointer; stdcall;
  LaBegin: function(AHandle: Pointer; AName: PWideChar; ASize, AModified: Int64; AKind: Integer): Integer; stdcall;
  LaWrite: function(AHandle, ABuffer: Pointer; ASize: Int64): Int64; stdcall;
  LaFinish: function(AHandle: Pointer): Integer; stdcall;
  LaError: function(AHandle: Pointer): PWideChar; stdcall;
  LaClose: procedure(AHandle: Pointer); stdcall;

function NativeAvailable: Boolean;
begin
  Result := LibraryHandle <> 0;
end;

procedure LoadNative;
begin
  LibraryHandle := LoadLibrary(PChar(ExtractFilePath(ParamStr(0)) + LibraryName));
  if LibraryHandle = 0 then
  begin
    LoadProblem := GetLastError;
    Exit;
  end;
  @LaOpenRead := GetProcAddress(LibraryHandle, 'LaOpenRead');
  @LaNext := GetProcAddress(LibraryHandle, 'LaNext');
  @LaRead := GetProcAddress(LibraryHandle, 'LaRead');
  @LaFormatName := GetProcAddress(LibraryHandle, 'LaFormatName');
  @LaOpenWrite := GetProcAddress(LibraryHandle, 'LaOpenWrite');
  @LaBegin := GetProcAddress(LibraryHandle, 'LaBegin');
  @LaWrite := GetProcAddress(LibraryHandle, 'LaWrite');
  @LaFinish := GetProcAddress(LibraryHandle, 'LaFinish');
  @LaError := GetProcAddress(LibraryHandle, 'LaError');
  @LaClose := GetProcAddress(LibraryHandle, 'LaClose');
end;

procedure NeedNative;
begin
  if not NativeAvailable then
    raise EArchiveProblem.Create(Tr('이 형식에 필요한 lumiarc.dll을 불러오지 못했습니다: ') + SysErrorMessage(LoadProblem));
end;

type
  { what the callbacks work on. An exception cannot go through the library: it is kept and raised after the call }
  TBridge = class
    Source: TStream;
    { below Source when that unpacks it (bzip2, which the library is built without) }
    PackedFile: TVolumeReader;
    Counted: Int64;
    Output: TVolumeWriter;
    { between the library and Output, for what is packed here }
    Packer: TStreamPacker;
    State: TJobState;
    { progress by what is read, when the sizes of the files are not known }
    CountInput: Boolean;
    { the end of the archive is being written }
    CountOutput: Boolean;
    Cancelled: Boolean;
    Failure: string;
    { the file read last is packed in a way the library does not know }
    Unsupported: Boolean;
    Handle: Pointer;
    destructor Destroy; override;
    function InputSize: Int64;
    { raises the kept exception, or the library's message }
    procedure Fail(const AWhat: string);
  end;

destructor TBridge.Destroy;
begin
  if Handle <> nil then
    LaClose(Handle);
  { closing may still write }
  Packer.Free;
  Source.Free;
  PackedFile.Free;
  inherited;
end;

{ of what the file has on the disk }
function TBridge.InputSize: Int64;
begin
  Result := if PackedFile <> nil then PackedFile.Size else Source.Size;
end;

procedure TBridge.Fail(const AWhat: string);
begin
  if Cancelled then
    raise EJobCancelled.Create(Tr('사용자가 작업을 중지했습니다.'));
  if Failure <> '' then
    raise EArchiveProblem.Create(Failure);
  var Text := string(LaError(Handle));
  if ContainsText(Text, 'encrypt') or ContainsText(Text, 'passphrase') then
    raise EArchiveProblem.Create(Tr('암호가 걸린 파일입니다. 이 형식의 암호는 지원하지 않습니다.'));
  { those behind it in the same group fail with other words }
  Unsupported := Unsupported or ContainsText(Text, 'support');
  if Unsupported then
    raise EArchiveProblem.Create(Tr('지원하지 않는 압축 방식입니다.') + (if Text <> '' then ' (' + Text + ')' else ''));
  raise EArchiveProblem.Create(AWhat + (if Text <> '' then ' (' + Text + ')' else ''));
end;

function OnRead(AContext, ABuffer: Pointer; ASize: Int64): Int64; stdcall;
begin
  var Bridge := TBridge(AContext);
  Result := -1;
  try
    if Bridge.State <> nil then
      Bridge.State.Check;
    Result := Bridge.Source.Read(ABuffer^, ASize);
    if Bridge.CountInput and (Bridge.PackedFile <> nil) then
    begin
      Bridge.State.Advance(Bridge.PackedFile.Position - Bridge.Counted);
      Bridge.Counted := Bridge.PackedFile.Position;
    end
    else if Bridge.CountInput then
      Bridge.State.Advance(Result);
  except
    on EJobCancelled do
      Bridge.Cancelled := True;
    on Problem: Exception do
      Bridge.Failure := Problem.Message;
  end;
end;

function OnSeek(AContext: Pointer; AOffset: Int64; AOrigin: Integer): Int64; stdcall;
begin
  try
    Result := TBridge(AContext).Source.Seek(AOffset, TSeekOrigin(AOrigin));
  except
    Result := -1;
  end;
end;

function OnWrite(AContext, ABuffer: Pointer; ASize: Int64): Int64; stdcall;
begin
  var Bridge := TBridge(AContext);
  Result := -1;
  try
    Bridge.State.Check;
    if Bridge.Packer <> nil then
      Bridge.Packer.Write(ABuffer^, ASize)
    else
      Bridge.Output.Write(ABuffer^, ASize);
    if Bridge.CountOutput then
      Bridge.State.AdvanceTail(ASize);
    Result := ASize;
  except
    on EJobCancelled do
      Bridge.Cancelled := True;
    on Problem: Exception do
      Bridge.Failure := Problem.Message;
  end;
end;

function IsBZip2(AFile: TStream): Boolean;
begin
  var Mark: array[0..2] of AnsiChar;
  Result := (AFile.Read(Mark, 3) = 3) and (Mark = 'BZh');
  AFile.Position := 0;
end;

{ ALocked: nil, or what decrypts the file. AListing: only the names will be read }
function OpenBridge(const AFileName: string; ACodePage: Integer; ARaw: Boolean; AState: TJobState;
  ALocked: TLockedArchive = nil; const APassword: string = ''; AListing: Boolean = False): TBridge;
begin
  NeedNative;
  Result := TBridge.Create;
  try
    Result.PackedFile := TVolumeReader.Create(AFileName);
    if ALocked <> nil then
    begin
      Result.Source := ALocked.View(Result.PackedFile, APassword, AListing);
      Result.PackedFile := nil;
    end
    else if IsBZip2(Result.PackedFile) then
      Result.Source := TBZip2Stream.Create(Result.PackedFile)
    else
    begin
      Result.Source := Result.PackedFile;
      Result.PackedFile := nil;
    end;
    Result.State := AState;
    var Charset := AnsiString(
      if ACodePage = 65001 then 'UTF-8' else if ACodePage > 0 then 'CP' + IntToStr(ACodePage) else '');
    Result.Handle := LaOpenRead(OnRead, OnSeek, Result, PAnsiChar(Charset), Ord(ARaw));
  except
    Result.Free;
    raise;
  end;
end;

{ TNativeArchive }

function TNativeArchive.GetFormatName: string;
begin
  Result := FFormatName;
end;

function TNativeArchive.ItemName(const AEntry; AIndex: Integer): string;
begin
  var Entry: TNativeEntry := TNativeEntry(AEntry);
  if FRaw then
  begin
    { name.txt.gz holds name.txt }
    Result := ChangeFileExt(ExtractFileName(FFileName), '');
    Exit;
  end;
  Result := '';
  if Entry.Name <> nil then
    Result := Entry.Name;
  if (Result = '') and (Entry.RawName <> nil) and FNamesByPage then
  begin
    var Count := MultiByteToWideChar(GetACP, 0, Entry.RawName, -1, nil, 0);
    if Count > 1 then
    begin
      SetLength(Result, Count - 1);
      MultiByteToWideChar(GetACP, 0, Entry.RawName, -1, PChar(Result), Count);
    end;
  end;
  if (Result = '') and (Entry.RawName <> nil) then
    Result := string(UTF8String(Entry.RawName));
  Result := NormalizeItemPath(Result);
  if Result = '' then
    Result := Format('%d', [AIndex + 1]);
end;

function TNativeArchive.GetCanModify: Boolean;
begin
  Result := FCanModify;
end;

function IsWholeSevenZip(const AFileName: string): Boolean;
begin
  var Source := TVolumeReader.Create(AFileName);
  try
    var Start := ReadAt(Source, 0, SizeOf(SevenZipMark));
    Result := HasLzma2 and (Source.PartCount = 1) and not SameText(ExtractFileExt(AFileName), '.001') and
      (Length(Start) = SizeOf(SevenZipMark)) and CompareMem(@Start[0], @SevenZipMark[0], SizeOf(SevenZipMark));
  finally
    Source.Free;
  end;
end;

{ the folder that everything is in: ISO images and some tar files list it as '.' }
function TNativeArchive.IsTop(const AEntry): Boolean;
begin
  var Entry: TNativeEntry := TNativeEntry(AEntry);
  if FRaw or (Entry.Kind <> KindFolder) then
    Exit(False);
  var Name := '';
  if Entry.Name <> nil then
    Name := Entry.Name;
  Name := NormalizeItemPath(Name);
  Result := (Name = '.') or (Name = '') and (Entry.Name <> nil) and (Entry.Name^ <> #0);
end;

{ 0: to the end; -1: an error on the way }
function TNativeArchive.AddItem(const AEntry; ABridge: TObject): TArchiveItem;
begin
  var Entry: TNativeEntry := TNativeEntry(AEntry);
  var Item := TArchiveItem.Create;
  FItems.Add(Item);
  Item.Position := FItems.Count - 1;
  Item.SetPath(ItemName(Entry, Item.Position));
  FMissingNames := FMissingNames or not FRaw and (Entry.Name = nil);
  case Entry.Kind of
    KindFile: Item.Kind := ikFile;
    KindFolder: Item.Kind := ikFolder;
  else
    Item.Kind := ikLink;
  end;
  Item.Size := if Item.Kind = ikFolder then 0 else Entry.Size;
  Item.PackedSize := if FRaw then TBridge(ABridge).InputSize else -1;
  if Entry.Modified <> NoTime then
    Item.Modified := UnixToDateTime(Entry.Modified, False);
  { the library sees an archive without a password then }
  Item.Encrypted := if FLocked = nil then Entry.Encrypted <> 0
    else (Item.Position < FLocked.Entries.Count) and (FLocked.Entries[Item.Position].Run <> nil);
  FHasEncrypted := FHasEncrypted or Item.Encrypted;
  Result := Item;
end;

function TNativeArchive.ReadList(ABridge: TObject; AState: TJobState): Integer;
var
  Entry: TNativeEntry;
begin
  var Bridge := TBridge(ABridge);
  Result := LaNext(Bridge.Handle, Entry);
  while Result = 1 do
  begin
    if not IsTop(Entry) then
      AddItem(Entry, Bridge);
    Result := LaNext(Bridge.Handle, Entry);
  end;
end;

constructor TNativeArchive.Create(const AFileName: string; ACodePage: Integer; AState: TJobState;
  const APassword: string);
begin
  inherited Create(AFileName);
  FCodePage := ACodePage;
  FPassword := APassword;
  FLocked := TLockedArchive.Find(AFileName);
  if (FLocked <> nil) and FLocked.HeadersLocked then
  begin
    FHasEncrypted := True;
    NeedPassword(AState, nil);
  end;
  LoadList(AState);
end;

constructor TNativeArchive.CreateDeferred(const AFileName: string; ACodePage: Integer);
begin
  inherited Create(AFileName);
  FCodePage := ACodePage;
  FDeferred := True;
end;

procedure TNativeArchive.LoadList(AState: TJobState);
begin
  FDeferred := False;
  FNamesByPage := False;
  var Failure := '';
  { without a page given: names that are not UTF-8 are in this computer's page. The library leaves out a name it cannot
    convert, so the list is read again. Last, a single file without an archive around it }
  var Pages: TArray<Integer> := if FCodePage > 0 then [FCodePage] else [65001, Integer(GetACP)];
  for var Attempt := 0 to Length(Pages) do
  begin
    FRaw := Attempt = Length(Pages);
    if FRaw and (FLocked <> nil) then
      Break;
    if FRaw and not MatchText(ExtractFileExt(FFileName), ['.gz', '.bz2', '.xz', '.zst']) then
      Break;
    FNamePage := if FRaw then 0 else Pages[Attempt];
    FItems.Clear;
    FHasEncrypted := False;
    FMissingNames := False;
    var Bridge := OpenBridge(FFileName, FNamePage, FRaw, AState, FLocked, '', True);
    try
      AState.Start(Bridge.InputSize);
      Bridge.CountInput := True;
      var Status := ReadList(Bridge, AState);
      if (Status < 0) and (FLocked <> nil) and FLocked.ListIsWhole and FLocked.HasLocked and not Bridge.Cancelled then
      begin
        { where a symbolic link leads is in its data: with one the list needs the password too }
        FreeAndNil(Bridge);
        FHasEncrypted := True;
        FItems.Clear;
        NeedPassword(AState, nil);
        Bridge := OpenBridge(FFileName, FNamePage, FRaw, AState, FLocked, FPassword);
        AState.Start(Bridge.InputSize);
        Bridge.CountInput := True;
        Status := ReadList(Bridge, AState);
        if (Status < 0) and not Bridge.Cancelled then
          raise EPasswordProblem.Create(Tr('암호가 틀렸거나 파일이 손상되었습니다.'));
      end;
      if FLocked <> nil then
        while FLocked.Entries.Count < FItems.Count do
          FLocked.Entries.Add(Default(TLockedEntry));
      if Status < 0 then
      begin
        if Bridge.Cancelled then
          Bridge.Fail('');
        if Failure = '' then
          Failure := Bridge.Failure;
        if FItems.Count = 0 then
          Continue;
      end;
      if FMissingNames and (Attempt < High(Pages)) then
        Continue;
      FFormatName := LaFormatName(Bridge.Handle);
      if Bridge.PackedFile <> nil then
        FFormatName := FFormatName + ' + bzip2';
      if (FItems.Count = 0) and (Bridge.InputSize = 0) then
        Break;
      { what was read so far is shown }
      if Status < 0 then
      begin
        var Text := string(LaError(Bridge.Handle));
        AState.AddProblem((if ContainsText(Text, 'support') then Tr('지원하지 않는 압축 방식이라 목록의 일부만 읽었습니다: ')
          else Tr('파일이 손상되어 목록의 일부만 읽었습니다: ')) + Text);
      end
      else
        FCanModify := IsWholeSevenZip(FFileName);
      Exit;
    finally
      Bridge.Free;
    end;
  end;
  raise EArchiveProblem.Create(
    if Failure <> '' then Failure
    else Tr('이 파일(%s)은 압축 파일이 아니거나 지원하지 않는 포맷입니다.', [ExtractFileName(FFileName)]));
end;

destructor TNativeArchive.Destroy;
begin
  FLocked.Free;
  inherited;
end;

{ takes the current entry's data out. ALocked: what knows the checksum of the entry AIndex, or nil }
procedure ExtractEntry(ABridge: TBridge; AItem: TArchiveItem; ASink: TExtractSink; AState: TJobState;
  var ABuffer: TBytes; ALocked: TLockedArchive = nil; AIndex: Integer = 0; const APassword: string = '');
begin
  AState.Check;
  AState.Current := AItem.Path;
  { the files of a RAR may have different passwords }
  if (ALocked <> nil) and (ALocked.Entries[AIndex].Run <> nil) and (ALocked.Check(APassword, AIndex) = pcWrong) then
    raise EPasswordProblem.Create(Tr('암호가 틀렸습니다.'));
  if AItem.Kind = ikLink then
  begin
    AState.AddProblem(AItem.Path + Tr(': 링크는 풀지 않습니다.'));
    Exit;
  end;
  var Target := ASink.Open(AItem);
  if Target = nil then
  begin
    if not ABridge.CountInput and (AItem.Kind <> ikFolder) then
      AState.Advance(Max(AItem.Size, 0));
    Exit;
  end;
  var Complete := False;
  var Damage := if (ALocked <> nil) and (ALocked.Entries[AIndex].Run <> nil) and
    (ALocked.Check(APassword, AIndex) <> pcRight) then Tr('암호가 틀렸거나 데이터가 손상되었습니다.')
    else Tr('데이터가 손상되었습니다.');
  var HasSum := (ALocked <> nil) and ALocked.Entries[AIndex].HasSum;
  var Sum: Cardinal := 0;
  try
    while True do
    begin
      var Count := LaRead(ABridge.Handle, @ABuffer[0], Length(ABuffer));
      if Count < 0 then
        ABridge.Fail(Damage);
      if Count = 0 then
        Break;
      if HasSum then
        Sum := UpdateCrc(Sum, @ABuffer[0], Count);
      Target.WriteBuffer(ABuffer[0], Count);
      if not ABridge.CountInput then
        AState.Advance(Count);
    end;
    if HasSum and not ALocked.SumFits(AIndex, APassword, Sum) then
      ABridge.Fail(Damage);
    Complete := True;
    if AItem.Size > 0 then
      ABridge.Unsupported := False;
  finally
    ASink.Close(AItem, Target, Complete);
  end;
end;

type
  { what a password is tried with. The data is not kept }
  TTrialSink = class(TExtractSink)
  private
    type
      TTrialStream = class(TStream)
      private
        FSink: TTrialSink;
      public
        function Read(var ABuffer; ACount: Longint): Longint; override;
        function Write(const ABuffer; ACount: Longint): Longint; override;
        function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
      end;
  private
    { bytes that prove it; -1: only the end does }
    FEnough: Int64;
    FCount: Int64;
    FState: TJobState;
    FFits: Boolean;
  public
    constructor Create(AState: TJobState; AEnough: Int64);
    function Open(AItem: TArchiveItem): TStream; override;
    procedure Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean); override;
  end;

constructor TTrialSink.Create(AState: TJobState; AEnough: Int64);
begin
  inherited Create;
  FState := AState;
  FEnough := AEnough;
end;

function TTrialSink.Open(AItem: TArchiveItem): TStream;
begin
  Result := TTrialStream.Create;
  TTrialStream(Result).FSink := Self;
end;

procedure TTrialSink.Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean);
begin
  AStream.Free;
  FFits := FFits or AComplete;
end;

function TTrialSink.TTrialStream.Read(var ABuffer; ACount: Longint): Longint;
begin
  Result := 0;
end;

function TTrialSink.TTrialStream.Write(const ABuffer; ACount: Longint): Longint;
begin
  Result := ACount;
  Inc(FSink.FCount, ACount);
  if (FSink.FEnough >= 0) and (FSink.FCount >= FSink.FEnough) then
  begin
    FSink.FFits := True;
    FSink.FState.Cancel;
  end;
end;

function TTrialSink.TTrialStream.Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64;
begin
  Result := FSink.FCount;
end;

function TNativeArchive.TryPassword(const APassword: string): Boolean;
const
  EnoughBytes = 1 shl 24;
begin
  { what is before a file in its group is unpacked too }
  var Best: TArchiveItem := nil;
  var BestCost: Int64 := 0;
  var Group := -1;
  var Cost: Int64 := 0;
  for var Item in FItems do
  begin
    var Entry := FLocked.Entries[Item.Position];
    if (Entry.Run = nil) or (Item.Kind <> ikFile) or (Item.Size <= 0) then
      Continue;
    if Entry.Group <> Group then
      Cost := 0;
    Group := Entry.Group;
    Inc(Cost, Item.Size);
    if (Best = nil) or (Cost < BestCost) then
    begin
      Best := Item;
      BestCost := Cost;
    end;
  end;
  { empty files only }
  if Best = nil then
    Exit(True);

  var Trial := TJobState.Create;
  var Sink := TTrialSink.Create(Trial, if FLocked.Entries[Best.Position].ToldEarly then EnoughBytes else -1);
  var Before := FPassword;
  try
    FPassword := APassword;
    try
      Take([Best], Sink, Trial);
    except
      { stopped when it was enough, or nonsense }
      on EArchiveProblem do ;
    end;
    Result := Sink.FFits;
    { the password has nothing to do with it }
    for var Problem in Trial.Problems do
      Result := Result or ContainsText(Problem, 'support');
  finally
    FPassword := Before;
    Sink.Free;
    Trial.Free;
  end;
end;

function TNativeArchive.PasswordFits(const APassword: string): Boolean;
begin
  if FLocked = nil then
    Exit(True);
  if FLocked.HeadersLocked then
    Exit(FLocked.Open(FFileName, APassword));
  case FLocked.Check(APassword) of
    pcRight: Result := True;
    pcWrong: Result := False;
  else
    { no list yet: the password is needed to read it, which shows whether it fits }
    Result := (FItems.Count = 0) or TryPassword(APassword);
  end;
end;

function TNativeArchive.PasswordIsSure: Boolean;
begin
  Result := (FLocked = nil) or FLocked.HeadersLocked or (FItems.Count > 0);
end;

procedure TNativeArchive.Extract(const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState);
begin
  if FDeferred then
  begin
    if (AItems = nil) and TakeAll(ASink, AState) then
      Exit;
    LoadList(AState);
  end;
  if FLocked <> nil then
    NeedPassword(AState, AItems);
  Take(AItems, ASink, AState);
end;

function TNativeArchive.TakeAll(ASink: TExtractSink; AState: TJobState): Boolean;
var
  Entry: TNativeEntry;
begin
  Result := False;
  var Buffer: TBytes;
  SetLength(Buffer, BufferSize);
  { a tar, else a single file that is packed }
  for var Raw := False to MatchText(ExtractFileExt(FFileName), ['.gz', '.bz2', '.xz', '.zst']) do
  begin
    FRaw := Raw;
    { without a page given the library is told none: a name that is not UTF-8 then comes as it is in the file, and is
      taken to be in this computer's page. Told UTF-8, it gives nothing for such a name, and the list is read again }
    FNamePage := if Raw then 0 else Max(FCodePage, 0);
    FNamesByPage := not Raw and (FCodePage <= 0);
    var Bridge := OpenBridge(FFileName, FNamePage, FRaw, AState);
    try
      AState.Start(Bridge.InputSize);
      Bridge.CountInput := True;
      var Status := LaNext(Bridge.Handle, Entry);
      if Bridge.Cancelled then
        Bridge.Fail('');
      { not read this way: nothing is out, and reading the list first says what is wrong in its own words }
      if Status <> 1 then
        Continue;
      Result := True;
      FDeferred := False;
      FFormatName := LaFormatName(Bridge.Handle);
      if Bridge.PackedFile <> nil then
        FFormatName := FFormatName + ' + bzip2';
      while Status = 1 do
      begin
        if not IsTop(Entry) then
        begin
          var Item := AddItem(Entry, Bridge);
          try
            ExtractEntry(Bridge, Item, ASink, AState, Buffer);
          except
            on EJobCancelled do
              raise;
            on Problem: Exception do
              AState.AddProblem(Item.Path + ': ' + Problem.Message);
          end;
          AState.ItemDone;
        end;
        Status := LaNext(Bridge.Handle, Entry);
      end;
      if Status < 0 then
        Bridge.Fail(Tr('파일이 손상되었습니다.'));
      Exit;
    finally
      Bridge.Free;
    end;
  end;
  FRaw := False;
  FNamesByPage := False;
end;

procedure TNativeArchive.Take(const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState);
var
  Entry: TNativeEntry;
begin
  var Wanted: TArray<Boolean>;
  SetLength(Wanted, FItems.Count);
  var Left := 0;
  var Total: Int64 := 0;
  var SizesKnown := True;
  for var Item in (if AItems = nil then FItems.ToArray else AItems) do
  begin
    Wanted[Item.Position] := True;
    Inc(Left);
    SizesKnown := SizesKnown and (Item.Size >= 0);
    Inc(Total, Max(Item.Size, 0));
  end;

  var Buffer: TBytes;
  SetLength(Buffer, BufferSize);
  var Bridge := OpenBridge(FFileName, FNamePage, FRaw, AState, FLocked, FPassword);
  try
    Bridge.CountInput := not SizesKnown;
    if SizesKnown then
      AState.Start(Total, Left)
    else
      AState.Start(Bridge.InputSize);
    var Index := 0;
    var Unchecked := False;
    while Left > 0 do
    begin
      var Status := LaNext(Bridge.Handle, Entry);
      if Status < 0 then
        Bridge.Fail(Tr('파일이 손상되었습니다.'));
      if (Status = 0) or (Index >= FItems.Count) then
        Break;
      if IsTop(Entry) then
        Continue;
      if Wanted[Index] then
      begin
        Dec(Left);
        try
          ExtractEntry(Bridge, FItems[Index], ASink, AState, Buffer, FLocked, Index, FPassword);
          Unchecked := Unchecked or (FLocked <> nil) and FLocked.Entries[Index].Unchecked;
        except
          on EJobCancelled do
            raise;
          on Problem: Exception do
            AState.AddProblem(FItems[Index].Path + ': ' + Problem.Message);
        end;
        AState.ItemDone;
      end;
      Inc(Index);
    end;
    if Unchecked then
      AState.AddNote(Tr('검사값(BLAKE2)이 암호화되어 있어 푼 내용이 손상되지 않았는지 확인하지 못했습니다.'));
  finally
    Bridge.Free;
  end;
end;

class procedure TNativeArchive.ExtractPaths(const AFileName: string; const AItems: TArchiveItems; ASink: TExtractSink;
  AState: TJobState);
var
  Entry: TNativeEntry;
begin
  var Buffer: TBytes;
  SetLength(Buffer, BufferSize);
  var Wanted := TDictionary<string, TArchiveItem>.Create;
  var Bridge := OpenBridge(AFileName, 0, False, AState);
  try
    for var Item in AItems do
      Wanted.AddOrSetValue(Item.Path, Item);
    while (Wanted.Count > 0) and (LaNext(Bridge.Handle, Entry) = 1) do
    begin
      if Entry.Name = nil then
        Continue;
      var Item: TArchiveItem;
      var Path := ComposedName(NormalizeItemPath(Entry.Name));
      if not Wanted.TryGetValue(Path, Item) then
        Continue;
      Wanted.Remove(Path);
      try
        ExtractEntry(Bridge, Item, ASink, AState, Buffer);
      except
        on EJobCancelled do
          raise;
        on Problem: Exception do
          AState.AddProblem(Item.Path + ': ' + Problem.Message);
      end;
      AState.ItemDone;
    end;
    for var Item in Wanted.Values do
      AState.AddProblem(Item.Path + Tr(': 지원하지 않는 압축 방식입니다(') + Item.Method + ').');
  finally
    Bridge.Free;
    Wanted.Free;
  end;
end;

procedure WriteNative(AOutput: TVolumeWriter; AFormat: TNativeFormat; AFilter: TNativeFilter; ALevel, AThreads: Integer;
  const APassword: string; const ASources: TSourceEntries; AState: TJobState);
begin
  NeedNative;
  { lumiarc.dll packs on one core; without lumicompress.dll there is no other way }
  if (AFormat = nf7z) and HasLzma2 then
  begin
    WriteSevenZip(AOutput, ALevel, AThreads, APassword, ASources, AState);
    Exit;
  end;
  if APassword <> '' then
    raise EArchiveProblem.Create(Tr('lumicompress.dll이 없거나 이전 버전이라 암호를 걸 수 없습니다.'));
  var Buffer: TBytes;
  SetLength(Buffer, BufferSize);
  var Files := TReadAhead.Create(FilePaths(ASources));
  var Bridge := TBridge.Create;
  try
    Bridge.Output := AOutput;
    Bridge.State := AState;
    var Filter := AFilter;
    var CountsLater := (AFilter = nlXz) and HasLzma2;
    if CountsLater then
    begin
      { with what tar has around each file }
      const TarShare = 1024;
      var Total: Int64 := 0;
      for var Source in ASources do
        Inc(Total, Source.Size + TarShare);
      Bridge.Packer := TStreamPacker.CreateLzma2(AOutput.AsOutput, TLzma2Plan.Make(ALevel, AThreads, Total), False,
        AState.Advance);
      Filter := nlNone;
    end;
    if (AFilter = nlGzip) or (AFilter = nlZstd) and HasZstd then
    begin
      Bridge.Packer := TStreamPacker.Create(AOutput.AsOutput, if AFilter = nlGzip then bcDeflate else bcZstd, ALevel,
        AThreads);
      Filter := nlNone;
    end;
    Bridge.Handle := LaOpenWrite(OnWrite, Bridge, Ord(AFormat) + 1, Ord(Filter), ALevel, AThreads);
    for var Source in ASources do
    begin
      AState.Check;
      AState.Current := Source.FullPath;
      { a small file is all in Data already }
      var Content := if Source.Folder then Default(TReadFile) else Files.Take;
      if Content.Failure <> '' then
      begin
        AState.AddProblem(Source.FullPath + ': ' + Content.Failure);
        AState.ItemDone;
        Continue;
      end;
      var Input := Content.Stream;
      try
        { the size goes in front of the data: exactly that many bytes follow }
        var Left: Int64 := if Input <> nil then Input.Size else Length(Content.Data);
        var Stamp: Int64 := if Source.Modified > 0 then DateTimeToUnix(Source.Modified, False) else NoTime;
        if LaBegin(Bridge.Handle, PChar(Source.ItemPath), Left, Stamp, Ord(Source.Folder)) < 0 then
          Bridge.Fail(Tr('압축하지 못했습니다.'));
        while Left > 0 do
        begin
          var Part := if Input = nil then Content.Data else Buffer;
          var Count := if Input = nil then Length(Part) else Input.Read(Part[0], Min(Left, Length(Part)));
          if Count <= 0 then
            raise EArchiveProblem.Create(Tr('압축하는 동안 파일이 작아졌습니다: ') + Source.FullPath);
          var Place := 0;
          while Place < Count do
          begin
            var Taken := LaWrite(Bridge.Handle, @Part[Place], Count - Place);
            if Taken <= 0 then
              Bridge.Fail(Tr('압축하지 못했습니다.'));
            Inc(Place, Taken);
          end;
          Dec(Left, Count);
          if CountsLater then
            Bridge.Packer.CountInput(Count)
          else
            AState.Advance(Count);
        end;
        AState.ItemDone;
      finally
        Input.Free;
      end;
    end;
    { an ISO image is only put together now, from a copy of everything }
    AState.Current := Tr('압축 파일을 마무리하고 있습니다.');
    Bridge.CountOutput := True;
    if LaFinish(Bridge.Handle) < 0 then
      Bridge.Fail(Tr('압축 파일을 끝맺지 못했습니다.'));
    if Bridge.Packer <> nil then
      Bridge.Packer.Finish;
  finally
    Bridge.Free;
    Files.Free;
  end;
end;

initialization
  LoadNative;

end.
