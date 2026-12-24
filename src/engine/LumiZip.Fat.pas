unit LumiZip.Fat;

{ FAT12, FAT16, FAT32 and exFAT (LumiZip.FileSystems) }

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
  TFatSystem = class(TFileSystem)
  private
    FBits: Integer;
    FClusterSize: Integer;
    FClusters: Cardinal;
    FTable: TBytes;
    FDataStart: Int64;
    FRootStart: Int64;
    FRootSize: Integer;
    FRootCluster: Cardinal;
    FLabel: string;
    { folders by their first clusters }
    FSeen: TDictionary<Cardinal, Boolean>;
    function IsNew(ACluster: Cardinal): Boolean;
    function Next(ACluster: Cardinal): Cardinal;
    function Chain(ACluster: Cardinal; ASize: Int64): TExtents;
    procedure ListFolder(const AData: TBytes; const ABase: string; ADepth: Integer; AState: TJobState;
      const AProc: TNodeProc);
  protected
    function GetName: string; override;
    function GetLabel: string; override;
  public
    constructor Create(ABlocks: TBlockSource); override;
    destructor Destroy; override;
    procedure List(AState: TJobState; const AProc: TNodeProc); override;
  end;

  TExFatSystem = class(TFatSystem)
  private
    function Place(ACluster: Cardinal; AWhole: Boolean; ASize: Int64): TExtents;
    procedure ListExtents(const AExtents: TExtents; ASize: Int64; const ABase: string; ADepth: Integer;
      AState: TJobState; const AProc: TNodeProc);
  protected
    function GetName: string; override;
  public
    constructor Create(ABlocks: TBlockSource); override;
    procedure List(AState: TJobState; const AProc: TNodeProc); override;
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

{ AClusters: no more than the table has }
function ClustersOf(const ATable: TBytes; ABits: Integer; AClusters: Cardinal): Cardinal;
begin
  Result := Min(Int64(AClusters), Max(Int64(Length(ATable)) * 8 div ABits - 2, 0));
end;
{ TFatSystem }

constructor TFatSystem.Create(ABlocks: TBlockSource);
begin
  inherited;
  if ClassType <> TFatSystem then
    Exit;
  var Head := ABlocks.BytesAt(0, 512);
  var Sector := Integer(Le16(Head, 11));
  FClusterSize := Sector * Head[13];
  var Reserved := Integer(Le16(Head, 14));
  var RootCount := Integer(Le16(Head, 17));
  var Total := Le16(Head, 19);
  if Total = 0 then
    Total := Le32(Head, 32);
  var TableSectors := Le16(Head, 22);
  if TableSectors = 0 then
    TableSectors := Le32(Head, 36);
  FRootStart := (Reserved + Int64(TableSectors) * Head[16]) * Sector;
  FRootSize := RootCount * 32;
  FDataStart := FRootStart + (FRootSize + Sector - 1) div Sector * Sector;
  FClusters := Max(Int64(Total) * Sector - FDataStart, 0) div FClusterSize;
  FBits := if FClusters < 4085 then 12 else if FClusters < 65525 then 16 else 32;
  if (FBits = 32) or (RootCount = 0) then
  begin
    FBits := 32;
    FRootCluster := Le32(Head, 44);
  end;
  var TableSize := Int64(TableSectors) * Sector;
  FTable := ABlocks.BytesAt(Int64(Reserved) * Sector, Min(TableSize, (Int64(FClusters) + 2) * 4));
  FClusters := ClustersOf(FTable, FBits, FClusters);
end;

function TFatSystem.GetName: string;
begin
  Result := 'FAT' + FBits.ToString;
end;

function TFatSystem.GetLabel: string;
begin
  Result := FLabel;
end;

