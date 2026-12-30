unit LumiZip.Engine;

{ What the windows and the command line call: open, extract, create, test. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.Generics.Collections,
  System.SafePaths,
  LumiZip.Types,
  LumiZip.Zip,
  LumiZip.Sources;
{$ENDREGION}

type
  TArchiveKind = (akZip, akZipZstd, akExe, ak7z, akTar, akTgz, akTxz, akTzst, akIso, akGz, akXz, akZst);

  TArchiveKindInfo = record
    Extension: string;
    Caption: string;
    { a single file only }
    Single: Boolean;
    Password: Boolean;
    Level: Boolean;
    { it can hold a comment on the whole }
    Comment: Boolean;
  end;

  TCreateOptions = record
    FileName: string;
    Kind: TArchiveKind;
    Level: Integer;
    Password: string;
    { 0: not split }
    VolumeSize: Int64;
    Comment: string;
    Threads: Integer;
    TestAfter: Boolean;
    DeleteSources: Boolean;
    Utf8Names: Boolean;
    StoreCompressed: Boolean;
    { a recovery file beside it, for this many percent of damage; 0: none }
    Recovery: Integer;
    class function Standard(const AFileName: string): TCreateOptions; static;
  end;

const
  { what the open dialogs offer, and what is associated }
  ArchiveExtensions: array[0..33] of string = ('.zip', '.zipx', '.7z', '.rar', '.alz', '.egg', '.tar',
    '.gz', '.tgz', '.bz2', '.tbz', '.tbz2', '.xz', '.txz', '.zst', '.tzst', '.cab', '.iso',
    '.deb', '.rpm', '.jar', '.apk', '.xpi', '.exe', '.001', '.z01',
    '.wim', '.esd', '.swm', '.vhd', '.vhdx', '.img', '.dmg', '.msi');
  { opened up to 0.8.0: old and hardly met any more }
  DroppedExtensions: array[0..8] of string = ('.lzma', '.tlz', '.lz', '.z', '.lzh', '.lha', '.cpio', '.warc', '.ar');

function KindInfo(AKind: TArchiveKind): TArchiveKindInfo;
{ by the extension; akZip when it says nothing }
function KindOf(const AFileName: string): TArchiveKind;
function IsArchiveName(const AFileName: string): Boolean;
{ '사진.tar.gz' -> '사진', '사진.7z.001' -> '사진', '사진.vol1.egg' -> '사진' }
function ArchiveStem(const AFileName: string): string;

{ APassword: '' when it is not known yet; AState is asked for it when the names cannot be read without }
function OpenArchive(const AFileName: string; ACodePage: Integer; AState: TJobState;
  const APassword: string = ''): TArchive;
{ nil, or an archive that is only good for extracting all of it: its list is empty until that is done. For a packed
  tar, which is unpacked twice when its list is read first. AFree: the room where it goes, -1 when not known }
function OpenToExtractAll(const AFileName: string; ACodePage: Integer; AFree: Int64): TArchive;
{ every method, also those of ZIP that only the library knows. AItems nil: all }
procedure ExtractItems(AArchive: TArchive; const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState);
{ what has one of these paths, and everything below the folders among them, in the order of the archive }
function ItemsUnder(AArchive: TArchive; const APaths: TArray<string>): TArchiveItems;
{ the folder with everything below it, for a selection that names folders }
function WithContents(AArchive: TArchive; const AItems: TArchiveItems): TArchiveItems;
{ '알아서 풀기': AFolder itself when the archive has one thing at its top, else a folder of its own in it }
function SmartFolder(AArchive: TArchive; const AFolder: string; AComposeNames: Boolean = False): string;
procedure TestArchive(const AFileName: string; const APassword: string; AState: TJobState);

{ files that CreateArchive would replace }
function ExistingOutput(const AOptions: TCreateOptions): TArray<string>;
procedure CreateArchive(const AOptions: TCreateOptions; const ASources: TSourceEntries; AState: TJobState);
{ a ZIP or 7Z written anew beside itself, then put in its place; AArchive is closed (freed) by it }
procedure ModifyArchive(AArchive: TArchive; const AChanges: TArchiveChanges; const AOptions: TZipOptions;
  AState: TJobState);

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.StrUtils,
  System.DateUtils,
  System.IOUtils,
  System.SyncObjs,
  System.Generics.Defaults,
  System.Compress.Codec,
  System.Compress.ReadAhead,
  Winapi.Windows,
  Winapi.ShellAPI,
  LumiZip.Files,
  LumiZip.Sinks,
  LumiZip.MailNames,
  LumiZip.Volumes,
  LumiZip.Alzip,
  LumiZip.Udf,
  LumiZip.Wim,
  LumiZip.DiskImages,
  LumiZip.Msi,
  LumiZip.SevenZipEdit,
  LumiZip.Cab,
  LumiZip.Ignore,
  LumiZip.Update,
  LumiZip.Recovery,
  LumiZip.Native;
{$ENDREGION}

const
  Kinds: array[TArchiveKind] of TArchiveKindInfo = (
    (Extension: '.zip'; Caption: 'ZIP'; Single: False; Password: True; Level: True; Comment: True),
    (Extension: '.zip'; Caption: 'ZIP (Zstandard)'; Single: False; Password: True; Level: True; Comment: True),
    (Extension: '.exe'; Caption: 'EXE'; Single: False; Password: True; Level: True; Comment: True),
    (Extension: '.7z'; Caption: '7Z'; Single: False; Password: True; Level: True; Comment: False),
    (Extension: '.tar'; Caption: 'TAR'; Single: False; Password: False; Level: False; Comment: False),
    (Extension: '.tgz'; Caption: 'TGZ'; Single: False; Password: False; Level: True; Comment: False),
    (Extension: '.txz'; Caption: 'TXZ'; Single: False; Password: False; Level: True; Comment: False),
    (Extension: '.tzst'; Caption: 'TZST'; Single: False; Password: False; Level: True; Comment: False),
    (Extension: '.iso'; Caption: 'ISO'; Single: False; Password: False; Level: False; Comment: False),
    (Extension: '.gz'; Caption: 'GZ'; Single: True; Password: False; Level: True; Comment: False),
    (Extension: '.xz'; Caption: 'XZ'; Single: True; Password: False; Level: True; Comment: False),
    (Extension: '.zst'; Caption: 'ZST'; Single: True; Password: False; Level: True; Comment: False));

function KindInfo(AKind: TArchiveKind): TArchiveKindInfo;
begin
  Result := Kinds[AKind];
end;

function KindOf(const AFileName: string): TArchiveKind;
begin
  var Lower := AFileName.ToLower;
  if Lower.EndsWith('.tar.gz') then
    Exit(akTgz);
  if Lower.EndsWith('.tar.xz') then
    Exit(akTxz);
  if Lower.EndsWith('.tar.zst') then
    Exit(akTzst);
  for var Kind := Low(TArchiveKind) to High(TArchiveKind) do
    if Lower.EndsWith(Kinds[Kind].Extension) then
      Exit(Kind);
  Result := akZip;
end;

function IsArchiveName(const AFileName: string): Boolean;
begin
  var Extension := ExtractFileExt(AFileName);
  Result := not MatchText(Extension, ['.exe', '.msi']) and MatchText(Extension, ArchiveExtensions);
end;

function ArchiveStem(const AFileName: string): string;
begin
  Result := ExtractFileName(AFileName);
  var Extension := ExtractFileExt(Result);
  if (Length(Extension) = 4) and (StrToIntDef(Copy(Extension, 2, 3), 0) > 0) then
    Result := ChangeFileExt(Result, '');
  if ExtractFileExt(Result) <> '' then
    Result := ChangeFileExt(Result, '');
  Extension := ExtractFileExt(Result);
  if SameText(Extension, '.tar') or ContainsText(Extension, '.part') or
    (StartsText('.vol', Extension) and (StrToIntDef(Copy(Extension, 5, MaxInt), 0) > 0)) then
    Result := ChangeFileExt(Result, '');
end;

{ opening }

{ most images have an ISO 9660 list too. On those of Windows it holds nothing but a note that says to use the other }
function OpenUdf(const AFileName: string; ACodePage: Integer; AState: TJobState): TArchive;
begin
  var Reason := '';
  try
    Exit(TUdfArchive.Create(AFileName, AState));
  except
    on EJobCancelled do
      raise;
    on Problem: Exception do
      Reason := Problem.Message;
  end;
  Result := nil;
  try
    Result := TNativeArchive.Create(AFileName, ACodePage, AState);
  except
    on EJobCancelled do
      raise;
    on EArchiveProblem do
      { the first reason says more }
      Result := nil;
  end;
  if (Result <> nil) and (Result.Items.Count > 0) then
  begin
    AState.AddProblem(Reason + Tr(' ISO 9660 목록을 대신 보여 줍니다. 빠진 파일이 있을 수 있습니다.'));
    Exit;
  end;
  Result.Free;
  raise EArchiveProblem.Create(Reason);
end;

function OpenByContent(const AFileName: string; ACodePage: Integer; AState: TJobState;
  const APassword: string): TArchive;
begin
  var Main := TVolumes.MainPart(ExpandFileName(AFileName));
  if not FileExists(Main) then
    raise EArchiveProblem.Create(Tr('파일을 찾을 수 없습니다: ') + AFileName);
  RecoverZip(Main);
  var Signature: Cardinal := 0;
  var Source := TVolumeReader.Create(Main);
  try
    Source.Read(Signature, 4);
  finally
    Source.Free;
  end;

  const SignatureZip = $4B50;
  const SignatureProgram = $5A4D;
  const SignatureAlz = $015A4C41;
  const SignatureEgg = $41474745;
  const SignatureWim = $4957534D;
  const SignatureCompound = $E011CFD0;
  const SignatureCabinet = $4643534D;
  var Zip := Word(Signature) = SignatureZip;
  if Word(Signature) = SignatureProgram then
    Zip := TZipArchive.Recognize(Main);
  if Zip then
    Exit(TZipArchive.Create(Main, ACodePage));
  if Signature = SignatureAlz then
    Exit(TAlzArchive.Create(Main, ACodePage, AState));
  if Signature = SignatureEgg then
    Exit(TEggArchive.Create(Main, ACodePage, AState));
  if Signature = SignatureWim then
    Exit(TWimArchive.Create(Main, AState));
  if (Signature = SignatureCompound) and TMsiArchive.Recognize(Main) then
    Exit(TMsiArchive.Create(Main, AState));
  if Signature = SignatureCabinet then
    try
      Exit(TCabArchive.Create(Main, AState));
    except
      { the library shows what is left of a damaged one }
      on EArchiveProblem do ;
    end;
  var Disk := TDiskArchive.KindOf(Main);
  if Disk <> dkNone then
    Exit(TDiskArchive.Create(Main, Disk, AState));
  Result := if TUdfArchive.Recognize(Main) then OpenUdf(Main, ACodePage, AState)
    else TNativeArchive.Create(Main, ACodePage, AState, APassword);
end;

function OpenToExtractAll(const AFileName: string; ACodePage: Integer; AFree: Int64): TArchive;
const
  { what is in a packed file is not known before it is unpacked: with less room than this the list is read first,
    which tells whether it fits }
  RoomFactor = 16;
  Marks: array[0..3] of TBytes = ([$1F, $8B], [$FD, $37, $7A, $58, $5A, $00], [$28, $B5, $2F, $FD], [$42, $5A, $68]);
begin
  Result := nil;
  if not NativeAvailable then
    Exit;
  try
    var Main := TVolumes.MainPart(ExpandFileName(AFileName));
    if not FileExists(Main) then
      Exit;
    var Start: array[0..5] of Byte;
    var Size: Int64;
    var Source := TVolumeReader.Create(Main);
    try
      Size := Source.Size;
      if Source.Read(Start, SizeOf(Start)) <> SizeOf(Start) then
        Exit;
    finally
      Source.Free;
    end;
    if (AFree >= 0) and (AFree div RoomFactor < Size) then
      Exit;
    { a disk image can begin with a packed part }
    if TDiskArchive.KindOf(Main) <> dkNone then
      Exit;
    for var Mark in Marks do
      if CompareMem(@Start[0], @Mark[0], Length(Mark)) then
        Exit(TNativeArchive.CreateDeferred(Main, ACodePage));
  except
    { opening it the usual way says what is wrong }
    on EArchiveProblem do ;
    on EStreamError do ;
  end;
end;

function OpenArchive(const AFileName: string; ACodePage: Integer; AState: TJobState;
  const APassword: string): TArchive;
begin
  Result := OpenByContent(AFileName, ACodePage, AState, APassword);
  { else it stays the one that was asked for }
  if Result.Password = '' then
    Result.Password := APassword;
end;

{ the checksums of files that are unpacked and thrown away }
type
  TChecksumSink = class(TExtractSink)
  private
    type
      TChecksumStream = class(TStream)
      private
        FCrc: Cardinal;
        FCount: Int64;
      public
        function Read(var ABuffer; ACount: Longint): Longint; override;
        function Write(const ABuffer; ACount: Longint): Longint; override;
        function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
      end;
  private
    FCount: Integer;
  public
    function Open(AItem: TArchiveItem): TStream; override;
    procedure Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean); override;
  end;

