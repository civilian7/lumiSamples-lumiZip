unit LumiZip.Blocks;

{ Disks and what is in them, as bytes at places: the images of disks give them (LumiZip.DiskImages), the file systems
  (LumiZip.FileSystems) read them. And what Windows packs its files with, in chunks that are unpacked one by one: XPRESS and
  LZMS (Windows' own Compression API does these), LZX (here) and LZNT1 (ntdll). }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  LumiZip.Types,
  LumiZip.Decoders;
{$ENDREGION}

type
  { several threads never share one }
  TBlockSource = class abstract
  protected
    function GetSize: Int64; virtual; abstract;
    { within the size: ReadAt has seen to it }
    procedure DoRead(APosition: Int64; ABuffer: PByte; ACount: Integer); virtual; abstract;
  public
    { raises when that is behind the end }
    procedure ReadAt(APosition: Int64; ABuffer: PByte; ACount: Integer);
    function BytesAt(APosition: Int64; ACount: Integer): TBytes;
    { all zeros when there are not that many }
    function BytesOrZeros(APosition: Int64; ACount: Integer): TBytes;
    property Size: Int64 read GetSize;
  end;

  { a file, all its parts }
  TFileBlocks = class(TBlockSource)
  private
    FFile: TObject;
  protected
    function GetSize: Int64; override;
    procedure DoRead(APosition: Int64; ABuffer: PByte; ACount: Integer); override;
  public
    constructor Create(const AFileName: string);
    destructor Destroy; override;
  end;

  { a piece of another one, which stays its owner's. What a partition should have behind the end of the disk is zeros }
  TPartBlocks = class(TBlockSource)
  private
    FWhole: TBlockSource;
    FStart: Int64;
    FSize: Int64;
  protected
    function GetSize: Int64; override;
    procedure DoRead(APosition: Int64; ABuffer: PByte; ACount: Integer); override;
  public
    constructor Create(AWhole: TBlockSource; AStart, ASize: Int64);
  end;

  { Position -1: never written, so zeros }
  TExtent = record
    Position: Int64;
    Size: Int64;
  end;

  TExtents = TArray<TExtent>;

  { a file as a list of places }
  TExtentSource = class(TByteSource)
  private
    FBlocks: TBlockSource;
    FExtents: TExtents;
    FIndex: Integer;
    FDone: Int64;
    FLeft: Int64;
  public
    { ASize: what the file has; the last place may have more }
    constructor Create(ABlocks: TBlockSource; const AExtents: TExtents; ASize: Int64);
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
  end;

  { the same as a disk of its own }
  TExtentBlocks = class(TBlockSource)
  private
    FBlocks: TBlockSource;
    FExtents: TExtents;
    FStarts: TArray<Int64>;
    FSize: Int64;
  protected
    function GetSize: Int64; override;
    procedure DoRead(APosition: Int64; ABuffer: PByte; ACount: Integer); override;
  public
    constructor Create(ABlocks: TBlockSource; const AExtents: TExtents; ASize: Int64);
  end;

  TMemorySource = class(TByteSource)
  private
    FData: TBytes;
    FPlace: Integer;
  public
    constructor Create(const AData: TBytes);
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
  end;

  TPacking = (pkNone, pkXpress, pkLzx, pkLzms);

  { unpacks chunks, each on its own }
  TChunkUnpacker = class
  private
    FPacking: TPacking;
    FHandle: THandle;
    FLzx: TObject;
  public
    { AChunkSize: of the unpacked ones, a power of 2 }
    constructor Create(APacking: TPacking; AChunkSize: Integer);
    destructor Destroy; override;
    procedure Unpack(ASource: PByte; ASourceSize: Integer; ATarget: PByte; ATargetSize: Integer);
  end;

  { a file in chunks as WIM and compact.exe have it: a list of where each chunk but the first begins, then the chunks }
  TChunkedSource = class(TByteSource)
  private
    FBlocks: TBlockSource;
    FStart: Int64;
    FSize: Int64;
    FChunkSize: Integer;
    { from FStart, one more than there are chunks }
    FPlaces: TArray<Int64>;
    FUnpacker: TChunkUnpacker;
    FChunk: TBytes;
    FPacked: TBytes;
    FNext: Integer;
    FTaken: Integer;
    FFilled: Integer;
  public
    { APackedSize: all of it with the list; ASize: unpacked }
    constructor Create(ABlocks: TBlockSource; AStart, APackedSize, ASize: Int64; APacking: TPacking; AChunkSize: Integer);
    destructor Destroy; override;
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
  end;

{ NTFS's own; at most ATargetSize bytes, the rest zeros }
procedure UnpackLznt1(ASource: PByte; ASourceSize: Integer; ATarget: PByte; ATargetSize: Integer);

function ImageDamaged: EArchiveProblem;
{ the numbers of a structure. They raise when it is too short }
function Le16(const AData: TBytes; APlace: Integer): Cardinal;
function Le32(const AData: TBytes; APlace: Integer): Cardinal;
function Le64(const AData: TBytes; APlace: Integer): Int64;
function Be16(const AData: TBytes; APlace: Integer): Cardinal;
function Be32(const AData: TBytes; APlace: Integer): Cardinal;
function Be64(const AData: TBytes; APlace: Integer): Int64;
{ ACount characters }
function Utf16At(const AData: TBytes; APlace, ACount: Integer): string;
{ is there AText (ASCII) }
function HasMark(const AData: TBytes; APlace: Integer; const AText: string): Boolean;
{ a FILETIME as local time, 0: none }
function FileTimeAt(const AData: TBytes; APlace: Integer): TDateTime;
{ one name, never a path }
function PlainName(const AName: string): string;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.Classes,
  Winapi.Windows,
  LumiZip.Volumes;
{$ENDREGION}

function ImageDamaged: EArchiveProblem;
begin
  Result := EArchiveProblem.Create(Tr('이미지의 구조가 손상되었습니다.'));
end;

procedure Need(const AData: TBytes; APlace, ACount: Integer); inline;
begin
  if (APlace < 0) or (ACount < 0) or (Int64(APlace) + ACount > Length(AData)) then
    raise ImageDamaged;
end;

function Le16(const AData: TBytes; APlace: Integer): Cardinal;
begin
  Need(AData, APlace, 2);
  Result := PWord(@AData[APlace])^;
end;

function Le32(const AData: TBytes; APlace: Integer): Cardinal;
begin
  Need(AData, APlace, 4);
  Result := PCardinal(@AData[APlace])^;
end;

function Le64(const AData: TBytes; APlace: Integer): Int64;
begin
  Need(AData, APlace, 8);
  Result := PInt64(@AData[APlace])^;
end;

function Be16(const AData: TBytes; APlace: Integer): Cardinal;
begin
  Need(AData, APlace, 2);
  Result := Cardinal(AData[APlace]) shl 8 or AData[APlace + 1];
end;

function Be32(const AData: TBytes; APlace: Integer): Cardinal;
begin
  Result := Be16(AData, APlace) shl 16 or Be16(AData, APlace + 2);
end;

function Be64(const AData: TBytes; APlace: Integer): Int64;
begin
  Result := Int64(UInt64(Be32(AData, APlace)) shl 32 or Be32(AData, APlace + 4));
end;

function Utf16At(const AData: TBytes; APlace, ACount: Integer): string;
begin
  Need(AData, APlace, ACount * 2);
  SetLength(Result, ACount);
  if ACount > 0 then
    Move(AData[APlace], Result[1], ACount * 2);
end;

function HasMark(const AData: TBytes; APlace: Integer; const AText: string): Boolean;
begin
  if (APlace < 0) or (APlace + Length(AText) > Length(AData)) then
    Exit(False);
  for var I := 1 to Length(AText) do
    if AData[APlace + I - 1] <> Ord(AText[I]) then
      Exit(False);
  Result := True;
end;

function FileTimeAt(const AData: TBytes; APlace: Integer): TDateTime;
var
  Parts, Local: TSystemTime;
  Time: TFileTime;
begin
  var Value := Le64(AData, APlace);
  Result := 0;
  if Value <= 0 then
    Exit;
  Time.dwLowDateTime := Cardinal(Value and $FFFFFFFF);
  Time.dwHighDateTime := Cardinal(Value shr 32);
  if FileTimeToSystemTime(Time, Parts) and SystemTimeToTzSpecificLocalTime(nil, @Parts, @Local) and
    (Local.wYear < 9999) then
    Result := SystemTimeToDateTime(Local);
end;

function PlainName(const AName: string): string;
begin
  Result := StringReplace(StringReplace(AName, '/', '_', [rfReplaceAll]), '\', '_', [rfReplaceAll]);
  if (Result = '') or (Result = '.') or (Result = '..') then
    Result := Result.Replace('.', '_') + '_';
end;

{ TBlockSource }

procedure TBlockSource.ReadAt(APosition: Int64; ABuffer: PByte; ACount: Integer);
begin
  if ACount = 0 then
    Exit;
  if (APosition < 0) or (ACount < 0) or (APosition > Size - ACount) then
    raise EArchiveProblem.Create(Tr('파일이 잘렸습니다. 뒷부분이 없습니다.'));
  DoRead(APosition, ABuffer, ACount);
end;

function TBlockSource.BytesAt(APosition: Int64; ACount: Integer): TBytes;
begin
  if (APosition < 0) or (ACount < 0) or (APosition > Size - ACount) then
    raise EArchiveProblem.Create(Tr('파일이 잘렸습니다. 뒷부분이 없습니다.'));
  Result := nil;
  SetLength(Result, ACount);
  if ACount > 0 then
    DoRead(APosition, @Result[0], ACount);
end;

function TBlockSource.BytesOrZeros(APosition: Int64; ACount: Integer): TBytes;
begin
  if (APosition >= 0) and (APosition <= Size - ACount) then
    Exit(BytesAt(APosition, ACount));
  Result := nil;
  SetLength(Result, ACount);
end;

{ TFileBlocks }

constructor TFileBlocks.Create(const AFileName: string);
begin
  inherited Create;
  FFile := TVolumeReader.Create(AFileName);
end;

destructor TFileBlocks.Destroy;
begin
  FFile.Free;
  inherited;
end;

function TFileBlocks.GetSize: Int64;
begin
  Result := TVolumeReader(FFile).Size;
end;

procedure TFileBlocks.DoRead(APosition: Int64; ABuffer: PByte; ACount: Integer);
begin
  TVolumeReader(FFile).Position := APosition;
  TVolumeReader(FFile).ReadBuffer(ABuffer^, ACount);
end;

{ TPartBlocks }

constructor TPartBlocks.Create(AWhole: TBlockSource; AStart, ASize: Int64);
begin
  inherited Create;
  FWhole := AWhole;
  FStart := AStart;
  FSize := ASize;
end;

function TPartBlocks.GetSize: Int64;
begin
  Result := FSize;
end;

procedure TPartBlocks.DoRead(APosition: Int64; ABuffer: PByte; ACount: Integer);
begin
  FWhole.ReadAt(FStart + APosition, ABuffer, ACount);
end;

{ TExtentSource }

constructor TExtentSource.Create(ABlocks: TBlockSource; const AExtents: TExtents; ASize: Int64);
begin
  inherited Create;
  FBlocks := ABlocks;
  FExtents := AExtents;
  FLeft := ASize;
end;

function TExtentSource.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  Result := 0;
  while (FLeft > 0) and (Result < ACount) do
  begin
    if FIndex > High(FExtents) then
      raise ImageDamaged;
    var Extent := FExtents[FIndex];
    if FDone >= Extent.Size then
    begin
      Inc(FIndex);
      FDone := 0;
      Continue;
    end;
    var Count := Integer(Min(Min(Int64(ACount - Result), Extent.Size - FDone), FLeft));
    if Extent.Position < 0 then
      FillChar(ABuffer[Result], Count, 0)
    else
      FBlocks.ReadAt(Extent.Position + FDone, @ABuffer[Result], Count);
    Inc(FDone, Count);
    Dec(FLeft, Count);
    Inc(Result, Count);
  end;
end;

{ TExtentBlocks }

constructor TExtentBlocks.Create(ABlocks: TBlockSource; const AExtents: TExtents; ASize: Int64);
begin
  inherited Create;
  FBlocks := ABlocks;
  FExtents := AExtents;
  SetLength(FStarts, Length(AExtents));
  var Start: Int64 := 0;
  for var I := 0 to High(AExtents) do
  begin
    FStarts[I] := Start;
    Inc(Start, AExtents[I].Size);
  end;
  FSize := Min(ASize, Start);
end;

function TExtentBlocks.GetSize: Int64;
begin
  Result := FSize;
end;

procedure TExtentBlocks.DoRead(APosition: Int64; ABuffer: PByte; ACount: Integer);
begin
  { the last one that does not begin behind it }
  var Low := 0;
  var High_ := High(FStarts);
  while Low < High_ do
  begin
    var Middle := (Low + High_ + 1) div 2;
    if FStarts[Middle] <= APosition then
      Low := Middle
    else
      High_ := Middle - 1;
  end;
  while ACount > 0 do
  begin
    var Inside := APosition - FStarts[Low];
    var Count := Integer(Min(Int64(ACount), FExtents[Low].Size - Inside));
    if Count > 0 then
    begin
      if FExtents[Low].Position < 0 then
        FillChar(ABuffer^, Count, 0)
      else
        FBlocks.ReadAt(FExtents[Low].Position + Inside, ABuffer, Count);
      Inc(ABuffer, Count);
      Inc(APosition, Count);
      Dec(ACount, Count);
    end;
    Inc(Low);
  end;
end;

{ TMemorySource }

constructor TMemorySource.Create(const AData: TBytes);
begin
  inherited Create;
  FData := AData;
end;

function TMemorySource.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  Result := Min(ACount, Length(FData) - FPlace);
  if Result > 0 then
    Move(FData[FPlace], ABuffer^, Result);
  Inc(FPlace, Result);
end;

{ LZX as a WIM has it: every chunk stands alone, and nothing says whether addresses of calls were changed - they always
  are }

type
  TLzxDecoder = class
  private
    const
      LongestCode = 16;
      FastBits = 10;
      MainMost = 256 + 50 * 8;
      LengthCount = 249;
    type
      TTable = record
        { by the next FastBits bits: symbol shl 4 or length; 0: a longer code }
        Fast: array[0..1 shl FastBits - 1] of Word;
        Counts: array[0..LongestCode] of Integer;
        Symbols: array[0..MainMost - 1] of Word;
      end;
  private
    FNext, FLimit: PByte;
    FBits: Cardinal;
    FBitCount: Integer;
    FWindowBits: Integer;
    FSlots: Integer;
    FMain, FLength, FAligned, FPre: TTable;
    FMainLengths: array[0..MainMost - 1] of Byte;
    FLengthLengths: array[0..LengthCount - 1] of Byte;
    procedure Fill; inline;
    function Bits(ACount: Integer): Cardinal;
    function Symbol(const ATable: TTable): Integer; inline;
    procedure MakeTable(var ATable: TTable; ALengths: PByte; ACount: Integer);
    procedure ReadLengths(ALengths: PByte; ACount: Integer);
  public
    constructor Create(AChunkSize: Integer);
    procedure Unpack(ASource: PByte; ASourceSize: Integer; ATarget: PByte; ATargetSize: Integer);
  end;

function ChunkDamaged: EArchiveProblem;
begin
  Result := EArchiveProblem.Create(Tr('압축 데이터가 손상되었습니다.'));
end;

constructor TLzxDecoder.Create(AChunkSize: Integer);
const
  SlotCounts: array[15..21] of Integer = (30, 32, 34, 36, 38, 42, 50);
begin
  inherited Create;
  FWindowBits := 15;
  while (FWindowBits < 21) and (1 shl FWindowBits < AChunkSize) do
    Inc(FWindowBits);
  if 1 shl FWindowBits < AChunkSize then
    raise ChunkDamaged;
  FSlots := SlotCounts[FWindowBits];
end;

{ the bits are in words of 16, the highest first. Behind the end there are zeros }
procedure TLzxDecoder.Fill;
begin
  while FBitCount <= 16 do
  begin
    var Value: Cardinal := 0;
    if FNext + 1 < FLimit then
      Value := PWord(FNext)^;
    Inc(FNext, 2);
    FBits := FBits or Value shl (16 - FBitCount);
    Inc(FBitCount, 16);
  end;
end;

function TLzxDecoder.Bits(ACount: Integer): Cardinal;
begin
  if ACount = 0 then
    Exit(0);
  Fill;
  Result := FBits shr (32 - ACount);
  FBits := FBits shl ACount;
  Dec(FBitCount, ACount);
end;

procedure TLzxDecoder.MakeTable(var ATable: TTable; ALengths: PByte; ACount: Integer);
var
  Places, Codes: array[0..LongestCode + 1] of Integer;
begin
  FillChar(ATable.Fast, SizeOf(ATable.Fast), 0);
  FillChar(ATable.Counts, SizeOf(ATable.Counts), 0);
  for var I := 0 to ACount - 1 do
    Inc(ATable.Counts[ALengths[I]]);
  ATable.Counts[0] := 0;
  Places[1] := 0;
  Codes[1] := 0;
  for var Size := 1 to LongestCode do
  begin
    Places[Size + 1] := Places[Size] + ATable.Counts[Size];
    Codes[Size + 1] := (Codes[Size] + ATable.Counts[Size]) shl 1;
    if Codes[Size] + ATable.Counts[Size] > 1 shl Size then
      raise ChunkDamaged;
  end;
  for var I := 0 to ACount - 1 do
  begin
    var Size := Integer(ALengths[I]);
    if Size = 0 then
      Continue;
    ATable.Symbols[Places[Size]] := I;
    Inc(Places[Size]);
    if Size <= FastBits then
    begin
      var First := Codes[Size] shl (FastBits - Size);
      for var Entry := First to First + 1 shl (FastBits - Size) - 1 do
        ATable.Fast[Entry] := I shl 4 or Size;
    end;
    Inc(Codes[Size]);
  end;
end;

function TLzxDecoder.Symbol(const ATable: TTable): Integer;
begin
  Fill;
  var Entry := Integer(ATable.Fast[FBits shr (32 - FastBits)]);
  if Entry <> 0 then
  begin
    FBits := FBits shl (Entry and 15);
    Dec(FBitCount, Entry and 15);
    Exit(Entry shr 4);
  end;
  var Code := 0;
  var First := 0;
  var Place := 0;
  for var Size := 1 to LongestCode do
  begin
    Code := Code shl 1 or Integer((FBits shr (32 - Size)) and 1);
    var Count := ATable.Counts[Size];
    if Code - First < Count then
    begin
      FBits := FBits shl Size;
      Dec(FBitCount, Size);
      Exit(ATable.Symbols[Place + Code - First]);
    end;
    Inc(Place, Count);
    First := (First + Count) shl 1;
  end;
  raise ChunkDamaged;
end;

{ as differences to those of the block before }
procedure TLzxDecoder.ReadLengths(ALengths: PByte; ACount: Integer);
var
  Own: array[0..19] of Byte;
begin
  for var I := 0 to 19 do
    Own[I] := Bits(4);
  MakeTable(FPre, @Own[0], 20);
  var I := 0;
  while I < ACount do
  begin
    var Code := Symbol(FPre);
    if Code < 17 then
    begin
      ALengths[I] := (ALengths[I] + 17 - Code) mod 17;
      Inc(I);
      Continue;
    end;
    var Count: Integer;
    var Value: Byte := 0;
    case Code of
      17: Count := 4 + Integer(Bits(4));
      18: Count := 20 + Integer(Bits(5));
    else
      Count := 4 + Integer(Bits(1));
      Code := Symbol(FPre);
      if Code > 16 then
        raise ChunkDamaged;
      Value := (ALengths[I] + 17 - Code) mod 17;
    end;
    { some encoders go on behind the last one }
    while (Count > 0) and (I < ACount) do
    begin
      ALengths[I] := Value;
      Inc(I);
      Dec(Count);
    end;
  end;
end;

{$PUSH}{$Q-}{$R-}
procedure TLzxDecoder.Unpack(ASource: PByte; ASourceSize: Integer; ATarget: PByte; ATargetSize: Integer);
const
  FileSize = 12000000;
var
  AlignedLengths: array[0..7] of Byte;
  Recent: array[0..2] of Cardinal;
begin
  FNext := ASource;
  FLimit := ASource + ASourceSize;
  FBits := 0;
  FBitCount := 0;
  FillChar(FMainLengths, SizeOf(FMainLengths), 0);
  FillChar(FLengthLengths, SizeOf(FLengthLengths), 0);
  for var I := 0 to 2 do
    Recent[I] := 1;
  var Place := 0;
  while Place < ATargetSize do
  begin
    var Kind := Bits(3);
    var Left: Integer := 32768;
    if Bits(1) = 0 then
    begin
      Left := Bits(16);
      if FWindowBits >= 16 then
        Left := Left shl 8 or Integer(Bits(8));
    end;
    if (Left = 0) or (Left > ATargetSize - Place) or (FNext > FLimit + 8) then
      raise ChunkDamaged;
    var Stop := Place + Left;

    if Kind = 3 then
    begin
      { bytes as they are, from the next word on. A whole word is passed over when the bits end at one }
      var Unread := FBitCount;
      if Unread = 0 then
        Inc(FNext, 2)
      else
        Dec(FNext, Unread div 16 * 2);
      if (FNext < ASource) or (FNext + 12 + Left > FLimit) then
        raise ChunkDamaged;
      for var I := 0 to 2 do
      begin
        Recent[I] := PCardinal(FNext)^;
        Inc(FNext, 4);
      end;
      Move(FNext^, ATarget[Place], Left);
      Inc(FNext, Left + (Left and 1));
      FBits := 0;
      FBitCount := 0;
      Place := Stop;
      Continue;
    end;
    if (Kind < 1) or (Kind > 3) then
      raise ChunkDamaged;

    if Kind = 2 then
    begin
      for var I := 0 to 7 do
        AlignedLengths[I] := Bits(3);
      MakeTable(FAligned, @AlignedLengths[0], 8);
    end;
    ReadLengths(@FMainLengths[0], 256);
    ReadLengths(@FMainLengths[256], FSlots * 8);
    MakeTable(FMain, @FMainLengths[0], 256 + FSlots * 8);
    ReadLengths(@FLengthLengths[0], LengthCount);
    MakeTable(FLength, @FLengthLengths[0], LengthCount);

    while Place < Stop do
    begin
      var Code := Symbol(FMain);
      if Code < 256 then
      begin
        ATarget[Place] := Code;
        Inc(Place);
        Continue;
      end;
      Dec(Code, 256);
      var Count := (Code and 7) + 2;
      if Count = 9 then
        Inc(Count, Symbol(FLength));
      var Slot := Code shr 3;
      var Offset: Cardinal;
      if Slot < 3 then
      begin
        Offset := Recent[Slot];
        Recent[Slot] := Recent[0];
      end
      else
      begin
        var Extra := Min(17, Slot div 2 - 1);
        var Base: Cardinal := if Slot >= 38 then Cardinal(Slot - 36) shl 17 else Cardinal(2 + (Slot and 1)) shl Extra;
        if (Kind = 2) and (Extra >= 3) then
        begin
          Offset := Base + Bits(Extra - 3) shl 3;
          Inc(Offset, Symbol(FAligned));
        end
        else
          Offset := Base + Bits(Extra);
        Dec(Offset, 2);
        Recent[2] := Recent[1];
        Recent[1] := Recent[0];
      end;
      Recent[0] := Offset;
      if (Offset = 0) or (Offset > Cardinal(Place)) or (Count > Stop - Place) then
        raise ChunkDamaged;
      var From := ATarget + Place - Offset;
      var Into := ATarget + Place;
      Inc(Place, Count);
      while Count > 0 do
      begin
        Into^ := From^;
        Inc(From);
        Inc(Into);
        Dec(Count);
      end;
    end;
  end;

  { the targets of calls were made absolute }
  var I := 0;
  while I < ATargetSize - 10 do
  begin
    if ATarget[I] <> $E8 then
    begin
      Inc(I);
      Continue;
    end;
    var Target := PInteger(ATarget + I + 1);
    var Value: Integer := Target^;
    if (Value >= -I) and (Value < FileSize) then
      Target^ := if Value >= 0 then Value - I else Value + FileSize;
    Inc(I, 5);
  end;
end;
{$POP}

{ Windows' own }

const
  { of the Compression API; raw: the chunk alone, without a header around it }
  AlgorithmXpress = 4;
  AlgorithmLzms = 5;
  AlgorithmRaw = 1 shl 29;

function CreateDecompressor(AAlgorithm: DWORD; AAllocation: Pointer; out AHandle: THandle): BOOL; stdcall;
  external 'cabinet.dll';
function Decompress(AHandle: THandle; ASource: PByte; ASourceSize: NativeUInt; ATarget: PByte; ATargetSize: NativeUInt;
  ADone: PNativeUInt): BOOL; stdcall; external 'cabinet.dll';
function CloseDecompressor(AHandle: THandle): BOOL; stdcall; external 'cabinet.dll';
function RtlDecompressBuffer(AFormat: Word; ATarget: PByte; ATargetSize: ULONG; ASource: PByte; ASourceSize: ULONG;
  out AFinalSize: ULONG): Integer; stdcall; external 'ntdll.dll';

procedure UnpackLznt1(ASource: PByte; ASourceSize: Integer; ATarget: PByte; ATargetSize: Integer);
begin
  var Done: ULONG := 0;
  if RtlDecompressBuffer(2, ATarget, ATargetSize, ASource, ASourceSize, Done) < 0 then
    raise ChunkDamaged;
  if Integer(Done) < ATargetSize then
    FillChar(ATarget[Done], ATargetSize - Integer(Done), 0);
end;

{ TChunkUnpacker }

constructor TChunkUnpacker.Create(APacking: TPacking; AChunkSize: Integer);
begin
  inherited Create;
  FPacking := APacking;
  if APacking = pkLzx then
    FLzx := TLzxDecoder.Create(AChunkSize)
  else if APacking <> pkNone then
    if not CreateDecompressor((if APacking = pkXpress then AlgorithmXpress else AlgorithmLzms) or AlgorithmRaw, nil,
      FHandle) then
      raise EArchiveProblem.Create(SysErrorMessage(GetLastError));
end;

destructor TChunkUnpacker.Destroy;
begin
  if FHandle <> 0 then
    CloseDecompressor(FHandle);
  FLzx.Free;
  inherited;
end;

procedure TChunkUnpacker.Unpack(ASource: PByte; ASourceSize: Integer; ATarget: PByte; ATargetSize: Integer);
begin
  { it did not get smaller }
  if ASourceSize = ATargetSize then
    Move(ASource^, ATarget^, ATargetSize)
  else if (ASourceSize > ATargetSize) or (FPacking = pkNone) then
    raise ChunkDamaged
  else if FPacking = pkLzx then
    TLzxDecoder(FLzx).Unpack(ASource, ASourceSize, ATarget, ATargetSize)
  else if not Decompress(FHandle, ASource, ASourceSize, ATarget, ATargetSize, nil) then
    raise ChunkDamaged;
end;

{ TChunkedSource }

constructor TChunkedSource.Create(ABlocks: TBlockSource; AStart, APackedSize, ASize: Int64; APacking: TPacking;
  AChunkSize: Integer);
begin
  inherited Create;
  FBlocks := ABlocks;
  FStart := AStart;
  FSize := ASize;
  FChunkSize := AChunkSize;
  if (AChunkSize < 512) or (AChunkSize > 1 shl 26) or (ASize < 0) then
    raise ImageDamaged;
  var Count := (ASize + AChunkSize - 1) div AChunkSize;
  var Width := if ASize > High(Cardinal) then 8 else 4;
  var ListSize := Max(Count - 1, 0) * Width;
  if (ListSize > APackedSize) or (Count > 1 shl 27) then
    raise ImageDamaged;
  var List := ABlocks.BytesAt(AStart, ListSize);
  SetLength(FPlaces, Count + 1);
  FPlaces[0] := ListSize;
  for var I := 1 to Count - 1 do
    FPlaces[I] := ListSize + (if Width = 4 then Int64(Le32(List, (I - 1) * 4)) else Le64(List, (I - 1) * 8));
  if Count > 0 then
    FPlaces[Count] := APackedSize;
  FUnpacker := TChunkUnpacker.Create(APacking, AChunkSize);
  SetLength(FChunk, AChunkSize);
end;

destructor TChunkedSource.Destroy;
begin
  FUnpacker.Free;
  inherited;
end;

function TChunkedSource.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  Result := 0;
  while Result < ACount do
  begin
    if FTaken = FFilled then
    begin
      if FNext >= High(FPlaces) then
        Exit;
      var Count := FPlaces[FNext + 1] - FPlaces[FNext];
      FFilled := Min(Int64(FChunkSize), FSize - Int64(FNext) * FChunkSize);
      FTaken := 0;
      if (Count <= 0) or (Count > FFilled) then
        raise ChunkDamaged;
      if Length(FPacked) < Count then
        SetLength(FPacked, FChunkSize);
      FBlocks.ReadAt(FStart + FPlaces[FNext], @FPacked[0], Count);
      FUnpacker.Unpack(@FPacked[0], Count, @FChunk[0], FFilled);
      Inc(FNext);
    end;
    var Part := Min(ACount - Result, FFilled - FTaken);
    Move(FChunk[FTaken], ABuffer[Result], Part);
    Inc(FTaken, Part);
    Inc(Result, Part);
  end;
end;

end.
