unit LumiZip.Zip;

{ ZIP, read and written here: ZIP64, split volumes, AES-256, names in old code pages, deflate on every core, extracting
  on every core, and changes (add, delete, rename, comment) that copy what stays without compressing it again. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.SyncObjs,
  System.Generics.Collections,
  System.SafePaths,
  System.Compress.Blocks,
  System.Compress.ReadAhead,
  LumiZip.Types,
  LumiZip.Volumes,
  LumiZip.Crypto;
{$ENDREGION}

type
  { a file or folder to put into an archive }
  TSourceEntry = record
    FullPath: string;
    ItemPath: string;
    Folder: Boolean;
    Size: Int64;
    Modified: TDateTime;
    { the same in seconds since 1970, UTC }
    UnixTime: Int64;
    { and as Windows has it: 100 ns since 1601, UTC }
    FileTime: Int64;
    Attributes: Cardinal;
    { it is in a folder behind a link: deleting it would delete it elsewhere }
    ThroughLink: Boolean;
  end;

  TSourceEntries = TArray<TSourceEntry>;

  TZipItem = class(TArchiveItem)
  public
    MadeBy: Word;
    Flags: Word;
    { as stored: 99 = AES, then DataMethod is the real one }
    StoredMethod: Word;
    DataMethod: Word;
    DosTime: Cardinal;
    AesStrength: Byte;
    AesVersion: Word;
    { from the start of all volumes together }
    HeaderOffset: Int64;
    RawName: TBytes;
    RawComment: TBytes;
    { the central record's extra fields but ZIP64's }
    Extra: TBytes;
    { 0: the archive has only DOS's time, local and in steps of two seconds }
    UnixTime: Int64;
    { Attributes has only what Windows knows; Unix keeps the mode, and what is a link, above it }
    StoredAttributes: Cardinal;
    { it was extracted and erased here (LumiZip.Reclaim): its data is gone }
    Taken: Boolean;
  end;

  { which item of an archive a file on the disk is. An item that has the very name comes first, then one whose name reads
    the same: macOS takes letters apart ('ㅎㅏㄴ'), and an archive has them so or put together }
  TItemNames = class
  private
    FGiven, FPaths: TDictionary<string, TArchiveItem>;
    FMarkedGiven, FMarkedPaths: TDictionary<string, Boolean>;
  public
    constructor Create(AItems: TEnumerable<TArchiveItem>);
    destructor Destroy; override;
    { nil: none }
    function Find(const APath: string): TArchiveItem;
    procedure Mark(const APath: string);
    { is there a file for this item among those that were marked }
    function IsMarked(AItem: TArchiveItem): Boolean;
    function HasMark(const APath: string): Boolean;
  end;

  TZipArchive = class(TArchive)
  private
    FStream: TVolumeReader;
    FRawComment: TBytes;
    FNamePage: Integer;
    FPrefixed: Boolean;
    FWhole: TCriticalSection;
    FDirectoryStart: Int64;
    FFileSize: Int64;
    FTakenCount: Integer;
    procedure ReadDirectory;
    procedure MarkTaken;
    procedure NameItems;
    procedure ExtractFrom(AStream: TStream; AItem: TZipItem; ASink: TExtractSink; AState: TJobState);
  protected
    function GetFormatName: string; override;
    function GetCanModify: Boolean; override;
    function GetCanComment: Boolean; override;
    procedure SetCodePage(AValue: Integer); override;
  public
    constructor Create(const AFileName: string; ACodePage: Integer = 0);
    destructor Destroy; override;
    { does the file end like a ZIP (a program with one behind it too) }
    class function Recognize(const AFileName: string): Boolean; static;
    procedure Extract(const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState); override;
    { a part of a job that has begun, with the password that is known by now; also after CloseFile }
    procedure ExtractPart(const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState);
    function PasswordFits(const APassword: string): Boolean; override;
    { where the packed data of an item ends, by its own header }
    function DataStop(AItem: TZipItem): Int64;
    { one file with nothing but the archive in it }
    function IsPlain: Boolean;
    property DirectoryStart: Int64 read FDirectoryStart;
    property FileSize: Int64 read FFileSize;
    { items whose data was erased after they were extracted }
    property TakenCount: Integer read FTakenCount;
    { the others }
    function LeftItems: TArchiveItems;
    { lets go of the file; only the items are left }
    procedure CloseFile;
    { the page the names were read with }
    property NamePage: Integer read FNamePage;
    property Prefixed: Boolean read FPrefixed;
    property Stream: TVolumeReader read FStream;
  end;

  TZipOptions = record
    Level: Integer;             { 0 stores, 1 .. 9 }
    Password: string;
    Threads: Integer;
    { names as UTF-8; else in the system's code page, where they fit }
    Utf8Names: Boolean;
    { files of compressed kinds (jpg, mp4, zip ...) are stored }
    StoreCompressed: Boolean;
    { method 93: much faster both ways, but Explorer and older programs do not know it }
    Zstandard: Boolean;
    class function Standard: TZipOptions; static;
  end;

  TZipWriter = class
  private type
    TZipBlock = class(TCompressBlock)
    protected
      procedure AfterPack; override;
    public
      { not nil: the worker makes the keys for a new salt as well. That takes longer than to pack a small file }
      Password: TBytes;
      Salt: TBytes;
      Aes: TZipAes;
      destructor Destroy; override;
    end;
    TEntry = class
      Name: TBytes;
      Flags: Word;
      Method: Word;
      StoredMethod: Word;
      MadeBy: Word;
      DosTime: Cardinal;
      UnixTime: Int64;
      Crc: Cardinal;
      Size: Int64;
      PackedSize: Int64;
      Zip64: Boolean;
      Attributes: Cardinal;
      Extra: TBytes;
      Comment: TBytes;
      Disk: Integer;
      DiskOffset: Int64;
      HeaderPosition: Int64;
      { while its data is read }
      Aes: TZipAes;
      Expected: Int64;
      { a large file stays open until its last block is written: nobody can delete it before }
      Source: TFileStream;
      SourcePath: string;
      ItemPath: string;
      { of a large file: blocks in a segment, and the packed size of each segment }
      SegmentBlocks: Integer;
      BlockCount: Integer;
      Segments: TArray<Cardinal>;
      destructor Destroy; override;
    end;
    { what takes long for each file: a password becomes a key in 1000 rounds }
    TRelockKeys = class
      Old, New: TZipAes;
      OldSalt, NewSalt: TBytes;
      OldVerifier: UInt16;
      destructor Destroy; override;
    end;
  public
    const
      { of PrepareKeys at once }
      KeyCount = 256;
  private
    FOutput: TVolumeWriter;
    FOptions: TZipOptions;
    FEntries: TObjectList<TEntry>;
    FBlocks: TQueue<TZipBlock>;
    FPool: TCompressPool;
    FComment: string;
    FRelocks: Boolean;
    FOldPassword: string;
    { of the items that come next }
    FKeys: TObjectDictionary<TArchiveItem, TRelockKeys>;
    function NeedsLock(AItem: TZipItem): Boolean;
    procedure CopyRelocked(ASource: TStream; AItem: TZipItem; AState: TJobState);
    procedure SetComment(const AText: string);
    procedure WriteLocalHeader(AEntry: TEntry; ASizesKnown: Boolean);
    procedure PatchLocalHeader(AEntry: TEntry);
    procedure WriteDescriptor(AEntry: TEntry);
    procedure WriteOldestBlock(AState: TJobState);
    procedure AddFile(const ASource: TSourceEntry; const AContent: TReadFile; ARoom: Integer; AState: TJobState);
    function NewEntry(const ASource: TSourceEntry): TEntry;
  public
    constructor Create(AOutput: TVolumeWriter; const AOptions: TZipOptions);
    destructor Destroy; override;
    { a program in front of the archive that opens itself }
    procedure WriteStub(const AProgram: string);
    procedure AddFiles(const ASources: TSourceEntries; AState: TJobState);
    { AComments: nil, or what some items are to say from now on }
    procedure CopyItem(ASource: TStream; AItem: TZipItem; const ANewPath: string; AState: TJobState;
      AComments: TDictionary<TArchiveItem, string> = nil);
    { from now on CopyItem takes off the encryption and puts on that of the options' password, if there is one. What
      was packed is not packed again }
    procedure Relock(const AOldPassword: string);
    { on several processors, for some items that CopyItem gets next }
    procedure PrepareKeys(ASource: TStream; const AItems: TArchiveItems);
    { an item whose data is in the file that is added to: only the directory names it anew }
    procedure KeepItem(AItem: TZipItem);
    { the same with another time (not for encrypted items: ZipCrypto checks the password against it) }
    procedure KeepItemAt(AItem: TZipItem; const ASource: TSourceEntry);
    { of AddFiles }
    function WrittenPaths: TArray<string>;
    procedure Finish;
    { raises when it is too long, before anything is packed }
    property Comment: string read FComment write SetComment;
  end;

  { what to change in an archive }
  TArchiveChanges = record
    Delete: TArchiveItems;
    { item -> new path }
    Rename: TDictionary<TArchiveItem, string>;
    Add: TSourceEntries;
    SetComment: Boolean;
    Comment: string;
    { item -> its new comment }
    ItemComments: TDictionary<TArchiveItem, string>;
    { all of it gets NewPassword, '' for none, whatever it had }
    SetPassword: Boolean;
    NewPassword: string;
    { looks at the new file before it takes the place of the old one; raises when that must not be }
    Check: TProc<string>;
    function HasComments: Boolean;
  end;

{ writes the archive again beside itself and puts it in its place at the end; AArchive is closed (freed) by it }
procedure ModifyZip(AArchive: TZipArchive; const AChanges: TArchiveChanges; const AOptions: TZipOptions; AState: TJobState);
{ looks for files in a damaged ZIP and writes those that are whole to a new one; the number of files saved }
function RepairZip(const ADamaged, ARepaired: string; AState: TJobState): Integer;

function IsCompressedKind(const AFileName: string): Boolean;

{ it is unpacked here; the others are left to the library }
function CanDecode(AItem: TZipItem): Boolean;

{ the files among them, in their order: what TReadAhead takes }
function FilePaths(const ASources: TSourceEntries): TArray<string>;

{ what the other old formats need as well }
function IsAscii(const ABytes: TBytes): Boolean;
{ '' when a byte does not belong to the code page }
function DecodeStrictly(const ABytes: TBytes; ACodePage: Integer): string;
function DecodeLoosely(const ABytes: TBytes; ACodePage: Integer): string;
function DecodeFreeText(const ABytes: TBytes): string;
function LegacyPassword(const APassword: string): TBytes;
function DosToTime(ADosTime: Cardinal): TDateTime;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.DateUtils,
  System.StrUtils,
  System.ZLib,
  System.Compress.Codec,
  System.Compress.Workers,
  Winapi.Windows,
  LumiZip.Decoders,
  LumiZip.Workers,
  LumiZip.Taken,
  LumiZip.Segments;
{$ENDREGION}

const
  LocalSignature = $04034B50;
  CentralSignature = $02014B50;
  EndSignature = $06054B50;
  End64Signature = $06064B50;
  Locator64Signature = $07064B50;
  DescriptorSignature = $08074B50;

  FlagEncrypted = 1;
  FlagDescriptor = 8;
  FlagStrong = $40;
  FlagUtf8 = $800;

  MethodStore = 0;
  MethodZstd = 93;
  MethodDeflate = 8;
  MethodDeflate64 = 9;
  MethodBZip2 = 12;
  MethodLzma = 14;
  MethodAes = 99;

  ExtraZip64 = 1;
  ExtraNtfs = $000A;
  ExtraTime = $5455;
  ExtraUnicodePath = $7075;
  ExtraUnicodeComment = $6375;
  ExtraAes = $9901;
  { lumiZip's own, in the central directory: where the segments of a large file start (LumiZip.Segments). Other
    programs pass over it }
  ExtraSegments = $4C5A;

  AesCodeSize = 10;
  CryptoHeaderSize = 12;
  BufferSize = 1 shl 18;
  { files from here on get ZIP64 sizes at once: compressing may make them a little larger }
  Zip64From = $F0000000;

type
  TLocalHeader = packed record
    Signature: Cardinal;
    Version, Flags, Method: Word;
    DosTime, Crc, PackedSize, Size: Cardinal;
    NameSize, ExtraSize: Word;
  end;

  TCentralHeader = packed record
    Signature: Cardinal;
    MadeBy, Version, Flags, Method: Word;
    DosTime, Crc, PackedSize, Size: Cardinal;
    NameSize, ExtraSize, CommentSize, Disk, InternalAttributes: Word;
    Attributes, Offset: Cardinal;
  end;

  TEndRecord = packed record
    Signature: Cardinal;
    Disk, DirectoryDisk, DiskCount, Count: Word;
    DirectorySize, DirectoryOffset: Cardinal;
    CommentSize: Word;
  end;

  TEnd64Record = packed record
    Signature: Cardinal;
    RecordSize: UInt64;
    MadeBy, Version: Word;
    Disk, DirectoryDisk: Cardinal;
    DiskCount, Count, DirectorySize, DirectoryOffset: UInt64;
  end;

  TLocator64 = packed record
    Signature: Cardinal;
    Disk: Cardinal;
    Offset: UInt64;
    DiskCount: Cardinal;
  end;

  TAesExtra = packed record
    Id, Size, Version: Word;
    Vendor: array[0..1] of AnsiChar;
    Strength: Byte;
    Method: Word;
  end;

function IsCompressedKind(const AFileName: string): Boolean;
begin
  Result := MatchText(ExtractFileExt(AFileName), ['.zip', '.zipx', '.7z', '.rar', '.gz', '.tgz', '.xz', '.txz', '.bz2',
    '.zst', '.br', '.lz4', '.cab', '.alz', '.egg', '.jpg', '.jpeg', '.png', '.gif', '.webp', '.avif', '.heic', '.mp3',
    '.m4a', '.aac', '.ogg', '.opus', '.flac', '.mp4', '.m4v', '.mkv', '.mov', '.avi', '.webm', '.wmv', '.docx',
    '.xlsx', '.pptx', '.hwpx', '.odt', '.ods', '.odp', '.jar', '.apk', '.nupkg', '.woff', '.woff2']);
end;

function BytesOf(const ABuffer; ACount: Integer): TBytes;
begin
  SetLength(Result, ACount);
  if ACount > 0 then
    Move(ABuffer, Result[0], ACount);
end;

{ '' when a byte does not belong to the code page }
function DecodeStrictly(const ABytes: TBytes; ACodePage: Integer): string;
begin
  Result := '';
  if ABytes = nil then
    Exit;
  var Count := MultiByteToWideChar(ACodePage, MB_ERR_INVALID_CHARS, @ABytes[0], Length(ABytes), nil, 0);
  SetLength(Result, Count);
  if Count > 0 then
    MultiByteToWideChar(ACodePage, MB_ERR_INVALID_CHARS, @ABytes[0], Length(ABytes), PChar(Result), Count);
end;

function DecodeLoosely(const ABytes: TBytes; ACodePage: Integer): string;
begin
  Result := '';
  if ABytes = nil then
    Exit;
  var Count := MultiByteToWideChar(ACodePage, 0, @ABytes[0], Length(ABytes), nil, 0);
  SetLength(Result, Count);
  if Count > 0 then
    MultiByteToWideChar(ACodePage, 0, @ABytes[0], Length(ABytes), PChar(Result), Count);
end;

function IsAscii(const ABytes: TBytes): Boolean;
begin
  for var Value in ABytes do
    if Value > 127 then
      Exit(False);
  Result := True;
end;

{ the code page of names written by programs that did not say: Windows' own, Korean where that is UTF-8 }
function LegacyPage: Integer;
begin
  Result := GetACP;
  if Result = CP_UTF8 then
    Result := 949;
end;

function TArchiveChanges.HasComments: Boolean;
begin
  Result := SetComment or ((ItemComments <> nil) and (ItemComments.Count > 0));
end;

function DecodeFreeText(const ABytes: TBytes): string;
begin
  Result := DecodeStrictly(ABytes, CP_UTF8);
  if Result = '' then
    Result := DecodeLoosely(ABytes, LegacyPage);
end;

function DosToTime(ADosTime: Cardinal): TDateTime;
begin
  Result := 0;
  var Days: TDateTime := 0;
  var Clock: TDateTime := 0;
  if TryEncodeDate(1980 + (ADosTime shr 25), (ADosTime shr 21) and 15, (ADosTime shr 16) and 31, Days) and
    TryEncodeTime((ADosTime shr 11) and 31, (ADosTime shr 5) and 63, Min((ADosTime and 31) * 2, 59), 0, Clock) then
    Result := Days + Clock;
end;

function TimeToDos(AValue: TDateTime): Cardinal;
begin
  if YearOf(AValue) < 1980 then
    Exit((1 shl 21) or (1 shl 16));
  Result := Cardinal(Min(YearOf(AValue) - 1980, 127)) shl 25 or Cardinal(MonthOf(AValue)) shl 21 or
    Cardinal(DayOf(AValue)) shl 16 or Cardinal(HourOf(AValue)) shl 11 or Cardinal(MinuteOf(AValue)) shl 5 or
    Cardinal(SecondOf(AValue) div 2);
end;

function MethodText(AMethod: Word): string;
begin
  case AMethod of
    0: Result := 'Store';
    8: Result := 'Deflate';
    9: Result := 'Deflate64';
    12: Result := 'BZip2';
    14: Result := 'LZMA';
    93: Result := 'Zstandard';
    95: Result := 'XZ';
    98: Result := 'PPMd';
  else
    Result := IntToStr(AMethod);
  end;
end;

{ the password in the system's code page: what the format's other programs use, for ZipCrypto and AES alike }
function LegacyPassword(const APassword: string): TBytes;
begin
  Result := nil;
  var Count := WideCharToMultiByte(LegacyPage, 0, PChar(APassword), Length(APassword), nil, 0, nil, nil);
  SetLength(Result, Count);
  if Count > 0 then
    WideCharToMultiByte(LegacyPage, 0, PChar(APassword), Length(APassword), @Result[0], Count, nil, nil);
end;

{ for writing: UTF-8 only for what the code page does not have }
function StoredPassword(const APassword: string): TBytes;
begin
  Result := LegacyPassword(APassword);
  if DecodeLoosely(Result, LegacyPage) <> APassword then
    Result := TEncoding.UTF8.GetBytes(APassword);
end;

type
  { the packed data of an item, without its encryption }
  TItemSource = class(TByteSource)
  private
    FStream: TStream;
    FLeft: Int64;
    FAes: TZipAes;
    FCrypto: TZipCrypto;
  public
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
  end;

function TItemSource.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  Result := Integer(Min(Int64(ACount), FLeft));
  if Result = 0 then
    Exit;
  Result := FStream.Read(ABuffer^, Result);
  if Result <= 0 then
    raise EArchiveProblem.Create(Tr('파일이 중간에 끝났습니다.'));
  Dec(FLeft, Result);
  if FAes <> nil then
    FAes.Decrypt(ABuffer, Result)
  else if FCrypto <> nil then
    FCrypto.Decrypt(ABuffer, Result);
end;

function CanDecode(AItem: TZipItem): Boolean;
begin
  case AItem.DataMethod of
    MethodStore, MethodDeflate, MethodDeflate64, MethodBZip2: Result := True;
    MethodZstd: Result := HasZstd;
    { the library is faster, but knows no passwords }
    MethodLzma: Result := AItem.Encrypted and (AItem.Size >= 0);
  else
    Result := False;
  end;
end;

{ raises when it is the wrong password }
function OpenAes(const APassword: string; const ASalt: TBytes; AStrength: Integer; AVerifier: UInt16): TZipAes;
begin
  Result := TZipAes.Create(LegacyPassword(APassword), ASalt, AStrength);
  { the format does not say which bytes a password like '비밀' is: some programs take UTF-8 }
  if (Result.Verifier <> AVerifier) and not IsAscii(TEncoding.UTF8.GetBytes(APassword)) then
  begin
    FreeAndNil(Result);
    Result := TZipAes.Create(TEncoding.UTF8.GetBytes(APassword), ASalt, AStrength);
  end;
  if Result.Verifier = AVerifier then
    Exit;
  FreeAndNil(Result);
  raise EPasswordProblem.Create(Tr('암호가 틀렸습니다.'));
end;

{ reads what is in front of the encrypted data and checks the password by it; both stay nil when nothing is encrypted.
  The bytes that are not data, in front and behind }
function OpenCipher(ASource: TStream; AItem: TZipItem; const APassword: string; ASize: Int64; var AAes: TZipAes;
  var ACrypto: TZipCrypto): Integer;
begin
  Result := 0;
  if AItem.StoredMethod = MethodAes then
  begin
    var SaltSize := TZipAes.SaltSize(AItem.AesStrength);
    Result := SaltSize + 2 + AesCodeSize;
    if ASize < Result then
      raise EArchiveProblem.Create(Tr('데이터가 손상되었습니다.'));
    var Salt: TBytes;
    SetLength(Salt, SaltSize);
    ASource.ReadBuffer(Salt[0], SaltSize);
    var Verifier: UInt16 := 0;
    ASource.ReadBuffer(Verifier, 2);
    AAes := OpenAes(APassword, Salt, AItem.AesStrength, Verifier);
  end
  else if AItem.Flags and FlagStrong <> 0 then
    raise EArchiveProblem.Create(Tr('지원하지 않는 암호 알고리즘입니다.'))
  else if AItem.Flags and FlagEncrypted <> 0 then
  begin
    if APassword = '' then
      raise EPasswordProblem.Create(Tr('암호가 필요합니다.'));
    Result := CryptoHeaderSize;
    ACrypto := TZipCrypto.Create(LegacyPassword(APassword));
    var Header: array[0..CryptoHeaderSize - 1] of Byte;
    ASource.ReadBuffer(Header, CryptoHeaderSize);
    ACrypto.Decrypt(@Header, CryptoHeaderSize);
    var Expected := if AItem.Flags and FlagDescriptor <> 0 then Byte(AItem.DosTime shr 8) else Byte(AItem.Crc shr 24);
    if Header[CryptoHeaderSize - 1] <> Expected then
      raise EPasswordProblem.Create(Tr('암호가 틀렸습니다.'));
  end;
end;

{ behind the last encrypted byte: its code }
procedure CheckCode(ASource: TStream; AAes: TZipAes);
begin
  var Stored: TBytes;
  SetLength(Stored, AesCodeSize);
  ASource.ReadBuffer(Stored[0], AesCodeSize);
  var Computed := AAes.Code;
  if not CompareMem(@Stored[0], @Computed[0], AesCodeSize) then
    raise EArchiveProblem.Create(Tr('암호화된 데이터가 손상되었습니다.'));
end;

{ takes the item's data, from the source's position on, decrypts, inflates and checks it.
  APackedSize -1: not known, the deflate stream tells its end. The bytes taken from the source }
function DecodeItem(ASource: TStream; AItem: TZipItem; APackedSize: Int64; AOutput: TStream; const APassword: string;
  AState: TJobState): Int64;
var
  Inflater: z_stream;
begin
  var Known := APackedSize >= 0;
  var Left := if Known then APackedSize else High(Int64);
  var Aes: TZipAes := nil;
  var Crypto: TZipCrypto := nil;
  var Side: TSideWriter := nil;
  var Zstd: Pointer := nil;
  var DataSource: TItemSource := nil;
  var Decoder: TDecoder := nil;
  var FrameEnded := True;
  var Inflating := False;
  var Crc: Cardinal := 0;
  var Written: Int64 := 0;
  var Input: TBytes;
  var Output: TBytes;
  var Deliver: TProc<Integer> := procedure(ACount: Integer)
    begin
      if Side <> nil then
        Side.Write(Output, ACount)
      else
      begin
        Crc := UpdateCrc(Crc, @Output[0], ACount);
        AOutput.WriteBuffer(Output[0], ACount);
      end;
      Inc(Written, ACount);
      AState.Advance(ACount);
    end;
  Result := 0;
  { most files are small: large buffers would take longer than the file }
  SetLength(Input, if Known then EnsureRange(APackedSize, 1, BufferSize) else BufferSize);

  try
    var Around := OpenCipher(ASource, AItem, APassword, Left, Aes, Crypto);
    if Known then
      Dec(Left, Around);
    if Crypto <> nil then
      Inc(Result, Around);

    if AItem.DataMethod = MethodDeflate then
    begin
      if StartInflate(Inflater) <> Z_OK then
        raise EArchiveProblem.Create('inflateInit2');
      Inflating := True;
      { a large file: its checksum and writing go on beside the inflating }
      if AItem.Size >= TSideWriter.WorthSize then
        Side := TSideWriter.Create(AOutput);
      { one byte of room is left when all is out: the end is seen without another round }
      SetLength(Output, if AItem.Size >= 0 then Min(AItem.Size + 1, TSideWriter.BufferSize) else TSideWriter.BufferSize);
    end
    else if (AItem.DataMethod = MethodZstd) and HasZstd and Known then
    begin
      Zstd := OpenZstd(False);
      if AItem.Size >= TSideWriter.WorthSize then
        Side := TSideWriter.Create(AOutput);
      SetLength(Output, TSideWriter.BufferSize);
    end
    else if Known and ((AItem.DataMethod in [MethodDeflate64, MethodBZip2]) or
      (AItem.DataMethod = MethodLzma) and (AItem.Size >= 0)) then
    begin
      DataSource := TItemSource.Create;
      DataSource.FStream := ASource;
      DataSource.FLeft := Left;
      DataSource.FAes := Aes;
      DataSource.FCrypto := Crypto;
      case AItem.DataMethod of
        MethodDeflate64: Decoder := TDeflate64Decoder.Create(DataSource);
        MethodBZip2: Decoder := TBZip2Decoder.Create(DataSource);
      else
        Decoder := TLzmaDecoder.CreateSized(DataSource, AItem.Size);
      end;
      SetLength(Output, BufferSize);
      while (AItem.Size < 0) or (Written < AItem.Size) do
      begin
        var Count := Decoder.Read(@Output[0], if AItem.Size < 0 then Length(Output)
          else Min(AItem.Size - Written, Length(Output)));
        if Count <= 0 then
          Break;
        Deliver(Count);
      end;
      { the code of the encryption covers all of it }
      while DataSource.Read(@Input[0], Length(Input)) > 0 do ;
      Inc(Result, Left);
      Left := 0;
    end
    else if AItem.DataMethod <> MethodStore then
      raise EArchiveProblem.CreateFmt(Tr('지원하지 않는 압축 방식입니다(%s).'), [MethodText(AItem.DataMethod)])
    else if not Known then
      raise EArchiveProblem.Create(Tr('크기를 알 수 없습니다.'));

    var Finished := False;
    while (Left > 0) and not Finished do
    begin
      var Count := ASource.Read(Input[0], Min(Left, Length(Input)));
      if Count <= 0 then
        raise EArchiveProblem.Create(Tr('파일이 중간에 끝났습니다.'));
      Dec(Left, Count);
      Inc(Result, Count);
      if Aes <> nil then
        Aes.Decrypt(@Input[0], Count)
      else if Crypto <> nil then
        Crypto.Decrypt(@Input[0], Count);

      if Zstd <> nil then
      begin
        var Used: Int64 := 0;
        var Produced: Int64 := 0;
        repeat
          var Taken: Int64;
          var Step := StepZstd(Zstd, @Output[0], Length(Output), Produced, PByte(@Input[0]) + Used, Count - Used, Taken);
          if Step < 0 then
            raise EArchiveProblem.Create(Tr('압축 데이터가 손상되었습니다.'));
          { several frames may stand one after the other }
          FrameEnded := Step = 0;
          Inc(Used, Taken);
          if Produced > 0 then
            Deliver(Produced);
          { a full buffer may have more behind it, but not at the end of a frame }
        until (Used >= Count) and (FrameEnded or (Produced < Length(Output)));
        Continue;
      end;

      if not Inflating then
      begin
        Crc := UpdateCrc(Crc, @Input[0], Count);
        AOutput.WriteBuffer(Input[0], Count);
        Inc(Written, Count);
        AState.Advance(Count);
        Continue;
      end;

      Inflater.next_in := @Input[0];
      Inflater.avail_in := Count;
      var Status := Z_OK;
      repeat
        Inflater.next_out := @Output[0];
        Inflater.avail_out := Length(Output);
        Status := StepInflate(Inflater, Z_NO_FLUSH);
        if (Status <> Z_OK) and (Status <> Z_STREAM_END) and (Status <> Z_BUF_ERROR) then
          raise EArchiveProblem.Create(Tr('압축 데이터가 손상되었습니다.'));
        var Produced := Length(Output) - Integer(Inflater.avail_out);
        if Produced > 0 then
          Deliver(Produced);
        Finished := Status = Z_STREAM_END;
      until Finished or ((Inflater.avail_in = 0) and (Inflater.avail_out > 0)) or (Status = Z_BUF_ERROR);
      if Finished and not Known then
        Dec(Result, Inflater.avail_in);
      { the code covers all the encrypted bytes, also those after the end of the deflate stream }
      if Finished and (Aes <> nil) then
        while Left > 0 do
        begin
          var More := ASource.Read(Input[0], Min(Left, Length(Input)));
          if More <= 0 then
            Break;
          Dec(Left, More);
          Aes.Decrypt(@Input[0], More);
        end;
    end;
    if Inflating and not Finished or not FrameEnded then
      raise EArchiveProblem.Create(Tr('압축 데이터가 손상되었습니다.'));
    if Side <> nil then
      Crc := Side.Finish;

    if Aes <> nil then
      CheckCode(ASource, Aes);
    if AItem.HasCrc and (Crc <> AItem.Crc) then
      raise EArchiveProblem.Create(
        if Crypto <> nil then Tr('CRC 가 다릅니다. 암호가 틀렸거나 파일이 손상되었습니다.')
        else Tr('CRC 가 다릅니다. 파일이 손상되었습니다.'));
    if (AItem.Size >= 0) and (Written <> AItem.Size) then
      raise EArchiveProblem.Create(Tr('파일 크기가 다릅니다. 파일이 손상되었습니다.'));
    if not Known then
    begin
      AItem.Size := Written;
      AItem.Crc := Crc;
      AItem.PackedSize := Result;
    end;
  finally
    if Inflating then
      EndInflate(Inflater);
    { before the caller closes the stream it writes to }
    Side.Free;
    CloseZstd(Zstd, False);
    Decoder.Free;
    DataSource.Free;
    Aes.Free;
    Crypto.Free;
  end;
end;

{ the source is moved to the item's data }
procedure SeekToData(ASource: TStream; AItem: TZipItem);
var
  Header: TLocalHeader;
begin
  ASource.Position := AItem.HeaderOffset;
  if (ASource.Read(Header, SizeOf(Header)) <> SizeOf(Header)) or (Header.Signature <> LocalSignature) then
    raise EArchiveProblem.Create(Tr('파일 정보가 손상되었습니다.'));
  ASource.Position := AItem.HeaderOffset + SizeOf(Header) + Header.NameSize + Header.ExtraSize;
end;

{ reads the extra fields: ZIP64 sizes, AES, times, a Unicode name. AOffset: the record's offset field, nil without one }
procedure ApplyExtra(AItem: TZipItem; const AExtra: TBytes; ALongSize, ALongPacked: Boolean; AOffset: PInt64;
  ALongOffset: Boolean; ADisk: PInteger; ALongDisk: Boolean; out AUnicodeName: string);
begin
  AUnicodeName := '';
  AItem.Extra := nil;
  var FromNtfs := False;
  var Place := 0;
  while Place + 4 <= Length(AExtra) do
  begin
    var Id := PWord(@AExtra[Place])^;
    var Size: Integer := PWord(@AExtra[Place + 2])^;
    if Place + 4 + Size > Length(AExtra) then
      Break;
    var Data := if Size > 0 then PByte(@AExtra[Place + 4]) else nil;

    if Id = ExtraZip64 then
    begin
      var Used := 0;
      if ALongSize and (Used + 8 <= Size) then
      begin
        AItem.Size := PInt64(Data + Used)^;
        Inc(Used, 8);
      end;
      if ALongPacked and (Used + 8 <= Size) then
      begin
        AItem.PackedSize := PInt64(Data + Used)^;
        Inc(Used, 8);
      end;
      if ALongOffset and (AOffset <> nil) and (Used + 8 <= Size) then
      begin
        AOffset^ := PInt64(Data + Used)^;
        Inc(Used, 8);
      end;
      if ALongDisk and (ADisk <> nil) and (Used + 4 <= Size) then
        ADisk^ := PInteger(Data + Used)^;
    end
    else
      AItem.Extra := AItem.Extra + Copy(AExtra, Place, 4 + Size);

    if (Id = ExtraAes) and (Size >= 7) and (AItem.StoredMethod = MethodAes) then
    begin
      AItem.AesVersion := PWord(Data)^;
      AItem.AesStrength := (Data + 4)^;
      AItem.DataMethod := PWord(Data + 5)^;
    end
    else if (Id = ExtraNtfs) and (Size >= 32) and (PWord(Data + 4)^ = 1) and (PWord(Data + 6)^ >= 24) then
    begin
      var Ticks := PInt64(Data + 8)^;
      if Ticks > 0 then
      begin
        AItem.UnixTime := Ticks div 10000000 - 11644473600;
        AItem.Modified := UnixToDateTime(AItem.UnixTime, False);
        FromNtfs := True;
      end;
    end
    else if (Id = ExtraTime) and (Size >= 5) and Odd(Data^) and not FromNtfs then
    begin
      AItem.UnixTime := PInteger(Data + 1)^;
      AItem.Modified := UnixToDateTime(AItem.UnixTime, False);
    end
    else if (Id = ExtraUnicodePath) and (Size > 5) and (Data^ = 1) and
      (PCardinal(Data + 1)^ = UpdateCrc(0, PByte(AItem.RawName), Length(AItem.RawName))) then
      AUnicodeName := DecodeStrictly(BytesOf((Data + 5)^, Size - 5), CP_UTF8);

    Inc(Place, 4 + Size);
  end;
end;

{ TZipArchive }

constructor TZipArchive.Create(const AFileName: string; ACodePage: Integer);
begin
  inherited Create(AFileName);
  FCodePage := ACodePage;
  FWhole := TCriticalSection.Create;
  FStream := TVolumeReader.Create(AFileName);
  FFileSize := FStream.Size;
  ReadDirectory;
  MarkTaken;
  NameItems;
end;

procedure TZipArchive.CloseFile;
begin
  FreeAndNil(FStream);
end;

destructor TZipArchive.Destroy;
begin
  FStream.Free;
  FWhole.Free;
  inherited;
end;

{ the place of the end record in the stream, -1: none }
function FindEnd(AStream: TStream; out ARecord: TEndRecord): Int64;
begin
  Result := -1;
  FillChar(ARecord, SizeOf(ARecord), 0);
  var Count := Min(AStream.Size, SizeOf(TEndRecord) + 65535);
  if Count < SizeOf(TEndRecord) then
    Exit;
  var Tail: TBytes;
  SetLength(Tail, Count);
  AStream.Position := AStream.Size - Count;
  AStream.ReadBuffer(Tail[0], Count);
  for var I := Integer(Count) - SizeOf(TEndRecord) downto 0 do
    if PCardinal(@Tail[I])^ = EndSignature then
    begin
      Move(Tail[I], ARecord, SizeOf(ARecord));
      if I + SizeOf(TEndRecord) + ARecord.CommentSize <= Count then
        Exit(AStream.Size - Count + I);
    end;
end;

class function TZipArchive.Recognize(const AFileName: string): Boolean;
var
  Last: TEndRecord;
begin
  Result := False;
  try
    var Source := TVolumeReader.Create(AFileName);
    try
      Result := FindEnd(Source, Last) >= 0;
    finally
      Source.Free;
    end;
  except
    on EStreamError do;
  end;
end;

procedure TZipArchive.ReadDirectory;
var
  Last: TEndRecord;
  Locator: TLocator64;
  Last64: TEnd64Record;
begin
  var EndPlace := FindEnd(FStream, Last);
  if EndPlace < 0 then
    raise EArchiveProblem.Create(Tr('ZIP 파일이 아니거나 끝부분이 손상되었습니다. 도구 메뉴의 복구를 사용해 보세요.'));
  if Last.CommentSize > 0 then
  begin
    SetLength(FRawComment, Last.CommentSize);
    FStream.Position := EndPlace + SizeOf(Last);
    FStream.ReadBuffer(FRawComment[0], Last.CommentSize);
    FComment := DecodeFreeText(FRawComment);
  end;

  var Count: Int64 := Last.Count;
  var DirectorySize: Int64 := Last.DirectorySize;
  var DirectoryOffset: Int64 := Last.DirectoryOffset;
  var DirectoryDisk: Integer := Last.DirectoryDisk;
  var DirectoryEnd := EndPlace;
  if EndPlace >= SizeOf(Locator) then
  begin
    FStream.Position := EndPlace - SizeOf(Locator);
    FStream.ReadBuffer(Locator, SizeOf(Locator));
    if Locator.Signature = Locator64Signature then
    begin
      { right before the locator, but for what is in the record beyond its fixed part (nobody writes that) }
      var Place := EndPlace - SizeOf(Locator) - SizeOf(Last64);
      if Place >= 0 then
      begin
        FStream.Position := Place;
        FStream.ReadBuffer(Last64, SizeOf(Last64));
        if Last64.Signature = End64Signature then
        begin
          Count := Last64.Count;
          DirectorySize := Last64.DirectorySize;
          DirectoryOffset := Last64.DirectoryOffset;
          DirectoryDisk := Last64.DirectoryDisk;
          DirectoryEnd := Place;
        end;
      end;
    end;
  end;

  { a program in front that was put there later: every offset is too small by its size }
  var Shift: Int64 := 0;
  var Start := DirectoryOffset;
  if (FStream.PartCount > 1) and (DirectoryDisk < FStream.PartCount) then
    Start := FStream.PartStart(DirectoryDisk) + DirectoryOffset
  else
  begin
    Shift := DirectoryEnd - DirectorySize - DirectoryOffset;
    var Signature: Cardinal := 0;
    FStream.Position := Start;
    if (Shift <> 0) and (Count > 0) and (FStream.Read(Signature, 4) = 4) and (Signature = CentralSignature) then
      Shift := 0;
    Inc(Start, Shift);
  end;
  FDirectoryStart := Start;
  if (Start < 0) or (DirectorySize < 0) or (Start + DirectorySize > FStream.Size) then
    raise EArchiveProblem.Create(Tr('파일의 헤더가 손상되어서 파일을 열 수 없습니다.'));

  var Directory: TBytes;
  SetLength(Directory, DirectorySize);
  FStream.Position := Start;
  if DirectorySize > 0 then
    FStream.ReadBuffer(Directory[0], DirectorySize);
  var First := FStream.Size;
  var Place: Int64 := 0;
  var Broken := False;
  while Place + SizeOf(TCentralHeader) <= DirectorySize do
  begin
    var Header: TCentralHeader;
    Move(Directory[Place], Header, SizeOf(Header));
    Broken := Header.Signature <> CentralSignature;
    if Broken then
      Break;
    Inc(Place, SizeOf(Header));
    Broken := Place + Header.NameSize + Header.ExtraSize + Header.CommentSize > DirectorySize;
    if Broken then
      Break;

    var Item := TZipItem.Create;
    FItems.Add(Item);
    Item.Position := FItems.Count - 1;
    Item.MadeBy := Header.MadeBy;
    Item.Flags := Header.Flags;
    Item.StoredMethod := Header.Method;
    Item.DataMethod := Header.Method;
    Item.DosTime := Header.DosTime;
    Item.Modified := DosToTime(Header.DosTime);
    Item.Crc := Header.Crc;
    Item.PackedSize := Header.PackedSize;
    Item.Size := Header.Size;
    Item.Attributes := Header.Attributes;
    Item.StoredAttributes := Header.Attributes;
    Item.RawName := Copy(Directory, Place, Header.NameSize);
    Inc(Place, Header.NameSize);
    var Offset: Int64 := Header.Offset;
    var Disk: Integer := Header.Disk;
    var UnicodeName: string;
    ApplyExtra(Item, Copy(Directory, Place, Header.ExtraSize), Header.Size = $FFFFFFFF, Header.PackedSize = $FFFFFFFF,
      @Offset, Header.Offset = $FFFFFFFF, @Disk, Header.Disk = $FFFF, UnicodeName);
    Inc(Place, Header.ExtraSize);
    Item.RawComment := Copy(Directory, Place, Header.CommentSize);
    Item.Comment := DecodeFreeText(Item.RawComment);
    Inc(Place, Header.CommentSize);

    Item.Path := UnicodeName;
    Item.HeaderOffset := Offset + Shift;
    if (FStream.PartCount > 1) and (Disk < FStream.PartCount) then
      Item.HeaderOffset := FStream.PartStart(Disk) + Offset;
    First := Min(First, Item.HeaderOffset);
    Item.Encrypted := Item.Flags and FlagEncrypted <> 0;
    FHasEncrypted := FHasEncrypted or Item.Encrypted;
    Item.HasCrc := (Item.StoredMethod <> MethodAes) or (Item.AesVersion = 1);
    Item.Method := MethodText(Item.DataMethod);
    if Item.StoredMethod = MethodAes then
      Item.Encryption := 'AES-' + IntToStr(64 + 64 * Item.AesStrength)
    else if Item.Encrypted then
      Item.Encryption := if Item.Flags and FlagStrong <> 0 then 'PKWARE' else 'ZipCrypto';
    { a name that ends in '/' is a folder; and what a system marks as one }
    var EndsAsFolder := (Item.RawName <> nil) and (Item.RawName[High(Item.RawName)] in [Ord('/'), Ord('\')]);
    var Unix := (Header.MadeBy shr 8 = 3) or (Header.MadeBy shr 8 = 19);
    if EndsAsFolder or (Item.Attributes and FILE_ATTRIBUTE_DIRECTORY <> 0) then
      Item.Kind := ikFolder
    else if Unix and ((Item.Attributes shr 16) and $F000 = $A000) then
      Item.Kind := ikLink;
    if Unix then
      Item.Attributes := Item.Attributes and $FF;
  end;
  { the old record has only the low 16 bits of the number }
  if (FItems.Count < Count) or (Broken and (Count <= $FFFF) and (FItems.Count and $FFFF <> Count)) then
    raise EArchiveProblem.Create(Tr('파일의 헤더가 손상되어서 파일을 열 수 없습니다.'));
  { data at the start that belongs to no item may be what an update replaced (LumiZip.Update) }
  var Head: Cardinal := 0;
  FStream.Position := 0;
  FStream.Read(Head, SizeOf(Head));
  FPrefixed := (FItems.Count > 0) and (FStream.PartCount = 1) and (First > 0) and (Head <> LocalSignature);
end;

procedure TZipArchive.NameItems;
begin
  FNamePage := FCodePage;
  if FNamePage = 0 then
  begin
    { one page for all: UTF-8 when every name is, else the system's when every name is }
    var AllUtf8 := True;
    var AllLegacy := True;
    for var Item in FItems do
    begin
      var ZipItem := TZipItem(Item);
      if (ZipItem.Flags and FlagUtf8 <> 0) or IsAscii(ZipItem.RawName) then
        Continue;
      AllUtf8 := AllUtf8 and (DecodeStrictly(ZipItem.RawName, CP_UTF8) <> '');
      AllLegacy := AllLegacy and (DecodeStrictly(ZipItem.RawName, LegacyPage) <> '');
    end;
    FNamePage := if AllUtf8 then CP_UTF8 else if AllLegacy then LegacyPage else GetOEMCP;
  end;

  for var Item in FItems do
  begin
    var ZipItem := TZipItem(Item);
    { a name given in Unicode beside the old one (ApplyExtra) stays }
    if (ZipItem.Path <> '') and (FCodePage = 0) then
      Item.SetPath(NormalizeItemPath(ZipItem.Path))
    else
    begin
      var Page := if ZipItem.Flags and FlagUtf8 <> 0 then CP_UTF8 else FNamePage;
      Item.SetPath(NormalizeItemPath(DecodeLoosely(ZipItem.RawName, Page)));
    end;
  end;
end;

procedure TZipArchive.SetCodePage(AValue: Integer);
begin
  inherited;
  for var Item in FItems do
    Item.Path := '';
  NameItems;
end;

function TZipArchive.GetFormatName: string;
begin
  Result := if SameText(ExtractFileExt(FFileName), '.exe') then 'EXE (ZIP)' else 'ZIP';
end;

function TZipArchive.GetCanModify: Boolean;
begin
  Result := IsPlain and (FTakenCount = 0);
end;

function TZipArchive.IsPlain: Boolean;
begin
  Result := (FStream.PartCount = 1) and not FPrefixed and not SameText(ExtractFileExt(FFileName), '.001');
end;

procedure TZipArchive.MarkTaken;
begin
  if FStream.PartCount > 1 then
    Exit;
  for var Entry in ReadTaken(FFileName) do
  begin
    if (Entry.Position < 0) or (Entry.Position >= FItems.Count) then
      Continue;
    var Item := TZipItem(FItems[Entry.Position]);
    { else the list is of another archive }
    if Item.Taken or (Item.HeaderOffset <> Entry.Offset) or (Item.Crc <> Entry.Crc) then
      Continue;
    Item.Taken := True;
    Inc(FTakenCount);
  end;
  { the first item may be erased: that is no program in front }
  if FTakenCount > 0 then
    FPrefixed := False;
end;

function TZipArchive.LeftItems: TArchiveItems;
begin
  SetLength(Result, FItems.Count);
  var Count := 0;
  for var Item in FItems do
    if not TZipItem(Item).Taken then
    begin
      Result[Count] := Item;
      Inc(Count);
    end;
  SetLength(Result, Count);
end;

function TZipArchive.DataStop(AItem: TZipItem): Int64;
begin
  SeekToData(FStream, AItem);
  Result := FStream.Position + AItem.PackedSize;
end;

function TZipArchive.GetCanComment: Boolean;
begin
  Result := CanModify;
end;

{ the smallest encrypted file is taken out: the check bytes alone let 1 wrong password of 256 (ZipCrypto) through }
function TZipArchive.PasswordFits(const APassword: string): Boolean;
begin
  Result := True;
  var Smallest: TZipItem := nil;
  for var Item in FItems do
    { an empty file proves little: a wrong password passes the one check byte of the old encryption by chance }
    if Item.Encrypted and (Item.Kind = ikFile) and ((Smallest = nil) or ((Smallest.Size = 0) and (Item.Size <> 0)) or
      (((Item.Size <> 0) or (Smallest.Size = 0)) and (Item.PackedSize < Smallest.PackedSize))) then
      Smallest := TZipItem(Item);
  if Smallest = nil then
    Exit;

  var Trial := TJobState.Create;
  var Nothing := TNullStream.Create;
  try
    try
      SeekToData(FStream, Smallest);
      DecodeItem(FStream, Smallest, Smallest.PackedSize, Nothing, APassword, Trial);
    except
      on EPasswordProblem do
        Result := False;
      { damaged data, or an old-style password that passed its one check byte by chance }
      on EArchiveProblem do
        Result := Smallest.StoredMethod = MethodAes;
    end;
  finally
    Nothing.Free;
    Trial.Free;
  end;
end;

{ the parts of an item that can be read independently of each other; none: it has to be read from its start }
function PlanOf(AItem: TZipItem): TSegmentPlan;
begin
  Result := Default(TSegmentPlan);
  if AItem.Encrypted or not AItem.HasCrc or (AItem.Size < 2 * SegmentSize) then
    Exit;
  if AItem.DataMethod = MethodStore then
  begin
    if AItem.Size = AItem.PackedSize then
      Result := TSegmentPlan.ForStored(AItem.Size);
    Exit;
  end;
  if (AItem.DataMethod <> MethodDeflate) and ((AItem.DataMethod <> MethodZstd) or not HasZstd) then
    Exit;
  var Place := 0;
  while Place + 4 <= Length(AItem.Extra) do
  begin
    var Size := PWord(@AItem.Extra[Place + 2])^;
    if PWord(@AItem.Extra[Place])^ = ExtraSegments then
      Exit(TSegmentPlan.FromBytes(Copy(AItem.Extra, Place + 4, Size), AItem.DataMethod, AItem.Size, AItem.PackedSize));
    Inc(Place, 4 + Size);
  end;
end;

procedure TZipArchive.ExtractFrom(AStream: TStream; AItem: TZipItem; ASink: TExtractSink; AState: TJobState);
begin
  AState.Check;
  AState.Current := AItem.Path;
  if AItem.Taken and (AItem.Kind <> ikFolder) then
    raise EArchiveProblem.Create(Tr('원본을 지우면서 이미 꺼낸 파일입니다.'));
  var Target := ASink.Open(AItem);
  if Target = nil then
  begin
    { skipped, or a folder: its size counts as done }
    if AItem.Kind <> ikFolder then
      AState.Advance(Max(AItem.Size, 0));
    Exit;
  end;
  var Complete := False;
  try
    SeekToData(AStream, AItem);
    { the sizes are what the archive says: memory is taken by them }
    if (AItem.PackedSize < 0) or (AItem.PackedSize > AStream.Size - AStream.Position) then
      raise EArchiveProblem.Create(Tr('파일이 중간에 끝났습니다: ') + AItem.Path);
    var Plan := PlanOf(AItem);
    if Plan.Segments <> nil then
    begin
      { it takes all processors: one such file at a time }
      FWhole.Enter;
      try
        if DecodeSegments(FFileName, AStream.Position, Plan, Target, AState) <> AItem.Crc then
          raise EArchiveProblem.Create(Tr('CRC 가 다릅니다. 파일이 손상되었습니다.'));
      finally
        FWhole.Leave;
      end;
    end
    else
      DecodeItem(AStream, AItem, AItem.PackedSize, Target, FPassword, AState);
    AState.Check;
    Complete := True;
  finally
    ASink.Close(AItem, Target, Complete);
  end;
end;

procedure TZipArchive.Extract(const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState);
begin
  var Wanted := if AItems = nil then FItems.ToArray else AItems;
  NeedPassword(AState, Wanted);
  var Total: Int64 := 0;
  for var Item in Wanted do
    Inc(Total, Max(Item.Size, 0));
  AState.Start(Total, Length(Wanted));
  ExtractPart(Wanted, ASink, AState);
end;

procedure TZipArchive.ExtractPart(const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState);
begin
  ForEachItem(FFileName, AItems, 16, AState,
    procedure(ASource: TVolumeReader; AItem: TArchiveItem)
    begin
      ExtractFrom(ASource, TZipItem(AItem), ASink, AState);
    end);
end;

{ TItemNames }

constructor TItemNames.Create(AItems: TEnumerable<TArchiveItem>);
begin
  inherited Create;
  FGiven := TDictionary<string, TArchiveItem>.Create;
  FPaths := TDictionary<string, TArchiveItem>.Create;
  FMarkedGiven := TDictionary<string, Boolean>.Create;
  FMarkedPaths := TDictionary<string, Boolean>.Create;
  for var Item in AItems do
  begin
    FGiven.AddOrSetValue(Item.GivenPath.ToLower, Item);
    FPaths.AddOrSetValue(Item.Path.ToLower, Item);
  end;
end;

destructor TItemNames.Destroy;
begin
  FMarkedPaths.Free;
  FMarkedGiven.Free;
  FPaths.Free;
  FGiven.Free;
  inherited;
end;

function TItemNames.Find(const APath: string): TArchiveItem;
begin
  { TryGetValue clears what it is given when there is none }
  if not FGiven.TryGetValue(APath.ToLower, Result) and not FPaths.TryGetValue(ComposedName(APath).ToLower, Result) then
    Result := nil;
end;

function TItemNames.HasMark(const APath: string): Boolean;
begin
  Result := FMarkedGiven.ContainsKey(APath.ToLower) or FMarkedPaths.ContainsKey(ComposedName(APath).ToLower);
end;

procedure TItemNames.Mark(const APath: string);
begin
  var Key := APath.ToLower;
  if FGiven.ContainsKey(Key) then
    FMarkedGiven.AddOrSetValue(Key, True)
  else
    FMarkedPaths.AddOrSetValue(ComposedName(APath).ToLower, True);
end;

function TItemNames.IsMarked(AItem: TArchiveItem): Boolean;
begin
  Result := FMarkedGiven.ContainsKey(AItem.GivenPath.ToLower) or FMarkedPaths.ContainsKey(AItem.Path.ToLower);
end;

{ TZipOptions }

class function TZipOptions.Standard: TZipOptions;
begin
  Result.Level := 5;
  Result.Password := '';
  Result.Threads := Min(TThread.ProcessorCount, 64);
  Result.Utf8Names := True;
  Result.StoreCompressed := True;
end;

{ TZipWriter }

destructor TZipWriter.TEntry.Destroy;
begin
  Source.Free;
  Aes.Free;
  inherited;
end;

destructor TZipWriter.TZipBlock.Destroy;
begin
  Aes.Free;
  inherited;
end;

procedure TZipWriter.TZipBlock.AfterPack;
begin
  if Password = nil then
    Exit;
  Salt := TZipAes.RandomSalt(AesStrength256);
  Aes := TZipAes.Create(Password, Salt, AesStrength256);
end;

constructor TZipWriter.Create(AOutput: TVolumeWriter; const AOptions: TZipOptions);
begin
  inherited Create;
  FOutput := AOutput;
  FOptions := AOptions;
  FEntries := TObjectList<TEntry>.Create(True);
  FBlocks := TQueue<TZipBlock>.Create;
  if FOutput.Split then
  begin
    { the mark of a split archive }
    var Mark: Cardinal := DescriptorSignature;
    FOutput.Write(Mark, 4);
  end;
end;

destructor TZipWriter.Destroy;
begin
  FKeys.Free;
  { the pool first: its threads may still work on the blocks }
  FPool.Free;
  while FBlocks.Count > 0 do
    FBlocks.Dequeue.Free;
  FBlocks.Free;
  FEntries.Free;
  inherited;
end;

procedure TZipWriter.SetComment(const AText: string);
begin
  if TEncoding.UTF8.GetByteCount(AText) > $FFFF then
    raise EArchiveProblem.Create(Tr('압축 파일 설명이 너무 깁니다.'));
  FComment := AText;
end;

procedure TZipWriter.WriteStub(const AProgram: string);
begin
  var Source := TFileStream.Create(AProgram, fmOpenRead or fmShareDenyNone);
  try
    var Buffer: TBytes;
    SetLength(Buffer, BufferSize);
    while True do
    begin
      var Count := Source.Read(Buffer[0], Length(Buffer));
      if Count <= 0 then
        Break;
      FOutput.Write(Buffer[0], Count);
    end;
  finally
    Source.Free;
  end;
end;

{ the name as it is stored, and whether that is UTF-8 }
function EncodeName(const APath: string; AUtf8: Boolean; out AMarkUtf8: Boolean): TBytes;
begin
  AMarkUtf8 := False;
  Result := TEncoding.UTF8.GetBytes(APath);
  if IsAscii(Result) then
    Exit;
  if not AUtf8 then
  begin
    var Lost: BOOL := False;
    var Count := WideCharToMultiByte(LegacyPage, WC_NO_BEST_FIT_CHARS, PChar(APath), Length(APath), nil, 0, nil, @Lost);
    if (Count > 0) and not Lost then
    begin
      SetLength(Result, Count);
      WideCharToMultiByte(LegacyPage, WC_NO_BEST_FIT_CHARS, PChar(APath), Length(APath), @Result[0], Count, nil, nil);
      Exit;
    end;
  end;
  AMarkUtf8 := True;
end;

function TZipWriter.NewEntry(const ASource: TSourceEntry): TEntry;
begin
  Result := TEntry.Create;
  FEntries.Add(Result);
  var MarkUtf8 := False;
  Result.Name := EncodeName(ASource.ItemPath + (if ASource.Folder then '/' else ''), FOptions.Utf8Names, MarkUtf8);
  if Length(Result.Name) > $FFFF then
    raise EArchiveProblem.Create(Tr('파일 이름이 너무 깁니다: ') + ASource.ItemPath);
  if MarkUtf8 then
    Result.Flags := FlagUtf8;
  Result.MadeBy := 63;
  Result.SourcePath := ASource.FullPath;
  Result.ItemPath := ASource.ItemPath;
  Result.DosTime := TimeToDos(ASource.Modified);
  Result.UnixTime := ASource.UnixTime;
  Result.Attributes := ASource.Attributes and $FF;
  Result.Expected := ASource.Size;
  Result.Method := MethodStore;
  if not ASource.Folder and (ASource.Size > 0) and (FOptions.Level > 0) and
    not (FOptions.StoreCompressed and IsCompressedKind(ASource.FullPath)) then
    Result.Method := if FOptions.Zstandard then MethodZstd else MethodDeflate;
end;

{ nil when the time is none, or too late for the field }
function TimeExtra(AUnixTime: Int64): TBytes;
begin
  Result := nil;
  if (AUnixTime <= 0) or (AUnixTime > MaxInt) then
    Exit;
  SetLength(Result, 9);
  PWord(@Result[0])^ := ExtraTime;
  PWord(@Result[2])^ := 5;
  Result[4] := 1;
  PInteger(@Result[5])^ := AUnixTime;
end;

{ AMethod: how it is packed below the encryption }
function AesExtraOf(AMethod: Word): TBytes;
var
  Extra: TAesExtra;
begin
  Extra.Id := ExtraAes;
  Extra.Size := 7;
  Extra.Version := 2;
  Extra.Vendor := 'AE';
  Extra.Strength := AesStrength256;
  Extra.Method := AMethod;
  Result := BytesOf(Extra, SizeOf(Extra));
end;

procedure TZipWriter.WriteLocalHeader(AEntry: TEntry; ASizesKnown: Boolean);
var
  Header: TLocalHeader;
begin
  AEntry.StoredMethod := AEntry.Method;
  AEntry.Extra := nil;
  if AEntry.Aes <> nil then
  begin
    AEntry.StoredMethod := MethodAes;
    AEntry.Extra := AesExtraOf(AEntry.Method);
  end;
  AEntry.Extra := AEntry.Extra + TimeExtra(AEntry.UnixTime);
  if not ASizesKnown then
  begin
    AEntry.Zip64 := AEntry.Expected >= Zip64From;
    if FOutput.Split then
      AEntry.Flags := AEntry.Flags or FlagDescriptor;
  end;

  var Zip64Extra: TBytes := nil;
  if AEntry.Zip64 then
  begin
    SetLength(Zip64Extra, 20);
    PWord(@Zip64Extra[0])^ := ExtraZip64;
    PWord(@Zip64Extra[2])^ := 16;
    PInt64(@Zip64Extra[4])^ := AEntry.Size;
    PInt64(@Zip64Extra[12])^ := AEntry.PackedSize;
  end;
  FillChar(Header, SizeOf(Header), 0);
  Header.Signature := LocalSignature;
  Header.Version := if AEntry.Method = MethodZstd then 63 else if AEntry.Aes <> nil then 51 else if AEntry.Zip64 then 45 else 20;
  Header.Flags := AEntry.Flags;
  Header.Method := AEntry.StoredMethod;
  Header.DosTime := AEntry.DosTime;
  Header.NameSize := Length(AEntry.Name);
  Header.ExtraSize := Length(Zip64Extra) + Length(AEntry.Extra);
  if ASizesKnown then
  begin
    Header.Crc := AEntry.Crc;
    Header.PackedSize := if AEntry.Zip64 then $FFFFFFFF else AEntry.PackedSize;
    Header.Size := if AEntry.Zip64 then $FFFFFFFF else AEntry.Size;
  end;

  { the header stays in one volume }
  var Whole := BytesOf(Header, SizeOf(Header)) + AEntry.Name + Zip64Extra + AEntry.Extra;
  FOutput.Reserve(Length(Whole));
  AEntry.Disk := FOutput.Part;
  AEntry.DiskOffset := FOutput.PartPosition;
  AEntry.HeaderPosition := FOutput.Position;
  FOutput.Write(Whole[0], Length(Whole));
end;

procedure TZipWriter.PatchLocalHeader(AEntry: TEntry);
var
  Sizes: packed record
    Crc, PackedSize, Size: Cardinal;
  end;
  Long: packed record
    Size, PackedSize: Int64;
  end;
begin
  if not AEntry.Zip64 and ((AEntry.Size >= $FFFFFFFF) or (AEntry.PackedSize >= $FFFFFFFF)) then
    raise EArchiveProblem.Create(Tr('압축하는 동안 파일이 커졌습니다: ') + AEntry.SourcePath);
  Sizes.Crc := AEntry.Crc;
  Sizes.PackedSize := if AEntry.Zip64 then $FFFFFFFF else AEntry.PackedSize;
  Sizes.Size := if AEntry.Zip64 then $FFFFFFFF else AEntry.Size;
  { after the signature, version, flags, method and time }
  FOutput.Patch(AEntry.HeaderPosition + 14, Sizes, SizeOf(Sizes));
  if AEntry.Zip64 then
  begin
    Long.Size := AEntry.Size;
    Long.PackedSize := AEntry.PackedSize;
    FOutput.Patch(AEntry.HeaderPosition + SizeOf(TLocalHeader) + Length(AEntry.Name) + 4, Long, SizeOf(Long));
  end;
end;

procedure TZipWriter.WriteDescriptor(AEntry: TEntry);
begin
  var Whole: TBytes;
  SetLength(Whole, if AEntry.Zip64 then 24 else 16);
  PCardinal(@Whole[0])^ := DescriptorSignature;
  PCardinal(@Whole[4])^ := AEntry.Crc;
  if AEntry.Zip64 then
  begin
    PInt64(@Whole[8])^ := AEntry.PackedSize;
    PInt64(@Whole[16])^ := AEntry.Size;
  end
  else
  begin
    PCardinal(@Whole[8])^ := AEntry.PackedSize;
    PCardinal(@Whole[12])^ := AEntry.Size;
  end;
  FOutput.Reserve(Length(Whole));
  FOutput.Write(Whole[0], Length(Whole));
end;

procedure TZipWriter.WriteOldestBlock(AState: TJobState);
begin
  var Block := FBlocks.Peek;
  FPool.Finish(Block);
  FBlocks.Dequeue;
  try
    var Entry := TEntry(Block.Owner);
    var AesSize := 0;
    if Block.First then
    begin
      AState.Current := Entry.SourcePath;
      var Single := Block.Last;
      if Single and (Block.Codec <> bcStore) and (Block.OutputSize >= Block.InputSize) then
      begin
        { it did not get smaller }
        Entry.Method := MethodStore;
        Block.Output := Block.Input;
        Block.OutputSize := Block.InputSize;
      end;
      var Salt := Block.Salt;
      if Block.Aes <> nil then
      begin
        Entry.Aes := Block.Aes;
        Block.Aes := nil;
        Entry.Flags := Entry.Flags or FlagEncrypted;
        AesSize := Length(Salt) + 2 + AesCodeSize;
      end;
      if Single then
      begin
        Entry.Size := Block.InputSize;
        Entry.PackedSize := Block.OutputSize + AesSize;
        { AE-2 leaves the checksum out: it would tell about the contents }
        Entry.Crc := if Entry.Aes <> nil then 0 else Block.Crc;
      end;
      WriteLocalHeader(Entry, Single);
      if Entry.Aes <> nil then
      begin
        FOutput.Write(Salt[0], Length(Salt));
        var Verifier := Entry.Aes.Verifier;
        FOutput.Write(Verifier, 2);
        if not Single then
          Entry.PackedSize := AesSize;
      end;
    end;

    if Block.OutputSize > 0 then
    begin
      if Entry.Aes <> nil then
        Entry.Aes.Encrypt(@Block.Output[0], Block.OutputSize);
      FOutput.Write(Block.Output[0], Block.OutputSize);
    end;
    if not (Block.First and Block.Last) then
    begin
      Inc(Entry.Size, Block.InputSize);
      Inc(Entry.PackedSize, Block.OutputSize);
      if (Entry.SegmentBlocks > 0) and (Entry.Aes = nil) then
      begin
        if Entry.BlockCount mod Entry.SegmentBlocks = 0 then
          Entry.Segments := Entry.Segments + [0];
        Inc(Entry.Segments[High(Entry.Segments)], Block.OutputSize);
        Inc(Entry.BlockCount);
      end;
      if Entry.Aes = nil then
        Entry.Crc := CombineCrc(Entry.Crc, Block.Crc, Block.InputSize);
    end;

    if Block.Last then
    begin
      FreeAndNil(Entry.Source);
      if Entry.Aes <> nil then
      begin
        var Code := Entry.Aes.Code;
        FOutput.Write(Code[0], Length(Code));
        FreeAndNil(Entry.Aes);
      end;
      if not Block.First then
        if FOutput.Split then
          WriteDescriptor(Entry)
        else
          PatchLocalHeader(Entry);
      { known only now: in the directory, not in the header in front of the data }
      if (Length(Entry.Segments) > 1) and (Entry.Method <> MethodStore) then
      begin
        var Table := TSegmentPlan.ToBytes(Entry.SegmentBlocks *
          (if Entry.Method = MethodZstd then ZstdBlockSize else DeflateBlockSize), Entry.Segments);
        var Head: array[0..1] of Word;
        Head[0] := ExtraSegments;
        Head[1] := Length(Table);
        Entry.Extra := Entry.Extra + BytesOf(Head, SizeOf(Head)) + Table;
      end;
      AState.ItemDone;
    end;
    AState.Advance(Block.InputSize);
  finally
    Block.Free;
  end;
end;

function FilePaths(const ASources: TSourceEntries): TArray<string>;
begin
  SetLength(Result, Length(ASources));
  var Count := 0;
  for var Source in ASources do
    if not Source.Folder then
    begin
      Result[Count] := Source.FullPath;
      Inc(Count);
    end;
  SetLength(Result, Count);
end;

procedure TZipWriter.AddFiles(const ASources: TSourceEntries; AState: TJobState);
begin
  if FPool = nil then
    FPool := TCompressPool.Create(Max(FOptions.Threads, 1), Max(FOptions.Level, 1));
  var Room := if FOptions.Zstandard then FPool.ThreadCount + 4 else FPool.ThreadCount * 3 + 1;

  var Files := TReadAhead.Create(FilePaths(ASources));
  try
    for var Source in ASources do
    begin
      AState.Check;
      AddFile(Source, if Source.Folder then Default(TReadFile) else Files.Take, Room, AState);
    end;
  finally
    Files.Free;
  end;
  while FBlocks.Count > 0 do
    WriteOldestBlock(AState);
end;

procedure TZipWriter.AddFile(const ASource: TSourceEntry; const AContent: TReadFile; ARoom: Integer; AState: TJobState);
const
  DictionarySize = 32768;
begin
  if AContent.Failure <> '' then
  begin
    AState.AddProblem(ASource.FullPath + ': ' + AContent.Failure);
    AState.ItemDone;
    Exit;
  end;
  var Input := AContent.Stream;
  var Content := AContent.Data;
  try
    { what is not left to the workers is read before anything of it is written: a file that cannot be read is not in the
      archive at all }
    if (Input <> nil) and (Input.Size < 2 * (if FOptions.Zstandard then ZstdBlockSize else DeflateBlockSize)) then
    begin
      SetLength(Content, Input.Size);
      var Count := 0;
      try
        while Count < Length(Content) do
        begin
          var Part := ReadPart(Input, Content[Count], Length(Content) - Count);
          if Part = 0 then
            Break;
          Inc(Count, Part);
        end;
      except
        on Problem: ECompressReadError do
        begin
          AState.AddProblem(ASource.FullPath + ': ' + Problem.Message);
          AState.ItemDone;
          Exit;
        end;
      end;
      if Count < Length(Content) then
      begin
        AState.AddProblem(ASource.FullPath + Tr(': 압축하는 동안 파일이 작아졌습니다.'));
        SetLength(Content, Count);
      end;
      FreeAndNil(Input);
    end;
    var Entry := NewEntry(ASource);
    var First := True;
    var Finished := False;
    var Dictionary: TBytes := nil;
    var Password: TBytes := nil;
    if FOptions.Password <> '' then
      Password := StoredPassword(FOptions.Password);
    var BlockIndex := 0;
    var BlockSize := if Entry.Method = MethodZstd then ZstdBlockSize else DeflateBlockSize;
    { the workers read it, each its own blocks }
    var Large := Input <> nil;
    var Total := if Large then Input.Size else Int64(Length(Content));
    var Offset: Int64 := 0;
    if Large then
    begin
      Entry.Source := Input;
      Input := nil;
    end;
    if Large and (FOptions.Password = '') then
      Entry.SegmentBlocks := TSegmentPlan.SizeFor(Total) div BlockSize;
    while not Finished do
    begin
      var Block := TZipBlock.Create;
      FBlocks.Enqueue(Block);
      Block.Owner := Entry;
      Block.First := First;
      Block.Codec := if Entry.Method = MethodDeflate then bcDeflate else if Entry.Method = MethodZstd then bcZstd
        else bcStore;
      Block.Dictionary := Dictionary;
      if Large then
      begin
        Block.SourcePath := ASource.FullPath;
        Block.Offset := Offset;
        Block.InputSize := Min(BlockSize, Total - Offset);
        if (Block.Codec = bcDeflate) and not First and
          ((Entry.SegmentBlocks = 0) or (BlockIndex mod Entry.SegmentBlocks <> 0)) then
          Block.DictionarySize := DictionarySize;
        Inc(Offset, Block.InputSize);
        Finished := Offset >= Total;
      end
      else
      begin
        Block.Input := if Total <= BlockSize then Content else Copy(Content, Offset, BlockSize);
        Block.InputSize := Length(Block.Input);
        Inc(Offset, Block.InputSize);
        Finished := Offset >= Total;
      end;
      Block.Last := Finished;
      if (Block.InputSize = 0) and First then
        Block.Codec := bcStore;
      if First and (Block.InputSize > 0) then
        Block.Password := Password;
      Inc(BlockIndex);
      Dictionary := nil;
      { a segment starts without what came before it, so that it can be read alone }
      if not Large and not Finished and (Block.Codec = bcDeflate) and
        ((Entry.SegmentBlocks = 0) or (BlockIndex mod Entry.SegmentBlocks <> 0)) then
        Dictionary := Copy(Block.Input, Block.InputSize - DictionarySize, DictionarySize);
      First := False;
      FPool.Submit(Block);
      if FBlocks.Count >= ARoom then
        WriteOldestBlock(AState);
    end;
  finally
    Input.Free;
  end;
end;

{ AExtra without the field AId }
function WithoutExtra(const AExtra: TBytes; AId: Word): TBytes;
begin
  Result := nil;
  var Place := 0;
  while Place + 4 <= Length(AExtra) do
  begin
    var Size := 4 + PWord(@AExtra[Place + 2])^;
    if PWord(@AExtra[Place])^ <> AId then
      Result := Result + Copy(AExtra, Place, Size);
    Inc(Place, Size);
  end;
end;

procedure TZipWriter.CopyItem(ASource: TStream; AItem: TZipItem; const ANewPath: string; AState: TJobState;
  AComments: TDictionary<TArchiveItem, string>);
begin
  AState.Current := AItem.Path;
  var Entry := TEntry.Create;
  FEntries.Add(Entry);
  Entry.Name := AItem.RawName;
  Entry.Flags := AItem.Flags;
  var Extra := AItem.Extra;
  if ANewPath <> '' then
  begin
    var MarkUtf8 := False;
    Entry.Name := EncodeName(ANewPath + (if AItem.Kind = ikFolder then '/' else ''), FOptions.Utf8Names, MarkUtf8);
    Entry.Flags := (Entry.Flags and not FlagUtf8) or (if MarkUtf8 then FlagUtf8 else 0);
    { the other name in Unicode is the old one }
    Extra := WithoutExtra(Extra, ExtraUnicodePath);
  end;
  Entry.Comment := AItem.RawComment;
  var NewComment := '';
  if (AComments <> nil) and AComments.TryGetValue(AItem, NewComment) then
  begin
    Entry.Comment := TEncoding.UTF8.GetBytes(NewComment);
    Extra := WithoutExtra(Extra, ExtraUnicodeComment);
    { one flag says for both the name and the comment that they are UTF-8 }
    if not IsAscii(Entry.Comment) and (Entry.Flags and FlagUtf8 = 0) then
    begin
      if not IsAscii(Entry.Name) then
      begin
        var MarkUtf8 := False;
        Entry.Name := EncodeName((if ANewPath <> '' then ANewPath else AItem.Path) +
          (if AItem.Kind = ikFolder then '/' else ''), True, MarkUtf8);
        Extra := WithoutExtra(Extra, ExtraUnicodePath);
      end;
      Entry.Flags := Entry.Flags or FlagUtf8;
    end;
  end;
  var Locks := NeedsLock(AItem);
  var Relocks := Locks or FRelocks and AItem.Encrypted;
  { ZipCrypto checks the password against the time when this flag is set: it stays then, with its descriptor }
  var Descriptor := (Entry.Flags and FlagDescriptor <> 0) and (Entry.Flags and FlagEncrypted <> 0) and
    (AItem.StoredMethod <> MethodAes) and not Relocks;
  if not Descriptor then
    Entry.Flags := Entry.Flags and not FlagDescriptor;
  Entry.Method := AItem.DataMethod;
  Entry.StoredMethod := AItem.StoredMethod;
  Entry.MadeBy := AItem.MadeBy;
  Entry.DosTime := AItem.DosTime;
  Entry.Crc := AItem.Crc;
  Entry.Size := AItem.Size;
  Entry.PackedSize := AItem.PackedSize;
  Entry.Attributes := AItem.StoredAttributes;
  if Relocks then
  begin
    if AItem.StoredMethod = MethodAes then
      Dec(Entry.PackedSize, TZipAes.SaltSize(AItem.AesStrength) + 2 + AesCodeSize)
    else if AItem.Encrypted then
      Dec(Entry.PackedSize, CryptoHeaderSize);
    if Entry.PackedSize < 0 then
      raise EArchiveProblem.Create(Tr('데이터가 손상되었습니다.'));
    Entry.Flags := Entry.Flags and not (FlagEncrypted or FlagStrong);
    Entry.StoredMethod := Entry.Method;
    Extra := WithoutExtra(Extra, ExtraAes);
    if Locks then
    begin
      Inc(Entry.PackedSize, TZipAes.SaltSize(AesStrength256) + 2 + AesCodeSize);
      Entry.Flags := Entry.Flags or FlagEncrypted;
      Entry.StoredMethod := MethodAes;
      { AE-2: the code is enough, and the checksum would tell something about the file }
      Entry.Crc := 0;
      Extra := AesExtraOf(Entry.Method) + Extra;
    end;
  end;
  Entry.Zip64 := (Entry.Size >= $FFFFFFFF) or (Entry.PackedSize >= $FFFFFFFF);

  var Header: TLocalHeader;
  FillChar(Header, SizeOf(Header), 0);
  Header.Signature := LocalSignature;
  Header.Version := if Entry.Method = MethodZstd then 63 else if Entry.StoredMethod = MethodAes then 51 else if Entry.Zip64 then 45 else 20;
  Header.Flags := Entry.Flags;
  Header.Method := Entry.StoredMethod;
  Header.DosTime := Entry.DosTime;
  Header.Crc := Entry.Crc;
  Header.PackedSize := if Entry.Zip64 then $FFFFFFFF else Entry.PackedSize;
  Header.Size := if Entry.Zip64 then $FFFFFFFF else Entry.Size;
  Header.NameSize := Length(Entry.Name);
  var LocalExtra := Extra;
  if Entry.Zip64 then
  begin
    var Zip64Extra: TBytes;
    SetLength(Zip64Extra, 20);
    PWord(@Zip64Extra[0])^ := ExtraZip64;
    PWord(@Zip64Extra[2])^ := 16;
    PInt64(@Zip64Extra[4])^ := Entry.Size;
    PInt64(@Zip64Extra[12])^ := Entry.PackedSize;
    LocalExtra := Zip64Extra + LocalExtra;
  end;
  Header.ExtraSize := Length(LocalExtra);
  Entry.Extra := Extra;

  SeekToData(ASource, AItem);
  var Whole := BytesOf(Header, SizeOf(Header)) + Entry.Name + LocalExtra;
  FOutput.Reserve(Length(Whole));
  Entry.Disk := FOutput.Part;
  Entry.DiskOffset := FOutput.PartPosition;
  FOutput.Write(Whole[0], Length(Whole));
  if Relocks then
  begin
    CopyRelocked(ASource, AItem, AState);
    Exit;
  end;
  var Buffer: TBytes;
  var Left := Entry.PackedSize;
  SetLength(Buffer, EnsureRange(Left, 1, BufferSize * 4));
  while Left > 0 do
  begin
    var Count := ASource.Read(Buffer[0], Min(Left, Length(Buffer)));
    if Count <= 0 then
      raise EArchiveProblem.Create(Tr('파일이 중간에 끝났습니다: ') + AItem.Path);
    FOutput.Write(Buffer[0], Count);
    Dec(Left, Count);
    AState.Advance(Count);
  end;
  if Descriptor then
    WriteDescriptor(Entry);
end;

procedure TZipWriter.Relock(const AOldPassword: string);
begin
  FRelocks := True;
  FOldPassword := AOldPassword;
  FKeys := TObjectDictionary<TArchiveItem, TRelockKeys>.Create([doOwnsValues]);
end;

destructor TZipWriter.TRelockKeys.Destroy;
begin
  Old.Free;
  New.Free;
  inherited;
end;

function TZipWriter.NeedsLock(AItem: TZipItem): Boolean;
begin
  { an empty file is not encrypted, as in a new archive }
  Result := FRelocks and (FOptions.Password <> '') and (AItem.Size > 0) and (AItem.Kind <> ikFolder);
end;

procedure TZipWriter.PrepareKeys(ASource: TStream; const AItems: TArchiveItems);
begin
  FKeys.Clear;
  var Items := AItems;
  for var Item in Items do
  begin
    var Keys := TRelockKeys.Create;
    FKeys.Add(Item, Keys);
    if NeedsLock(TZipItem(Item)) then
      Keys.NewSalt := TZipAes.RandomSalt(AesStrength256);
    if TZipItem(Item).StoredMethod <> MethodAes then
      Continue;
    SeekToData(ASource, TZipItem(Item));
    SetLength(Keys.OldSalt, TZipAes.SaltSize(TZipItem(Item).AesStrength));
    ASource.ReadBuffer(Keys.OldSalt[0], Length(Keys.OldSalt));
    ASource.ReadBuffer(Keys.OldVerifier, SizeOf(Keys.OldVerifier));
  end;
  ForEachIndex(Length(Items), FOptions.Threads,
    procedure(AIndex: Integer)
    begin
      var Keys := FKeys[Items[AIndex]];
      if Keys.OldSalt <> nil then
        Keys.Old := OpenAes(FOldPassword, Keys.OldSalt, TZipItem(Items[AIndex]).AesStrength, Keys.OldVerifier);
      if Keys.NewSalt <> nil then
        Keys.New := TZipAes.Create(StoredPassword(FOptions.Password), Keys.NewSalt, AesStrength256);
    end);
end;

procedure TZipWriter.CopyRelocked(ASource: TStream; AItem: TZipItem; AState: TJobState);
begin
  var Keys := FKeys[AItem];
  var OldAes := Keys.Old;
  var NewAes := Keys.New;
  var Crypto: TZipCrypto := nil;
  try
    var Left := AItem.PackedSize;
    if OldAes <> nil then
    begin
      ASource.Position := ASource.Position + Length(Keys.OldSalt) + SizeOf(Keys.OldVerifier);
      Dec(Left, Length(Keys.OldSalt) + SizeOf(Keys.OldVerifier) + AesCodeSize);
    end
    else
      Dec(Left, OpenCipher(ASource, AItem, FOldPassword, Left, OldAes, Crypto));
    if NewAes <> nil then
    begin
      var Verifier := NewAes.Verifier;
      FOutput.Write(Keys.NewSalt[0], Length(Keys.NewSalt));
      FOutput.Write(Verifier, SizeOf(Verifier));
    end;
    var Buffer: TBytes;
    SetLength(Buffer, EnsureRange(Left, 1, BufferSize * 4));
    while Left > 0 do
    begin
      var Count := ASource.Read(Buffer[0], Min(Left, Length(Buffer)));
      if Count <= 0 then
        raise EArchiveProblem.Create(Tr('파일이 중간에 끝났습니다: ') + AItem.Path);
      if OldAes <> nil then
        OldAes.Decrypt(@Buffer[0], Count)
      else if Crypto <> nil then
        Crypto.Decrypt(@Buffer[0], Count);
      if NewAes <> nil then
        NewAes.Encrypt(@Buffer[0], Count);
      FOutput.Write(Buffer[0], Count);
      Dec(Left, Count);
      AState.Advance(Count);
    end;
    if OldAes <> nil then
      CheckCode(ASource, OldAes);
    if NewAes <> nil then
    begin
      var Code := NewAes.Code;
      FOutput.Write(Code[0], AesCodeSize);
    end;
  finally
    Crypto.Free;
    FKeys.Remove(AItem);
  end;
end;

procedure TZipWriter.KeepItem(AItem: TZipItem);
begin
  var Entry := TEntry.Create;
  FEntries.Add(Entry);
  Entry.Name := AItem.RawName;
  Entry.Flags := AItem.Flags;
  Entry.Method := AItem.DataMethod;
  Entry.StoredMethod := AItem.StoredMethod;
  Entry.MadeBy := AItem.MadeBy;
  Entry.DosTime := AItem.DosTime;
  Entry.Crc := AItem.Crc;
  Entry.Size := AItem.Size;
  Entry.PackedSize := AItem.PackedSize;
  Entry.Attributes := AItem.StoredAttributes;
  Entry.Extra := AItem.Extra;
  Entry.Comment := AItem.RawComment;
  Entry.DiskOffset := AItem.HeaderOffset;
end;

procedure TZipWriter.KeepItemAt(AItem: TZipItem; const ASource: TSourceEntry);
begin
  KeepItem(AItem);
  var Entry := FEntries[FEntries.Count - 1];
  Entry.DosTime := TimeToDos(ASource.Modified);
  Entry.UnixTime := ASource.UnixTime;
  Entry.Extra := TimeExtra(Entry.UnixTime);
  var Place := 0;
  while Place + 4 <= Length(AItem.Extra) do
  begin
    var Size := 4 + PWord(@AItem.Extra[Place + 2])^;
    var Id := PWord(@AItem.Extra[Place])^;
    if (Id <> ExtraTime) and (Id <> ExtraNtfs) then
      Entry.Extra := Entry.Extra + Copy(AItem.Extra, Place, Size);
    Inc(Place, Size);
  end;
end;

function TZipWriter.WrittenPaths: TArray<string>;
begin
  var Paths := TStringList.Create;
  try
    for var Entry in FEntries do
      if Entry.ItemPath <> '' then
        Paths.Add(Entry.ItemPath);
    Result := Paths.ToStringArray;
  finally
    Paths.Free;
  end;
end;

procedure TZipWriter.Finish;
var
  Last: TEndRecord;
  Last64: TEnd64Record;
  Locator: TLocator64;
begin
  var DirectoryDisk := -1;
  var DirectoryOffset: Int64 := 0;
  var DirectoryStart: Int64 := 0;
  var OnDisk := 0;
  var OnDiskPart := -1;
  for var Entry in FEntries do
  begin
    var Header: TCentralHeader;
    FillChar(Header, SizeOf(Header), 0);
    var Long: TBytes := nil;
    if Entry.Size >= $FFFFFFFF then
      Long := Long + BytesOf(Entry.Size, 8);
    if Entry.PackedSize >= $FFFFFFFF then
      Long := Long + BytesOf(Entry.PackedSize, 8);
    if Entry.DiskOffset >= $FFFFFFFF then
      Long := Long + BytesOf(Entry.DiskOffset, 8);
    if Long <> nil then
    begin
      var Head: array[0..1] of Word;
      Head[0] := ExtraZip64;
      Head[1] := Length(Long);
      Long := BytesOf(Head, 4) + Long;
    end;
    Header.Signature := CentralSignature;
    Header.MadeBy := Entry.MadeBy;
    Header.Version := if Entry.Method = MethodZstd then 63 else if Entry.StoredMethod = MethodAes then 51 else if Long <> nil then 45 else 20;
    Header.Flags := Entry.Flags;
    Header.Method := Entry.StoredMethod;
    Header.DosTime := Entry.DosTime;
    Header.Crc := Entry.Crc;
    Header.PackedSize := Min(Entry.PackedSize, Int64($FFFFFFFF));
    Header.Size := Min(Entry.Size, Int64($FFFFFFFF));
    Header.NameSize := Length(Entry.Name);
    Header.ExtraSize := Length(Long) + Length(Entry.Extra);
    Header.CommentSize := Length(Entry.Comment);
    Header.Disk := Entry.Disk;
    Header.Attributes := Entry.Attributes;
    Header.Offset := Min(Entry.DiskOffset, Int64($FFFFFFFF));
    var Whole := BytesOf(Header, SizeOf(Header)) + Entry.Name + Long + Entry.Extra + Entry.Comment;
    FOutput.Reserve(Length(Whole));
    if DirectoryDisk < 0 then
    begin
      DirectoryDisk := FOutput.Part;
      DirectoryOffset := FOutput.PartPosition;
      DirectoryStart := FOutput.Position;
    end;
    if OnDiskPart <> FOutput.Part then
    begin
      OnDiskPart := FOutput.Part;
      OnDisk := 0;
    end;
    Inc(OnDisk);
    FOutput.Write(Whole[0], Length(Whole));
  end;
  if DirectoryDisk < 0 then
  begin
    DirectoryDisk := FOutput.Part;
    DirectoryOffset := FOutput.PartPosition;
    DirectoryStart := FOutput.Position;
  end;

  var DirectorySize := FOutput.Position - DirectoryStart;
  var RawComment := TEncoding.UTF8.GetBytes(FComment);
  { the end records go together into the last volume }
  FOutput.Reserve(SizeOf(Last64) + SizeOf(Locator) + SizeOf(Last) + Length(RawComment));
  if OnDiskPart <> FOutput.Part then
    OnDisk := 0;
  if (FEntries.Count >= $FFFF) or (DirectorySize >= $FFFFFFFF) or (DirectoryOffset >= $FFFFFFFF) then
  begin
    FillChar(Last64, SizeOf(Last64), 0);
    Last64.Signature := End64Signature;
    Last64.RecordSize := SizeOf(Last64) - 12;
    Last64.MadeBy := 63;
    Last64.Version := 45;
    Last64.Disk := FOutput.Part;
    Last64.DirectoryDisk := DirectoryDisk;
    Last64.DiskCount := OnDisk;
    Last64.Count := FEntries.Count;
    Last64.DirectorySize := DirectorySize;
    Last64.DirectoryOffset := DirectoryOffset;
    Locator.Signature := Locator64Signature;
    Locator.Disk := FOutput.Part;
    Locator.Offset := FOutput.PartPosition;
    Locator.DiskCount := FOutput.Part + 1;
    FOutput.Write(Last64, SizeOf(Last64));
    FOutput.Write(Locator, SizeOf(Locator));
  end;
  Last.Signature := EndSignature;
  Last.Disk := FOutput.Part;
  Last.DirectoryDisk := DirectoryDisk;
  Last.DiskCount := Min(OnDisk, $FFFF);
  Last.Count := Min(FEntries.Count, $FFFF);
  Last.DirectorySize := Min(DirectorySize, Int64($FFFFFFFF));
  Last.DirectoryOffset := Min(DirectoryOffset, Int64($FFFFFFFF));
  Last.CommentSize := Length(RawComment);
  FOutput.Write(Last, SizeOf(Last));
  if RawComment <> nil then
    FOutput.Write(RawComment[0], Length(RawComment));
end;

{ changes }

procedure ModifyZip(AArchive: TZipArchive; const AChanges: TArchiveChanges; const AOptions: TZipOptions; AState: TJobState);
begin
  var Original := AArchive.FileName;
  var Temporary := Original + TemporaryExtension;
  var Output: TVolumeWriter := nil;
  var Writer: TZipWriter := nil;
  try
    try
      if not AArchive.CanModify then
        raise EArchiveProblem.Create(Tr('이 압축 파일은 수정할 수 없습니다. 분할되지 않은 ZIP과 7Z 파일만 수정할 수 있습니다.'));
      if AChanges.ItemComments <> nil then
        for var Text in AChanges.ItemComments.Values do
          if TEncoding.UTF8.GetByteCount(Text) > $FFFF then
            raise EArchiveProblem.Create(Tr('파일 설명이 너무 깁니다.'));
      var Gone := TDictionary<TArchiveItem, Boolean>.Create;
      var Replaced := TDictionary<TArchiveItem, Boolean>.Create;
      try
        for var Item in AChanges.Delete do
          Gone.AddOrSetValue(Item, True);
        { a file that is added takes the place of the one with its name }
        var Added := TItemNames.Create(AArchive.Items);
        try
          for var Source in AChanges.Add do
            Added.Mark(Source.ItemPath);
          for var Item in AArchive.Items do
            if Added.IsMarked(Item) and Gone.TryAdd(Item, True) then
              Replaced.Add(Item, True);
        finally
          Added.Free;
        end;

        var Total: Int64 := 0;
        for var Item in AArchive.Items do
          if not Gone.ContainsKey(Item) then
            Inc(Total, Item.PackedSize);
        for var Source in AChanges.Add do
          Inc(Total, Source.Size);
        if AChanges.SetPassword then
          AArchive.NeedPassword(AState, nil);
        AState.Start(Total, AArchive.Items.Count - Gone.Count + Length(AChanges.Add));

        Output := TVolumeWriter.Create(Temporary, 0, vsZip);
        var Options := AOptions;
        if AChanges.SetPassword then
          Options.Password := AChanges.NewPassword;
        Writer := TZipWriter.Create(Output, Options);
        if AChanges.SetPassword then
          Writer.Relock(AArchive.Password);
        var AllItems := AArchive.Items.ToArray;
        var Place := 0;
        for var Item in AllItems do
        begin
          if AChanges.SetPassword and (Place mod TZipWriter.KeyCount = 0) then
            Writer.PrepareKeys(AArchive.Stream, Copy(AllItems, Place, TZipWriter.KeyCount));
          Inc(Place);
          if Gone.ContainsKey(Item) then
            Continue;
          var NewPath := '';
          if AChanges.Rename <> nil then
            if not AChanges.Rename.TryGetValue(Item, NewPath) then
              NewPath := '';
          Writer.CopyItem(AArchive.Stream, TZipItem(Item), NewPath, AState, AChanges.ItemComments);
          AState.ItemDone;
        end;
        Writer.AddFiles(AChanges.Add, AState);
        { a file that could not be read leaves what the archive has of it }
        var Written := TItemNames.Create(AArchive.Items);
        try
          for var Path in Writer.WrittenPaths do
            Written.Mark(Path);
          for var Item in AArchive.Items do
            if Replaced.ContainsKey(Item) and not Written.IsMarked(Item) then
              Writer.CopyItem(AArchive.Stream, TZipItem(Item), '', AState);
        finally
          Written.Free;
        end;
        Writer.Comment := if AChanges.SetComment then AChanges.Comment else AArchive.Comment;
        Writer.Finish;
      finally
        Replaced.Free;
        Gone.Free;
      end;
      Output.Finish;
    except
      FreeAndNil(Writer);
      if Output <> nil then
        Output.Discard;
      raise;
    end;
  finally
    Writer.Free;
    Output.Free;
    AArchive.Free;
  end;

  ReplaceArchive(Temporary, Original, AChanges.Check);
end;

{ the next local header from AFrom on, -1: none }
function FindHeader(AStream: TStream; AFrom: Int64): Int64;
begin
  { mostly the next one is right there }
  var Signature: Cardinal := 0;
  AStream.Position := AFrom;
  if (AStream.Read(Signature, SizeOf(Signature)) = SizeOf(Signature)) and (Signature = LocalSignature) then
    Exit(AFrom);
  var Buffer: TBytes;
  SetLength(Buffer, BufferSize);
  while True do
  begin
    AStream.Position := AFrom;
    var Count := AStream.Read(Buffer[0], Length(Buffer));
    if Count < 4 then
      Exit(-1);
    for var I := 0 to Count - 4 do
      if (Buffer[I] = $50) and (PCardinal(@Buffer[I])^ = LocalSignature) then
        Exit(AFrom + I);
    Inc(AFrom, Count - 3);
  end;
end;

function RepairZip(const ADamaged, ARepaired: string; AState: TJobState): Integer;
begin
  Result := 0;
  if MatchText(ExpandFileName(ARepaired), TVolumes.PartsOf(ExpandFileName(ADamaged))) then
    raise EArchiveProblem.Create(Tr('복구된 파일은 다른 이름으로 저장해야 합니다.'));
  { what has the name now stays when nothing can be repaired }
  var Temporary := ARepaired + TemporaryExtension;
  var Source := TVolumeReader.Create(ADamaged);
  var Output: TVolumeWriter := nil;
  var Writer: TZipWriter := nil;
  var Nothing := TNullStream.Create;
  var Trial := TJobState.Create;
  var Item: TZipItem := nil;
  try
    try
      Output := TVolumeWriter.Create(Temporary, 0, vsZip);
      Writer := TZipWriter.Create(Output, TZipOptions.Standard);
      AState.Start(Source.Size);
      var Seen: Int64 := 0;
      var Place := FindHeader(Source, 0);
      while Place >= 0 do
      begin
        AState.Advance(Place - Seen);
        Seen := Place;
        var Header: TLocalHeader;
        Source.Position := Place;
        if Source.Read(Header, SizeOf(Header)) < SizeOf(Header) then
          Break;
        FreeAndNil(Item);
        Item := TZipItem.Create;
        Item.HeaderOffset := Place;
        Item.MadeBy := 20;
        Item.Flags := Header.Flags;
        Item.StoredMethod := Header.Method;
        Item.DataMethod := Header.Method;
        Item.DosTime := Header.DosTime;
        Item.Crc := Header.Crc;
        Item.Size := Header.Size;
        Item.PackedSize := Header.PackedSize;
        SetLength(Item.RawName, Header.NameSize);
        var Extra: TBytes;
        SetLength(Extra, Header.ExtraSize);
        var Next := Place + 4;
        if (Header.NameSize > 0) and (Source.Read(Item.RawName[0], Header.NameSize) = Header.NameSize) and
          ((Header.ExtraSize = 0) or (Source.Read(Extra[0], Header.ExtraSize) = Header.ExtraSize)) then
        begin
          var UnicodeName: string;
          ApplyExtra(Item, Extra, Header.Size = $FFFFFFFF, Header.PackedSize = $FFFFFFFF, nil, False, nil, False,
            UnicodeName);
          Item.Path := DecodeFreeText(Item.RawName);
          if Item.Path.EndsWith('/') then
            Item.Kind := ikFolder;
          Item.Encrypted := Item.Flags and FlagEncrypted <> 0;
          AState.Current := Item.Path;
          var Data := Source.Position;
          var Known := (Item.Flags and FlagDescriptor = 0) or (Item.PackedSize > 0);
          Item.HasCrc := Known;
          if not Known then
            Item.Size := -1;
          try
            if Item.Encrypted then
            begin
              { without the password only its frame can be checked: what comes after it must be a record }
              Item.HasCrc := False;
              var After: Word := 0;
              Source.Position := Data + Item.PackedSize;
              if not Known or (Source.Read(After, 2) <> 2) or (After <> $4B50) then
                raise EArchiveProblem.Create(Tr('손상되었거나 확인할 수 없는 암호화된 파일입니다.'));
            end
            else
              DecodeItem(Source, Item, if Known then Item.PackedSize else -1, Nothing, '', Trial);
            AState.Check;
            Item.HasCrc := True;
            Writer.CopyItem(Source, Item, '', Trial);
            Inc(Result);
            Next := Data + Item.PackedSize;
          except
            on Problem: EArchiveProblem do
              AState.AddProblem(Item.Path + ': ' + Problem.Message);
            on Problem: EStreamError do
              AState.AddProblem(Item.Path + ': ' + Problem.Message);
          end;
        end;
        Place := FindHeader(Source, Next);
      end;
      if Result = 0 then
        raise EArchiveProblem.Create(Tr('복구할 수 있는 파일이 없습니다.'));
      Writer.Finish;
      Output.Finish;
      AState.Advance(Source.Size - Seen);
    except
      if Output <> nil then
        Output.Discard;
      raise;
    end;
  finally
    Item.Free;
    Trial.Free;
    Nothing.Free;
    Writer.Free;
    Output.Free;
    Source.Free;
  end;
  if not MoveFileEx(PChar(LongPath(Temporary)), PChar(LongPath(ARepaired)), MOVEFILE_REPLACE_EXISTING) then
  begin
    var Reason := SysErrorMessage(GetLastError);
    System.SysUtils.DeleteFile(LongPath(Temporary));
    raise EArchiveProblem.Create(Tr('파일을 만들 수 없습니다: ') + ARepaired + ' ' + Reason);
  end;
end;

end.