function TChecksumSink.TChecksumStream.Read(var ABuffer; ACount: Longint): Longint;
begin
  Result := 0;
end;

function TChecksumSink.TChecksumStream.Write(const ABuffer; ACount: Longint): Longint;
begin
  if ACount > 0 then
    FCrc := UpdateCrc(FCrc, @ABuffer, ACount);
  Inc(FCount, ACount);
  Result := ACount;
end;

function TChecksumSink.TChecksumStream.Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64;
begin
  Result := FCount;
end;

function TChecksumSink.Open(AItem: TArchiveItem): TStream;
begin
  Result := TChecksumStream.Create;
end;

procedure TChecksumSink.Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean);
begin
  { each item by one thread, the count by all }
  if AComplete then
  begin
    AItem.Crc := TChecksumStream(AStream).FCrc;
    AItem.HasCrc := True;
    TInterlocked.Increment(FCount);
  end;
  AStream.Free;
end;

{ AE-2 has no checksums, so they are looked at while they are there: a file that is damaged already would seem whole with
  a new password. Without a password a file needs one, which is counted here }
procedure CheckContents(AArchive: TArchive; ANeeded: Boolean; AState: TJobState);
begin
  var Items := TList<TArchiveItem>.Create;
  var Sink := TChecksumSink.Create;
  try
    for var Item in AArchive.Items do
      if (Item.Kind <> ikFolder) and (if ANeeded then Item.Encrypted and not Item.HasCrc else Item.HasCrc) then
        Items.Add(Item);
    if Items.Count = 0 then
      Exit;
    AState.Title := Tr('테스트');
    ExtractItems(AArchive, Items.ToArray, Sink, AState);
    if Sink.FCount <> Items.Count then
      raise EArchiveProblem.Create(Tr('풀 수 없는 파일이 있어 암호를 바꾸지 않았습니다.'));
  finally
    Sink.Free;
    Items.Free;
  end;
