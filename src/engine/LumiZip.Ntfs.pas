unit LumiZip.Ntfs;

{ NTFS, with files that it or compact.exe packed (LumiZip.FileSystems) }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Generics.Collections,
  LumiZip.Types,
  LumiZip.Blocks,
  LumiZip.Decoders,
  LumiZip.FileSystems;
{$ENDREGION}

type
  TNtfsAttribute = record
    Kind: Cardinal;
    Name: string;
    Flags: Cardinal;
    Resident: Boolean;
    Data: TBytes;
    Extents: TExtents;
    Size: Int64;
    ValidSize: Int64;
    { of clusters that were packed together, 0: not packed }
    UnitSize: Integer;
    FirstCluster: Int64;
  end;

  TNtfsRecord = record
    Used, Folder: Boolean;
    Base: Int64;
    Sequence: Cardinal;
    Attributes: TArray<TNtfsAttribute>;
  end;

  TNtfsSystem = class(TFileSystem)
  private
    FClusterSize: Integer;
    FRecordSize: Integer;
    FTable: TBlockSource;
    FLabel: string;
    function ParseRecord(AData: TBytes): TNtfsRecord;
    function ParseRuns(const AData: TBytes; APlace, AStop: Integer): TExtents;
    function ReadRecord(AIndex: Int64): TNtfsRecord;
    { with what is in other records }
    function ReadWhole(AIndex: Int64): TNtfsRecord;
    { the parts of one attribute put together; False: it has none }
    class function Gather(const ARecord: TNtfsRecord; AKind: Cardinal; const AName: string;
      out AAttribute: TNtfsAttribute): Boolean; static;
    function OpenAttribute(const AAttribute: TNtfsAttribute): TByteSource;
    function Contents(const AAttribute: TNtfsAttribute; AMost: Integer): TBytes;
  protected
    function GetName: string; override;
    function GetLabel: string; override;
  public
    constructor Create(ABlocks: TBlockSource); override;
    destructor Destroy; override;
    procedure List(AState: TJobState; const AProc: TNodeProc); override;
    function OpenNode(ANode: TFileNode): TByteSource; override;
  end;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.Classes,
  System.DateUtils,
  Winapi.Windows;
{$ENDREGION}

const
  KindList = $20;
  KindName = $30;
  KindVolumeName = $60;
  KindData = $80;
  KindReparse = $C0;
  FlagPacked = 1;
  FlagEncrypted = $4000;
  TagWof = $80000017;

type
  { groups of clusters, each packed with LZNT1 when it takes less place than it should }
  TNtfsPackedSource = class(TByteSource)
  private
    FBlocks: TBlockSource;
    FUnitSize: Integer;
    FPlaces: TExtents;
    FIndex: Integer;
    FInside: Int64;
    FLeft: Int64;
    FUnit: TBytes;
    FPacked: TBytes;
    FTaken: Integer;
    FReady: Integer;
    procedure NextUnit;
  public
    constructor Create(ABlocks: TBlockSource; const AExtents: TExtents; AUnitSize: Integer; ASize: Int64);
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
  end;

  { a part that was written, and zeros behind it }
  TPaddedSource = class(TByteSource)
  private
    FInner: TByteSource;
    FValid: Int64;
    FLeft: Int64;
  public
    { AInner becomes its own }
    constructor Create(AInner: TByteSource; AValid, ASize: Int64);
    destructor Destroy; override;
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
  end;

  { with the disk it reads from }
  TOwningSource = class(TByteSource)
  private
    FInner: TByteSource;
    FBlocks: TBlockSource;
  public
    constructor Create(AInner: TByteSource; ABlocks: TBlockSource);
    destructor Destroy; override;
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
  end;

constructor TNtfsPackedSource.Create(ABlocks: TBlockSource; const AExtents: TExtents; AUnitSize: Integer;
  ASize: Int64);
