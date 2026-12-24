unit LumiZip.Wim;

{ WIM: Windows' installation images (.wim, .esd, .swm). A file holds blobs, each once and known by its SHA-1, and for
  every image in it a tree of names that says which blob each file is. Blobs are packed in chunks, alone or many
  together (solid). }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Generics.Collections,
  LumiZip.Types,
  LumiZip.Blocks,
  LumiZip.Decoders,
  LumiZip.Images;
{$ENDREGION}

type
  TWimArchive = class(TImageArchive)
  private type
    TBlob = record
      { in the file; in a solid group: from the start of what is in it, unpacked }
      Position: Int64;
      PackedSize: Int64;
      Size: Int64;
      Packed_: Boolean;
      { -1: alone }
      Group: Integer;
    end;

    { several of them in a row count as one long stream }
    TSolid = record
      Position: Int64;
      Size: Int64;
      Start: Int64;
      ChunkSize: Integer;
      Packing: TPacking;
      Places: TArray<Int64>;
      { the first of the row }
      First: Integer;
    end;
  private
    FFile: TFileBlocks;
    FPacking: TPacking;
    FChunkSize: Integer;
    FBlobs: TDictionary<string, TBlob>;
    FMetadata: TList<TBlob>;
    FSolids: TArray<TSolid>;
    { the chunk of a solid group that was read last }
    FUnpacker: TChunkUnpacker;
    FSolid: Integer;
    FChunkIndex: Integer;
    FChunk: TBytes;
    function BlobAt(const AData: TBytes; APlace: Integer): TBlob;
    procedure ReadTable(const ATable: TBlob);
    procedure ReadSolid(var ASolid: TSolid);
    function OpenBlob(const ABlob: TBlob): TByteSource;
    function ReadBlob(const ABlob: TBlob): TBytes;
    procedure ReadImage(const AData: TBytes; const ABase: string; AState: TJobState);
    function PlaceOf(AItem: TArchiveItem): Int64;
    { ACount bytes of a row of solid groups }
    procedure ReadSolidAt(AFirst: Integer; APosition: Int64; ABuffer: PByte; ACount: Integer);
  protected
    function GetFormatName: string; override;
    function OpenItem(AItem: TArchiveItem): TByteSource; override;
    procedure CheckItem(AItem: TArchiveItem; const AHash: TBytes); override;
    function WantsHash(AItem: TArchiveItem): Boolean; override;
    procedure SortItems(var AItems: TArchiveItems); override;
  public
    constructor Create(const AFileName: string; AState: TJobState);
    destructor Destroy; override;
  end;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.Classes,
  System.Generics.Defaults,
  Winapi.Windows;
{$ENDREGION}

const
  FlagMetadata = 2;
  FlagPacked = 4;
  FlagSolid = $10;
  { in place of the size of a solid group }
  SolidMark = $100000000;
  HashSize = 20;
  EntrySize = 102;

type
  TWimItem = class(TArchiveItem)
  public
    { '' for an empty file }
    Hash: string;
  end;

  TSolidSource = class(TByteSource)
  public
    Archive: TWimArchive;
    First: Integer;
    Position: Int64;
    Left: Int64;
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
  end;

function TSolidSource.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  Result := Min(Int64(ACount), Left);
  Archive.ReadSolidAt(First, Position, ABuffer, Result);
  Inc(Position, Result);
  Dec(Left, Result);
end;

function HashAt(const AData: TBytes; APlace: Integer): string;
begin
  Le32(AData, APlace + HashSize - 4);
  Result := '';
  var Any := False;
  for var I := 0 to HashSize - 1 do
  begin
    Any := Any or (AData[APlace + I] <> 0);
    Result := Result + IntToHex(AData[APlace + I], 2);
  end;
  if not Any then
    Result := '';
end;

function PackingOf(ANumber: Cardinal): TPacking;
begin
  if ANumber > 3 then
    raise EArchiveProblem.Create(Tr('지원하지 않는 압축 방식입니다.'));
  Result := TPacking(ANumber);
end;