end;

procedure ModifyArchive(AArchive: TArchive; const AChanges: TArchiveChanges; const AOptions: TZipOptions;
  AState: TJobState);
begin
  var Changes := AChanges;
  if Changes.SetPassword then
  begin
    if (Changes.NewPassword = '') and not AArchive.HasEncrypted then
    begin
      AArchive.Free;
      raise EArchiveProblem.Create(Tr('암호가 걸려 있지 않은 압축 파일입니다.'));
    end;
    Changes.Check := procedure(AName: string)
      begin
        AState.Title := Tr('테스트');
        var Before := AState.ProblemCount;
        TestArchive(AName, Changes.NewPassword, AState);
        if AState.ProblemCount > Before then
          raise EArchiveProblem.Create(Tr('풀 수 없는 파일이 있어 암호를 바꾸지 않았습니다.'));
      end;
  end;
  if AArchive is TZipArchive then
  begin
    if Changes.SetPassword and AArchive.CanModify then
      try
        var Title := AState.Title;
        CheckContents(AArchive, Changes.NewPassword = '', AState);
        AState.Title := Title;
      except
        AArchive.Free;
        raise;
      end;
    ModifyZip(TZipArchive(AArchive), Changes, AOptions, AState);
    Exit;
  end;
  if AArchive.CanModify and not AChanges.HasComments then
  begin
    ModifySevenZip(AArchive, Changes, AOptions, AState);
    Exit;
  end;
  AArchive.Free;
  raise EArchiveProblem.Create(if AChanges.HasComments then Tr('이 형식에는 설명을 쓸 수 없습니다. ZIP 파일에만 쓸 수 있습니다.')
    else Tr('이 압축 파일은 수정할 수 없습니다. 분할되지 않은 ZIP과 7Z 파일만 수정할 수 있습니다.'));
