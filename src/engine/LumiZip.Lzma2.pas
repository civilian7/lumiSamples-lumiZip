unit LumiZip.Lzma2;

{ LZMA2 in blocks that are packed side by side, for .7z and .xz: how the work is cut (TLzma2Plan), one block
  (TLzma2Packer, one for each thread) and what .xz has around the blocks (TXzFrame).
  A block that starts with an empty dictionary costs size. So it gets the end of the block before it, as with Deflate,
  and only every few blocks, where a segment begins, the dictionary is empty: other programs unpack the segments side by
  side. }

interface

{$REGION 'uses'}
uses
  System.SysUtils;
{$ENDREGION}

type
  TLzma2Plan = record
    Level: Integer;
    DictionarySize: Cardinal;
    { a multiple of 16: the positions in a block count from there }
    BlockSize: Integer;
    { of the block before, what a block gets to know }
    Overlap: Integer;
    { blocks to a segment }
    SegmentBlocks: Integer;
    Threads: Integer;
    { blocks under way, those that wait to be packed or written too }
    Room: Integer;
    { ATotal: about how much there is to pack }
    class function Make(ALevel, AThreads: Integer; ATotal: Int64): TLzma2Plan; static;
    { how the formats write DictionarySize }
    function DictionaryMark: Byte;
  end;

  { after each step, with how much of the block is done; an exception stops it }
  TLzma2Step = reference to procedure(ADone: Integer);

  TLzma2Packer = class
  private
    FContext: Pointer;
  public
    constructor Create;
    destructor Destroy; override;
    { a whole stream, with the end mark (one byte 0). ABefore: what the reader has unpacked just before it }
    procedure Pack(const APlan: TLzma2Plan; const ABefore, AInput: TBytes; AInputSize: Integer; out AOutput: TBytes;
      out AOutputSize: Integer; const AStep: TLzma2Step);
  end;

  { the pieces of an .xz around its blocks. The check is CRC-32, which the block pool makes anyway }
  TXzFrame = class
  private
    FIndex: TBytes;
    FIndexSize: Integer;
    FBlocks: Int64;
    procedure Add(AValue: Int64);
  public
    class function Head: TBytes; static;
    { in front of the packed data. The sizes let other programs unpack the blocks side by side }
    class function BlockHead(const APlan: TLzma2Plan; APackedSize, ASize: Int64): TBytes; static;
    { behind the packed data; keeps what the index has to say about the block }
    function BlockTail(AHeadSize: Integer; APackedSize, ASize: Int64; ACrc: Cardinal): TBytes;
    function Tail: TBytes;
  end;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  Win32.System.SystemInformation,
  LumiZip.Codec,
  LumiZip.Types;
{$ENDREGION}

function DictionaryOf(AMark: Integer): Int64;
begin
  Result := Int64(2 or (AMark and 1)) shl (AMark div 2 + 11);
end;

{ bytes the program may take without making the computer slow }
function MemoryLimit: Int64;
begin
  var Status: MEMORYSTATUSEX;
  FillChar(Status, SizeOf(Status), 0);
  Status.dwLength := SizeOf(Status);
  if not GlobalMemoryStatusEx(Status) then
    Exit(Int64(1) shl 30);
  Result := Min(Int64(Status.ullAvailPhys), Int64(Status.ullAvailPageFile)) div 2;
end;

{ TLzma2Plan }

class function TLzma2Plan.Make(ALevel, AThreads: Integer; ATotal: Int64): TLzma2Plan;
const
  { of the presets of liblzma, in KB }
  Dictionaries: array[0..9] of Integer = (256, 1024, 2048, 4096, 4096, 8192, 8192, 16384, 32768, 65536);
  { a segment in dictionaries: beyond it hardly anything is gained }
  SegmentFactor = 4;
  SmallestBlock = 1 shl 20;
  { half a dictionary, but not more than this, is the shortest block. The result is about 2 % larger than in one piece;
    shorter blocks pack faster on many cores, and worse. To learn the end of the block before takes over half the time of
    packing as much, and cannot be stopped on the way }
  LargestOverlap = 8 shl 20;
