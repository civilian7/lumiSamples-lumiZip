unit LumiZip.DiskImages;

{ Images of disks: VHD, VHDX, DMG and plain ones (.img). What is in them is shown as the files in their partitions; a
  partition nobody here can read is one file. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Generics.Collections,
  LumiZip.Types,
  LumiZip.Blocks,
  LumiZip.Decoders,
  LumiZip.FileSystems,
  LumiZip.Images;
{$ENDREGION}

type
  TDiskKind = (dkNone, dkPlain, dkVhd, dkVhdx, dkDmg);

  TDiskArchive = class(TImageArchive)
  private type
    TPart = record
      Name: string;
      Start: Int64;
      Size: Int64;
    end;
  private
    FFile: TFileBlocks;
    { the disk; the file itself when it is a plain one }
    FDisk: TBlockSource;
    FFormat: string;
    FParts: TObjectList<TBlockSource>;
    FSystems: TObjectList<TFileSystem>;
    FNodes: TObjectList<TFileNode>;
    function FindParts: TArray<TPart>;
    procedure AddPart(const APart: TPart; const ABase: string; AState: TJobState);
  protected
    function GetFormatName: string; override;
    function OpenItem(AItem: TArchiveItem): TByteSource; override;
  public
    constructor Create(const AFileName: string; AKind: TDiskKind; AState: TJobState);
    destructor Destroy; override;
    { a plain one only by what is in it }
    class function KindOf(const AFileName: string): TDiskKind; static;
  end;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.Classes,
  System.StrUtils,
  System.Generics.Defaults,
  System.NetEncoding,
  LumiZip.AppleCodecs;
{$ENDREGION}

type
  TDiskItem = class(TArchiveItem)
  public
    { nil: a whole partition }
    System_: TFileSystem;
    Node: TFileNode;
    Part: TBlockSource;
  end;

  { blocks of one size, and where each is in the file; -1: zeros }
  TVirtualDisk = class(TBlockSource)
  private
    FFile: TBlockSource;
    FSize: Int64;
    FBlockSize: Int64;
    FPlaces: TArray<Int64>;
    procedure OpenVhd(const AFoot: TBytes);
    procedure OpenVhdx;
  protected
    function GetSize: Int64; override;
    procedure DoRead(APosition: Int64; ABuffer: PByte; ACount: Integer); override;
  end;

  TMacDisk = class(TBlockSource)
  private type
    TChunk = record
      Kind: Cardinal;
      Start, Size: Int64;
      Position, PackedSize: Int64;
    end;
  private
    FFile: TBlockSource;
    FSize: Int64;
    FChunks: TArray<TChunk>;
    { those unpacked last }
    FCache: array[0..7] of TBytes;
    FCached: array[0..7] of Integer;
    FNextCache: Integer;
    procedure Open(const ATrailer: TBytes);
    procedure AddTable(const AData: TBytes; ABase: Int64);
    function ChunkData(AIndex: Integer): TBytes;
  protected
    function GetSize: Int64; override;
    procedure DoRead(APosition: Int64; ABuffer: PByte; ACount: Integer); override;
  end;

const
  SectorSize = 512;

{ TVirtualDisk }

function Differencing: EArchiveProblem;
begin
  Result := EArchiveProblem.Create(Tr('다른 디스크 이미지와의 차이만 담은 파일이라 혼자서는 열 수 없습니다.'));
end;

function TVirtualDisk.GetSize: Int64;
begin
  Result := FSize;
end;

procedure TVirtualDisk.DoRead(APosition: Int64; ABuffer: PByte; ACount: Integer);
begin
  while ACount > 0 do
  begin
    var Index := APosition div FBlockSize;
    var Inside := APosition mod FBlockSize;
    var Count := Integer(Min(Int64(ACount), FBlockSize - Inside));
    if (Index > High(FPlaces)) or (FPlaces[Index] < 0) then
      FillChar(ABuffer^, Count, 0)
    else
      FFile.ReadAt(FPlaces[Index] + Inside, ABuffer, Count);
    Inc(ABuffer, Count);
    Inc(APosition, Count);
    Dec(ACount, Count);
  end;
end;

procedure TVirtualDisk.OpenVhd(const AFoot: TBytes);
begin
  FSize := Be64(AFoot, 48);
  case Be32(AFoot, 60) of
    2:
    begin
      FBlockSize := Max(FSize, 1);
      FPlaces := [Int64(0)];
      Exit;
    end;
    3: ;
    4: raise Differencing;
  else
    raise ImageDamaged;
  end;
  var Head := FFile.BytesAt(Be64(AFoot, 16), 1024);
  if not HasMark(Head, 0, 'cxsparse') then
    raise ImageDamaged;
  FBlockSize := Be32(Head, 32);
  var Count := Integer(Be32(Head, 28));
  if (FBlockSize < SectorSize) or (Count < 0) or (Count > 1 shl 28) or (Count * FBlockSize < FSize) then
    raise ImageDamaged;
  { in front of each block: which of its sectors were written. The others are zeros in the block too }
  var MapSize := (FBlockSize div SectorSize div 8 + SectorSize - 1) div SectorSize * SectorSize;
  var Table := FFile.BytesAt(Be64(Head, 16), Count * 4);
  SetLength(FPlaces, Count);
  for var I := 0 to Count - 1 do
  begin
    var Place := Be32(Table, I * 4);
    FPlaces[I] := if Place = $FFFFFFFF then -1 else Int64(Place) * SectorSize + MapSize;
  end;
end;

procedure TVirtualDisk.OpenVhdx;

  function GuidAt(const AData: TBytes; APlace: Integer): string;
  begin
    Result := IntToHex(Le32(AData, APlace), 8);
  end;

const
  { their first numbers are enough }
  GuidTable = '2DC27766';
  GuidMetadata = '8B7CA206';
  GuidParameters = 'CAA16737';
  GuidSize = '2FA54224';
  GuidSector = '8141BF1D';
  MegaByte = 1 shl 20;
begin
  { of the two heads the newer one; a log means it was not closed }
  var LogUsed := False;
  var Newest: Int64 := -1;
  for var I := 1 to 2 do
  begin
    var Head := FFile.BytesAt(I * 65536, 4096);
    if HasMark(Head, 0, 'head') and (Le64(Head, 8) > Newest) then
    begin
      Newest := Le64(Head, 8);
      LogUsed := (Le64(Head, 48) <> 0) or (Le64(Head, 56) <> 0);
    end;
  end;
  if Newest < 0 then
    raise ImageDamaged;
  if LogUsed then
    raise EArchiveProblem.Create(Tr('디스크 이미지가 제대로 닫히지 않았습니다. Windows에서 한 번 연결했다가 분리한 뒤 다시 여세요.'));

  var Regions := FFile.BytesAt(3 * 65536, 65536);
  if not HasMark(Regions, 0, 'regi') then
    raise ImageDamaged;
  var TablePlace: Int64 := 0;
  var MetadataPlace: Int64 := 0;
  for var I := 0 to Min(Integer(Le32(Regions, 8)), 2047) - 1 do
  begin
    var Id := GuidAt(Regions, 16 + I * 32);
    if Id = GuidTable then
      TablePlace := Le64(Regions, 32 + I * 32)
    else if Id = GuidMetadata then
      MetadataPlace := Le64(Regions, 32 + I * 32);
  end;
  if (TablePlace = 0) or (MetadataPlace = 0) then
    raise ImageDamaged;

  var Metadata := FFile.BytesAt(MetadataPlace, 65536);
  if not HasMark(Metadata, 0, 'metadata') then
    raise ImageDamaged;
  var Sector: Int64 := 0;
  for var I := 0 to Min(Integer(Le16(Metadata, 10)), 2047) - 1 do
  begin
    var Id := GuidAt(Metadata, 32 + I * 32);
    var Place := MetadataPlace + Le32(Metadata, 48 + I * 32);
    if Id = GuidParameters then
    begin
      var Data := FFile.BytesAt(Place, 8);
      FBlockSize := Le32(Data, 0);
      if Le32(Data, 4) and 2 <> 0 then
        raise Differencing;
    end
    else if Id = GuidSize then
      FSize := Le64(FFile.BytesAt(Place, 8), 0)
    else if Id = GuidSector then
      Sector := Le32(FFile.BytesAt(Place, 4), 0);
  end;
  if (FBlockSize < MegaByte) or (FBlockSize > 256 * MegaByte) or (FSize <= 0) or
    (Sector <> 512) and (Sector <> 4096) then
    raise ImageDamaged;
  { between the blocks there is a map for those of a differencing one }
  var Ratio := (Int64(1) shl 23) * Sector div FBlockSize;
  var Count := (FSize + FBlockSize - 1) div FBlockSize;
  if Count > 1 shl 27 then
    raise ImageDamaged;
  var Table := FFile.BytesAt(TablePlace, (Count + (Count - 1) div Ratio) * 8);
  SetLength(FPlaces, Count);
  for var I := 0 to Count - 1 do
  begin
    var Entry := Le64(Table, (I + I div Ratio) * 8);
    { 6: there }
    FPlaces[I] := if Entry and 7 = 6 then (Entry shr 20) * MegaByte else -1;
  end;
end;

{ TMacDisk }

const
  ChunkZero = 0;
  ChunkPlain = 1;
  ChunkIgnore = 2;
  ChunkZlib = $80000005;
  ChunkBZip2 = $80000006;
  ChunkLzfse = $80000007;
  ChunkXz = $80000008;
  ChunkComment = $7FFFFFFE;
  ChunkEnd = $FFFFFFFF;

function TMacDisk.GetSize: Int64;
begin
  Result := FSize;
end;

procedure TMacDisk.Open(const ATrailer: TBytes);
begin
  for var I := 0 to High(FCached) do
    FCached[I] := -1;
  { 1: the first of several files }
  if Be32(ATrailer, 60) > 1 then
    raise EArchiveProblem.Create(Tr('나누어 저장한 DMG는 열 수 없습니다.'));
  var Base := Be64(ATrailer, 24);
  var Start := Be64(ATrailer, 216);
  var Size := Be64(ATrailer, 224);
  if (Size <= 0) or (Size > 1 shl 28) then
    raise ImageDamaged;
  { a property list: resource-fork / blkx / dict / Data. The other lists (plst) have Data too }
  var Text := TEncoding.UTF8.GetString(FFile.BytesAt(Start, Size));
  var First := Pos('<key>blkx</key>', Text);
  if First = 0 then
    raise ImageDamaged;
  var Stop := Pos('</array>', Text, First);
  if Stop = 0 then
    Stop := Length(Text);
  while True do
  begin
    var Open_ := Pos('<data>', Text, First);
    if (Open_ = 0) or (Open_ > Stop) then
      Break;
    var Close_ := Pos('</data>', Text, Open_);
    if Close_ = 0 then
      raise ImageDamaged;
    var Coded := Copy(Text, Open_ + 6, Close_ - Open_ - 6);
    AddTable(TNetEncoding.Base64.DecodeStringToBytes(Coded.Replace(#9, '').Replace(#10, '').Replace(#13, '').Replace(' ', '')),
      Base);
    First := Close_;
  end;
  TArray.Sort<TChunk>(FChunks, TComparer<TChunk>.Construct(
    function(const ALeft, ARight: TChunk): Integer
    begin
      Result := CompareValue(ALeft.Start, ARight.Start);
    end));
end;

procedure TMacDisk.AddTable(const AData: TBytes; ABase: Int64);
begin
  if not HasMark(AData, 0, 'mish') then
    raise ImageDamaged;
  var First := Be64(AData, 8);
  Inc(ABase, Be64(AData, 24));
  var Count := Integer(Be32(AData, 200));
  if (Count < 0) or (Count > (Length(AData) - 204) div 40) then
    raise ImageDamaged;
  for var I := 0 to Count - 1 do
  begin
    var Place := 204 + I * 40;
    var Chunk: TChunk;
    Chunk.Kind := Be32(AData, Place);
    if (Chunk.Kind = ChunkEnd) or (Chunk.Kind = ChunkComment) then
      Continue;
    Chunk.Start := (First + Be64(AData, Place + 8)) * SectorSize;
    Chunk.Size := Be64(AData, Place + 16) * SectorSize;
    Chunk.Position := ABase + Be64(AData, Place + 24);
    Chunk.PackedSize := Be64(AData, Place + 32);
    if (Chunk.Start < 0) or (Chunk.Size < 0) or (Chunk.PackedSize < 0) then
      raise ImageDamaged;
    if Chunk.Size = 0 then
      Continue;
    FChunks := FChunks + [Chunk];
    FSize := Max(FSize, Chunk.Start + Chunk.Size);
  end;
end;

function TMacDisk.ChunkData(AIndex: Integer): TBytes;
begin
  for var I := 0 to High(FCached) do
    if FCached[I] = AIndex then
      Exit(FCache[I]);
  var Chunk := FChunks[AIndex];
  if (Chunk.Size > 1 shl 28) or (Chunk.PackedSize > 1 shl 28) then
    raise ImageDamaged;
  var Data := FFile.BytesAt(Chunk.Position, Chunk.PackedSize);
  case Chunk.Kind of
    ChunkLzfse: Result := UnpackLzfse(Data, Chunk.Size);
    ChunkXz: Result := UnpackXz(Data, Chunk.Size);
    ChunkZlib, ChunkBZip2:
    begin
      Result := nil;
      SetLength(Result, Chunk.Size);
      var Memory := TMemorySource.Create(if Chunk.Kind = ChunkZlib then Copy(Data, 2, Length(Data)) else Data);
      var Decoder: TByteSource := nil;
      if Chunk.Kind = ChunkZlib then
        Decoder := TInflateDecoder.Create(Memory)
      else
        Decoder := TBZip2Decoder.Create(Memory);
      try
        var Done := 0;
        while Done < Length(Result) do
        begin
          var Count := Decoder.Read(@Result[Done], Length(Result) - Done);
          if Count <= 0 then
            raise ImageDamaged;
          Inc(Done, Count);
        end;
      finally
        Decoder.Free;
        Memory.Free;
      end;
    end;
  else
    raise EArchiveProblem.Create(Tr('지원하지 않는 압축 방식입니다.'));
  end;
  FCached[FNextCache] := AIndex;
  FCache[FNextCache] := Result;
  FNextCache := (FNextCache + 1) mod Length(FCached);
end;

procedure TMacDisk.DoRead(APosition: Int64; ABuffer: PByte; ACount: Integer);
begin
  { the last one that does not begin behind it }
  var Index := 0;
  var Last := High(FChunks);
  while Index < Last do
  begin
    var Middle := (Index + Last + 1) div 2;
    if FChunks[Middle].Start <= APosition then
      Index := Middle
    else
      Last := Middle - 1;
  end;
  while ACount > 0 do
  begin
    while (Index <= High(FChunks)) and (FChunks[Index].Start + FChunks[Index].Size <= APosition) do
      Inc(Index);
    var Count := ACount;
    if (Index > High(FChunks)) or (APosition < FChunks[Index].Start) then
    begin
      { nobody says what is here }
      if Index <= High(FChunks) then
        Count := Integer(Min(Int64(ACount), FChunks[Index].Start - APosition));
      FillChar(ABuffer^, Count, 0);
    end
    else
    begin
      var Inside := APosition - FChunks[Index].Start;
      Count := Integer(Min(Int64(ACount), FChunks[Index].Size - Inside));
      case FChunks[Index].Kind of
        ChunkZero, ChunkIgnore: FillChar(ABuffer^, Count, 0);
        ChunkPlain: FFile.ReadAt(FChunks[Index].Position + Inside, ABuffer, Count);
      else
        var Data := ChunkData(Index);
        Move(Data[Inside], ABuffer^, Count);
      end;
    end;
    Inc(ABuffer, Count);
    Inc(APosition, Count);
    Dec(ACount, Count);
  end;
end;

{ TDiskArchive }

class function TDiskArchive.KindOf(const AFileName: string): TDiskKind;
begin
  Result := dkNone;
  var Source := TFileBlocks.Create(AFileName);
  try
    var Size := Source.Size;
    if Size < 1024 then
      Exit;
    var Head := Source.BytesAt(0, 512);
    if HasMark(Head, 0, 'vhdxfile') then
      Exit(dkVhdx);
    var Foot := Source.BytesAt(Size - 512, 512);
    if HasMark(Foot, 0, 'koly') then
      Exit(dkDmg);
    if HasMark(Foot, 0, 'conectix') or HasMark(Head, 0, 'conectix') then
      Exit(dkVhd);
    { a program or a document could end up here only with these marks in it }
    if (Size < 64 * 1024) or not MatchText(ExtractFileExt(AFileName), ['.img', '.dmg', '.vhd', '.bin', '.ima', '.raw', '.dd']) then
      Exit;
    if (Le16(Head, 510) = $AA55) or HasMark(Head, 0, 'ER') or HasMark(Source.BytesAt(1024, 2), 0, 'H+') or
      HasMark(Source.BytesAt(1024, 2), 0, 'HX') then
      Result := dkPlain;
  finally
    Source.Free;
  end;
end;

constructor TDiskArchive.Create(const AFileName: string; AKind: TDiskKind; AState: TJobState);
const
  Names: array[TDiskKind] of string = ('', '', 'VHD', 'VHDX', 'DMG');
begin
  inherited Create(AFileName);
  FParts := TObjectList<TBlockSource>.Create;
  FSystems := TObjectList<TFileSystem>.Create;
  FNodes := TObjectList<TFileNode>.Create;
  FFile := TFileBlocks.Create(AFileName);
  FFormat := Names[AKind];
  if AKind = dkPlain then
    FFormat := Tr('디스크 이미지');
  FDisk := FFile;
  case AKind of
    dkVhd, dkVhdx:
    begin
      var Disk := TVirtualDisk.Create;
      FDisk := Disk;
      Disk.FFile := FFile;
      if AKind = dkVhdx then
        Disk.OpenVhdx
      else
      begin
        var Foot := FFile.BytesAt(FFile.Size - 512, 512);
        { a copy of it is in front }
        if not HasMark(Foot, 0, 'conectix') then
          Foot := FFile.BytesAt(0, 512);
        Disk.OpenVhd(Foot);
      end;
    end;
    dkDmg:
    begin
      var Disk := TMacDisk.Create;
      FDisk := Disk;
      Disk.FFile := FFile;
      Disk.Open(FFile.BytesAt(FFile.Size - 512, 512));
    end;
  end;

  var Parts := FindParts;
  var Several := Length(Parts) > 1;
  for var I := 0 to High(Parts) do
  begin
    AState.Check;
    AddPart(Parts[I], if Several then (I + 1).ToString else '', AState);
  end;
end;

destructor TDiskArchive.Destroy;
begin
  FSystems.Free;
  FParts.Free;
  FNodes.Free;
  if FDisk <> FFile then
    FDisk.Free;
  FFile.Free;
  inherited;
end;

function TDiskArchive.GetFormatName: string;
begin
  Result := FFormat + (if FFormat.Contains('(') then ')' else '');
end;

function TDiskArchive.FindParts: TArray<TPart>;
var
  Found: TArray<TPart>;

  { what is behind the end of the disk is no partition }
  procedure Add(const AName: string; AStart, ASize: Int64);
  begin
    if (AStart < 0) or (ASize <= 0) or (AStart >= FDisk.Size) then
      Exit;
    var Part: TPart;
    Part.Name := AName;
    Part.Start := AStart;
    Part.Size := Min(ASize, FDisk.Size - AStart);
    Found := Found + [Part];
  end;

  function ReadGpt(ASector: Integer): Boolean;
  begin
    var Head := FDisk.BytesOrZeros(ASector, 512);
    Result := HasMark(Head, 0, 'EFI PART');
    if not Result then
      Exit;
    var Count := Integer(Le32(Head, 80));
    var Size := Integer(Le32(Head, 84));
    if (Count < 0) or (Count > 4096) or (Size < 128) or (Size > 4096) then
      raise ImageDamaged;
    var Table := FDisk.BytesAt(Le64(Head, 72) * ASector, Count * Size);
    for var I := 0 to Count - 1 do
    begin
      var Kind := Le32(Table, I * Size);
      { empty, or Microsoft's reserved one, which has nothing in it }
      if (Kind = 0) or (Kind = $E3C9E316) then
        Continue;
      var Name := Utf16At(Table, I * Size + 56, 36);
      if Pos(#0, Name) > 0 then
        Name := Copy(Name, 1, Pos(#0, Name) - 1);
      Add(Name, Le64(Table, I * Size + 32) * ASector,
        (Le64(Table, I * Size + 40) - Le64(Table, I * Size + 32) + 1) * ASector);
    end;
  end;

  procedure ReadApple(ASector: Integer);
  begin
    var Count := 1;
    var Index := 1;
    while (Index <= Count) and (Index < 256) do
    begin
      var Entry := FDisk.BytesAt(Int64(Index) * ASector, 512);
      if not HasMark(Entry, 0, 'PM') then
        Break;
      Count := Integer(Be32(Entry, 4));
      var Kind := TEncoding.ANSI.GetString(Entry, 48, 32);
      Kind := Copy(Kind, 1, Pos(#0, Kind + #0) - 1);
      var Name := TEncoding.ANSI.GetString(Entry, 16, 32);
      Name := Copy(Name, 1, Pos(#0, Name + #0) - 1);
      if not MatchText(Kind, ['Apple_partition_map', 'Apple_Free', 'Apple_Void']) and not StartsText('Apple_Driver', Kind) then
        Add(Name, Int64(Be32(Entry, 8)) * ASector, Int64(Be32(Entry, 12)) * ASector);
      Inc(Index);
    end;
  end;

  procedure ReadMbr(const AHead: TBytes);
  begin
    for var I := 0 to 3 do
    begin
      var Entry := 446 + I * 16;
      var Kind := AHead[Entry + 4];
      var Start := Int64(Le32(AHead, Entry + 8)) * SectorSize;
      var Size := Int64(Le32(AHead, Entry + 12)) * SectorSize;
      if Kind = 0 then
        Continue;
      if not (Kind in [5, 15, $85]) then
      begin
        Add('', Start, Size);
        Continue;
      end;
      { a list: each says where the next is }
      var Next := Start;
      for var Step := 1 to 128 do
      begin
        var Table := FDisk.BytesOrZeros(Next, 512);
        if Le16(Table, 510) <> $AA55 then
          Break;
        if Table[450] <> 0 then
          Add('', Next + Int64(Le32(Table, 454)) * SectorSize, Int64(Le32(Table, 458)) * SectorSize);
        if (Table[466] = 0) or (Le32(Table, 470) = 0) then
          Break;
        Next := Start + Int64(Le32(Table, 470)) * SectorSize;
      end;
    end;
  end;

begin
  Found := nil;
  { a file system without partitions around it }
  var Whole := TFileSystem.Find(FDisk);
  if Whole <> nil then
  begin
    Whole.Free;
    Add('', 0, FDisk.Size);
    Exit(Found);
  end;
  if ReadGpt(512) or ReadGpt(4096) then
    Exit(Found);
  var Head := FDisk.BytesOrZeros(0, 512);
  if HasMark(Head, 0, 'ER') or HasMark(FDisk.BytesOrZeros(512, 2), 0, 'PM') then
    ReadApple(if Le16(Head, 0) = 0 then 512 else if Be16(Head, 2) = 2048 then 2048 else 512)
  else if Le16(Head, 510) = $AA55 then
    ReadMbr(Head);
  if Found = nil then
    Add('', 0, FDisk.Size);
  Result := Found;
end;

procedure TDiskArchive.AddPart(const APart: TPart; const ABase: string; AState: TJobState);
begin
  var Blocks := TPartBlocks.Create(FDisk, APart.Start, APart.Size);
  FParts.Add(Blocks);
  var System_: TFileSystem := nil;
  try
    System_ := TFileSystem.Find(Blocks);
  except
    on Problem: EArchiveProblem do
      AState.AddProblem(Trim(ABase + ' ' + APart.Name) + ': ' + Problem.Message);
  end;
  var Name := APart.Name;
  if System_ = nil then
  begin
    var Kind := '';
    if HasMark(Blocks.BytesOrZeros(32, 4), 0, 'NXSB') then
      Kind := 'APFS'
    else if Le16(Blocks.BytesOrZeros(1080, 2), 0) = $EF53 then
      Kind := 'ext4'
    else if HasMark(Blocks.BytesOrZeros(3, 8), 0, '-FVE-FS-') then
      Kind := 'BitLocker';
    if Kind <> '' then
      AState.AddProblem(Tr('%s 파티션은 읽을 수 없어 통째로 보여 줍니다.', [Kind]));
    var Item := TDiskItem.Create;
    Item.Kind := ikFile;
    Item.Size := APart.Size;
    Item.Part := Blocks;
    Item.Method := Kind;
    Name := Trim(ABase + ' ' + (if Name <> '' then Name else Kind));
    AddItem(Item, PlainName(if Name = '' then '1' else Name) + '.img');
    Exit;
  end;

  FSystems.Add(System_);
  var Nodes := TObjectList<TFileNode>.Create(False);
  try
    try
      System_.List(AState,
        procedure(ANode: TFileNode)
        begin
          FNodes.Add(ANode);
          Nodes.Add(ANode);
        end);
    except
      on EJobCancelled do
        raise;
      { what was found is shown }
      on Problem: EArchiveProblem do
        AState.AddProblem(Trim(ABase + ' ' + Name) + ': ' + Problem.Message);
    end;
    if System_.VolumeLabel <> '' then
      Name := System_.VolumeLabel;
    var Base := '';
    if ABase <> '' then
    begin
      Base := PlainName(Trim(ABase + ' ' + Name));
      var Top := TDiskItem.Create;
      Top.Kind := ikFolder;
      AddItem(Top, Base);
      Base := Base + '/';
    end;
    for var Node in Nodes do
    begin
      var Item := TDiskItem.Create;
      Item.Kind := Node.Kind;
      Item.Size := if Node.Kind = ikFolder then 0 else Node.Size;
      Item.PackedSize := -1;
      Item.Modified := Node.Modified;
      Item.Attributes := Node.Attributes;
      Item.Method := Node.Method;
      Item.System_ := System_;
      Item.Node := Node;
      AddItem(Item, Base + Node.Path);
    end;
  finally
    Nodes.Free;
  end;
  if not FFormat.Contains(System_.Name) then
    FFormat := FFormat + (if FFormat.Contains('(') then ', ' else ' (') + System_.Name;
end;

function TDiskArchive.OpenItem(AItem: TArchiveItem): TByteSource;
begin
  var Item := TDiskItem(AItem);
  if Item.Node <> nil then
    Exit(Item.System_.OpenNode(Item.Node));
  var Extent: TExtent;
  Extent.Position := 0;
  Extent.Size := AItem.Size;
  Result := TExtentSource.Create(Item.Part, [Extent], AItem.Size);
end;

end.