{ 0: the last one }
function TFatSystem.Next(ACluster: Cardinal): Cardinal;
begin
  case FBits of
    12:
    begin
      Result := Le16(FTable, ACluster + ACluster div 2);
      Result := if Odd(ACluster) then Result shr 4 else Result and $FFF;
    end;
    16: Result := Le16(FTable, ACluster * 2);
  else
    Result := Le32(FTable, ACluster * 4);
    if ClassType = TFatSystem then
      Result := Result and $0FFFFFFF;
  end;
  if (Result < 2) or (Result >= FClusters + 2) then
    Result := 0;
end;

{ ASize -1: to its end }
function TFatSystem.Chain(ACluster: Cardinal; ASize: Int64): TExtents;
begin
  Result := nil;
  if ASize = 0 then
    Exit;
  var Places := TList<TExtent>.Create;
  try
    var Done: Int64 := 0;
    var Steps: Int64 := 0;
    { a cluster further back, now and then a later one: a damaged chain that goes in a circle comes to it again }
    var Mark: Cardinal := 0;
    while (ACluster >= 2) and (ACluster < FClusters + 2) and ((ASize < 0) or (Done < ASize)) do
    begin
      Inc(Steps);
      if (ACluster = Mark) or (Steps > FClusters) then
        raise ImageDamaged;
      if Steps and (Steps - 1) = 0 then
        Mark := ACluster;
      var Extent: TExtent;
      Extent.Position := FDataStart + Int64(ACluster - 2) * FClusterSize;
      Extent.Size := FClusterSize;
      if (Places.Count > 0) and (Places.Last.Position + Places.Last.Size = Extent.Position) then
      begin
        Extent.Position := Places.Last.Position;
        Extent.Size := Places.Last.Size + FClusterSize;
        Places[Places.Count - 1] := Extent;
      end
      else
        Places.Add(Extent);
      Inc(Done, FClusterSize);
      ACluster := Next(ACluster);
    end;
    Result := Places.ToArray;
  finally
    Places.Free;
  end;
end;

function DosTime(AValue: Cardinal): TDateTime;
begin
  var Date := AValue shr 16;
  var Time := AValue and $FFFF;
  if not TryEncodeDateTime(1980 + Date shr 9, (Date shr 5) and 15, Date and 31, Time shr 11, (Time shr 5) and 63,
    Min((Time and 31) * 2, 59), 0, Result) then
    Result := 0;
end;

destructor TFatSystem.Destroy;
begin
  FSeen.Free;
  inherited;
end;

{ a damaged folder may be in several others, or in itself }
function TFatSystem.IsNew(ACluster: Cardinal): Boolean;
begin
  if FSeen = nil then
    FSeen := TDictionary<Cardinal, Boolean>.Create;
  Result := FSeen.TryAdd(ACluster, True);
end;

procedure TFatSystem.List(AState: TJobState; const AProc: TNodeProc);
begin
  IsNew(FRootCluster);
  if FBits = 32 then
  begin
    var Root := Chain(FRootCluster, -1);
    ListFolder(ReadExtents(FBlocks, Root, SizeOfAll(Root)), '', 0, AState, AProc);
  end
  else
    ListFolder(FBlocks.BytesAt(FRootStart, FRootSize), '', 0, AState, AProc);
end;

procedure TFatSystem.ListFolder(const AData: TBytes; const ABase: string; ADepth: Integer; AState: TJobState;
  const AProc: TNodeProc);

  function ShortName(APlace: Integer): string;
  begin
    var Raw: TBytes := Copy(AData, APlace, 11);
    if Raw[0] = 5 then
      Raw[0] := $E5;
    var Encoding := TEncoding.GetEncoding(GetOEMCP);
    try
      Result := Encoding.GetString(Raw, 0, 8).TrimRight;
      var Extension := Encoding.GetString(Raw, 8, 3).TrimRight;
      { Windows NT keeps here that all of it was small }
      var Small := AData[APlace + 12];
      if Small and 8 <> 0 then
        Result := Result.ToLower;
      if Small and 16 <> 0 then
        Extension := Extension.ToLower;
      if Extension <> '' then
        Result := Result + '.' + Extension;
    finally
      Encoding.Free;
    end;
  end;

  function Sum(APlace: Integer): Byte;
  begin
    Result := 0;
    for var I := 0 to 10 do
      Result := Byte((Result shr 1 or Result shl 7) + AData[APlace + I]);
  end;

