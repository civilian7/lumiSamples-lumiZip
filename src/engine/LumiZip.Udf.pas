unit LumiZip.Udf;

{ UDF, the file system of DVDs, Blu-ray discs and Windows' installation images, for reading: revisions 1.02 to 2.60 as
  they are in an .iso file. After ECMA-167 and the UDF specification of OSTA. The way to a file: an anchor at sector 256
  leads to the descriptors of the volume, these to the file set, this to the root folder; a folder is a file that lists
  names and where their entries are. Nothing is compressed: an item is a list of extents. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.Generics.Collections,
  LumiZip.Types,
  LumiZip.Volumes;
{$ENDREGION}

type
  { a piece of a file. Position: in the image; -1: never written, so zeros }
  TUdfExtent = record
    Position: Int64;
    Size: Int64;
  end;

  TUdfExtents = TArray<TUdfExtent>;

  TUdfItem = class(TArchiveItem)
  public
    Extents: TUdfExtents;
  end;

  TUdfArchive = class(TArchive)
  private type
    TPartition = record
      { in the image }
      Start: Int64;
      { from revision 2.50 on: names and entries are in a file of their own, the addresses are those in the file }
      InFile: Boolean;
      FileExtents: TUdfExtents;
    end;

    { a file or folder as its entry describes it }
    TEntry = record
      Kind: Byte;
      Size: Int64;
      Modified: TDateTime;
      Extents: TUdfExtents;
    end;

    TFolder = record
      Path: string;
      Extents: TUdfExtents;
      Size: Int64;
    end;
  private
    FStream: TVolumeReader;
    FRevision: Word;
    FBlockSize: Integer;
    FPartitions: TArray<TPartition>;
    { what was read last: entries are next to each other }
    FWindow: TBytes;
    FWindowStart: Int64;
    FWindowSize: Integer;
    function ReadAt(APosition: Int64; ACount: Integer): TBytes;
    function ReadDescriptor(APosition: Int64; ACount: Integer): TBytes;
    procedure AddRange(ATarget: TList<TUdfExtent>; APartition: Integer; ABlock, ASize: Int64);
    function Place(APartition: Integer; ABlock: Int64): Int64;
    function ReadEntry(APartition: Integer; ABlock: Int64): TEntry;
    function ReadAll(const AExtents: TUdfExtents; ASize: Int64): TBytes;
    { the partition and block of the file set }
    procedure ReadVolume(out APartition: Integer; out ABlock: Int64);
    procedure ReadSequence(AStart, ASize: Int64; var AVolume: TBytes; APartitions: TDictionary<Integer, TBytes>);
    procedure ReadPartitions(const AVolume: TBytes; APartitions: TDictionary<Integer, TBytes>);
    procedure ReadFolder(const AFolder: TFolder; ABelow: TQueue<TFolder>; ASeen: TDictionary<Int64, Boolean>;
      AState: TJobState);
    procedure ReadItems(AState: TJobState);
    procedure ExtractFrom(ASource: TStream; AItem: TUdfItem; ASink: TExtractSink; AState: TJobState);
  protected
    function GetFormatName: string; override;
  public
    class function Recognize(const AFileName: string): Boolean; static;
    constructor Create(const AFileName: string; AState: TJobState);
    destructor Destroy; override;
    procedure Extract(const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState); override;
  end;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.DateUtils,
  LumiZip.Workers;
{$ENDREGION}

const
  SectorSize = 2048;
  WindowSize = 64 * 1024;
  { a folder of a million files has not even a tenth of this }
  FolderMax = 1 shl 30;

  TagAnchor = 2;
  TagPointer = 3;
  TagPartition = 5;
  TagVolume = 6;
  TagEnd = 8;
  TagFileSet = 256;
  TagName = 257;
  TagExtents = 258;
  TagIndirect = 248;
  TagFile = 261;
  TagLongFile = 266;

  KindFolder = 4;
  KindLink = 12;

function Damaged: EArchiveProblem;
begin
  Result := EArchiveProblem.Create(Tr('UDF 구조가 손상되었습니다.'));
end;

function WordAt(const AData: TBytes; APlace: Integer): Word;
begin
  if (APlace < 0) or (APlace + 2 > Length(AData)) then
    raise Damaged;
  Result := PWord(@AData[APlace])^;
end;

function LongAt(const AData: TBytes; APlace: Integer): Cardinal;
begin
  if (APlace < 0) or (APlace + 4 > Length(AData)) then
    raise Damaged;
  Result := PCardinal(@AData[APlace])^;
end;

function HugeAt(const AData: TBytes; APlace: Integer): Int64;
begin
  if (APlace < 0) or (APlace + 8 > Length(AData)) then
    raise Damaged;
  Result := PInt64(@AData[APlace])^;
end;

{ every descriptor begins with a tag of 16 bytes, which has a checksum of its own }
function TagOf(const AData: TBytes; APlace: Integer): Integer;
begin
  if (APlace < 0) or (APlace + 16 > Length(AData)) then
    Exit(-1);
  var Sum: Byte := 0;
  for var I := 0 to 15 do
    if I <> 4 then
      Sum := Byte(Sum + AData[APlace + I]);
  Result := if Sum = AData[APlace + 4] then WordAt(AData, APlace) else -1;
end;

{ the first byte tells how many bits a character has }
function NameAt(const AData: TBytes; APlace, ASize: Integer): string;
begin
  Result := '';
  if ASize < 2 then
    Exit;
  if APlace + ASize > Length(AData) then
    raise Damaged;
  case AData[APlace] of
    8:
      for var I := 1 to ASize - 1 do
        Result := Result + Char(AData[APlace + I]);
    16:
      for var I := 0 to (ASize - 1) div 2 - 1 do
        Result := Result + Char(AData[APlace + 1 + 2 * I] shl 8 or AData[APlace + 2 + 2 * I]);
  else
    raise Damaged;
  end;
  { one name, never a path }
  Result := StringReplace(StringReplace(Result, '/', '_', [rfReplaceAll]), '\', '_', [rfReplaceAll]);
  if (Result = '.') or (Result = '..') then
    Result := StringReplace(Result, '.', '_', [rfReplaceAll]);
end;

function TimeAt(const AData: TBytes; APlace: Integer): TDateTime;
begin
  var Head := WordAt(AData, APlace);
  var Year := WordAt(AData, APlace + 2);
  LongAt(AData, APlace + 4);
  if not TryEncodeDateTime(Year, AData[APlace + 4], AData[APlace + 5], AData[APlace + 6], AData[APlace + 7],
    Min(AData[APlace + 8], 59), 0, Result) then
    Exit(0);
  { minutes east of Greenwich, 12 bits with a sign; -2047: not told }
  var Offset := Integer(Head and $FFF);
  if Offset >= $800 then
    Dec(Offset, $1000);
  if (Head shr 12 = 1) and (Abs(Offset) <= 24 * 60) then
    Result := UnixToDateTime(DateTimeToUnix(Result, True) - Offset * 60, False);
end;

class function TUdfArchive.Recognize(const AFileName: string): Boolean;
begin
  Result := False;
  var Source := TVolumeReader.Create(AFileName);
  try
    var Sector := 16;
    while (Sector < 80) and (Source.Size >= Int64(Sector + 1) * SectorSize) do
    begin
      var Mark: array[0..4] of AnsiChar;
      { behind the kind of the descriptor }
      Source.Position := Int64(Sector) * SectorSize + 1;
      if Source.Read(Mark, SizeOf(Mark)) <> SizeOf(Mark) then
        Break;
      var Name := string(AnsiString(Mark));
      if (Name = 'NSR02') or (Name = 'NSR03') then
        Exit(True);
      if (Name <> 'CD001') and (Name <> 'BEA01') and (Name <> 'BOOT2') and (Name <> 'CDW02') then
        Break;
      Inc(Sector);
    end;
  finally
    Source.Free;
  end;
end;

constructor TUdfArchive.Create(const AFileName: string; AState: TJobState);
begin
  inherited Create(AFileName);
  FStream := TVolumeReader.Create(AFileName);
  FBlockSize := SectorSize;
  SetLength(FWindow, WindowSize);
  ReadItems(AState);
  FWindow := nil;
end;

destructor TUdfArchive.Destroy;
begin
  FStream.Free;
  inherited;
end;

function TUdfArchive.GetFormatName: string;
begin
  Result := Format('UDF %x.%.2x', [FRevision shr 8, FRevision and $FF]);
end;

{ less than ACount only at the end of the image }
function TUdfArchive.ReadAt(APosition: Int64; ACount: Integer): TBytes;
begin
  if (APosition < 0) or (APosition >= FStream.Size) then
    raise EArchiveProblem.Create(Tr('파일이 잘렸습니다. 뒷부분이 없습니다.'));
  if ACount > WindowSize div 2 then
  begin
    SetLength(Result, Min(ACount, FStream.Size - APosition));
    FStream.Position := APosition;
    FStream.ReadBuffer(Result[0], Length(Result));
    Exit;
  end;
  if (APosition < FWindowStart) or (APosition + ACount > FWindowStart + FWindowSize) then
  begin
    FWindowStart := APosition;
    FWindowSize := Min(WindowSize, FStream.Size - APosition);
    FStream.Position := APosition;
    FStream.ReadBuffer(FWindow[0], FWindowSize);
  end;
  Result := Copy(FWindow, APosition - FWindowStart, Min(ACount, FWindowStart + FWindowSize - APosition));
end;

{ nil when there is none }
function TUdfArchive.ReadDescriptor(APosition: Int64; ACount: Integer): TBytes;
begin
  Result := nil;
  if (APosition < 0) or (APosition + ACount > FStream.Size) then
    Exit;
  Result := ReadAt(APosition, ACount);
  if TagOf(Result, 0) < 0 then
    Result := nil;
end;

procedure TUdfArchive.AddRange(ATarget: TList<TUdfExtent>; APartition: Integer; ABlock, ASize: Int64);
var
  Extent: TUdfExtent;
begin
  if (APartition < 0) or (APartition > High(FPartitions)) then
    raise Damaged;
  var Offset := ABlock * FBlockSize;
  if not FPartitions[APartition].InFile then
  begin
    Extent.Position := FPartitions[APartition].Start + Offset;
    Extent.Size := ASize;
    ATarget.Add(Extent);
    Exit;
  end;
  for var Piece in FPartitions[APartition].FileExtents do
  begin
    if ASize = 0 then
      Exit;
    if Offset >= Piece.Size then
    begin
      Dec(Offset, Piece.Size);
      Continue;
    end;
    Extent.Position := if Piece.Position < 0 then -1 else Piece.Position + Offset;
    Extent.Size := Min(ASize, Piece.Size - Offset);
    ATarget.Add(Extent);
    Dec(ASize, Extent.Size);
    Offset := 0;
  end;
  if ASize > 0 then
    raise Damaged;
end;

function TUdfArchive.Place(APartition: Integer; ABlock: Int64): Int64;
begin
  var Found := TList<TUdfExtent>.Create;
  try
    AddRange(Found, APartition, ABlock, FBlockSize);
    Result := Found[0].Position;
  finally
    Found.Free;
  end;
end;

function TUdfArchive.ReadEntry(APartition: Integer; ABlock: Int64): TEntry;
begin
  Result := Default(TEntry);
  var Position := Place(APartition, ABlock);
  var Data := ReadDescriptor(Position, FBlockSize);
  var Hops := 0;
  while (Data <> nil) and (TagOf(Data, 0) = TagIndirect) do
  begin
    Inc(Hops);
    if Hops > 100 then
      raise Damaged;
    APartition := WordAt(Data, 44);
    Position := Place(APartition, LongAt(Data, 40));
    Data := ReadDescriptor(Position, FBlockSize);
  end;
  var Tag := if Data = nil then -1 else TagOf(Data, 0);
  if (Tag <> TagFile) and (Tag <> TagLongFile) then
    raise Damaged;

  Result.Kind := Data[27];
  Result.Size := HugeAt(Data, 56);
  Result.Modified := TimeAt(Data, if Tag = TagFile then 84 else 92);
  if Result.Size < 0 then
    raise Damaged;
  var Head := if Tag = TagFile then 176 else 216;
  var Skipped := Int64(LongAt(Data, Head - 8));
  var ListSize := Int64(LongAt(Data, Head - 4));
  if Head + Skipped + ListSize > Length(Data) then
    raise Damaged;
  var Start := Integer(Head + Skipped);
  var Stop := Integer(Start + ListSize);

  var Style := WordAt(Data, 34) and 7;
  var Found := TList<TUdfExtent>.Create;
  try
    if Style = 3 then
    begin
      { so small that it is in the entry itself }
      if Result.Size > ListSize then
        raise Damaged;
      var Whole: TUdfExtent;
      Whole.Position := Position + Start;
      Whole.Size := Result.Size;
      Found.Add(Whole);
      Result.Extents := Found.ToArray;
      Exit;
    end;
    if Style > 1 then
      raise Damaged;

    var Step := if Style = 0 then 8 else 16;
    var Left := Result.Size;
    var Lists := 0;
    while (Left > 0) and (Start + Step <= Stop) do
    begin
      var Size := Int64(LongAt(Data, Start));
      var Kind := Size shr 30;
      Size := Size and $3FFFFFFF;
      var Block := Int64(LongAt(Data, Start + 4));
      var Partition := if Style = 0 then APartition else Integer(WordAt(Data, Start + 8));
      Inc(Start, Step);
      if Size = 0 then
        Break;
      if Kind = 3 then
      begin
        { the list goes on elsewhere }
        Inc(Lists);
        Data := ReadDescriptor(Place(Partition, Block), FBlockSize);
        if (Data = nil) or (TagOf(Data, 0) <> TagExtents) or (Lists > 1 shl 16) then
          raise Damaged;
        Start := 24;
        Stop := Min(24 + Int64(LongAt(Data, 20)), Length(Data));
        Continue;
      end;
      Size := Min(Size, Left);
      Dec(Left, Size);
      if Kind = 0 then
        AddRange(Found, Partition, Block, Size)
      else
      begin
        var Empty: TUdfExtent;
        Empty.Position := -1;
        Empty.Size := Size;
        Found.Add(Empty);
      end;
    end;
    if Left > 0 then
      raise Damaged;
    Result.Extents := Found.ToArray;
  finally
    Found.Free;
  end;
end;

function TUdfArchive.ReadAll(const AExtents: TUdfExtents; ASize: Int64): TBytes;
begin
  if (ASize > FolderMax) or (ASize > FStream.Size) then
    raise Damaged;
  Result := nil;
  SetLength(Result, ASize);
  var Filled: Int64 := 0;
  for var Extent in AExtents do
  begin
    if (Extent.Position >= 0) and (Extent.Size > 0) then
    begin
      var Part := ReadAt(Extent.Position, Extent.Size);
      if Length(Part) < Extent.Size then
        raise Damaged;
      Move(Part[0], Result[Filled], Length(Part));
    end;
    Inc(Filled, Extent.Size);
  end;
end;

{ of descriptors that are there more than once the one with the highest number counts }
procedure TUdfArchive.ReadSequence(AStart, ASize: Int64; var AVolume: TBytes; APartitions: TDictionary<Integer, TBytes>);
begin
  var Sector := AStart;
  var Stop := AStart + ASize div SectorSize;
  for var Count := 1 to 4096 do
  begin
    if Sector >= Stop then
      Break;
    var Data := ReadDescriptor(Sector * SectorSize, SectorSize);
    Inc(Sector);
    if Data = nil then
      Break;
    case TagOf(Data, 0) of
      TagEnd:
        Break;
      TagPointer:
        begin
          Sector := LongAt(Data, 24);
          Stop := Sector + LongAt(Data, 20) div SectorSize;
        end;
      TagVolume:
        if (AVolume = nil) or (LongAt(Data, 16) >= LongAt(AVolume, 16)) then
          AVolume := Data;
      TagPartition:
        begin
          var Known: TBytes;
          if not APartitions.TryGetValue(WordAt(Data, 22), Known) or (LongAt(Data, 16) >= LongAt(Known, 16)) then
            APartitions.AddOrSetValue(WordAt(Data, 22), Data);
        end;
    end;
  end;
end;

procedure TUdfArchive.ReadPartitions(const AVolume: TBytes; APartitions: TDictionary<Integer, TBytes>);
begin
  var Count := Integer(LongAt(AVolume, 268));
  if (Count < 1) or (Count > 64) then
    raise Damaged;
  SetLength(FPartitions, Count);
  var Maps: TArray<Integer>;
  SetLength(Maps, Count);
  var Start := 440;
  for var I := 0 to Count - 1 do
  begin
    Maps[I] := Start;
    WordAt(AVolume, Start);
    var Named := AVolume[Start] = 2;
    var Data: TBytes;
    if not APartitions.TryGetValue(WordAt(AVolume, Start + (if Named then 38 else 4)), Data) then
      raise Damaged;
    FPartitions[I].Start := Int64(LongAt(Data, 188)) * SectorSize;
    if AVolume[Start + 1] = 0 then
      raise Damaged;
    Inc(Start, AVolume[Start + 1]);
  end;

  { those that are in a file of another one need that one first }
  for var I := 0 to Count - 1 do
  begin
    Start := Maps[I];
    if AVolume[Start] <> 2 then
      Continue;
    LongAt(AVolume, Start + 60);
    var Name := '';
    for var Letter := Start + 5 to Start + 27 do
      if AVolume[Letter] <> 0 then
        Name := Name + Char(AVolume[Letter]);
    if Name = '*UDF Metadata Partition' then
    begin
      var Base := -1;
      for var Other := 0 to Count - 1 do
        if (AVolume[Maps[Other]] = 1) and (WordAt(AVolume, Maps[Other] + 4) = WordAt(AVolume, Start + 38)) then
          Base := Other;
      if Base < 0 then
        raise Damaged;
      var Table: TEntry;
      try
        Table := ReadEntry(Base, LongAt(AVolume, Start + 40));
      except
        on EArchiveProblem do
          { there is a second one for this }
          Table := ReadEntry(Base, LongAt(AVolume, Start + 44));
      end;
      FPartitions[I].FileExtents := Table.Extents;
      FPartitions[I].InFile := True;
    end
    else
      { written in packets, with a table of blocks that are elsewhere }
      raise EArchiveProblem.Create(Tr('CD-R, CD-RW 에 여러 번 나누어 기록한 UDF 는 지원하지 않습니다.'));
  end;
end;

procedure TUdfArchive.ReadVolume(out APartition: Integer; out ABlock: Int64);
begin
  var Sectors := FStream.Size div SectorSize;
  var Anchor: TBytes := nil;
  for var Sector in TArray<Int64>.Create(256, Sectors - 1, Sectors - 257) do
  begin
    Anchor := ReadDescriptor(Sector * SectorSize, SectorSize);
    if (Anchor <> nil) and (TagOf(Anchor, 0) = TagAnchor) then
      Break;
    Anchor := nil;
  end;
  if Anchor = nil then
    raise Damaged;

  var Partitions := TDictionary<Integer, TBytes>.Create;
  try
    var Volume: TBytes := nil;
    ReadSequence(LongAt(Anchor, 20), LongAt(Anchor, 16), Volume, Partitions);
    if (Volume = nil) or (Partitions.Count = 0) then
      ReadSequence(LongAt(Anchor, 28), LongAt(Anchor, 24), Volume, Partitions);
    if Volume = nil then
      raise Damaged;
    if LongAt(Volume, 212) <> SectorSize then
      raise EArchiveProblem.Create(Tr('지원하지 않는 UDF 블록 크기입니다.'));
    FRevision := WordAt(Volume, 240);
    ReadPartitions(Volume, Partitions);
    ABlock := LongAt(Volume, 252);
    APartition := WordAt(Volume, 256);
  finally
    Partitions.Free;
  end;
end;

procedure TUdfArchive.ReadFolder(const AFolder: TFolder; ABelow: TQueue<TFolder>; ASeen: TDictionary<Int64, Boolean>;
  AState: TJobState);
const
  IsFolder = 2;
  IsDeleted = 4;
  IsParent = 8;
begin
  var Data := ReadAll(AFolder.Extents, AFolder.Size);
  var Start := 0;
  while Start + 38 <= Length(Data) do
  begin
    AState.Check;
    if TagOf(Data, Start) <> TagName then
      raise Damaged;
    var Flags := Data[Start + 18];
    var NameSize := Integer(Data[Start + 19]);
    var Block := Int64(LongAt(Data, Start + 24));
    var Partition := Integer(WordAt(Data, Start + 28));
    var NameStart := Start + 38 + WordAt(Data, Start + 36);
    { the next begins at a multiple of 4 }
    Start := (NameStart + NameSize + 3) and not 3;
    if Flags and (IsDeleted or IsParent) <> 0 then
      Continue;

    var Name := NameAt(Data, NameStart, NameSize);
    var Path := (if AFolder.Path = '' then '' else AFolder.Path + '/') + Name;
    var Entry: TEntry;
    try
      if Name = '' then
        raise Damaged;
      Entry := ReadEntry(Partition, Block);
    except
      on Problem: EArchiveProblem do
      begin
        AState.AddProblem(Path + ': ' + Problem.Message);
        Continue;
      end;
    end;
    var Item := TUdfItem.Create;
    FItems.Add(Item);
    Item.Position := FItems.Count - 1;
    Item.SetPath(Path);
    Item.Modified := Entry.Modified;
    Item.Method := 'Store';
    if (Entry.Kind = KindFolder) or (Flags and IsFolder <> 0) then
    begin
      Item.Kind := ikFolder;
      { a folder that is in itself would never end }
      if ASeen.TryAdd(Int64(Partition) shl 32 or Block, True) then
      begin
        var Below: TFolder;
        Below.Path := Item.GivenPath;
        Below.Extents := Entry.Extents;
        Below.Size := Entry.Size;
        ABelow.Enqueue(Below);
      end;
      Continue;
    end;
    Item.Kind := if Entry.Kind = KindLink then ikLink else ikFile;
    Item.Size := Entry.Size;
    Item.PackedSize := Entry.Size;
    Item.Extents := Entry.Extents;
  end;
end;

procedure TUdfArchive.ReadItems(AState: TJobState);
begin
  ReadVolume(var Partition, var Block);
  var FileSet := ReadDescriptor(Place(Partition, Block), FBlockSize);
  if (FileSet = nil) or (TagOf(FileSet, 0) <> TagFileSet) then
    raise Damaged;
  Block := LongAt(FileSet, 404);
  Partition := WordAt(FileSet, 408);
  var Root := ReadEntry(Partition, Block);

  var Below := TQueue<TFolder>.Create;
  var Seen := TDictionary<Int64, Boolean>.Create;
  try
    Seen.Add(Int64(Partition) shl 32 or Block, True);
    var Folder := Default(TFolder);
    Folder.Extents := Root.Extents;
    Folder.Size := Root.Size;
    Below.Enqueue(Folder);
    while Below.Count > 0 do
    begin
      Folder := Below.Dequeue;
      try
        ReadFolder(Folder, Below, Seen, AState);
      except
        on EJobCancelled do
          raise;
        on Problem: Exception do
        begin
          if Folder.Path = '' then
            raise;
          AState.AddProblem(Folder.Path + ': ' + Problem.Message);
        end;
      end;
    end;
  finally
    Seen.Free;
    Below.Free;
  end;
end;

procedure TUdfArchive.ExtractFrom(ASource: TStream; AItem: TUdfItem; ASink: TExtractSink; AState: TJobState);
begin
  AState.Check;
  AState.Current := AItem.Path;
  if AItem.Kind = ikLink then
    AState.AddProblem(AItem.Path + Tr(': 링크는 풀지 않습니다.'));
  var Target: TStream := if AItem.Kind = ikLink then nil else ASink.Open(AItem);
  if Target = nil then
  begin
    AState.Advance(AItem.Size);
    Exit;
  end;
  var Complete := False;
  try
    var Buffer: TBytes;
    SetLength(Buffer, Max(Min(AItem.Size, 1 shl 20), 1));
    for var Extent in AItem.Extents do
    begin
      if (Extent.Position >= 0) and (Extent.Position + Extent.Size > ASource.Size) then
        raise EArchiveProblem.Create(Tr('파일이 잘렸습니다. 뒷부분이 없습니다.'));
      if Extent.Position < 0 then
        FillChar(Buffer[0], Length(Buffer), 0)
      else
        ASource.Position := Extent.Position;
      var Left := Extent.Size;
      while Left > 0 do
      begin
        AState.Check;
        var Count := Integer(Min(Left, Length(Buffer)));
        if Extent.Position >= 0 then
          ASource.ReadBuffer(Buffer[0], Count);
        Target.WriteBuffer(Buffer[0], Count);
        Dec(Left, Count);
        AState.Advance(Count);
      end;
    end;
    Complete := True;
  finally
    ASink.Close(AItem, Target, Complete);
  end;
end;

procedure TUdfArchive.Extract(const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState);
begin
  var Wanted := if AItems = nil then FItems.ToArray else AItems;
  var Total: Int64 := 0;
  for var Item in Wanted do
    Inc(Total, Item.Size);
  AState.Start(Total, Length(Wanted));
  ForEachItem(FFileName, Wanted, 8, AState,
    procedure(ASource: TVolumeReader; AItem: TArchiveItem)
    begin
      ExtractFrom(ASource, TUdfItem(AItem), ASink, AState);
    end);
end;

end.