end;

procedure ExtractItems(AArchive: TArchive; const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState);
begin
  if not (AArchive is TZipArchive) then
  begin
    AArchive.Extract(AItems, ASink, AState);
    Exit;
  end;

  var Wanted := if AItems = nil then AArchive.Items.ToArray else AItems;
  var Known: TArchiveItems := nil;
  var Others: TArchiveItems := nil;
  SetLength(Known, Length(Wanted));
  SetLength(Others, Length(Wanted));
  var KnownCount := 0;
  var OtherCount := 0;
  for var Item in Wanted do
    if CanDecode(TZipItem(Item)) then
    begin
      Known[KnownCount] := Item;
      Inc(KnownCount);
    end
    else
    begin
      Others[OtherCount] := Item;
      Inc(OtherCount);
    end;
  SetLength(Known, KnownCount);
  SetLength(Others, OtherCount);
  if (Known <> nil) or (Others = nil) then
    AArchive.Extract(Known, ASink, AState);
  if Others <> nil then
    TNativeArchive.ExtractPaths(AArchive.FileName, Others, ASink, AState);
end;

{ once through the list, however many were chosen: a chosen folder is looked for above each item }
function ItemsUnder(AArchive: TArchive; const APaths: TArray<string>): TArchiveItems;
begin
  Result := nil;
  var Chosen := TDictionary<string, Boolean>.Create;
  var Found := TList<TArchiveItem>.Create;
  try
    for var Path in APaths do
      Chosen.AddOrSetValue(Path.ToLower, True);
    { items of one folder mostly follow each other }
    var Folder := '';
    var Inside := False;
    for var Item in AArchive.Items do
    begin
      var Path := Item.Path.ToLower;
      var Above := Copy(Path, 1, Path.LastIndexOf('/'));
      if Above <> Folder then
      begin
        Folder := Above;
        Inside := False;
        while (Above <> '') and not Inside do
        begin
          Inside := Chosen.ContainsKey(Above);
          Above := Copy(Above, 1, Above.LastIndexOf('/'));
        end;
      end;
      if Inside or Chosen.ContainsKey(Path) then
        Found.Add(Item);
    end;
    Result := Found.ToArray;
  finally
    Found.Free;
    Chosen.Free;
  end;