constructor TWimArchive.Create(const AFileName: string; AState: TJobState);
begin
  inherited Create(AFileName);
  FBlobs := TDictionary<string, TBlob>.Create;
  FMetadata := TList<TBlob>.Create;
  FSolid := -1;
  FFile := TFileBlocks.Create(AFileName);
  var Header := FFile.BytesAt(0, 208);
  var Flags := Le32(Header, 16);
  FChunkSize := Le32(Header, 20);
  if Flags and 2 <> 0 then
    if Flags and $20000 <> 0 then
      FPacking := pkXpress
    else if Flags and $40000 <> 0 then
      FPacking := pkLzx
    else if Flags and $80000 <> 0 then
      FPacking := pkLzms
    else
      raise EArchiveProblem.Create(Tr('지원하지 않는 압축 방식입니다.'));
  if Le16(Header, 40) <> 1 then
    raise EArchiveProblem.Create(Tr('분할된 WIM입니다. 첫 번째 파일을 여세요.'));
  if Le16(Header, 42) > 1 then
    AState.AddProblem(Tr('분할된 WIM입니다. 다른 파일에 있는 내용은 풀 수 없습니다.'));
  ReadTable(BlobAt(Header, 48));

  { the names of the images }
  var Names: TArray<string> := nil;
  var Xml := '';
  try
    var Data := ReadBlob(BlobAt(Header, 72));
    Xml := Utf16At(Data, 0, Length(Data) div 2);
  except
    { only for the names }
    on Exception do ;
  end;
  for var I := 1 to FMetadata.Count do
  begin
    var Name := I.ToString;
    var Start := Pos(Format('<IMAGE INDEX="%d"', [I]), Xml);
    if Start > 0 then
    begin
      var Stop := Pos('</IMAGE>', Xml, Start);
      var Open := Pos('<NAME>', Xml, Start);
      if (Open > 0) and (Open < Stop) then
        Name := Name + ' ' + PlainName(Copy(Xml, Open + 6, Pos('</NAME>', Xml, Open) - Open - 6));
    end;
    Names := Names + [Name];
  end;
  for var I := 0 to FMetadata.Count - 1 do
  begin
    AState.Check;
    var Base := '';
    if FMetadata.Count > 1 then
    begin
      Base := Names[I] + '/';
      var Top := TWimItem.Create;
      Top.Kind := ikFolder;
      AddItem(Top, Names[I]);
    end;
    ReadImage(ReadBlob(FMetadata[I]), Base, AState);
  end;
end;

destructor TWimArchive.Destroy;
begin
  FUnpacker.Free;
  FMetadata.Free;
  FBlobs.Free;
  FFile.Free;
  inherited;
end;

function TWimArchive.GetFormatName: string;
const
  Names: array[TPacking] of string = ('', ' (XPRESS)', ' (LZX)', ' (LZMS)');
begin
  Result := 'WIM' + Names[FPacking];
end;

function TWimArchive.BlobAt(const AData: TBytes; APlace: Integer): TBlob;
begin
  var First := Le64(AData, APlace);
  Result.PackedSize := First and $FFFFFFFFFFFFFF;
  Result.Packed_ := (First shr 56) and FlagPacked <> 0;
  Result.Position := Le64(AData, APlace + 8);
  Result.Size := Le64(AData, APlace + 16);
  Result.Group := -1;
end;

procedure TWimArchive.ReadTable(const ATable: TBlob);
const
  RowSize = 50;
begin
  if (ATable.Size < 0) or (ATable.Size > 1 shl 30) then
    raise ImageDamaged;
  var Data := ReadBlob(ATable);
  { rows with the flag that follow each other belong together, the groups and what is in them in any order }
  var RowFirst := -1;
  for var I := 0 to Length(Data) div RowSize - 1 do
  begin
    var Flags := Data[I * RowSize + 7];
    var Blob := BlobAt(Data, I * RowSize);
    if Le16(Data, I * RowSize + 24) <> 1 then
      Continue;
    if Flags and FlagSolid = 0 then
      RowFirst := -1
    else if RowFirst < 0 then
      RowFirst := Length(FSolids);
    if (RowFirst >= 0) and (Blob.Size = SolidMark) then
    begin
      var Solid := Default(TSolid);
      Solid.Position := Blob.Position;
      Solid.First := RowFirst;
      ReadSolid(Solid);
      if RowFirst < Length(FSolids) then
        Solid.Start := FSolids[High(FSolids)].Start + FSolids[High(FSolids)].Size;
      FSolids := FSolids + [Solid];
      Continue;
    end;
    if RowFirst >= 0 then
    begin
      Blob.Size := Blob.PackedSize;
      Blob.PackedSize := -1;
      Blob.Group := RowFirst;
    end;
    if Flags and FlagMetadata <> 0 then
      FMetadata.Add(Blob)
    else
      FBlobs.AddOrSetValue(HashAt(Data, I * RowSize + 30), Blob);
  end;
end;