begin
  inherited Create;
  FBlocks := ABlocks;
  FPlaces := AExtents;
  FUnitSize := AUnitSize;
  FLeft := ASize;
  SetLength(FUnit, AUnitSize);
  SetLength(FPacked, AUnitSize);
end;

procedure TNtfsPackedSource.NextUnit;
begin
  { the clusters that are there come first, the hole behind them }
  var Real := 0;
  var Done := 0;
  while Done < FUnitSize do
  begin
    if FIndex > High(FPlaces) then
      Break;
    var Extent := FPlaces[FIndex];
    if FInside >= Extent.Size then
    begin
      Inc(FIndex);
      FInside := 0;
      Continue;
    end;
    var Count := Integer(Min(Int64(FUnitSize - Done), Extent.Size - FInside));
    if Extent.Position >= 0 then
    begin
      FBlocks.ReadAt(Extent.Position + FInside, @FPacked[Real], Count);
      Inc(Real, Count);
    end;
    Inc(FInside, Count);
    Inc(Done, Count);
  end;
  if Done = 0 then
    raise ImageDamaged;
  if Real = 0 then
    FillChar(FUnit[0], FUnitSize, 0)
  else if Real = Done then
    Move(FPacked[0], FUnit[0], Done)
  else
    UnpackLznt1(@FPacked[0], Real, @FUnit[0], FUnitSize);
  FTaken := 0;
  FReady := FUnitSize;
end;

function TNtfsPackedSource.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  Result := 0;
  while (Result < ACount) and (FLeft > 0) do
  begin
    if FTaken = FReady then
      NextUnit;
    var Count := Integer(Min(Int64(Min(ACount - Result, FReady - FTaken)), FLeft));
    Move(FUnit[FTaken], ABuffer[Result], Count);
    Inc(FTaken, Count);
    Inc(Result, Count);
    Dec(FLeft, Count);
  end;
end;

constructor TPaddedSource.Create(AInner: TByteSource; AValid, ASize: Int64);
begin
  inherited Create;
  FInner := AInner;
  FValid := Min(AValid, ASize);
  FLeft := ASize;
end;

destructor TPaddedSource.Destroy;
begin
  FInner.Free;
  inherited;
end;

function TPaddedSource.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  if FValid > 0 then
  begin
    Result := FInner.Read(ABuffer, Integer(Min(Int64(ACount), FValid)));
    Dec(FValid, Result);
  end
  else
  begin
    Result := Integer(Min(Int64(ACount), FLeft));
    FillChar(ABuffer^, Result, 0);
  end;
  Dec(FLeft, Result);
end;

constructor TOwningSource.Create(AInner: TByteSource; ABlocks: TBlockSource);
begin
  inherited Create;
  FInner := AInner;
  FBlocks := ABlocks;
end;

destructor TOwningSource.Destroy;
begin
  FInner.Free;
  FBlocks.Free;
  inherited;
end;

function TOwningSource.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  Result := FInner.Read(ABuffer, ACount);
end;

constructor TNtfsSystem.Create(ABlocks: TBlockSource);

  { a positive number counts clusters, a negative one is the power of 2 }
  function SizeOf_(AValue: Byte): Integer;
  begin
    if ShortInt(AValue) > 0 then
      Exit(ShortInt(AValue) * FClusterSize);
    if ShortInt(AValue) < -24 then
      raise ImageDamaged;
    Result := 1 shl -ShortInt(AValue);
  end;