end;

function WithContents(AArchive: TArchive; const AItems: TArchiveItems): TArchiveItems;
begin
  var Paths: TArray<string> := nil;
  SetLength(Paths, Length(AItems));
  for var I := 0 to High(AItems) do
    Paths[I] := AItems[I].Path;
  Result := ItemsUnder(AArchive, Paths);
end;

function SmartFolder(AArchive: TArchive; const AFolder: string; AComposeNames: Boolean): string;
begin
  var Top := '';
  for var Item in AArchive.Items do
  begin
    var First := Item.Path;
    if First.IndexOf('/') >= 0 then
      First := Copy(First, 1, First.IndexOf('/'));
    if Top = '' then
      Top := First
    else if not SameText(Top, First) then
    begin
      var Stem := ArchiveStem(AArchive.FileName);
      if AComposeNames then
        Stem := ComposedName(Stem);
      Exit(UnusedPath(IncludeTrailingPathDelimiter(AFolder) + Stem));
    end;
  end;
  Result := AFolder;
end;

procedure TestArchive(const AFileName: string; const APassword: string; AState: TJobState);
begin
  var Archive := OpenArchive(AFileName, 0, AState, APassword);
  var Sink := TTestSink.Create;
  try
    var Items: TArchiveItems := nil;
    if (Archive is TZipArchive) and (TZipArchive(Archive).TakenCount > 0) then
    begin
      AState.AddNote(Format(Tr('이미 꺼낸 파일 %s개는 압축 파일에 없습니다.'), [NumberText(TZipArchive(Archive).TakenCount)]));
      Items := TZipArchive(Archive).LeftItems;
      { nil would be everything }
      if Items = nil then
        Exit;
    end;
    ExtractItems(Archive, Items, Sink, AState);
  finally
    Sink.Free;
    Archive.Free;
  end;
end;

{ creating }

