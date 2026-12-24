unit LumiZip.Hfs;

{ HFS+ and HFSX of macOS, with files that are packed (LumiZip.FileSystems) }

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
  THfsSystem = class(TFileSystem)
  private
    FBlockSize: Integer;
    FVolume: TBytes;
    FNames: string;
    { places of the forks behind their first eight: file * 2 + (1: resources), in the order of the tree }
    FMore: TObjectDictionary<Int64, TList<TExtent>>;
    { com.apple.decmpfs, of files that are packed }
    FPackings: TDictionary<Int64, TBytes>;
    { where the packed data are when they are not in there }
    FResources: TDictionary<Int64, TExtents>;
    function ForkAt(const AData: TBytes; APlace: Integer; AKey: Int64; out ASize: Int64): TExtents;
    { of every leaf: the node, where the key is, where the data are }
    procedure ForEachRecord(AFork: Integer; AKey: Int64; AState: TJobState; const AProc: TProc<TBytes, Integer, Integer>);
    procedure ReadPackings(AState: TJobState);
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
  LumiZip.AppleCodecs;
{$ENDREGION}

const
  RootParent = 1;
  RootFolder = 2;
  ExtentsFile = 3;
  CatalogFile = 4;
  AttributesFile = 8;
  { in the volume's head }
  ExtentsFork = 192;
  CatalogFork = 272;
  AttributesFork = 352;

type
  { a file that macOS packed (decmpfs), in chunks of 64 KB }
  THfsPackedSource = class(TByteSource)
  private
    FBlocks: TBlockSource;
    FKind: Integer;
    { what is not in chunks, or nil }
    FHead: TBytes;
    FPlaces: TExtents;
    FLeft: Int64;
    FNext: Integer;
    FChunk: TBytes;
    FTaken: Integer;
  public
    { AHead: the attribute; ABlocks: the resources, or nil. They become its own }
    constructor Create(const AHead: TBytes; ABlocks: TBlockSource);
    destructor Destroy; override;
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
  end;

const
  HfsChunk = 1 shl 16;
  HfsHead = 16;

function UnpackHfs(AKind: Integer; const AData: TBytes; ASize: Integer): TBytes;
begin
  Result := nil;
  if AData = nil then
    raise ImageDamaged;
  case AKind of
    1: Exit(AData);
    9, 10: Exit(Copy(AData, 1, ASize));
    3, 4:
    begin
      if AData[0] and 15 = 15 then
        Exit(Copy(AData, 1, ASize));
      SetLength(Result, ASize);
      { without the two bytes of zlib }
      var Memory := TMemorySource.Create(Copy(AData, 2, Length(AData)));
      var Decoder := TInflateDecoder.Create(Memory);
      try
        if Decoder.Read(@Result[0], ASize) <> ASize then
          raise ImageDamaged;
      finally
        Decoder.Free;
        Memory.Free;
      end;
    end;
    7, 8: Result := if AData[0] = 6 then Copy(AData, 1, ASize) else UnpackLzvn(AData, ASize);
    11, 12: Result := if AData[0] = $FF then Copy(AData, 1, ASize) else UnpackLzfse(AData, ASize);
  else
    raise EArchiveProblem.Create(Tr('지원하지 않는 압축 방식입니다.'));
  end;
end;

constructor THfsPackedSource.Create(const AHead: TBytes; ABlocks: TBlockSource);
begin
  inherited Create;
  FBlocks := ABlocks;
  FHead := AHead;
  FKind := Le32(AHead, 4);
  FLeft := Le64(AHead, 8);
  if ABlocks = nil then
    Exit;
  var Count := Integer(Min((FLeft + HfsChunk - 1) div HfsChunk, High(Integer) div 16));
  if Int64(Count) * 4 > ABlocks.Size then
    raise ImageDamaged;
  SetLength(FPlaces, Count);
  if FKind = 4 then
  begin
    var Start := Int64(Be32(ABlocks.BytesAt(0, 4), 0)) + 4;
    if Integer(Le32(ABlocks.BytesAt(Start, 4), 0)) < Count then
      raise ImageDamaged;
    var List_ := ABlocks.BytesAt(Start + 4, Count * 8);
    for var I := 0 to Count - 1 do
    begin
      FPlaces[I].Position := Start + Le32(List_, I * 8);
      FPlaces[I].Size := Le32(List_, I * 8 + 4);
    end;
    Exit;
  end;
  var List_ := ABlocks.BytesAt(0, (Count + 1) * 4);
  for var I := 0 to Count - 1 do
  begin
    FPlaces[I].Position := Le32(List_, I * 4);
    FPlaces[I].Size := Int64(Le32(List_, I * 4 + 4)) - FPlaces[I].Position;
  end;
end;

destructor THfsPackedSource.Destroy;
begin
  FBlocks.Free;
  inherited;
end;

function THfsPackedSource.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  Result := 0;
  while (Result < ACount) and (FLeft > 0) do
  begin
    if FTaken = Length(FChunk) then
    begin
      FTaken := 0;
      if FBlocks = nil then
      begin
        if (FNext > 0) or (FLeft > 1 shl 26) then
          raise ImageDamaged;
        FChunk := UnpackHfs(FKind, Copy(FHead, HfsHead, Length(FHead)), FLeft);
      end
      else
      begin
        if (FNext > High(FPlaces)) or (FPlaces[FNext].Size <= 0) or (FPlaces[FNext].Size > 4 * HfsChunk) then
          raise ImageDamaged;
        FChunk := UnpackHfs(FKind, FBlocks.BytesAt(FPlaces[FNext].Position, FPlaces[FNext].Size),
          Min(FLeft, HfsChunk));
      end;
      Inc(FNext);
      if FChunk = nil then
        raise ImageDamaged;
    end;
    var Count := Integer(Min(Int64(Min(ACount - Result, Length(FChunk) - FTaken)), FLeft));
    Move(FChunk[FTaken], ABuffer[Result], Count);
    Inc(FTaken, Count);
    Inc(Result, Count);
    Dec(FLeft, Count);
  end;
end;

constructor THfsSystem.Create(ABlocks: TBlockSource);
begin
  inherited;
  FMore := TObjectDictionary<Int64, TList<TExtent>>.Create([doOwnsValues]);
  FPackings := TDictionary<Int64, TBytes>.Create;
  FResources := TDictionary<Int64, TExtents>.Create;
  FVolume := ABlocks.BytesAt(1024, 512);
  FBlockSize := Integer(Be32(FVolume, 40));
  if (FBlockSize < 512) or (FBlockSize > 1 shl 24) then
    raise ImageDamaged;
end;

destructor THfsSystem.Destroy;
begin
  FResources.Free;
  FPackings.Free;
  FMore.Free;
  inherited;
end;

function THfsSystem.GetName: string;
begin
  Result := if FVolume[1] = Ord('X') then 'HFSX' else 'HFS+';
end;

function THfsSystem.GetLabel: string;
begin
  Result := FNames;
end;

function THfsSystem.ForkAt(const AData: TBytes; APlace: Integer; AKey: Int64; out ASize: Int64): TExtents;
begin
  Result := nil;
  ASize := Be64(AData, APlace);
  if ASize < 0 then
    raise ImageDamaged;
  var Count: Int64 := 0;
  for var I := 0 to 7 do
  begin
    var Size := Int64(Be32(AData, APlace + 20 + I * 8)) * FBlockSize;
    if Size > 0 then
      AddExtent(Result, Int64(Be32(AData, APlace + 16 + I * 8)) * FBlockSize, Size);
    Inc(Count, Size);
  end;
  var More: TList<TExtent>;
  if (Count < ASize) and FMore.TryGetValue(AKey, More) then
    Result := Result + More.ToArray;
end;

procedure THfsSystem.ForEachRecord(AFork: Integer; AKey: Int64; AState: TJobState;
  const AProc: TProc<TBytes, Integer, Integer>);
begin
  var Size: Int64;
  var Extents := ForkAt(FVolume, AFork, AKey, Size);
  if Size = 0 then
    Exit;
  if Size > FBlocks.Size then
    raise ImageDamaged;
  var Seen := TDictionary<Cardinal, Boolean>.Create;
  var Tree := TExtentBlocks.Create(FBlocks, Extents, Size);
  try
    var Head := Tree.BytesAt(0, 512);
    var NodeSize := Integer(Be16(Head, 32));
    if (NodeSize < 512) or (NodeSize and (NodeSize - 1) <> 0) then
      raise ImageDamaged;
    var Number := Be32(Head, 24);
    while Number <> 0 do
    begin
      AState.Check;
      { a damaged one may lead back }
      if not Seen.TryAdd(Number, True) then
        raise ImageDamaged;
      var Node := Tree.BytesAt(Int64(Number) * NodeSize, NodeSize);
      if Node[8] <> $FF then
        raise ImageDamaged;
      if Be16(Node, 10) > NodeSize div 4 then
        raise ImageDamaged;
      for var I := 0 to Integer(Be16(Node, 10)) - 1 do
      begin
        var Place := Integer(Be16(Node, NodeSize - 2 - I * 2));
        Guarded('', AState,
          procedure
          begin
            AProc(Node, Place, (Place + 2 + Integer(Be16(Node, Place)) + 1) and not 1);
          end);
      end;
      Number := Be32(Node, 0);
    end;
  finally
    Tree.Free;
    Seen.Free;
  end;
end;

procedure THfsSystem.ReadPackings(AState: TJobState);
begin
  ForEachRecord(AttributesFork, AttributesFile * 2, AState,
    procedure(ANode: TBytes; AKey, AData: Integer)
    begin
      var NameSize := Integer(Be16(ANode, AKey + 12));
      if (NameSize <> 17) or (Be32(ANode, AData) <> $10) then
        Exit;
      var Name := '';
      for var I := 0 to NameSize - 1 do
        Name := Name + Char(Be16(ANode, AKey + 14 + I * 2));
      if Name <> 'com.apple.decmpfs' then
        Exit;
      var Size := Integer(Be32(ANode, AData + 12));
      if (Size >= HfsHead) and (Size <= Length(ANode) - AData - 16) and HasMark(ANode, AData + 16, 'fpmc') then
        FPackings.AddOrSetValue(Be32(ANode, AKey + 4), Copy(ANode, AData + 16, Size));
    end);
end;

function HfsTime(AValue: Cardinal): TDateTime;
const
  { from 1904 to 1970 }
  Before = 2082844800;
begin
  Result := if AValue <= Before then 0 else UnixToDateTime(Int64(AValue) - Before, False);
end;

{ its length is in front }
function HfsText(const ANode: TBytes; APlace: Integer): string;
begin
  SetLength(Result, Be16(ANode, APlace));
  for var I := 1 to Length(Result) do
    Result[I] := Char(Be16(ANode, APlace + I * 2));
end;

procedure THfsSystem.List(AState: TJobState; const AProc: TNodeProc);
begin
  ForEachRecord(ExtentsFork, ExtentsFile * 2, AState,
    procedure(ANode: TBytes; AKey, AData: Integer)
    begin
      var Key := Int64(Be32(ANode, AKey + 4)) * 2 + Ord(ANode[AKey + 2] = $FF);
      var More: TList<TExtent>;
      if not FMore.TryGetValue(Key, More) then
      begin
        More := TList<TExtent>.Create;
        FMore.Add(Key, More);
      end;
      for var I := 0 to 7 do
      begin
        var Extent: TExtent;
        Extent.Position := Int64(Be32(ANode, AData + I * 8)) * FBlockSize;
        Extent.Size := Int64(Be32(ANode, AData + I * 8 + 4)) * FBlockSize;
        if Extent.Size > 0 then
          More.Add(Extent);
      end;
    end);
  ReadPackings(AState);

  var Names := TList<TName>.Create;
  var Nodes := TObjectDictionary<Int64, TFileNode>.Create([doOwnsValues]);
  var Folders := TDictionary<Int64, Integer>.Create;
  { hard links: the file -> the number in the name of the real one; and those by that number }
  var Links := TDictionary<Int64, Cardinal>.Create;
  var Reals := TDictionary<Cardinal, Int64>.Create;
  try
    ForEachRecord(CatalogFork, CatalogFile * 2, AState,
      procedure(ANode: TBytes; AKey, AData: Integer)
      begin
        var Kind := Be16(ANode, AData);
        if not (Kind in [1, 2]) then
          Exit;
        var Name: TName;
        Name.Parent := Be32(ANode, AKey + 2);
        Name.Name := HfsText(ANode, AKey + 6);
        Name.Node := Be32(ANode, AData + 8);
        if Name.Parent = RootParent then
        begin
          FNames := Name.Name;
          Exit;
        end;
        { the file system's own begin with a zero or end with a return }
        var Own := (Name.Name <> '') and ((Name.Name[1] = #0) or Name.Name.EndsWith(#13) or
          (Name.Parent = RootFolder) and ((Name.Name = '.journal') or (Name.Name = '.journal_info_block')));
        if Own then
          Exit;
        var Node := TFileNode.Create;
        Nodes.AddOrSetValue(Name.Node, Node);
        Node.Id := Name.Node;
        Node.Modified := HfsTime(Be32(ANode, AData + 16));
        if Kind = 1 then
        begin
          Node.Kind := ikFolder;
          Folders.AddOrSetValue(Name.Node, Names.Count);
        end
        else
        begin
          Node.Kind := if Be16(ANode, AData + 42) and $F000 = $A000 then ikLink else ikFile;
          Node.Extents := ForkAt(ANode, AData + 88, Name.Node * 2, Node.Size);
          var Packing: TBytes;
          if (Node.Kind = ikFile) and (Node.Size = 0) and FPackings.TryGetValue(Name.Node, Packing) then
          begin
            Node.Size := Max(Le64(Packing, 8), 0);
            Node.Method := 'decmpfs';
            var Size: Int64;
            FResources.AddOrSetValue(Name.Node, ForkAt(ANode, AData + 168, Name.Node * 2 + 1, Size));
          end
          else
            FPackings.Remove(Name.Node);
          if HasMark(ANode, AData + 48, 'hlnkhfs+') then
            Links.AddOrSetValue(Name.Node, Be32(ANode, AData + 44));
          var Number: Integer;
          if Name.Name.StartsWith('iNode') and TryStrToInt(Copy(Name.Name, 6), Number) then
            Reals.AddOrSetValue(Number, Name.Node);
        end;
        Name.Name := PlainName(Name.Name);
        Names.Add(Name);
      end);

    for var Link in Links do
    begin
      var Real: Int64;
      var Target, Node: TFileNode;
      if Reals.TryGetValue(Link.Value, Real) and Nodes.TryGetValue(Real, Target) and
        Nodes.TryGetValue(Link.Key, Node) then
      begin
        Node.Id := Real;
        Node.Size := Target.Size;
        Node.Extents := Target.Extents;
        Node.Method := Target.Method;
        Node.Modified := Target.Modified;
      end;
    end;
    GivePaths(Names, Folders, Nodes, RootFolder, AProc);
  finally
    Reals.Free;
    Links.Free;
    Folders.Free;
    Nodes.Free;
    Names.Free;
  end;
end;

function THfsSystem.OpenNode(ANode: TFileNode): TByteSource;
begin
  var Packing: TBytes;
  if not FPackings.TryGetValue(ANode.Id, Packing) then
    Exit(inherited OpenNode(ANode));
  var Resources: TBlockSource := nil;
  if Le32(Packing, 4) in [4, 8, 10, 12] then
    Resources := TExtentBlocks.Create(FBlocks, FResources[ANode.Id], SizeOfAll(FResources[ANode.Id]));
  Result := THfsPackedSource.Create(Packing, Resources);
end;

end.