begin
  Result.Level := EnsureRange(ALevel, 0, 9);
  { more than there is to pack would only cost memory }
  var Wanted := Min(Int64(Dictionaries[Result.Level]) * 1024, Max(ATotal, 1));
  var Mark := 0;
  while DictionaryOf(Mark) < Wanted do
    Inc(Mark);
  Result.DictionarySize := DictionaryOf(Mark);

  var Encoder := Lzma2Memory(Result.Level, Result.DictionarySize);
  var Limit := MemoryLimit;
  Result.Threads := Max(AThreads, 1);
  { fewer threads make longer blocks, which may not leave room for as many again }
  for var Pass := 1 to 2 do
  begin
    { two rounds for each thread: the last round is seldom a full one }
    Result.BlockSize := EnsureRange(ATotal div (Result.Threads * 2),
      EnsureRange(Result.DictionarySize div 2, SmallestBlock, LargestOverlap),
      Max(Int64(Result.DictionarySize) * SegmentFactor, SmallestBlock));
    Result.BlockSize := (Result.BlockSize + SmallestBlock - 1) div SmallestBlock * SmallestBlock;
    { beside what it works on, a block that waits and what others have made }
    var Share := Encoder + 2 * Int64(Result.BlockSize);
    Result.Threads := Max(Min(Result.Threads, Limit div Share), 1);
  end;
  Result.Threads := Max(Min(Result.Threads, (ATotal + Result.BlockSize - 1) div Result.BlockSize), 1);
  Result.Overlap := Min(Min(Result.DictionarySize, Result.BlockSize), LargestOverlap);
  Result.SegmentBlocks := Max(Int64(Result.DictionarySize) * SegmentFactor div Result.BlockSize, 1);
  Result.Room := Result.Threads + Result.Threads div 4 + 1;
end;

function TLzma2Plan.DictionaryMark: Byte;
begin
  Result := 0;
  while DictionaryOf(Result) < DictionarySize do
    Inc(Result);
end;

{ TLzma2Packer }

constructor TLzma2Packer.Create;
begin
  inherited Create;
  FContext := OpenLzma2;
  if FContext = nil then
    raise EArchiveProblem.Create(Tr('LZMA2 에는 lumiarc.dll 이 필요합니다.'));
end;

destructor TLzma2Packer.Destroy;
begin
  CloseLzma2(FContext);
  inherited;
end;

procedure TLzma2Packer.Pack(const APlan: TLzma2Plan; const ABefore, AInput: TBytes; AInputSize: Integer;
  out AOutput: TBytes; out AOutputSize: Integer; const AStep: TLzma2Step);
const
  { a fraction of a second at the highest level: so long a cancelled job goes on }
  StepSize = 128 * 1024;
  SpareSize = 64 * 1024;
begin
  { a cancelled job ends here before the longest step, and right behind it }
  AStep(0);
  case StartLzma2(FContext, APlan.Level, APlan.DictionarySize, PByte(ABefore), Length(ABefore)) of
    0: ;
    -2: raise EArchiveProblem.Create(Tr('메모리가 부족합니다. 압축 수준이나 스레드 수를 낮춰 주세요.'));
  else
    raise EArchiveProblem.Create('LZMA2');
  end;
  AStep(0);
  AOutputSize := 0;
  SetLength(AOutput, AInputSize div 3 + SpareSize);
  var Done := 0;
  var Status := 1;
  while Status <> 0 do
  begin
    { most data needs no more than the first third; twice the input is never reached }
    if Length(AOutput) - AOutputSize < SpareSize then
      SetLength(AOutput, Length(AOutput) + AInputSize div 3 + SpareSize);
    var Count := Min(StepSize, AInputSize - Done);
    var Taken, Made: Int64;
    Status := StepLzma2(FContext, @AOutput[AOutputSize], Length(AOutput) - AOutputSize, Made,
      if Count > 0 then @AInput[Done] else nil, Count, Taken, Done + Count = AInputSize);
    if Status < 0 then
      raise EArchiveProblem.Create('LZMA2');
    Inc(Done, Integer(Taken));
    Inc(AOutputSize, Integer(Made));
    AStep(Done);
  end;
  { it may wait for its turn: what was too much is given back }
  SetLength(AOutput, AOutputSize);
