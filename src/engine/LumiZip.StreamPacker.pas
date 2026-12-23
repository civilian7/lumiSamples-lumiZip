unit LumiZip.StreamPacker;

{ One stream packed on every core: what is around a tar (tgz, tzst) or a single file (gz, zst). It is cut into the blocks
  of LumiZip.Deflate, which are written in order. As gzip the result is one ordinary member, as Zstandard several
  frames in a row; every reader takes both. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Generics.Collections,
  LumiZip.Deflate,
  LumiZip.Volumes;
{$ENDREGION}

type
  TStreamPacker = class
  private
    FOutput: TVolumeWriter;
    FCodec: TBlockCodec;
    FPool: TDeflatePool;
    FBlocks: TQueue<TDeflateBlock>;
    FRoom: Integer;
    FInput: TBytes;
    FFilled: Integer;
    FDictionary: TBytes;
    FCrc: Cardinal;
    FSize: Int64;
    procedure Submit(ALast: Boolean);
    procedure WriteOldest;
  public
    { ACodec: bcDeflate makes gzip, bcZstd Zstandard }
    constructor Create(AOutput: TVolumeWriter; ACodec: TBlockCodec; ALevel, AThreads: Integer);
    destructor Destroy; override;
    procedure Write(const ABuffer; ACount: Int64);
    { what is left, and the end of the format }
    procedure Finish;
  end;

implementation

{$REGION 'uses'}
uses
  System.Math;
{$ENDREGION}

constructor TStreamPacker.Create(AOutput: TVolumeWriter; ACodec: TBlockCodec; ALevel, AThreads: Integer);
const
  { deflate, no flags, no time, system unknown }
  GzipHeader: array[0..9] of Byte = ($1F, $8B, 8, 0, 0, 0, 0, 0, 0, $FF);
begin
  inherited Create;
  FOutput := AOutput;
  FCodec := ACodec;
  FBlocks := TQueue<TDeflateBlock>.Create;
  FPool := TDeflatePool.Create(Max(AThreads, 1), ALevel);
  FRoom := if ACodec = bcZstd then FPool.ThreadCount + 4 else FPool.ThreadCount * 3 + 1;
  SetLength(FInput, if ACodec = bcZstd then ZstdBlockSize else DeflateBlockSize);
  if ACodec = bcDeflate then
    FOutput.Write(GzipHeader, SizeOf(GzipHeader));
end;

destructor TStreamPacker.Destroy;
begin
  { the threads work on the blocks: they end first }
  FPool.Free;
  if FBlocks <> nil then
    while FBlocks.Count > 0 do
      FBlocks.Dequeue.Free;
  FBlocks.Free;
  inherited;
end;

procedure TStreamPacker.Write(const ABuffer; ACount: Int64);
begin
  var Source := PByte(@ABuffer);
  while ACount > 0 do
  begin
    { only when more comes: the last block has to know that it is }
    if FFilled = Length(FInput) then
      Submit(False);
    var Count := Integer(Min(ACount, Length(FInput) - FFilled));
    Move(Source^, FInput[FFilled], Count);
    Inc(FFilled, Count);
    Inc(Source, Count);
    Dec(ACount, Count);
  end;
end;

procedure TStreamPacker.Submit(ALast: Boolean);
const
  DictionarySize = 32768;
begin
  var Block := TDeflateBlock.Create;
  FBlocks.Enqueue(Block);
  Block.Codec := FCodec;
  Block.Last := ALast;
  Block.InputSize := FFilled;
  Block.Input := FInput;
  Block.Dictionary := FDictionary;
  if not ALast then
  begin
    if FCodec = bcDeflate then
      FDictionary := Copy(FInput, FFilled - DictionarySize, DictionarySize);
    var Size := Length(FInput);
    FInput := nil;
    SetLength(FInput, Size);
  end;
  FFilled := 0;
  FPool.Submit(Block);
  if FBlocks.Count >= FRoom then
    WriteOldest;
end;

procedure TStreamPacker.WriteOldest;
begin
  var Block := FBlocks.Peek;
  FPool.Finish(Block);
  FBlocks.Dequeue;
  try
    if Block.OutputSize > 0 then
      FOutput.Write(Block.Output[0], Block.OutputSize);
    FCrc := CombineCrc(FCrc, Block.Crc, Block.InputSize);
    Inc(FSize, Block.InputSize);
  finally
    Block.Free;
  end;
end;

procedure TStreamPacker.Finish;
begin
  Submit(True);
  while FBlocks.Count > 0 do
    WriteOldest;
  if FCodec = bcDeflate then
  begin
    var Trailer: array[0..1] of Cardinal;
    Trailer[0] := FCrc;
    Trailer[1] := Cardinal(FSize and $FFFFFFFF);
    FOutput.Write(Trailer, SizeOf(Trailer));
  end;
end;

end.
