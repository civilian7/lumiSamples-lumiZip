unit LumiZip.Decoders;

{ What ALZ and EGG are packed with, and some 7z and ZIP. Each decoder is a source of bytes over another one, so they work alike on a file, on
  decrypted data and on the one long stream of a solid archive.
  bzip2 (the usual one, and ALZ's with its own marks and no checksums), LZMA, AZO (ALZip's own: an LZ77 with a binary
  range coder, see docs\egg.md of https://github.com/alkegi/docs) and Deflate. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.ZLib;
{$ENDREGION}

type
  TByteSource = class abstract
  public
    { up to ACount bytes; 0 only at the end }
    function Read(ABuffer: PByte; ACount: Integer): Integer; virtual; abstract;
  end;

  { a decoder does not own its input }
  TDecoder = class abstract(TByteSource)
  private
    FInput: TByteSource;
    FBuffer: TBytes;
    FNext: PByte;
    FLimit: PByte;
    function Refill: Boolean;
    function NextByte: Cardinal; inline;
    function Ended: Boolean;
    procedure Take(ATarget: PByte; ACount: Integer);
  public
    constructor Create(AInput: TByteSource); virtual;
  end;

  TDecoderClass = class of TDecoder;

  TInflateDecoder = class(TDecoder)
  private
    FStream: z_stream;
    FEnded: Boolean;
  public
    constructor Create(AInput: TByteSource); override;
    destructor Destroy; override;
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
  end;

  { Deflate with a window of 64 KB and longer matches: 7z and ZIP have it }
  TDeflate64Decoder = class(TDecoder)
  private
    const
      WindowSize = 1 shl 16;
      LongestCode = 15;
      FastBits = 10;
    type
      TCodeTable = record
        { by the next FastBits bits: symbol shl 4 or length; 0: a longer code }
        Fast: array[0..1 shl FastBits - 1] of Word;
        Counts: array[0..LongestCode] of Integer;
        Symbols: array[0..287] of Word;
      end;
      TPhase = (phHead, phStored, phCodes, phEnd);
  private
    FBits: UInt64;
    FBitCount: Integer;
    FWindow: TBytes;
    FPlace, FTaken: Integer;
    FFilled: Int64;
    FPhase: TPhase;
    FLast: Boolean;
    { of a stored block or of a match }
    FLeft: Integer;
    FDistance: Integer;
    FLiterals, FDistances: TCodeTable;
    procedure Look;
    function Bits(ACount: Integer): Integer;
    procedure MakeTable(out ATable: TCodeTable; ALengths: PByte; ACount: Integer);
    function Symbol(const ATable: TCodeTable): Integer;
    procedure ReadHead;
    procedure ReadTables;
    procedure Fill(ALimit: Integer);
  public
    constructor Create(AInput: TByteSource); override;
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
  end;

  TBZip2Decoder = class(TDecoder)
  private
    const
      BlockLimit = 900000;
      GroupSize = 50;
      LongestCode = 20;
      FastBits = 10;
    type
      TCodeTable = record
        { by the next FastBits bits: symbol shl 5 or length; 0: a longer code }
        Fast: array[0..1 shl FastBits - 1] of Word;
        Limit: array[0..LongestCode + 1] of Integer;
        Base: array[0..LongestCode + 1] of Integer;
        Symbols: array[0..257] of Word;
        Shortest: Integer;
      end;
  private
    FBits: UInt64;
    FBitCount: Integer;
    FTables: array[0..5] of TCodeTable;
    FSelectors: TBytes;
    FBlock: TArray<Cardinal>;
    FBlockSize: Integer;
    FStarted: Boolean;
    FSeen: Boolean;
    FEnded: Boolean;
    { taking the block out }
    FLeft: Integer;
    FPlace: Cardinal;
    FLast: Integer;
    FRun: Integer;
    FRepeat: Integer;
    FCrc: Cardinal;
    FStoredCrc: Cardinal;
    FInBlock: Boolean;
    function Bits(ACount: Integer): Cardinal;
    procedure MakeTable(out ATable: TCodeTable; const ALengths: array of Byte; ACount: Integer);
    function Symbol(const ATable: TCodeTable): Integer; inline;
    function NextBlock: Boolean;
    procedure ReadBlock;
  protected
    { positions at the next block; False at the end of the data }
    function FindBlock: Boolean; virtual;
    function HasChecksums: Boolean; virtual;
  public
    constructor Create(AInput: TByteSource); override;
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
  end;

  TAlzBZip2Decoder = class(TBZip2Decoder)
  protected
    function FindBlock: Boolean; override;
    function HasChecksums: Boolean; override;
  end;

  { EGG's: 4 bytes nobody reads and the 5 property bytes are in front }
  TLzmaDecoder = class(TDecoder)
  private
    const
      StateCount = 12;
      Half = 1024;
    type
      TLengthModel = record
        Choice, Choice2: Word;
        Low, Middle: array[0..15, 0..7] of Word;
        High: array[0..255] of Word;
      end;
  private
    FRange, FCode: Cardinal;
    FWindow: TBytes;
    FPlace: Integer;
    FTaken: Integer;
    FFilled: Int64;
    FDictionary: Cardinal;
    FContextBits, FPlaceMask, FMatchMask: Integer;
    FState: Integer;
    FDistances: array[0..3] of Cardinal;
    FRemaining: Integer;
    FEnded: Boolean;
    FLiterals: TArray<Word>;
    FIsMatch, FIsLongRepeat: array[0..StateCount - 1, 0..15] of Word;
    FIsRepeat, FIsRepeat0, FIsRepeat1, FIsRepeat2: array[0..StateCount - 1] of Word;
    FSlots: array[0..3, 0..63] of Word;
    FSpecial: array[0..127] of Word;
    FAlign: array[0..15] of Word;
    FLengths, FRepeatLengths: TLengthModel;
    function Bit(var AModel: Word): Integer; inline;
    function Tree(AModels: PWord; ABits: Integer): Integer;
    function ReverseTree(AModels: PWord; ABits: Integer): Cardinal;
    function PlainBits(ACount: Integer): Cardinal;
    function MatchLength(var AModel: TLengthModel; APlace: Integer): Integer;
    function MatchDistance(ALength: Integer): Cardinal;
    procedure Fill(ALimit: Integer);
    procedure SetProperties(AValue: Integer);
    procedure ResetModels;
    { the first bytes of what the range coder wrote }
    procedure StartRange;
  public
    { ASize: what will be read of it, so that the window need not be larger }
    constructor CreateSized(AInput: TByteSource; ASize: Int64);
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
  end;

  { LZMA in chunks, some of them stored. The window holds all of it: for small things, as the header of a .7z }
  TLzma2Decoder = class(TLzmaDecoder)
  private
    FReady: Boolean;
    function NextChunk: Boolean;
  public
    { ASize: of all that comes out }
    constructor CreateWhole(AInput: TByteSource; ASize: Integer);
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
  end;

  TAzoDecoder = class(TDecoder)
  private
    FStarted: Boolean;
    FEnded: Boolean;
    FProgramFilter: Boolean;
    FBlock: TBytes;
    FBlockPlace: Integer;
    FModel: TObject;
    function NextBlock: Boolean;
  public
    destructor Destroy; override;
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
  end;

  { a bzip2 file as a stream to read from its start to its end }
  TBZip2Stream = class(TStream)
  private
    FSource: TByteSource;
    FDecoder: TBZip2Decoder;
    FPosition: Int64;
  public
    { AInput stays the caller's }
    constructor Create(AInput: TStream);
    destructor Destroy; override;
    function Read(var ABuffer; ACount: Longint): Longint; override;
    function Write(const ABuffer; ACount: Longint): Longint; override;
    function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
  end;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.Compress.Codec,
  LumiZip.Types;
{$ENDREGION}

{ the arithmetic of the decoders wraps }
{$Q-}{$R-}

const
  InputSize = 1 shl 16;

procedure Damaged;
begin
  raise EArchiveProblem.Create(Tr('데이터가 손상되었습니다.'));
end;

{ TDecoder }

constructor TDecoder.Create(AInput: TByteSource);
begin
  inherited Create;
  FInput := AInput;
  SetLength(FBuffer, InputSize);
end;

function TDecoder.Refill: Boolean;
begin
  var Count := FInput.Read(@FBuffer[0], Length(FBuffer));
  FNext := @FBuffer[0];
  FLimit := FNext + Count;
  Result := Count > 0;
end;

function TDecoder.NextByte: Cardinal;
begin
  if (FNext = FLimit) and not Refill then
    Damaged;
  Result := FNext^;
  Inc(FNext);
end;

function TDecoder.Ended: Boolean;
begin
  Result := (FNext = FLimit) and not Refill;
end;

procedure TDecoder.Take(ATarget: PByte; ACount: Integer);
begin
  while ACount > 0 do
  begin
    if Ended then
      Damaged;
    var Count: Integer := Min(Int64(ACount), Int64(FLimit - FNext));
    Move(FNext^, ATarget^, Count);
    Inc(FNext, Count);
    Inc(ATarget, Count);
    Dec(ACount, Count);
  end;
end;

{ TInflateDecoder }

constructor TInflateDecoder.Create(AInput: TByteSource);
begin
  inherited;
  if StartInflate(FStream) <> Z_OK then
    raise EArchiveProblem.Create('inflate');
end;

destructor TInflateDecoder.Destroy;
begin
  EndInflate(FStream);
  inherited;
end;

function TInflateDecoder.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  FStream.next_out := Pointer(ABuffer);
  FStream.avail_out := ACount;
  while (FStream.avail_out > 0) and not FEnded do
  begin
    if (FNext = FLimit) and not Refill then
      Break;
    FStream.next_in := Pointer(FNext);
    FStream.avail_in := FLimit - FNext;
    var Status := StepInflate(FStream, Z_NO_FLUSH);
    FNext := FLimit - FStream.avail_in;
    if Status = Z_STREAM_END then
      FEnded := True
    else if Status <> Z_OK then
      Damaged;
  end;
  Result := ACount - Integer(FStream.avail_out);
end;

{ TDeflate64Decoder }

constructor TDeflate64Decoder.Create(AInput: TByteSource);
begin
  inherited;
  SetLength(FWindow, WindowSize);
end;

{ as many bits as may be needed at once, if there are so many }
procedure TDeflate64Decoder.Look;
begin
  while (FBitCount <= 48) and not Ended do
  begin
    FBits := FBits or UInt64(NextByte) shl FBitCount;
    Inc(FBitCount, 8);
  end;
end;

function TDeflate64Decoder.Bits(ACount: Integer): Integer;
begin
  if FBitCount < ACount then
    Look;
  if FBitCount < ACount then
    Damaged;
  Result := Integer(FBits and (UInt64(1) shl ACount - 1));
  FBits := FBits shr ACount;
  Dec(FBitCount, ACount);
end;

procedure TDeflate64Decoder.MakeTable(out ATable: TCodeTable; ALengths: PByte; ACount: Integer);
var
  Places, Codes: array[0..LongestCode + 1] of Integer;
begin
  FillChar(ATable, SizeOf(ATable), 0);
  for var I := 0 to ACount - 1 do
    Inc(ATable.Counts[ALengths[I]]);
  ATable.Counts[0] := 0;
  var Room := 1;
  Places[1] := 0;
  Codes[1] := 0;
  for var Size := 1 to LongestCode do
  begin
    Room := Room * 2 - ATable.Counts[Size];
    if Room < 0 then
      Damaged;
    Places[Size + 1] := Places[Size] + ATable.Counts[Size];
    Codes[Size + 1] := (Codes[Size] + ATable.Counts[Size]) shl 1;
  end;
  for var I := 0 to ACount - 1 do
  begin
    var Size := Integer(ALengths[I]);
    if Size = 0 then
      Continue;
    ATable.Symbols[Places[Size]] := I;
    Inc(Places[Size]);
    var Code := Codes[Size];
    Inc(Codes[Size]);
    if Size > FastBits then
      Continue;
    { the first bit of the code is the lowest }
    var Turned := 0;
    for var J := 1 to Size do
    begin
      Turned := Turned shl 1 or Code and 1;
      Code := Code shr 1;
    end;
    while Turned < 1 shl FastBits do
    begin
      ATable.Fast[Turned] := I shl 4 or Size;
      Inc(Turned, 1 shl Size);
    end;
  end;
end;

function TDeflate64Decoder.Symbol(const ATable: TCodeTable): Integer;
begin
  if FBitCount < LongestCode then
    Look;
  var Entry := Integer(ATable.Fast[Integer(FBits) and (1 shl FastBits - 1)]);
  var Size := Entry and 15;
  Result := Entry shr 4;
  if Size = 0 then
  begin
    var Code := 0;
    var First := 0;
    var Place := 0;
    Result := -1;
    while Result < 0 do
    begin
      if Size = LongestCode then
        Damaged;
      Code := Code or Integer(FBits shr Size) and 1;
      Inc(Size);
      var Count := ATable.Counts[Size];
      if Code - First < Count then
        Result := ATable.Symbols[Place + Code - First]
      else
      begin
        Inc(Place, Count);
        First := (First + Count) shl 1;
        Code := Code shl 1;
      end;
    end;
  end;
  if Size > FBitCount then
    Damaged;
  FBits := FBits shr Size;
  Dec(FBitCount, Size);
end;

procedure TDeflate64Decoder.ReadTables;
const
  Order: array[0..18] of Byte = (16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15);
var
  Lengths: array[0..319] of Byte;
begin
  var LiteralCount := Bits(5) + 257;
  var DistanceCount := Bits(5) + 1;
  var OrderCount := Bits(4) + 4;
  FillChar(Lengths, SizeOf(Lengths), 0);
  for var I := 0 to OrderCount - 1 do
    Lengths[Order[I]] := Bits(3);
  MakeTable(FLiterals, @Lengths[0], 19);
  FillChar(Lengths, SizeOf(Lengths), 0);
  var Place := 0;
  while Place < LiteralCount + DistanceCount do
  begin
    var Code := Symbol(FLiterals);
    if Code < 16 then
    begin
      Lengths[Place] := Code;
      Inc(Place);
      Continue;
    end;
    var Value: Byte := 0;
    if Code = 16 then
    begin
      if Place = 0 then
        Damaged;
      Value := Lengths[Place - 1];
    end;
    var Count := if Code = 16 then 3 + Bits(2) else if Code = 17 then 3 + Bits(3) else 11 + Bits(7);
    if Place + Count > LiteralCount + DistanceCount then
      Damaged;
    FillChar(Lengths[Place], Count, Value);
    Inc(Place, Count);
  end;
  if LiteralCount > 286 then
    Damaged;
  MakeTable(FDistances, @Lengths[LiteralCount], DistanceCount);
  MakeTable(FLiterals, @Lengths[0], LiteralCount);
end;

procedure TDeflate64Decoder.ReadHead;
var
  Lengths: array[0..287] of Byte;
begin
  if FLast then
  begin
    FPhase := phEnd;
    Exit;
  end;
  FLast := Bits(1) = 1;
  case Bits(2) of
    0:
    begin
      Bits(FBitCount and 7);
      FLeft := Bits(16);
      if Bits(16) <> FLeft xor $FFFF then
        Damaged;
      FPhase := phStored;
      Exit;
    end;
    1:
    begin
      FillChar(Lengths[0], 144, 8);
      FillChar(Lengths[144], 112, 9);
      FillChar(Lengths[256], 24, 7);
      FillChar(Lengths[280], 8, 8);
      MakeTable(FLiterals, @Lengths[0], 288);
      FillChar(Lengths[0], 32, 5);
      MakeTable(FDistances, @Lengths[0], 32);
    end;
    2: ReadTables;
  else
    Damaged;
  end;
  FPhase := phCodes;
end;

{ into the window, from FPlace up to ALimit }
procedure TDeflate64Decoder.Fill(ALimit: Integer);
begin
  while (FPlace < ALimit) and (FPhase <> phEnd) do
  begin
    if FPhase = phHead then
    begin
      ReadHead;
      Continue;
    end;
    if FPhase = phStored then
    begin
      while (FLeft > 0) and (FPlace < ALimit) do
      begin
        FWindow[FPlace] := Bits(8);
        Inc(FPlace);
        Inc(FFilled);
        Dec(FLeft);
      end;
      if FLeft = 0 then
        FPhase := phHead;
      Continue;
    end;

    if FLeft > 0 then
    begin
      var Count := Min(FLeft, ALimit - FPlace);
      var From := FPlace - FDistance;
      for var I := 1 to Count do
      begin
        FWindow[FPlace] := FWindow[From and (WindowSize - 1)];
        Inc(FPlace);
        Inc(From);
      end;
      Inc(FFilled, Count);
      Dec(FLeft, Count);
      Continue;
    end;

    var Code := Symbol(FLiterals);
    if Code < 256 then
    begin
      FWindow[FPlace] := Code;
      Inc(FPlace);
      Inc(FFilled);
      Continue;
    end;
    if Code = 256 then
    begin
      FPhase := phHead;
      Continue;
    end;
    { 285 is another one than in Deflate }
    Dec(Code, 257);
    if Code < 8 then
      FLeft := Code + 3
    else if Code < 28 then
    begin
      var Extra := Code shr 2 - 1;
      FLeft := (4 + Code and 3) shl Extra + 3 + Bits(Extra);
    end
    else if Code = 28 then
      FLeft := 3 + Bits(16)
    else
      Damaged;
    Code := Symbol(FDistances);
    if Code < 4 then
      FDistance := Code + 1
    else
    begin
      var Extra := Code shr 1 - 1;
      FDistance := (2 + Code and 1) shl Extra + 1 + Bits(Extra);
    end;
    if FDistance > FFilled then
      Damaged;
  end;
end;

function TDeflate64Decoder.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  Result := 0;
  while Result < ACount do
  begin
    if FTaken = FPlace then
    begin
      if FPlace = WindowSize then
      begin
        FPlace := 0;
        FTaken := 0;
      end;
      Fill(Min(WindowSize, FPlace + ACount - Result));
      if FTaken = FPlace then
        Break;
    end;
    var Count := Min(FPlace - FTaken, ACount - Result);
    Move(FWindow[FTaken], ABuffer[Result], Count);
    Inc(FTaken, Count);
    Inc(Result, Count);
  end;
end;

{ TBZip2Decoder }

var
  { most significant bit first, unlike everybody else's }
  BZip2Crc: array[Byte] of Cardinal;

procedure MakeBZip2Crc;
begin
  for var I := 0 to 255 do
  begin
    var Value := Cardinal(I) shl 24;
    for var J := 1 to 8 do
      Value := if Value and $80000000 <> 0 then (Value shl 1) xor $04C11DB7 else Value shl 1;
    BZip2Crc[I] := Value;
  end;
end;

constructor TBZip2Decoder.Create(AInput: TByteSource);
begin
  inherited;
  FBlockSize := BlockLimit;
end;

function TBZip2Decoder.HasChecksums: Boolean;
begin
  Result := True;
end;

{ up to 32 bits }
function TBZip2Decoder.Bits(ACount: Integer): Cardinal;
begin
  while FBitCount < ACount do
  begin
    FBits := (FBits shl 8) or NextByte;
    Inc(FBitCount, 8);
  end;
  Dec(FBitCount, ACount);
  Result := Cardinal((FBits shr FBitCount) and (UInt64(1) shl ACount - 1));
end;

procedure TBZip2Decoder.MakeTable(out ATable: TCodeTable; const ALengths: array of Byte; ACount: Integer);
var
  Counts: array[0..LongestCode + 1] of Integer;
begin
  FillChar(ATable, SizeOf(ATable), 0);
  FillChar(Counts, SizeOf(Counts), 0);
  ATable.Shortest := LongestCode;
  var Place := 0;
  for var Size := 1 to LongestCode do
    for var I := 0 to ACount - 1 do
      if ALengths[I] = Size then
      begin
        ATable.Symbols[Place] := I;
        Inc(Place);
        Inc(Counts[Size]);
        ATable.Shortest := Min(ATable.Shortest, Size);
      end;

  { Limit: the first code that is longer, Base: from a code to its place in Symbols }
  var Code := 0;
  Place := 0;
  for var Size := 1 to LongestCode do
  begin
    ATable.Base[Size] := Place - Code;
    if Size <= FastBits then
      for var I := 0 to Counts[Size] - 1 do
      begin
        var First := (Code + I) shl (FastBits - Size);
        for var J := First to First + 1 shl (FastBits - Size) - 1 do
          if J <= High(ATable.Fast) then
            ATable.Fast[J] := ATable.Symbols[Place + I] shl 5 or Size;
      end;
    Inc(Code, Counts[Size]);
    Inc(Place, Counts[Size]);
    ATable.Limit[Size] := Code;
    Code := Code shl 1;
  end;
end;

function TBZip2Decoder.Symbol(const ATable: TCodeTable): Integer;
begin
  { the last code of the data may have fewer bits behind it than the table looks at }
  while (FBitCount < LongestCode) and ((FNext <> FLimit) or Refill) do
  begin
    FBits := (FBits shl 8) or FNext^;
    Inc(FNext);
    Inc(FBitCount, 8);
  end;
  if FBitCount >= FastBits then
  begin
    var Found := ATable.Fast[(FBits shr (FBitCount - FastBits)) and (1 shl FastBits - 1)];
    if Found <> 0 then
    begin
      Dec(FBitCount, Found and 31);
      Exit(Found shr 5);
    end;
  end;
  for var Size := ATable.Shortest to LongestCode do
  begin
    if Size > FBitCount then
      Break;
    var Code := Integer((FBits shr (FBitCount - Size)) and (UInt64(1) shl Size - 1));
    if Code < ATable.Limit[Size] then
    begin
      Dec(FBitCount, Size);
      var Place := Code + ATable.Base[Size];
      if (Place < 0) or (Place > High(ATable.Symbols)) then
        Damaged;
      Exit(ATable.Symbols[Place]);
    end;
  end;
  Damaged;
  Result := 0;
end;

function TBZip2Decoder.FindBlock: Boolean;
begin
  while True do
  begin
    if not FStarted then
    begin
      { several streams may follow each other (pbzip2). What else is behind the first is not data }
      FBitCount := FBitCount and not 7;
      for var Letter in AnsiString('BZh') do
        if ((FBitCount = 0) and Ended) or (Bits(8) <> Ord(Letter)) then
        begin
          if not FSeen then
            Damaged;
          Exit(False);
        end;
      var Size := Integer(Bits(8)) - Ord('0');
      if (Size < 1) or (Size > 9) then
        Damaged;
      FBlockSize := Size * 100000;
      FStarted := True;
      FSeen := True;
    end;
    var High := Bits(24);
    var Low := Bits(24);
    FStoredCrc := Bits(32);
    if (High = $314159) and (Low = $265359) then
    begin
      if Bits(1) <> 0 then
        raise EArchiveProblem.Create(Tr('지원하지 않는 압축 방식입니다(BZip2 0.9).'));
      Exit(True);
    end;
    if (High <> $177245) or (Low <> $385090) then
      Damaged;
    FStarted := False;
  end;
end;

procedure TBZip2Decoder.ReadBlock;
var
  Used: array[0..255] of Byte;
  Order: array[0..5] of Byte;
  Lengths: array[0..257] of Byte;
  Starts: array[0..256] of Integer;
begin
  var Origin := Integer(Bits(24));
  var Ranges := Bits(16);
  var UsedCount := 0;
  for var I := 0 to 15 do
    if Ranges and ($8000 shr I) <> 0 then
    begin
      var Members := Bits(16);
      for var J := 0 to 15 do
        if Members and ($8000 shr J) <> 0 then
        begin
          Used[UsedCount] := I * 16 + J;
          Inc(UsedCount);
        end;
    end;
  var TableCount := Integer(Bits(3));
  var SelectorCount := Integer(Bits(15));
  if (UsedCount = 0) or (TableCount < 2) or (TableCount > 6) or (SelectorCount = 0) then
    Damaged;

  for var I := 0 to TableCount - 1 do
    Order[I] := I;
  SetLength(FSelectors, SelectorCount);
  for var I := 0 to SelectorCount - 1 do
  begin
    var Index := 0;
    while Bits(1) = 1 do
    begin
      Inc(Index);
      if Index >= TableCount then
        Damaged;
    end;
    var Chosen := Order[Index];
    for var J := Index downto 1 do
      Order[J] := Order[J - 1];
    Order[0] := Chosen;
    FSelectors[I] := Chosen;
  end;

  var SymbolCount := UsedCount + 2;
  for var Table := 0 to TableCount - 1 do
  begin
    var Size := Integer(Bits(5));
    for var I := 0 to SymbolCount - 1 do
    begin
      while Bits(1) = 1 do
        if Bits(1) = 0 then
          Inc(Size)
        else
          Dec(Size);
      if (Size < 1) or (Size > LongestCode) then
        Damaged;
      Lengths[I] := Size;
    end;
    MakeTable(FTables[Table], Lengths, SymbolCount);
  end;

  { the symbols: runs of the front byte (A and B, a number in base 2 with digits 1 and 2), or a byte moved to the front }
  if FBlock = nil then
    SetLength(FBlock, BlockLimit);
  FillChar(Starts, SizeOf(Starts), 0);
  var Count := 0;
  var Group := -1;
  var InGroup := 0;
  var Table := 0;
  var RunSize := 0;
  var RunStep := 1;
  while True do
  begin
    if InGroup = 0 then
    begin
      Inc(Group);
      if Group >= SelectorCount then
        Damaged;
      InGroup := GroupSize;
      Table := FSelectors[Group];
    end;
    Dec(InGroup);
    var Value := Symbol(FTables[Table]);
    if Value <= 1 then
    begin
      Inc(RunSize, RunStep shl Value);
      RunStep := RunStep shl 1;
      if RunSize > FBlockSize then
        Damaged;
      Continue;
    end;
    if RunSize > 0 then
    begin
      if Count + RunSize > FBlockSize then
        Damaged;
      var Same := Used[0];
      Inc(Starts[Same + 1], RunSize);
      for var I := Count to Count + RunSize - 1 do
        FBlock[I] := Same;
      Inc(Count, RunSize);
      RunSize := 0;
      RunStep := 1;
    end;
    if Value = SymbolCount - 1 then
      Break;
    if (Count >= FBlockSize) or (Value >= SymbolCount) then
      Damaged;
    var Front := Used[Value - 1];
    Move(Used[0], Used[1], Value - 1);
    Used[0] := Front;
    Inc(Starts[Front + 1]);
    FBlock[Count] := Front;
    Inc(Count);
  end;
  if (Origin >= Count) then
    Damaged;

  { the inverse of the sorting: each byte gets the place of the one after it, in the upper 24 bits }
  for var I := 1 to 256 do
    Inc(Starts[I], Starts[I - 1]);
  for var I := 0 to Count - 1 do
  begin
    var Value := FBlock[I] and $FF;
    var Place := Starts[Value];
    Inc(Starts[Value]);
    FBlock[Place] := FBlock[Place] or Cardinal(I) shl 8;
  end;
  FPlace := FBlock[Origin] shr 8;
  FLeft := Count;
  FLast := -1;
  FRun := 0;
  FRepeat := 0;
  FCrc := $FFFFFFFF;
end;

function TBZip2Decoder.NextBlock: Boolean;
begin
  if FInBlock and HasChecksums and (not FCrc <> FStoredCrc) then
    raise EArchiveProblem.Create(Tr('CRC 가 다릅니다. 파일이 손상되었습니다.'));
  FInBlock := False;
  Result := not FEnded and FindBlock;
  FEnded := not Result;
  if Result then
  begin
    ReadBlock;
    FInBlock := True;
  end;
end;

function TBZip2Decoder.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  var Target := ABuffer;
  var Limit := ABuffer + ACount;
  while Target < Limit do
  begin
    if FRepeat > 0 then
    begin
      Dec(FRepeat);
      Target^ := FLast;
      FCrc := (FCrc shl 8) xor BZip2Crc[(FCrc shr 24) xor Byte(FLast)];
      Inc(Target);
      Continue;
    end;
    if FLeft = 0 then
    begin
      if not NextBlock then
        Break;
      Continue;
    end;
    var Entry := FBlock[FPlace];
    FPlace := Entry shr 8;
    Dec(FLeft);
    var Value := Integer(Entry and $FF);
    { four of the same byte are followed by how many more there are }
    if FRun = 4 then
    begin
      FRepeat := Value;
      FRun := 0;
      Continue;
    end;
    if Value = FLast then
      Inc(FRun)
    else
    begin
      FLast := Value;
      FRun := 1;
    end;
    Target^ := Value;
    FCrc := (FCrc shl 8) xor BZip2Crc[(FCrc shr 24) xor Byte(Value)];
    Inc(Target);
  end;
  Result := Target - ABuffer;
end;

{ TAlzBZip2Decoder }

function TAlzBZip2Decoder.FindBlock: Boolean;
begin
  if (FBitCount = 0) and Ended then
    Exit(False);
  if Bits(24) <> $444C5A then { DLZ }
    Damaged;
  var Kind := Bits(8);
  if Kind > 2 then
    Damaged;
  Result := Kind = 1;
end;

function TAlzBZip2Decoder.HasChecksums: Boolean;
begin
  Result := False;
end;

{ TLzmaDecoder }

constructor TLzmaDecoder.CreateSized(AInput: TByteSource; ASize: Int64);
begin
  Create(AInput);
  for var I := 1 to 4 do
    NextByte;
  SetProperties(NextByte);
  for var I := 0 to 3 do
    FDictionary := FDictionary or NextByte shl (8 * I);
  FDictionary := Max(FDictionary, 4096);
  SetLength(FWindow, Max(4096, Min(Int64(FDictionary), Min(ASize, 1 shl 30))));
  ResetModels;
  StartRange;
end;

procedure TLzmaDecoder.SetProperties(AValue: Integer);
begin
  if AValue >= 9 * 5 * 5 then
    Damaged;
  FContextBits := AValue mod 9;
  FPlaceMask := 1 shl (AValue div 9 mod 5) - 1;
  FMatchMask := 1 shl (AValue div 45) - 1;
  SetLength(FLiterals, $300 shl (AValue mod 9 + AValue div 9 mod 5));
end;

procedure TLzmaDecoder.StartRange;
begin
  FRange := $FFFFFFFF;
  FCode := 0;
  NextByte;
  for var I := 1 to 4 do
    FCode := FCode shl 8 or NextByte;
end;

procedure TLzmaDecoder.ResetModels;

  procedure Reset(var AModels; ASize: Integer);
  begin
    var Model := PWord(@AModels);
    for var I := 1 to ASize div 2 do
    begin
      Model^ := Half;
      Inc(Model);
    end;
  end;

begin
  FState := 0;
  FRemaining := 0;
  FillChar(FDistances, SizeOf(FDistances), 0);
  Reset(FLiterals[0], Length(FLiterals) * 2);
  Reset(FIsMatch, SizeOf(FIsMatch));
  Reset(FIsLongRepeat, SizeOf(FIsLongRepeat));
  Reset(FIsRepeat, SizeOf(FIsRepeat));
  Reset(FIsRepeat0, SizeOf(FIsRepeat0));
  Reset(FIsRepeat1, SizeOf(FIsRepeat1));
  Reset(FIsRepeat2, SizeOf(FIsRepeat2));
  Reset(FSlots, SizeOf(FSlots));
  Reset(FSpecial, SizeOf(FSpecial));
  Reset(FAlign, SizeOf(FAlign));
  Reset(FLengths, SizeOf(FLengths));
  Reset(FRepeatLengths, SizeOf(FRepeatLengths));
end;

function TLzmaDecoder.Bit(var AModel: Word): Integer;
begin
  if FRange < 1 shl 24 then
  begin
    FRange := FRange shl 8;
    FCode := FCode shl 8 or NextByte;
  end;
  var Bound: Cardinal := (FRange shr 11) * AModel;
  if FCode < Bound then
  begin
    FRange := Bound;
    AModel := AModel + (2048 - AModel) shr 5;
    Result := 0;
  end
  else
  begin
    Dec(FRange, Bound);
    Dec(FCode, Bound);
    AModel := AModel - AModel shr 5;
    Result := 1;
  end;
end;

function TLzmaDecoder.Tree(AModels: PWord; ABits: Integer): Integer;
begin
  Result := 1;
  for var I := 1 to ABits do
    Result := Result shl 1 or Bit(AModels[Result]);
  Dec(Result, 1 shl ABits);
end;

function TLzmaDecoder.ReverseTree(AModels: PWord; ABits: Integer): Cardinal;
begin
  Result := 0;
  var Node := 1;
  for var I := 0 to ABits - 1 do
  begin
    var Value := Bit(AModels[Node]);
    Node := Node shl 1 or Value;
    Result := Result or Cardinal(Value) shl I;
  end;
end;

function TLzmaDecoder.PlainBits(ACount: Integer): Cardinal;
begin
  Result := 0;
  for var I := 1 to ACount do
  begin
    if FRange < 1 shl 24 then
    begin
      FRange := FRange shl 8;
      FCode := FCode shl 8 or NextByte;
    end;
    FRange := FRange shr 1;
    Result := Result shl 1;
    if FCode >= FRange then
    begin
      Dec(FCode, FRange);
      Inc(Result);
    end;
  end;
end;

function TLzmaDecoder.MatchLength(var AModel: TLengthModel; APlace: Integer): Integer;
begin
  if Bit(AModel.Choice) = 0 then
    Result := 2 + Tree(@AModel.Low[APlace], 3)
  else if Bit(AModel.Choice2) = 0 then
    Result := 10 + Tree(@AModel.Middle[APlace], 3)
  else
    Result := 18 + Tree(@AModel.High, 8);
end;

function TLzmaDecoder.MatchDistance(ALength: Integer): Cardinal;
begin
  var Slot := Tree(@FSlots[Min(ALength - 2, 3)], 6);
  if Slot < 4 then
    Exit(Slot);
  var Direct := Slot shr 1 - 1;
  Result := Cardinal(2 or (Slot and 1)) shl Direct;
  if Slot < 14 then
    Inc(Result, ReverseTree(PWord(@FSpecial[0]) + (Integer(Result) - Slot), Direct))
  else
  begin
    Inc(Result, PlainBits(Direct - 4) shl 4);
    Inc(Result, ReverseTree(@FAlign, 4));
  end;
end;

{ decodes into the window, from FPlace up to ALimit }
procedure TLzmaDecoder.Fill(ALimit: Integer);
begin
  var Size := Length(FWindow);
  while (FPlace < ALimit) and not FEnded do
  begin
    if FRemaining > 0 then
    begin
      var From := FPlace - Integer(FDistances[0]) - 1;
      if From < 0 then
        Inc(From, Size);
      var Count := Min(FRemaining, ALimit - FPlace);
      Dec(FRemaining, Count);
      Inc(FFilled, Count);
      for var I := 1 to Count do
      begin
        FWindow[FPlace] := FWindow[From];
        Inc(FPlace);
        Inc(From);
        if From = Size then
          From := 0;
      end;
      Continue;
    end;

    var Aligned := Integer(FFilled) and FMatchMask;
    if Bit(FIsMatch[FState, Aligned]) = 0 then
    begin
      var Before: Integer := if FFilled = 0 then 0 else FWindow[if FPlace = 0 then Size - 1 else FPlace - 1];
      var Models: PWord := @FLiterals[$300 * (((Integer(FFilled) and FPlaceMask) shl FContextBits) +
        Before shr (8 - FContextBits))];
      var Value := 1;
      if FState >= 7 then
      begin
        { after a match: the byte it would have gone on with tells what this one is not }
        var From := FPlace - Integer(FDistances[0]) - 1;
        if From < 0 then
          Inc(From, Size);
        var Expected := Integer(FWindow[From]);
        repeat
          Expected := Expected shl 1;
          var Wanted := Expected and $100;
          var Taken := Bit(Models[$100 + Wanted + Value]);
          Value := Value shl 1 or Taken;
          if (Wanted <> 0) <> (Taken <> 0) then
            Break;
        until Value >= $100;
      end;
      while Value < $100 do
        Value := Value shl 1 or Bit(Models[Value]);
      FWindow[FPlace] := Byte(Value);
      Inc(FPlace);
      Inc(FFilled);
      FState := if FState < 4 then 0 else if FState < 10 then FState - 3 else FState - 6;
      Continue;
    end;

    if Bit(FIsRepeat[FState]) = 0 then
    begin
      FDistances[3] := FDistances[2];
      FDistances[2] := FDistances[1];
      FDistances[1] := FDistances[0];
      FRemaining := MatchLength(FLengths, Aligned);
      FDistances[0] := MatchDistance(FRemaining);
      FState := if FState < 7 then 7 else 10;
      if FDistances[0] = $FFFFFFFF then
      begin
        FRemaining := 0;
        FEnded := True;
        Exit;
      end;
    end
    else
    begin
      if FFilled = 0 then
        Damaged;
      if Bit(FIsRepeat0[FState]) = 0 then
      begin
        if Bit(FIsLongRepeat[FState, Aligned]) = 0 then
        begin
          FState := if FState < 7 then 9 else 11;
          FRemaining := 1;
        end;
      end
      else
      begin
        var Distance := FDistances[1];
        if Bit(FIsRepeat1[FState]) <> 0 then
        begin
          Distance := FDistances[2];
          if Bit(FIsRepeat2[FState]) <> 0 then
          begin
            Distance := FDistances[3];
            FDistances[3] := FDistances[2];
          end;
          FDistances[2] := FDistances[1];
        end;
        FDistances[1] := FDistances[0];
        FDistances[0] := Distance;
      end;
      if FRemaining = 0 then
      begin
        FRemaining := MatchLength(FRepeatLengths, Aligned);
        FState := if FState < 7 then 8 else 11;
      end;
    end;
    if (Int64(FDistances[0]) >= FFilled) or (FDistances[0] >= Cardinal(Size)) then
      Damaged;
  end;
end;

function TLzmaDecoder.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  Result := 0;
  while Result < ACount do
  begin
    if FTaken = FPlace then
    begin
      if FEnded then
        Break;
      if FPlace = Length(FWindow) then
      begin
        FPlace := 0;
        FTaken := 0;
      end;
      { no further than is asked for: there may be no data behind the last byte }
      Fill(Min(Length(FWindow), FPlace + ACount - Result));
    end;
    var Count := Min(FPlace - FTaken, ACount - Result);
    if Count > 0 then
      Move(FWindow[FTaken], ABuffer[Result], Count);
    Inc(FTaken, Count);
    Inc(Result, Count);
  end;
end;

{ TLzma2Decoder }

constructor TLzma2Decoder.CreateWhole(AInput: TByteSource; ASize: Integer);
begin
  Create(AInput);
  SetLength(FWindow, Max(ASize, 1));
end;

{ False: the end }
function TLzma2Decoder.NextChunk: Boolean;
const
  MostLiteralBits = 4;

  function NextSize: Integer;
  begin
    Result := NextByte shl 8;
    Result := Result + NextByte + 1;
  end;

begin
  var Control := Integer(NextByte);
  if Control = 0 then
    Exit(False);
  Result := True;
  { nothing that was before is referred to }
  if (Control = 1) or (Control >= $E0) then
    FFilled := 0;
  if Control < $80 then
  begin
    if Control > 2 then
      Damaged;
    var Count := NextSize;
    if Count > Length(FWindow) - FPlace then
      Damaged;
    Take(@FWindow[FPlace], Count);
    Inc(FPlace, Count);
    Inc(FFilled, Count);
    Exit;
  end;

  var Size := (Control and $1F) shl 16 + NextSize;
  if Size > Length(FWindow) - FPlace then
    Damaged;
  { its packed size: the range coder finds its end itself }
  NextSize;
  if Control >= $C0 then
  begin
    var Properties := Integer(NextByte);
    if Properties mod 9 + Properties div 9 mod 5 > MostLiteralBits then
      Damaged;
    SetProperties(Properties);
    FReady := True;
  end;
  if not FReady then
    Damaged;
  if Control >= $A0 then
    ResetModels;
  StartRange;
  Fill(FPlace + Size);
  if FEnded or (FRemaining > 0) then
    Damaged;
  if FRange < 1 shl 24 then
    FCode := FCode shl 8 or NextByte;
  if FCode <> 0 then
    Damaged;
end;

function TLzma2Decoder.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  Result := 0;
  while Result < ACount do
  begin
    if (FTaken = FPlace) and not NextChunk then
      Break;
    var Count := Min(FPlace - FTaken, ACount - Result);
    Move(FWindow[FTaken], ABuffer[Result], Count);
    Inc(FTaken, Count);
    Inc(Result, Count);
  end;
end;

{ AZO }

const
  AzoCodes = 128;
  FlagBits = 12;
  TreeBits = 10;

type
  { whether something is so, by the last 8 answers }
  TAzoFlag = record
    State: Integer;
    Chances: array[0..255] of Cardinal;
    procedure Reset;
  end;

  { the most recent first }
  TAzoRecent = record
    Values: array[0..AzoCodes - 1] of Integer;
    procedure Reset(AFirst, AStep: Integer);
    procedure Add(AValue, ASize: Integer);
    function Use(AIndex: Integer): Integer;
  end;

  { a symbol by its context: a tree for each context and one for each group of contexts; the one that has been guessing
    better is asked, both learn }
  TAzoPredictor = record
    Bits, Shift: Integer;
    Fine, Coarse: TArray<Word>;
    Luck: TArray<Integer>;
    procedure Reset(AContexts, ABits, AShift: Integer);
  end;

  TAzoModel = class
  private
    FNext, FLimit: PByte;
    FBits: Cardinal;
    FBitCount: Integer;
    FMissing: Integer;
    FLow, FUp, FTag: Cardinal;
    FIsMatch, FIsRemembered, FIsRecentIndex, FIsRecentDistance: TAzoFlag;
    FIndexTree, FDistanceTree: array[0..AzoCodes - 1] of Word;
    FRecentIndexTree, FRecentDistanceTree: array[0..1] of Word;
    FLiterals, FLengths: TAzoPredictor;
    FLengthHistory, FPlaceHistory, FRecentDistances, FRecentIndexes: TAzoRecent;
    function InputBits(ACount: Integer): Cardinal;
    procedure Rescale;
    function Choose(AChance: Cardinal; ATotalBits: Integer): Integer;
    function Uniform(ABits: Integer): Integer;
    function Flag(var AFlag: TAzoFlag): Boolean;
    function Tree(AChances: PWord; ABits: Integer): Integer;
    function Predicted(var APredictor: TAzoPredictor; AContext: Integer): Integer;
    procedure Reset;
  public
    procedure Decode(AInput: PByte; AInputSize: Integer; AOutput: PByte; AOutputSize: Integer);
  end;

var
  LengthCodes, DistanceCodes: array[0..AzoCodes] of Integer;

function LengthExtra(ACode: Integer): Integer; inline;
begin
  Result := if ACode < 32 then 0 else (ACode - 32) div 8;
end;

function DistanceExtra(ACode: Integer): Integer; inline;
begin
  Result := if ACode < 16 then 0 else (ACode - 16) div 4;
end;

procedure MakeAzoCodes;
begin
  LengthCodes[0] := 2;
  DistanceCodes[0] := 1;
  for var I := 1 to AzoCodes do
  begin
    LengthCodes[I] := LengthCodes[I - 1] + 1 shl LengthExtra(I - 1);
    DistanceCodes[I] := DistanceCodes[I - 1] + 1 shl DistanceExtra(I - 1);
  end;
end;

function DistanceCode(ADistance: Integer): Integer;
begin
  var First := 0;
  var Last := AzoCodes - 1;
  while First < Last do
  begin
    var Middle := (First + Last + 1) shr 1;
    if DistanceCodes[Middle] <= ADistance then
      First := Middle
    else
      Last := Middle - 1;
  end;
  Result := First;
end;

procedure ResetTree(AChances: PWord; ACount: Integer);
begin
  for var I := 0 to ACount - 1 do
    AChances[I] := 512;
end;

procedure TAzoFlag.Reset;
begin
  State := 0;
  for var I := 0 to 255 do
    Chances[I] := 2048;
end;

procedure TAzoRecent.Reset(AFirst, AStep: Integer);
begin
  for var I := 0 to High(Values) do
    Values[I] := AFirst + I * AStep;
end;

procedure TAzoRecent.Add(AValue, ASize: Integer);
begin
  Move(Values[0], Values[1], (ASize - 1) * SizeOf(Integer));
  Values[0] := AValue;
end;

function TAzoRecent.Use(AIndex: Integer): Integer;
begin
  Result := Values[AIndex];
  if AIndex > 0 then
    Move(Values[0], Values[1], AIndex * SizeOf(Integer));
  Values[0] := Result;
end;

procedure TAzoPredictor.Reset(AContexts, ABits, AShift: Integer);
begin
  Bits := ABits;
  Shift := AShift;
  SetLength(Fine, AContexts shl ABits);
  SetLength(Coarse, (AContexts shr AShift) shl ABits);
  ResetTree(@Fine[0], Length(Fine));
  ResetTree(@Coarse[0], Length(Coarse));
  Luck := nil;
  SetLength(Luck, AContexts);
end;

{ the coder looks up to 32 bits ahead: behind the end of the data are zeros }
function TAzoModel.InputBits(ACount: Integer): Cardinal;
begin
  Result := 0;
  while ACount > 0 do
  begin
    if FBitCount = 0 then
    begin
      if FNext < FLimit then
      begin
        FBits := FNext^;
        Inc(FNext);
      end
      else
      begin
        FBits := 0;
        Inc(FMissing);
        if FMissing > 8 then
          Damaged;
      end;
      FBitCount := 8;
    end;
    var Count := Min(ACount, FBitCount);
    Dec(FBitCount, Count);
    Dec(ACount, Count);
    Result := Result shl Count or (FBits shr FBitCount) and (1 shl Count - 1);
  end;
end;

procedure TAzoModel.Rescale;
begin
  { the leading bits both bounds have in common are done with }
  var Different := FLow xor FUp;
  if Different and $80000000 = 0 then
  begin
    if Different = 0 then
      Damaged;
    var Count := 31 - BsrDWord(Different);
    FTag := FTag shl Count or InputBits(Count);
    FLow := FLow shl Count;
    FUp := FUp shl Count or (Cardinal(1) shl Count - 1);
  end;
  while (FLow and $40000000 <> 0) and (FUp and $40000000 = 0) do
  begin
    FTag := (FTag shl 1 or InputBits(1)) xor $80000000;
    FLow := (FLow shl 1) and $7FFFFFFF;
    FUp := FUp shl 1 or $80000001;
  end;
end;

{ AChance: that of 0 }
function TAzoModel.Choose(AChance: Cardinal; ATotalBits: Integer): Integer;
begin
  var Bound := Cardinal((UInt64(FUp) - FLow + 1) shr ATotalBits) * AChance;
  if FTag - FLow >= Bound then
  begin
    Inc(FLow, Bound);
    Result := 1;
  end
  else
  begin
    FUp := FLow + Bound - 1;
    Result := 0;
  end;
  Rescale;
end;

function TAzoModel.Uniform(ABits: Integer): Integer;
begin
  var Step := Cardinal((UInt64(FUp) - FLow + 1) shr ABits);
  if Step = 0 then
    Damaged;
  var Value := (FTag - FLow) div Step;
  if Value >= Cardinal(1) shl ABits then
    Damaged;
  Inc(FLow, Step * Value);
  FUp := FLow + Step - 1;
  Rescale;
  Result := Value;
end;

function TAzoModel.Flag(var AFlag: TAzoFlag): Boolean;
begin
  var Chance: PCardinal := @AFlag.Chances[AFlag.State];
  var Value := Choose(Chance^, FlagBits);
  if Value = 0 then
    Inc(Chance^, (4096 - Chance^) shr 6)
  else
    Dec(Chance^, Chance^ shr 6);
  AFlag.State := (AFlag.State shl 1 or Value) and 255;
  Result := Value <> 0;
end;

procedure Learn(var AChance: Word; AValue: Integer); inline;
begin
  if AValue = 0 then
    AChance := AChance + (1024 - AChance) shr 4
  else
    AChance := AChance - AChance shr 4;
end;

function TAzoModel.Tree(AChances: PWord; ABits: Integer): Integer;
begin
  Result := 1;
  for var I := 1 to ABits do
  begin
    var Value := Choose(AChances[Result], TreeBits);
    Learn(AChances[Result], Value);
    Result := Result shl 1 or Value;
  end;
  Dec(Result, 1 shl ABits);
end;

function TAzoModel.Predicted(var APredictor: TAzoPredictor; AContext: Integer): Integer;
begin
  var Bits := APredictor.Bits;
  var Fine: PWord := @APredictor.Fine[AContext shl Bits];
  var Coarse: PWord := @APredictor.Coarse[(AContext shr APredictor.Shift) shl Bits];
  var Luck: PInteger := @APredictor.Luck[AContext];
  var Asked := if Luck^ >= 0 then Fine else Coarse;
  var Other := if Luck^ >= 0 then Coarse else Fine;
  Result := Tree(Asked, Bits);

  { the other one learns the answer too; then which of them, as they are now, finds it more likely }
  var Node := 1;
  var FineChance: Cardinal := 1;
  var CoarseChance: Cardinal := 1;
  for var I := Bits - 1 downto 0 do
  begin
    var Value := (Result shr I) and 1;
    Learn(Other[Node], Value);
    if (FineChance or CoarseChance) and $FFC00000 <> 0 then
    begin
      FineChance := FineChance shr TreeBits;
      CoarseChance := CoarseChance shr TreeBits;
    end;
    FineChance := FineChance * Cardinal(if Value <> 0 then 1024 - Fine[Node] else Fine[Node]);
    CoarseChance := CoarseChance * Cardinal(if Value <> 0 then 1024 - Coarse[Node] else Coarse[Node]);
    Node := Node shl 1 or Value;
  end;
  if FineChance > CoarseChance then
    Inc(Luck^)
  else if FineChance < CoarseChance then
    Dec(Luck^);
end;

procedure TAzoModel.Reset;
begin
  FIsMatch.Reset;
  FIsRemembered.Reset;
  FIsRecentIndex.Reset;
  FIsRecentDistance.Reset;
  ResetTree(@FIndexTree, AzoCodes);
  ResetTree(@FDistanceTree, AzoCodes);
  ResetTree(@FRecentIndexTree, 2);
  ResetTree(@FRecentDistanceTree, 2);
  FLiterals.Reset(256, 8, 5);
  FLengths.Reset(AzoCodes, 7, 4);
  FLengthHistory.Reset(2, 1);
  FPlaceHistory.Reset(0, 0);
  FRecentDistances.Reset(1, 1);
  FRecentIndexes.Reset(0, 1);
end;

procedure TAzoModel.Decode(AInput: PByte; AInputSize: Integer; AOutput: PByte; AOutputSize: Integer);
begin
  Reset;
  FNext := AInput;
  FLimit := AInput + AInputSize;
  FBitCount := 0;
  FMissing := 0;
  FLow := 0;
  FUp := $FFFFFFFF;
  FTag := InputBits(32);

  AOutput[0] := Predicted(FLiterals, 0);
  var Place := 1;
  while Place < AOutputSize do
  begin
    if not Flag(FIsMatch) then
    begin
      AOutput[Place] := Predicted(FLiterals, AOutput[Place - 1]);
      Inc(Place);
      Continue;
    end;

    var Distance, Size: Integer;
    if Flag(FIsRemembered) then
    begin
      var Index: Integer;
      if Flag(FIsRecentIndex) then
        Index := FRecentIndexes.Use(Tree(@FRecentIndexTree, 1))
      else
      begin
        Index := Tree(@FIndexTree, 7);
        FRecentIndexes.Add(Index, 2);
      end;
      Size := FLengthHistory.Use(Index);
      Distance := Place - FPlaceHistory.Use(Index);
    end
    else
    begin
      if Flag(FIsRecentDistance) then
        Distance := FRecentDistances.Use(Tree(@FRecentDistanceTree, 1))
      else
      begin
        var Code := Tree(@FDistanceTree, 7);
        Distance := DistanceCodes[Code];
        if DistanceExtra(Code) > 0 then
          Inc(Distance, Uniform(DistanceExtra(Code)));
        FRecentDistances.Add(Distance, 2);
      end;
      var LengthCode := Predicted(FLengths, DistanceCode(Distance));
      Size := LengthCodes[LengthCode];
      if LengthExtra(LengthCode) > 0 then
        Inc(Size, Uniform(LengthExtra(LengthCode)));
      FLengthHistory.Add(Size, AzoCodes);
      FPlaceHistory.Add(Place, AzoCodes);
    end;

    if (Distance <= 0) or (Distance > Place) or (Size > AOutputSize - Place) then
      Damaged;
    for var I := Place to Place + Size - 1 do
      AOutput[I] := AOutput[I - Distance];
    Inc(Place, Size);
  end;
end;

{ the targets of calls and jumps in a program were made absolute; back to relative }
procedure RestoreProgram(AData: PByte; ASize: Integer);
begin
  var Place := 0;
  while Place < ASize - 4 do
  begin
    if AData[Place] and $FE <> $E8 then
    begin
      Inc(Place);
      Continue;
    end;
    if (AData[Place + 4] = 0) or (AData[Place + 4] = $FF) then
    begin
      var Target := PCardinal(AData + Place + 1);
      var Address := Target^ - Cardinal(Place);
      Target^ := if Address and $01000000 <> 0 then Address or $FF000000 else Address and $00FFFFFF;
    end;
    Inc(Place, 5);
  end;
end;

destructor TAzoDecoder.Destroy;
begin
  FModel.Free;
  inherited;
end;

function TAzoDecoder.NextBlock: Boolean;
const
  LargestBlock = 1 shl 28;

  function NextNumber: Cardinal;
  begin
    Result := 0;
    for var I := 1 to 4 do
      Result := Result shl 8 or NextByte;
  end;

begin
  if not FStarted then
  begin
    if NextByte <> Ord('1') then
      Damaged;
    FProgramFilter := Odd(NextByte);
    FModel := TAzoModel.Create;
    FStarted := True;
  end;
  var Size := NextNumber;
  var PackedSize := NextNumber;
  if Size xor PackedSize <> NextNumber then
    Damaged;
  FBlockPlace := 0;
  if (Size = 0) and (PackedSize = 0) then
  begin
    FBlock := nil;
    Exit(False);
  end;
  if (Size = 0) or (PackedSize = 0) or (Size > LargestBlock) or (PackedSize > Size) then
    Damaged;
  SetLength(FBlock, Size);
  if PackedSize = Size then
    Take(@FBlock[0], Size)
  else
  begin
    var Input: TBytes;
    SetLength(Input, PackedSize);
    Take(@Input[0], PackedSize);
    TAzoModel(FModel).Decode(@Input[0], PackedSize, @FBlock[0], Size);
  end;
  if FProgramFilter then
    RestoreProgram(@FBlock[0], Size);
  Result := True;
end;

function TAzoDecoder.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  Result := 0;
  while (Result < ACount) and not FEnded do
  begin
    if FBlockPlace = Length(FBlock) then
    begin
      FEnded := not NextBlock;
      Continue;
    end;
    var Count := Min(Length(FBlock) - FBlockPlace, ACount - Result);
    Move(FBlock[FBlockPlace], ABuffer[Result], Count);
    Inc(FBlockPlace, Count);
    Inc(Result, Count);
  end;
end;

{ TBZip2Stream }

type
  TStreamSource = class(TByteSource)
  private
    FStream: TStream;
  public
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
  end;

function TStreamSource.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  Result := FStream.Read(ABuffer^, ACount);
end;

constructor TBZip2Stream.Create(AInput: TStream);
begin
  inherited Create;
  FSource := TStreamSource.Create;
  TStreamSource(FSource).FStream := AInput;
  FDecoder := TBZip2Decoder.Create(FSource);
end;

destructor TBZip2Stream.Destroy;
begin
  FDecoder.Free;
  FSource.Free;
  inherited;
end;

function TBZip2Stream.Read(var ABuffer; ACount: Longint): Longint;
begin
  Result := FDecoder.Read(@ABuffer, ACount);
  Inc(FPosition, Result);
end;

function TBZip2Stream.Write(const ABuffer; ACount: Longint): Longint;
begin
  raise EStreamError.Create('TBZip2Stream is read-only');
end;

{ only tells where it is }
function TBZip2Stream.Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64;
begin
  if (AOrigin = soEnd) or (AOffset <> (if AOrigin = soCurrent then Int64(0) else FPosition)) then
    raise EStreamError.Create('TBZip2Stream reads forward only');
  Result := FPosition;
end;

initialization
  MakeBZip2Crc;
  MakeAzoCodes;

end.