class function TCreateOptions.Standard(const AFileName: string): TCreateOptions;
begin
  Result := Default(TCreateOptions);
  Result.FileName := AFileName;
  Result.Kind := KindOf(AFileName);
  Result.Level := 5;
  Result.Threads := Min(TThread.ProcessorCount, 64);
  Result.Utf8Names := True;
  Result.StoreCompressed := True;
end;

procedure WriteArchive(const AOptions: TCreateOptions; const ASources: TSourceEntries; AOutput: TVolumeWriter;
  AState: TJobState);
begin
  if AOptions.Kind in [akZip, akZipZstd, akExe] then
  begin
    var Zip := TZipOptions.Standard;
    Zip.Level := AOptions.Level;
    Zip.Password := AOptions.Password;
    Zip.Threads := AOptions.Threads;
    Zip.Utf8Names := AOptions.Utf8Names;
    Zip.Zstandard := AOptions.Kind = akZipZstd;
    Zip.StoreCompressed := AOptions.StoreCompressed;
    var Writer := TZipWriter.Create(AOutput, Zip);
    try
      { this program itself: one with an archive behind it opens as an extractor (LumiZipApp) }
      if AOptions.Kind = akExe then
        Writer.WriteStub(ParamStr(0));
      Writer.Comment := AOptions.Comment;
      Writer.AddFiles(ASources, AState);
      AState.Current := Tr('압축 파일을 마무리하고 있습니다.');
      Writer.Finish;
    finally
      Writer.Free;
    end;
    Exit;
  end;

  if (AOptions.Password <> '') and not KindInfo(AOptions.Kind).Password then
    raise EArchiveProblem.Create(Tr('암호는 ZIP, 7Z, EXE 형식에서만 쓸 수 있습니다.'));
  var Format := nfTar;
  var Filter := nlNone;
  case AOptions.Kind of
    ak7z: Format := nf7z;
    akIso: Format := nfIso;
    akGz, akXz, akZst: Format := nfRaw;
  end;
  case AOptions.Kind of
    akTgz, akGz: Filter := nlGzip;
    akTxz, akXz: Filter := nlXz;
    akTzst, akZst: Filter := nlZstd;
  end;
  if (Format = nfRaw) and ((Length(ASources) <> 1) or ASources[0].Folder) then
    raise EArchiveProblem.Create(Tr('%s 형식은 파일 하나만 압축할 수 있습니다.', [KindInfo(AOptions.Kind).Caption]));
  WriteNative(AOutput, Format, Filter, AOptions.Level, AOptions.Threads, AOptions.Password, ASources, AState);
end;

function ExistingOutput(const AOptions: TCreateOptions): TArray<string>;
begin
  Result := nil;
  if (AOptions.VolumeSize > 0) and not (AOptions.Kind in [akZip, akZipZstd]) then
  begin
    while FileExists(AOptions.FileName + Format('.%.3d', [Length(Result) + 1])) do
      Result := Result + [AOptions.FileName + Format('.%.3d', [Length(Result) + 1])];
    Exit;
  end;
  if AOptions.VolumeSize > 0 then
    while FileExists(ChangeFileExt(AOptions.FileName, Format('.z%.2d', [Length(Result) + 1]))) do
      Result := Result + [ChangeFileExt(AOptions.FileName, Format('.z%.2d', [Length(Result) + 1]))];
  if FileExists(AOptions.FileName) then
    Result := Result + [AOptions.FileName];
end;

const
  OldExtension = '.lumizip.old';