end;

{ TXzFrame }

const
  { no flags, CRC-32 }
  XzFlags: array[0..1] of Byte = (0, 1);
  CheckSize = 4;

{ seven bits to a byte, the lowest first }
function Number(AValue: Int64): TBytes;
begin
  Result := nil;
  while AValue >= $80 do
  begin
    Result := Result + [Byte(AValue and $7F or $80)];
    AValue := AValue shr 7;
  end;
  Result := Result + [Byte(AValue)];
end;

function Bytes32(AValue: Cardinal): TBytes;
begin
  SetLength(Result, 4);
  PCardinal(@Result[0])^ := AValue;
end;

function CrcOf(const AData: TBytes): Cardinal;
begin
  Result := UpdateCrc(0, @AData[0], Length(AData));
end;

function Padding(ASize: Int64): TBytes;
begin
  Result := nil;
  { new bytes are 0 }
  SetLength(Result, (4 - ASize and 3) and 3);
end;

class function TXzFrame.Head: TBytes;
const
  Magic: array[0..5] of Byte = ($FD, $37, $7A, $58, $5A, 0);
begin
  SetLength(Result, SizeOf(Magic) + SizeOf(XzFlags));
  Move(Magic, Result[0], SizeOf(Magic));
  Move(XzFlags, Result[SizeOf(Magic)], SizeOf(XzFlags));
  Result := Result + Bytes32(UpdateCrc(0, @XzFlags, SizeOf(XzFlags)));
end;

class function TXzFrame.BlockHead(const APlan: TLzma2Plan; APackedSize, ASize: Int64): TBytes;
const
  { one filter, both sizes are given }
  BlockFlags = $C0;
  FilterLzma2 = $21;
begin
  var Whole: TBytes := [0, BlockFlags];
  Whole := Whole + Number(APackedSize) + Number(ASize) + [Byte(FilterLzma2), Byte(1), APlan.DictionaryMark];
  Whole := Whole + Padding(Length(Whole));
  { with the checksum, in units of four bytes, less one }
  Whole[0] := Length(Whole) div 4;
  Result := Whole + Bytes32(CrcOf(Whole));
end;

procedure TXzFrame.Add(AValue: Int64);
begin
  var Data := Number(AValue);
  if FIndexSize + Length(Data) > Length(FIndex) then
    SetLength(FIndex, Length(FIndex) * 2 + 64);
  Move(Data[0], FIndex[FIndexSize], Length(Data));
  Inc(FIndexSize, Length(Data));
end;

function TXzFrame.BlockTail(AHeadSize: Integer; APackedSize, ASize: Int64; ACrc: Cardinal): TBytes;
begin
  Inc(FBlocks);
  { without the padding }
  Add(AHeadSize + APackedSize + CheckSize);
  Add(ASize);
  Result := Padding(APackedSize) + Bytes32(ACrc);
end;

function TXzFrame.Tail: TBytes;
begin
  var Whole: TBytes := [Byte(0)];
  Whole := Whole + Number(FBlocks) + Copy(FIndex, 0, FIndexSize);
  Whole := Whole + Padding(Length(Whole));
  Whole := Whole + Bytes32(CrcOf(Whole));
  var Footer := Bytes32(Length(Whole) div 4 - 1) + [XzFlags[0], XzFlags[1]];
  Result := Whole + Bytes32(CrcOf(Footer)) + Footer + [Byte(Ord('Y')), Byte(Ord('Z'))];
end;

end.