begin
  if ADepth > DepthMost then
    raise ImageDamaged;
  AState.Check;
  var Long := '';
  var LongSum := -1;
  for var I := 0 to Length(AData) div 32 - 1 do
  begin
    var Place := I * 32;
    var First := AData[Place];
    if First = 0 then
      Break;
    var Attributes := AData[Place + 11];
    if First = $E5 then
    begin
      LongSum := -1;
      Continue;
    end;
    if Attributes and $3F = $0F then
    begin
      { a part of the long name, the last one first }
      var Part := Utf16At(AData, Place + 1, 5) + Utf16At(AData, Place + 14, 6) + Utf16At(AData, Place + 28, 2);
      var Stop := Pos(#0, Part);
      if Stop > 0 then
        Part := Copy(Part, 1, Stop - 1);
      { twenty parts at most }
      if (First and $40 = 0) and (Length(Long) > 260) then
        LongSum := -1
      else if First and $40 <> 0 then
      begin
        Long := Part;
        LongSum := AData[Place + 13];
      end
      else if LongSum = AData[Place + 13] then
        Long := Part + Long
      else
        LongSum := -1;
      Continue;
    end;
    var Name := if (LongSum >= 0) and (LongSum = Sum(Place)) and (Long <> '') then Long else ShortName(Place);
    LongSum := -1;
    if Attributes and 8 <> 0 then
    begin
      if ADepth = 0 then
        FLabel := TEncoding.Default.GetString(AData, Place, 11).Trim;
      Continue;
    end;
    if (Name = '.') or (Name = '..') then
      Continue;
    var Node := TFileNode.Create;
    Node.Path := ABase + PlainName(Name);
    Node.Attributes := Attributes and $27;
    Node.Modified := DosTime(Le32(AData, Place + 22));
    var Cluster := Le16(AData, Place + 26);
    if FBits = 32 then
      Cluster := Cluster or Le16(AData, Place + 20) shl 16;
    var Folder := Attributes and $10 <> 0;
    Node.Kind := if Folder then ikFolder else ikFile;
    if not Folder then
    begin
      Node.Size := Le32(AData, Place + 28);
      Guarded(Node.Path, AState,
        procedure
        begin
          Node.Extents := Chain(Cluster, Node.Size);
        end);
    end;
    var Path := Node.Path;
    AProc(Node);
    if Folder and (Cluster <> 0) then
      Guarded(Path, AState,
        procedure
        begin
          if not IsNew(Cluster) then
            raise ImageDamaged;
          var Below := Chain(Cluster, -1);
          ListFolder(ReadExtents(FBlocks, Below, SizeOfAll(Below)), Path + '/', ADepth + 1, AState, AProc);
        end);
  end;
end;

{ TExFatSystem }

constructor TExFatSystem.Create(ABlocks: TBlockSource);
begin
  inherited;
  var Head := ABlocks.BytesAt(0, 512);
  var SectorBits := Integer(Head[108]);
  if not (SectorBits in [9..12]) or (SectorBits + Head[109] > 25) then
    raise ImageDamaged;
  FBits := 32;
  FClusterSize := 1 shl (SectorBits + Head[109]);
  FClusters := Le32(Head, 92);
  FRootCluster := Le32(Head, 96);
  FDataStart := Int64(Le32(Head, 88)) shl SectorBits;
  var TableSize := Min(Int64(Le32(Head, 84)) shl SectorBits, (Int64(FClusters) + 2) * 4);
  FTable := ABlocks.BytesAt(Int64(Le32(Head, 80)) shl SectorBits, TableSize);
  FClusters := ClustersOf(FTable, FBits, FClusters);
end;

function TExFatSystem.GetName: string;
begin
  Result := 'exFAT';
end;

{ AWhole: in one piece, which the table does not tell }
function TExFatSystem.Place(ACluster: Cardinal; AWhole: Boolean; ASize: Int64): TExtents;
begin
  if not AWhole or (ASize <= 0) then
    Exit(Chain(ACluster, ASize));
  if ACluster < 2 then
    raise ImageDamaged;
  Result := nil;
  AddExtent(Result, FDataStart + Int64(ACluster - 2) * FClusterSize, ASize);
end;

procedure TExFatSystem.List(AState: TJobState; const AProc: TNodeProc);
begin
  IsNew(FRootCluster);
  var Root := Chain(FRootCluster, -1);
  ListExtents(Root, SizeOfAll(Root), '', 0, AState, AProc);
end;

procedure TExFatSystem.ListExtents(const AExtents: TExtents; ASize: Int64; const ABase: string; ADepth: Integer;
  AState: TJobState; const AProc: TNodeProc);
begin
  if ADepth > DepthMost then
    raise ImageDamaged;
  AState.Check;
  var Data := ReadExtents(FBlocks, AExtents, ASize);
  var I := 0;
  while I + 32 <= Length(Data) do
  begin
    var Kind := Data[I];
    if Kind = 0 then
      Break;
    if Kind = $83 then
      FLabel := Utf16At(Data, I + 2, Min(Data[I + 1], 11));
    if Kind <> $85 then
    begin
      Inc(I, 32);
      Continue;
    end;
    var Count := Integer(Data[I + 1]);
    var Stream := I + 32;
    if (Stream + Count * 32 > Length(Data)) or (Count < 2) or (Data[Stream] <> $C0) then
      raise ImageDamaged;
    var NameSize := Integer(Data[Stream + 3]);
    var Name := '';
    for var Part := 2 to Count do
      if Data[I + Part * 32] = $C1 then
        Name := Name + Utf16At(Data, I + Part * 32 + 2, 15);
    Name := Copy(Name, 1, NameSize);
    var Node := TFileNode.Create;
    Node.Path := ABase + PlainName(Name);
    Node.Attributes := Le16(Data, I + 4) and $27;
    Node.Modified := DosTime(Le32(Data, I + 12));
    { in which zone that time is, when it says so: quarters of an hour }
    var Zone := Integer(Data[I + 23]);
    if (Zone and $80 <> 0) and (Node.Modified > 0) then
    begin
      Zone := Zone and $7F;
      if Zone >= 64 then
        Dec(Zone, 128);
      Node.Modified := UnixToDateTime(DateTimeToUnix(Node.Modified, True) - Zone * 15 * 60, False);
    end;
    var Whole := Data[Stream + 1] and 2 <> 0;
    var Valid := Le64(Data, Stream + 8);
    var Cluster := Le32(Data, Stream + 20);
    var Size := Le64(Data, Stream + 24);
    if (Size < 0) or (Valid < 0) or (Valid > Size) then
    begin
      Node.Free;
      raise ImageDamaged;
    end;
    var Folder := Le16(Data, I + 4) and $10 <> 0;
    Node.Kind := if Folder then ikFolder else ikFile;
    var Path := Node.Path;
    if not Folder then
    begin
      Node.Size := Size;
      { what was never written is zeros }
      if Valid > 0 then
        Guarded(Path, AState,
          procedure
          begin
            Node.Extents := Place(Cluster, Whole, Valid);
            var Last := High(Node.Extents);
            if Last >= 0 then
              Dec(Node.Extents[Last].Size, Max(SizeOfAll(Node.Extents) - Valid, 0));
          end);
      if Valid < Size then
        AddExtent(Node.Extents, -1, Size - Valid);
    end;
    AProc(Node);
    if Folder and (Size > 0) then
      Guarded(Path, AState,
        procedure
        begin
          if not IsNew(Cluster) then
            raise ImageDamaged;
          ListExtents(Place(Cluster, Whole, Size), Size, Path + '/', ADepth + 1, AState, AProc);
        end);
    Inc(I, (Count + 1) * 32);
  end;
end;

end.