begin
  inherited;
  var Head := ABlocks.BytesAt(0, 512);
  var Sector := Integer(Le16(Head, 11));
  var Sectors := Integer(Head[13]);
  if Sectors > 128 then
    Sectors := 1 shl Min(256 - Sectors, 12);
  FClusterSize := Sector * Sectors;
  if (Sector < 256) or (FClusterSize = 0) or (FClusterSize > 1 shl 21) then
    raise ImageDamaged;
  FRecordSize := SizeOf_(Head[64]);
  if (FRecordSize < 512) or (FRecordSize > 1 shl 16) then
    raise ImageDamaged;
  { the table's first record tells where the table is, and that may need others of its records }
  var First := ParseRecord(ABlocks.BytesAt(Le64(Head, 48) * FClusterSize, FRecordSize));
  var Data: TNtfsAttribute;
  if not First.Used or not Gather(First, KindData, '', Data) or Data.Resident then
    raise ImageDamaged;
  { it has no holes }
  if Data.Size > FBlocks.Size then
    raise ImageDamaged;
  FTable := TExtentBlocks.Create(FBlocks, Data.Extents, Data.Size);
  var Whole := ReadWhole(0);
  if Gather(Whole, KindData, '', Data) then
  begin
    if Data.Size > FBlocks.Size then
      raise ImageDamaged;
    FreeAndNil(FTable);
    FTable := TExtentBlocks.Create(FBlocks, Data.Extents, Data.Size);
  end;
  var Volume := ReadRecord(3);
  if Gather(Volume, KindVolumeName, '', Data) and Data.Resident then
    FLabel := Utf16At(Data.Data, 0, Length(Data.Data) div 2);
end;

destructor TNtfsSystem.Destroy;
begin
  FTable.Free;
  inherited;
end;

function TNtfsSystem.GetName: string;
begin
  Result := 'NTFS';
end;

function TNtfsSystem.GetLabel: string;
begin
  Result := FLabel;
end;

function TNtfsSystem.ParseRuns(const AData: TBytes; APlace, AStop: Integer): TExtents;
begin
  var Found := TList<TExtent>.Create;
  try
    var Cluster: Int64 := 0;
    while (APlace < AStop) and (AData[APlace] <> 0) do
    begin
      var CountSize := Integer(AData[APlace] and 15);
      var PlaceSize := Integer(AData[APlace] shr 4);
      Inc(APlace);
      if (CountSize > 8) or (PlaceSize > 8) or (APlace + CountSize + PlaceSize > AStop) then
        raise ImageDamaged;
      var Count: Int64 := 0;
      for var I := CountSize - 1 downto 0 do
        Count := Count shl 8 or AData[APlace + I];
      Inc(APlace, CountSize);
      var Extent: TExtent;
      if (Count < 0) or (Count > High(Int64) div FClusterSize div 2) then
        raise ImageDamaged;
      Extent.Size := Count * FClusterSize;
      Extent.Position := -1;
      if PlaceSize > 0 then
      begin
        { a difference with a sign }
        var Step: Int64 := if AData[APlace + PlaceSize - 1] >= $80 then -1 else 0;
        for var I := PlaceSize - 1 downto 0 do
          Step := Step shl 8 or AData[APlace + I];
        Inc(APlace, PlaceSize);
        Cluster := Cluster + Step;
        if (Cluster < 0) or (Cluster > High(Int64) div FClusterSize div 2) then
          raise ImageDamaged;
        Extent.Position := Cluster * FClusterSize;
      end;
      Found.Add(Extent);
    end;
    Result := Found.ToArray;
  finally
    Found.Free;
  end;
end;

function TNtfsSystem.ParseRecord(AData: TBytes): TNtfsRecord;
begin
  Result := Default(TNtfsRecord);
  if not HasMark(AData, 0, 'FILE') then
    Exit;
  { the last two bytes of each 512 are kept elsewhere }
  var Fix := Integer(Le16(AData, 4));
  for var I := 1 to Integer(Le16(AData, 6)) - 1 do
  begin
    if I * 512 > Length(AData) then
      Break;
    if Le16(AData, I * 512 - 2) <> Le16(AData, Fix) then
      raise ImageDamaged;
    PWord(@AData[I * 512 - 2])^ := Le16(AData, Fix + I * 2);
  end;
  Result.Sequence := Le16(AData, 16);
  Result.Used := Le16(AData, 22) and 1 <> 0;
  Result.Folder := Le16(AData, 22) and 2 <> 0;
  Result.Base := Le64(AData, 32) and $FFFFFFFFFFFF;
  var Place := Integer(Le16(AData, 20));
  while (Place + 16 <= Length(AData)) and (Le32(AData, Place) <> $FFFFFFFF) do
  begin
    var Size := Integer(Le32(AData, Place + 4));
    if (Size < 16) or (Size > Length(AData) - Place) then
      raise ImageDamaged;
    var Attribute := Default(TNtfsAttribute);
    Attribute.Kind := Le32(AData, Place);
    Attribute.Name := Utf16At(AData, Place + Integer(Le16(AData, Place + 10)), AData[Place + 9]);
    Attribute.Flags := Le16(AData, Place + 12);
    Attribute.Resident := AData[Place + 8] = 0;
    if Attribute.Resident then
    begin
      var Count := Integer(Le32(AData, Place + 16));
      var Start := Integer(Le16(AData, Place + 20));
      if (Count < 0) or (Count > Size - Start) then
        raise ImageDamaged;
      Attribute.Data := Copy(AData, Place + Start, Count);
      Attribute.Size := Count;
      Attribute.ValidSize := Count;
    end
    else
    begin
      Attribute.FirstCluster := Le64(AData, Place + 16);
      Attribute.Extents := ParseRuns(AData, Place + Integer(Le16(AData, Place + 32)), Place + Size);
      if Attribute.FirstCluster = 0 then
      begin
        Attribute.Size := Le64(AData, Place + 48);
        Attribute.ValidSize := Le64(AData, Place + 56);
        if (Attribute.Flags and FlagPacked <> 0) and (Le16(AData, Place + 34) in [1..8]) then
          Attribute.UnitSize := FClusterSize shl Le16(AData, Place + 34);
      end;
    end;
    Result.Attributes := Result.Attributes + [Attribute];
    Inc(Place, Size);
  end;
end;

function TNtfsSystem.ReadRecord(AIndex: Int64): TNtfsRecord;
begin
  Result := ParseRecord(FTable.BytesAt(AIndex * FRecordSize, FRecordSize));
end;

function TNtfsSystem.ReadWhole(AIndex: Int64): TNtfsRecord;
begin
  Result := ReadRecord(AIndex);
  var List_: TNtfsAttribute;
  if not Gather(Result, KindList, '', List_) then
    Exit;
  var Data := Contents(List_, 1 shl 24);
  var Seen := TDictionary<Int64, Boolean>.Create;
  try
    Seen.Add(AIndex, True);
    var Place := 0;
    while Place + 26 <= Length(Data) do
    begin
      var Size := Integer(Le16(Data, Place + 4));
      if Size < 26 then
        Break;
      var Other := Le64(Data, Place + 16) and $FFFFFFFFFFFF;
      if Seen.TryAdd(Other, True) then
      begin
        var More := ReadRecord(Other);
        if More.Used and (More.Base = AIndex) then
          Result.Attributes := Result.Attributes + More.Attributes;
      end;
      Inc(Place, Size);
    end;
  finally
    Seen.Free;
  end;
end;

class function TNtfsSystem.Gather(const ARecord: TNtfsRecord; AKind: Cardinal; const AName: string;
  out AAttribute: TNtfsAttribute): Boolean;
begin
  Result := False;
  AAttribute := Default(TNtfsAttribute);
  var Parts: TArray<TNtfsAttribute> := nil;
  for var Attribute in ARecord.Attributes do
    if (Attribute.Kind = AKind) and (Attribute.Name = AName) then
    begin
      if Attribute.Resident then
      begin
        AAttribute := Attribute;
        Exit(True);
      end;
      Parts := Parts + [Attribute];
    end;
  { by their first clusters }
  for var I := 1 to High(Parts) do
    for var J := I downto 1 do
      if Parts[J].FirstCluster < Parts[J - 1].FirstCluster then
      begin
        var Other := Parts[J];
        Parts[J] := Parts[J - 1];
        Parts[J - 1] := Other;
      end;
  if (Parts = nil) or (Parts[0].FirstCluster <> 0) then
    Exit;
  AAttribute := Parts[0];
  for var I := 1 to High(Parts) do
    AAttribute.Extents := AAttribute.Extents + Parts[I].Extents;
  Result := True;
end;

function TNtfsSystem.OpenAttribute(const AAttribute: TNtfsAttribute): TByteSource;
begin
  if AAttribute.Resident then
    Exit(TMemorySource.Create(AAttribute.Data));
  if AAttribute.Flags and FlagEncrypted <> 0 then
    raise EArchiveProblem.Create(Tr('Windows가 암호화한 파일(EFS)이라 풀 수 없습니다.'));
  var Valid := Min(AAttribute.ValidSize, AAttribute.Size);
  if AAttribute.UnitSize > 0 then
    Result := TNtfsPackedSource.Create(FBlocks, AAttribute.Extents, AAttribute.UnitSize, Valid)
  else
    Result := TExtentSource.Create(FBlocks, AAttribute.Extents, Valid);
  Result := TPaddedSource.Create(Result, Valid, AAttribute.Size);
end;

function TNtfsSystem.Contents(const AAttribute: TNtfsAttribute; AMost: Integer): TBytes;
begin
  if (AAttribute.Size < 0) or (AAttribute.Size > AMost) then
    raise ImageDamaged;
  Result := nil;
  SetLength(Result, AAttribute.Size);
  var Source := OpenAttribute(AAttribute);
  try
    var Done := 0;
    while Done < Length(Result) do
    begin
      var Count := Source.Read(@Result[Done], Length(Result) - Done);
      if Count <= 0 then
        raise ImageDamaged;
      Inc(Done, Count);
    end;
  finally
    Source.Free;
  end;
end;

{ compact.exe /exe keeps the packed file in a stream of its own. -1: this is none }
function WofKind(const ARecord: TNtfsRecord): Integer;
begin
  Result := -1;
  for var Attribute in ARecord.Attributes do
    if (Attribute.Kind = KindReparse) and Attribute.Resident and (Length(Attribute.Data) >= 24) and
      (Le32(Attribute.Data, 0) = TagWof) and (Le32(Attribute.Data, 12) = 2) then
      Exit(Le32(Attribute.Data, 20));
end;

procedure TNtfsSystem.List(AState: TJobState; const AProc: TNodeProc);
begin
  { every record says in which folder it is: first all of them, then the paths }
  var Names := TList<TName>.Create;
  var Nodes := TObjectDictionary<Int64, TFileNode>.Create([doOwnsValues]);
  var Folders := TDictionary<Int64, Integer>.Create;
  try
    var Count := FTable.Size div FRecordSize;
    { what is before are the file system's own files }
    const FirstFile = 24;
    const Root = 5;
    var Batch: TBytes := nil;
    var BatchStart: Int64 := 0;
    var BatchStop: Int64 := 0;
    for var I := Int64(FirstFile) to Count - 1 do
    begin
      if I and $FF = 0 then
        AState.Check;
      var Entry: TNtfsRecord;
      try
        if I >= BatchStop then
        begin
          BatchStart := I;
          BatchStop := Min(I + 256, Count);
          { zeros are no record: that is what stays when they cannot be read }
          Batch := nil;
          SetLength(Batch, Integer(BatchStop - I) * FRecordSize);
          try
            FTable.ReadAt(I * FRecordSize, @Batch[0], Length(Batch));
          except
            on EStreamError do
              raise ImageDamaged;
          end;
        end;
        Entry := ParseRecord(Copy(Batch, Integer(I - BatchStart) * FRecordSize, FRecordSize));
        if not Entry.Used or (Entry.Base <> 0) then
          Continue;
        for var Attribute in Entry.Attributes do
          if Attribute.Kind = KindList then
          begin
            Entry := ReadWhole(I);
            Break;
          end;
      except
        on Problem: EArchiveProblem do
        begin
          AState.AddProblem(Tr('파일 %s: ', [I.ToString]) + Problem.Message);
          Continue;
        end;
      end;
      var Node := TFileNode.Create;
      Nodes.Add(I, Node);
      Node.Id := I;
      Node.Kind := if Entry.Folder then ikFolder else ikFile;
      var Short: TArray<TName> := nil;
      var Found := False;
      for var Attribute in Entry.Attributes do
        case Attribute.Kind of
          $10: if Attribute.Resident and (Length(Attribute.Data) >= 36) then
          begin
            Node.Modified := FileTimeAt(Attribute.Data, 8);
            Node.Attributes := Le32(Attribute.Data, 32) and $FFFF;
          end;
          KindName: if Attribute.Resident and (Length(Attribute.Data) >= 66 + 2 * Attribute.Data[64]) then
          begin
            var Name: TName;
            Name.Parent := Le64(Attribute.Data, 0) and $FFFFFFFFFFFF;
            Name.Name := PlainName(Utf16At(Attribute.Data, 66, Attribute.Data[64]));
            Name.Node := I;
            { 2: the short name beside a long one }
            if Attribute.Data[65] = 2 then
              Short := Short + [Name]
            else
            begin
              if Entry.Folder and not Found then
                Folders.AddOrSetValue(I, Names.Count);
              Names.Add(Name);
              Found := True;
            end;
          end;
          KindReparse:
            { a link, or a file that is elsewhere (OneDrive). Others only add something to a file that is here }
            if Attribute.Resident and (Length(Attribute.Data) >= 4) and
              ((Le32(Attribute.Data, 0) = $A000000C) or (Le32(Attribute.Data, 0) = $A0000003)) then
              Node.Kind := ikLink;
        end;
      if not Found and (Short <> nil) then
      begin
        if Entry.Folder then
          Folders.AddOrSetValue(I, Names.Count);
        Names.Add(Short[0]);
      end;
      var Data: TNtfsAttribute;
      if (Node.Kind = ikFile) and Gather(Entry, KindData, '', Data) then
      begin
        Node.Size := Data.Size;
        Node.Method := if WofKind(Entry) >= 0 then 'compact' else if Data.UnitSize > 0 then 'LZNT1' else '';
      end;
      Node.Attributes := Node.Attributes and not FILE_ATTRIBUTE_REPARSE_POINT;
    end;

    GivePaths(Names, Folders, Nodes, Root, AProc);
  finally
    Folders.Free;
    Nodes.Free;
    Names.Free;
  end;
end;

function TNtfsSystem.OpenNode(ANode: TFileNode): TByteSource;
const
  ChunkSizes: array[0..3] of Integer = (4096, 32768, 8192, 16384);
begin
  var Entry := ReadWhole(ANode.Id);
  var Kind := WofKind(Entry);
  var Data: TNtfsAttribute;
  if (Kind >= 0) and Gather(Entry, KindData, 'WofCompressedData', Data) then
  begin
    if Kind > 3 then
      raise EArchiveProblem.Create(Tr('지원하지 않는 압축 방식입니다.'));
    if Data.Resident then
      raise ImageDamaged;
    var Blocks := TExtentBlocks.Create(FBlocks, Data.Extents, Data.Size);
    try
      Result := TOwningSource.Create(TChunkedSource.Create(Blocks, 0, Data.Size, ANode.Size,
        if Kind = 1 then pkLzx else pkXpress, ChunkSizes[Kind]), Blocks);
    except
      Blocks.Free;
      raise;
    end;
    Exit;
  end;
  if not Gather(Entry, KindData, '', Data) then
    raise ImageDamaged;
  Result := OpenAttribute(Data);
end;

end.