procedure TWimArchive.ReadSolid(var ASolid: TSolid);
begin
  var Head := FFile.BytesAt(ASolid.Position, 16);
  ASolid.Size := Le64(Head, 0);
  ASolid.ChunkSize := Le32(Head, 8);
  ASolid.Packing := PackingOf(Le32(Head, 12));
  if (ASolid.ChunkSize < 512) or (ASolid.ChunkSize > 1 shl 30) or (ASolid.Size < 0) then
    raise ImageDamaged;
  var Count := (ASolid.Size + ASolid.ChunkSize - 1) div ASolid.ChunkSize;
  if Count * 4 > FFile.Size then
    raise ImageDamaged;
  var Sizes := FFile.BytesAt(ASolid.Position + 16, Count * 4);
  SetLength(ASolid.Places, Count + 1);
  var Place := ASolid.Position + 16 + Length(Sizes);
  for var I := 0 to Count - 1 do
  begin
    ASolid.Places[I] := Place;
    Inc(Place, Le32(Sizes, I * 4));
  end;
  ASolid.Places[Count] := Place;
end;

procedure TWimArchive.ReadSolidAt(AFirst: Integer; APosition: Int64; ABuffer: PByte; ACount: Integer);
begin
  while ACount > 0 do
  begin
    var Index := AFirst;
    while (Index <= High(FSolids)) and (FSolids[Index].First = AFirst) and
      (APosition >= FSolids[Index].Start + FSolids[Index].Size) do
      Inc(Index);
    if (Index > High(FSolids)) or (FSolids[Index].First <> AFirst) or (APosition < 0) then
      raise ImageDamaged;
    var Inside := APosition - FSolids[Index].Start;
    var ChunkSize := FSolids[Index].ChunkSize;
    var Number := Integer(Inside div ChunkSize);
    if (Index <> FSolid) or (Number <> FChunkIndex) then
    begin
      if (FSolid < 0) or (FSolids[FSolid].Packing <> FSolids[Index].Packing) or (FSolids[FSolid].ChunkSize <> ChunkSize) then
      begin
        FreeAndNil(FUnpacker);
        FUnpacker := TChunkUnpacker.Create(FSolids[Index].Packing, ChunkSize);
      end;
      FSolid := Index;
      { what is in FChunk is no chunk until it is whole }
      FChunkIndex := -1;
      var Size := Integer(Min(Int64(ChunkSize), FSolids[Index].Size - Int64(Number) * ChunkSize));
      var Count := FSolids[Index].Places[Number + 1] - FSolids[Index].Places[Number];
      if (Count <= 0) or (Count > Size) then
        raise ImageDamaged;
      var Data := FFile.BytesAt(FSolids[Index].Places[Number], Count);
      SetLength(FChunk, Size);
      FUnpacker.Unpack(@Data[0], Count, @FChunk[0], Size);
      FChunkIndex := Number;
    end;
    var Start := Integer(Inside - Int64(Number) * ChunkSize);
    var Part := Min(ACount, Length(FChunk) - Start);
    Move(FChunk[Start], ABuffer^, Part);
    Inc(ABuffer, Part);
    Inc(APosition, Part);
    Dec(ACount, Part);
  end;
end;

function TWimArchive.OpenBlob(const ABlob: TBlob): TByteSource;
begin
  if ABlob.Group >= 0 then
  begin
    var Solid := TSolidSource.Create;
    Solid.Archive := Self;
    Solid.First := ABlob.Group;
    Solid.Position := ABlob.Position;
    Solid.Left := ABlob.Size;
    Exit(Solid);
  end;
  if ABlob.Packed_ then
    Exit(TChunkedSource.Create(FFile, ABlob.Position, ABlob.PackedSize, ABlob.Size, FPacking, FChunkSize));
  var Extent: TExtent;
  Extent.Position := ABlob.Position;
  Extent.Size := ABlob.Size;
  Result := TExtentSource.Create(FFile, [Extent], ABlob.Size);
end;

function TWimArchive.ReadBlob(const ABlob: TBlob): TBytes;
begin
  if (ABlob.Size < 0) or (ABlob.Size > 1 shl 30) then
    raise ImageDamaged;
  Result := nil;
  SetLength(Result, ABlob.Size);
  if Result = nil then
    Exit;
  var Source := OpenBlob(ABlob);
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

procedure TWimArchive.ReadImage(const AData: TBytes; const ABase: string; AState: TJobState);
type
  TBelow = record
    Path: string;
    Place: Int64;
  end;