{ the finished files get their names; what is there is replaced only now }
procedure PlaceOutput(const AOptions: TCreateOptions; const AWritten: TArray<string>);
begin
  var Split := AOptions.VolumeSize > 0;
  var AsZip := AOptions.Kind in [akZip, akZipZstd];
  var Names: TArray<string> := nil;
  SetLength(Names, Length(AWritten));
  for var I := 0 to High(AWritten) do
  begin
    Names[I] := AOptions.FileName;
    if Split and not AsZip then
      Names[I] := Names[I] + ExtractFileExt(AWritten[I])
    else if Split and (I < High(AWritten)) then
      Names[I] := ChangeFileExt(Names[I], ExtractFileExt(AWritten[I]));
  end;

  { several files cannot be replaced at once: the old ones step aside until all the new ones are in their places. Parts
    of a larger one that was there would be read as part of this; a ZIP says how many it has }
  var Aside: TArray<string> := nil;
  var Placed := 0;
  var Failed := '';
  if Split then
    for var Old in ExistingOutput(AOptions) do
      if not AsZip or MatchText(Old, Names) then
      begin
        if not MoveFileEx(PChar(LongPath(Old)), PChar(LongPath(Old + OldExtension)), MOVEFILE_REPLACE_EXISTING) then
        begin
          Failed := Old + ' ' + SysErrorMessage(GetLastError);
          Break;
        end;
        Aside := Aside + [Old];
      end;
  while (Failed = '') and (Placed < Length(Names)) do
    if MoveFileEx(PChar(LongPath(AWritten[Placed])), PChar(LongPath(Names[Placed])), MOVEFILE_REPLACE_EXISTING) then
      Inc(Placed)
    else
      Failed := Names[Placed] + ' ' + SysErrorMessage(GetLastError);

  if Failed <> '' then
  begin
    for var I := 0 to High(AWritten) do
      System.SysUtils.DeleteFile(LongPath(if I < Placed then Names[I] else AWritten[I]));
    for var Old in Aside do
      MoveFileEx(PChar(LongPath(Old + OldExtension)), PChar(LongPath(Old)), 0);
    raise EArchiveProblem.Create(Tr('파일을 만들 수 없습니다: ') + Failed);
  end;
  for var Old in Aside do
    System.SysUtils.DeleteFile(LongPath(Old + OldExtension));
end;

procedure CreateArchive(const AOptions: TCreateOptions; const ASources: TSourceEntries; AState: TJobState);
begin
  if ASources = nil then
    raise EArchiveProblem.Create(Tr('압축할 파일이 없습니다.'));
  if (AOptions.VolumeSize > 0) and (AOptions.VolumeSize < 65536) then
    raise EArchiveProblem.Create(Tr('분할 압축 크기는 64KB 이상이어야 합니다.'));
  if (AOptions.VolumeSize > 0) and (AOptions.Kind = akExe) then
    raise EArchiveProblem.Create(Tr('EXE 형식은 분할할 수 없습니다.'));
  var Replaced := ExistingOutput(AOptions);
  for var Source in ASources do
    if SameText(Source.FullPath, AOptions.FileName) or MatchText(Source.FullPath, Replaced) then
      raise EArchiveProblem.Create(Tr('만들 압축 파일이 압축할 파일 목록에 들어 있습니다: ') + Source.FullPath);

  var Total := TotalSize(ASources);
  AState.Start(Total, Length(ASources), if AOptions.Kind = akIso then Total else 0);
  { written under another name first: what was there stays until the new one is whole }
  var Split := AOptions.VolumeSize > 0;
  var WritePath := AOptions.FileName + TemporaryExtension;
  { the parts of a ZIP have their numbers in place of the extension }
  if Split and (AOptions.Kind in [akZip, akZipZstd]) then
    WritePath := WritePath + '.zip';
  var Output := TVolumeWriter.Create(WritePath, AOptions.VolumeSize,
    if AOptions.Kind in [akZip, akZipZstd] then vsZip else vsNumbered);
  try
    try
      WriteArchive(AOptions, ASources, Output, AState);
      Output.Finish;
    except
      Output.Discard;
      raise;
    end;
    PlaceOutput(AOptions, Output.Created.ToStringArray);
  finally
    Output.Free;
  end;

  if AOptions.TestAfter or AOptions.DeleteSources then
  begin
    AState.Title := Tr('테스트');
    var Before := AState.ProblemCount;
    var Main := if Split and not (AOptions.Kind in [akZip, akZipZstd]) then AOptions.FileName + '.001' else AOptions.FileName;
    TestArchive(Main, AOptions.Password, AState);
    if AState.ProblemCount > Before then
      raise EArchiveProblem.Create(Tr('만든 압축 파일이 테스트를 통과하지 못했습니다.'));
  end;
  if AOptions.Recovery > 0 then
  begin
    AState.Title := Tr('복구 파일 만드는 중');
    CreateRecovery(ExistingOutput(AOptions), RecoveryNameOf(AOptions.FileName), AOptions.Recovery, AState);
  end
  else
    { of the archive that had this name before }
    RenewRecovery(if Split and not (AOptions.Kind in [akZip, akZipZstd]) then AOptions.FileName + '.001'
      else AOptions.FileName, AState);
end;

end.