const
  { the least a stream of an entry takes }
  StreamSize = 38;

  { from one stream of an entry to the next }
  function StreamStep(APlace: Int64): Integer;
  begin
    if APlace > Length(AData) - StreamSize then
      raise ImageDamaged;
    var Size := Le64(AData, Integer(APlace));
    if (Size < StreamSize) or (Size > Length(AData) - APlace) then
      raise ImageDamaged;
    Result := (Integer(Size) + 7) and not 7;
  end;

  { the main contents: with streams beside them they are in the list behind the entry }
  function MainHash(APlace, ASize, AStreams: Integer): string;
  begin
    Result := HashAt(AData, APlace + 64);
    var Next := APlace + ASize;
    for var I := 1 to AStreams do
    begin
      if Result <> '' then
        Exit;
      var Step := StreamStep(Next);
      if Le16(AData, Next + 36) = 0 then
        Result := HashAt(AData, Next + 16);
      Inc(Next, Step);
    end;
  end;

begin
  if Length(AData) < 8 then
    raise ImageDamaged;
  var Root := (Int64(Max(Le32(AData, 0), 8)) + 7) and not Int64(7);
  var Seen := TDictionary<Int64, Boolean>.Create;
  var Queue := TQueue<TBelow>.Create;
  try
    var Folder: TBelow;
    Folder.Path := ABase;
    Folder.Place := Le64(AData, Root + 16);
    Queue.Enqueue(Folder);
    while Queue.Count > 0 do
    begin
      AState.Check;
      Folder := Queue.Dequeue;
      if (Folder.Place = 0) or not Seen.TryAdd(Folder.Place, True) then
        Continue;
      if (Folder.Place < 0) or (Folder.Place > Length(AData) - 8) then
        raise ImageDamaged;
      var Place := Integer(Folder.Place);
      while True do
      begin
        var Size := Le64(AData, Place);
        if Size < EntrySize then
          Break;
        if Size > Length(AData) - Place then
          raise ImageDamaged;
        var Attributes := Le32(AData, Place + 8);
        var Streams := Integer(Le16(AData, Place + 96));
        var Name := PlainName(Utf16At(AData, Place + EntrySize, Le16(AData, Place + 100) div 2));
        var Item := TWimItem.Create;
        AddItem(Item, Folder.Path + Name);
        Item.Attributes := Attributes and $FFFF;
        Item.Modified := FileTimeAt(AData, Place + 56);
        var Below := Le64(AData, Place + 16);
        if Attributes and FILE_ATTRIBUTE_REPARSE_POINT <> 0 then
          Item.Kind := ikLink
        else if Attributes and FILE_ATTRIBUTE_DIRECTORY <> 0 then
        begin
          Item.Kind := ikFolder;
          var Next: TBelow;
          Next.Path := Folder.Path + Name + '/';
          Next.Place := Below;
          Queue.Enqueue(Next);
        end
        else
        begin
          Item.Hash := MainHash(Place, (Integer(Size) + 7) and not 7, Streams);
          var Blob: TBlob;
          if (Item.Hash <> '') and FBlobs.TryGetValue(Item.Hash, Blob) then
          begin
            Item.Size := Blob.Size;
            Item.PackedSize := Blob.PackedSize;
            Item.Method := if (Blob.Group < 0) and not Blob.Packed_ then 'Store'
              else GetFormatName.Substring(5).TrimRight([')']);
          end
          else if Item.Hash <> '' then
            Item.Size := -1;
        end;
        Inc(Place, (Integer(Size) + 7) and not 7);
        for var I := 1 to Streams do
          Inc(Place, StreamStep(Place));
      end;
    end;
  finally
    Queue.Free;
    Seen.Free;
  end;
end;

function TWimArchive.OpenItem(AItem: TArchiveItem): TByteSource;
begin
  Result := OpenBlob(FBlobs[TWimItem(AItem).Hash]);
end;

function TWimArchive.WantsHash(AItem: TArchiveItem): Boolean;
begin
  Result := True;
end;

procedure TWimArchive.CheckItem(AItem: TArchiveItem; const AHash: TBytes);
begin
  if HashAt(AHash, 0) <> TWimItem(AItem).Hash then
    raise EArchiveProblem.Create(Tr('파일이 손상되었습니다.'));
end;

function TWimArchive.PlaceOf(AItem: TArchiveItem): Int64;
begin
  var Blob: TBlob;
  Result := if (AItem.Kind = ikFile) and FBlobs.TryGetValue(TWimItem(AItem).Hash, Blob) then
    Int64(Blob.Group + 1) shl 48 + Blob.Position else -1;
end;

{ as they lie in the file: a solid group is unpacked from its start }
procedure TWimArchive.SortItems(var AItems: TArchiveItems);
begin
  TArray.Sort<TArchiveItem>(AItems, TComparer<TArchiveItem>.Construct(
    function(const ALeft, ARight: TArchiveItem): Integer
    begin
      Result := CompareValue(PlaceOf(ALeft), PlaceOf(ARight));
      if Result = 0 then
        Result := ALeft.Position - ARight.Position;
    end));
end;

end.
