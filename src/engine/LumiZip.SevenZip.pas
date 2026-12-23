unit LumiZip.SevenZip;

{ Writes .7z on every core. The files go one after another into folders (in 7z that is a run of data that is packed as
  one), each an LZMA2 stream made of blocks that are packed side by side (LumiZip.StreamPacker), or as they are at
  level 0. The list of files is at the end, and the first 32 bytes, which say where it is, are written last.
  Reading is libarchive's work (LumiZip.Native). }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.Generics.Collections,
  LumiZip.Types,
  LumiZip.Volumes,
  LumiZip.Zip;
{$ENDREGION}

const
  { what the header is made of (7zFormat.txt of the LZMA SDK) }
  IdEnd = $00;
  IdHeader = $01;
  IdArchiveProperties = $02;
  IdMainStreamsInfo = $04;
  IdFilesInfo = $05;
  IdPackInfo = $06;
  IdUnpackInfo = $07;
  IdSubStreamsInfo = $08;
  IdSize = $09;
  IdCrc = $0A;
  IdFolder = $0B;
  IdCodersUnpackSize = $0C;
  IdUnpackStreamCount = $0D;
  IdEmptyStream = $0E;
  IdEmptyFile = $0F;
  IdNames = $11;
  IdModified = $14;
  IdAttributes = $15;
  IdEncodedHeader = $17;

type
  THeaderStream = class(TMemoryStream)
  public
    procedure AddByte(AValue: Byte);
    procedure AddNumber(AValue: Int64);
    { one bit for each, the highest first }
    procedure AddBits(const ABits: TArray<Boolean>);
    procedure AddCrc(AValue: Cardinal);
  end;

{ needs HasLzma2 (LumiZip.Codec), for any level but 0 }
procedure WriteSevenZip(AOutput: TVolumeWriter; ALevel, AThreads: Integer; const ASources: TSourceEntries;
  AState: TJobState);

implementation

{$REGION 'uses'}
uses
  System.Math,
  LumiZip.Codec,
  LumiZip.Lzma2,
  LumiZip.ReadAhead,
  LumiZip.StreamPacker;
{$ENDREGION}

const
  StartSize = 32;
  AttributeFolder = $10;

type
  TStoredItem = record
    Path: string;
    Folder: Boolean;
    Size: Int64;
    Crc: Cardinal;
    FileTime: Int64;
    Attributes: Cardinal;
  end;

  { files with something in them that are packed as one }
  TFolderInfo = record
    FileCount: Integer;
    Size: Int64;
  end;

  TSevenZipWriter = class
  private
    FOutput: TVolumeWriter;
    FState: TJobState;
    { nil: stored }
    FPacker: TStreamPacker;
    FPlan: TLzma2Plan;
    FItems: TList<TStoredItem>;
    FFolders: TList<TFolderInfo>;
    { the one that is being filled }
    FCurrent: TFolderInfo;
    FFolderLimit: Int64;
    FStart: Int64;
    FBuffer: TBytes;
    procedure Put(const AData: TBytes; ACount: Integer; var AItem: TStoredItem);
    procedure PutStream(AInput: TFileStream; const APath: string; var AItem: TStoredItem);
    procedure CloseFolder;
    procedure AddCoder(AHeader: THeaderStream);
    procedure AddStreams(AHeader: THeaderStream);
    procedure AddFiles(AHeader: THeaderStream);
    procedure WriteStart(AHeaderPlace, AHeaderSize: Int64; AHeaderCrc: Cardinal);
  public
    constructor Create(AOutput: TVolumeWriter; ALevel, AThreads: Integer; const ASources: TSourceEntries;
      AState: TJobState);
    destructor Destroy; override;
    { AContent: the opened file; nothing for a folder }
    procedure Add(const ASource: TSourceEntry; const AContent: TReadFile);
    procedure Finish;
  end;

{ THeaderStream }

procedure THeaderStream.AddByte(AValue: Byte);
begin
  WriteBuffer(AValue, 1);
end;

{ the high bits of the first byte tell how many bytes follow, its low bits are the highest of the number }
procedure THeaderStream.AddNumber(AValue: Int64);
begin
  var First := 0;
  var Mask := $80;
  var Following := 0;
  while (Following < 8) and (AValue shr (7 * (Following + 1)) <> 0) do
  begin
    First := First or Mask;
    Mask := Mask shr 1;
    Inc(Following);
  end;
  if Following < 8 then
    First := First or Integer(AValue shr (8 * Following));
  AddByte(First);
  if Following > 0 then
    WriteBuffer(AValue, Following);
end;

procedure THeaderStream.AddBits(const ABits: TArray<Boolean>);
begin
  var Data: TBytes := nil;
  SetLength(Data, (Length(ABits) + 7) div 8);
  for var I := 0 to High(ABits) do
    if ABits[I] then
      Data[I div 8] := Data[I div 8] or ($80 shr (I mod 8));
  if Data <> nil then
    WriteBuffer(Data[0], Length(Data));
end;

procedure THeaderStream.AddCrc(AValue: Cardinal);
begin
  WriteBuffer(AValue, SizeOf(AValue));
end;

{ TSevenZipWriter }

constructor TSevenZipWriter.Create(AOutput: TVolumeWriter; ALevel, AThreads: Integer; const ASources: TSourceEntries;
  AState: TJobState);
const
  { taking one file out means unpacking what is before it in its folder. 7-Zip has the same limit }
  FolderFactor = 128;
  { about what one file takes in the header, which is packed too }
  HeaderShare = 128;
begin
  inherited Create;
  FOutput := AOutput;
  FState := AState;
  FItems := TList<TStoredItem>.Create;
  FFolders := TList<TFolderInfo>.Create;
  SetLength(FBuffer, 1 shl 18);
  FStart := AOutput.Position;
  FFolderLimit := Int64(1) shl 30;
  var Start: array[0..StartSize - 1] of Byte;
  FillChar(Start, SizeOf(Start), 0);
  FOutput.Write(Start, SizeOf(Start));
  if ALevel = 0 then
    Exit;

  var Total: Int64 := 0;
  for var Source in ASources do
    Inc(Total, Source.Size + HeaderShare);
  FPlan := TLzma2Plan.Make(ALevel, AThreads, Total);
  FFolderLimit := EnsureRange(Int64(FPlan.DictionarySize) * FolderFactor, Int64(1) shl 27, Int64(1) shl 32);
  FPacker := TStreamPacker.CreateLzma2(AOutput, FPlan, True, AState);
end;

destructor TSevenZipWriter.Destroy;
begin
  FPacker.Free;
  FFolders.Free;
  FItems.Free;
  inherited;
end;

procedure TSevenZipWriter.Put(const AData: TBytes; ACount: Integer; var AItem: TStoredItem);
begin
  if ACount = 0 then
    Exit;
  AItem.Crc := UpdateCrc(AItem.Crc, @AData[0], ACount);
  Inc(AItem.Size, ACount);
  if FPacker = nil then
  begin
    FOutput.Write(AData[0], ACount);
    FState.Advance(ACount);
    Exit;
  end;
  FPacker.Write(AData[0], ACount);
  FPacker.CountInput(ACount);
  FState.Check;
end;

procedure TSevenZipWriter.PutStream(AInput: TFileStream; const APath: string; var AItem: TStoredItem);
begin
  { what is added to the file meanwhile is left out }
  var Left := AInput.Size;
  while Left > 0 do
  begin
    var Count := ReadPart(AInput, FBuffer[0], Min(Left, Length(FBuffer)));
    if Count = 0 then
    begin
      { the size is written behind the data: what there was is a whole item }
      FState.AddProblem(APath + ': 압축하는 동안 파일이 작아졌습니다.');
      Break;
    end;
    Put(FBuffer, Count, AItem);
    Dec(Left, Count);
  end;
end;

procedure TSevenZipWriter.Add(const ASource: TSourceEntry; const AContent: TReadFile);
begin
  if FCurrent.Size >= FFolderLimit then
    CloseFolder;
  var Item := Default(TStoredItem);
  Item.Path := ASource.ItemPath;
  Item.Folder := ASource.Folder;
  Item.FileTime := ASource.FileTime;
  Item.Attributes := ASource.Attributes and not AttributeFolder or (if ASource.Folder then AttributeFolder else 0);
  if AContent.Stream = nil then
    Put(AContent.Data, Length(AContent.Data), Item)
  else
    try
      PutStream(AContent.Stream, ASource.FullPath, Item);
    except
      on Problem: EReadProblem do
      begin
        { the start of the file is behind the others already. It can be left out as long as it is not packed }
        if (Item.Size > 0) and ((FPacker = nil) or not FPacker.Undo(Item.Size)) then
          raise EArchiveProblem.Create(ASource.FullPath + ': ' + Problem.Message);
        FState.AddProblem(ASource.FullPath + ': ' + Problem.Message);
        Exit;
      end;
    end;
  FItems.Add(Item);
  if Item.Size = 0 then
    Exit;
  Inc(FCurrent.FileCount);
  Inc(FCurrent.Size, Item.Size);
end;

procedure TSevenZipWriter.CloseFolder;
begin
  if FCurrent.FileCount = 0 then
    Exit;
  FFolders.Add(FCurrent);
  FCurrent := Default(TFolderInfo);
  if FPacker <> nil then
    FPacker.EndPart;
end;

{ one coder: its size of properties, id and properties }
procedure TSevenZipWriter.AddCoder(AHeader: THeaderStream);
const
  WithProperties = $20;
  MethodCopy = $00;
  MethodLzma2 = $21;
begin
  AHeader.AddNumber(1);
  if FPacker = nil then
  begin
    AHeader.AddByte(1);
    AHeader.AddByte(MethodCopy);
    Exit;
  end;
  AHeader.AddByte(1 or WithProperties);
  AHeader.AddByte(MethodLzma2);
  AHeader.AddNumber(1);
  AHeader.AddByte(FPlan.DictionaryMark);
end;

procedure TSevenZipWriter.AddStreams(AHeader: THeaderStream);
begin
  AHeader.AddByte(IdPackInfo);
  AHeader.AddNumber(0);
  AHeader.AddNumber(FFolders.Count);
  AHeader.AddByte(IdSize);
  for var I := 0 to FFolders.Count - 1 do
    AHeader.AddNumber(if FPacker <> nil then FPacker.PartSizes[I] else FFolders[I].Size);
  AHeader.AddByte(IdEnd);

  AHeader.AddByte(IdUnpackInfo);
  AHeader.AddByte(IdFolder);
  AHeader.AddNumber(FFolders.Count);
  { not in another stream }
  AHeader.AddByte(0);
  for var I := 0 to FFolders.Count - 1 do
    AddCoder(AHeader);
  AHeader.AddByte(IdCodersUnpackSize);
  for var Folder in FFolders do
    AHeader.AddNumber(Folder.Size);
  AHeader.AddByte(IdEnd);

  AHeader.AddByte(IdSubStreamsInfo);
  AHeader.AddByte(IdUnpackStreamCount);
  for var Folder in FFolders do
    AHeader.AddNumber(Folder.FileCount);
  AHeader.AddByte(IdSize);
  { the size of the last one of a folder is what is left }
  var FolderIndex := 0;
  var Place := 0;
  for var Item in FItems do
    if Item.Size > 0 then
    begin
      Inc(Place);
      if Place < FFolders[FolderIndex].FileCount then
        AHeader.AddNumber(Item.Size)
      else
      begin
        Inc(FolderIndex);
        Place := 0;
      end;
    end;
  AHeader.AddByte(IdCrc);
  { all have one }
  AHeader.AddByte(1);
  for var Item in FItems do
    if Item.Size > 0 then
      AHeader.AddCrc(Item.Crc);
  AHeader.AddByte(IdEnd);
  AHeader.AddByte(IdEnd);
end;

procedure TSevenZipWriter.AddFiles(AHeader: THeaderStream);
begin
  AHeader.AddNumber(FItems.Count);
  var Empty: TArray<Boolean> := nil;
  var EmptyFile: TArray<Boolean> := nil;
  SetLength(Empty, FItems.Count);
  SetLength(EmptyFile, FItems.Count);
  var EmptyCount := 0;
  var HasEmptyFile := False;
  var NamesSize: Int64 := 0;
  for var I := 0 to FItems.Count - 1 do
  begin
    var Item := FItems[I];
    Inc(NamesSize, (Length(Item.Path) + 1) * SizeOf(Char));
    Empty[I] := Item.Size = 0;
    if not Empty[I] then
      Continue;
    { among the empty ones: which are files }
    EmptyFile[EmptyCount] := not Item.Folder;
    HasEmptyFile := HasEmptyFile or not Item.Folder;
    Inc(EmptyCount);
  end;
  SetLength(EmptyFile, EmptyCount);

  if EmptyCount > 0 then
  begin
    AHeader.AddByte(IdEmptyStream);
    AHeader.AddNumber((Length(Empty) + 7) div 8);
    AHeader.AddBits(Empty);
  end;
  if HasEmptyFile then
  begin
    AHeader.AddByte(IdEmptyFile);
    AHeader.AddNumber((EmptyCount + 7) div 8);
    AHeader.AddBits(EmptyFile);
  end;

  { each of these: its size, and whether the data is in another stream (no) }
  AHeader.AddByte(IdNames);
  AHeader.AddNumber(NamesSize + 1);
  AHeader.AddByte(0);
  for var Item in FItems do
    AHeader.WriteBuffer(PChar(Item.Path)^, (Length(Item.Path) + 1) * SizeOf(Char));

  AHeader.AddByte(IdModified);
  AHeader.AddNumber(Int64(FItems.Count) * SizeOf(Int64) + 2);
  { every item has one }
  AHeader.AddByte(1);
  AHeader.AddByte(0);
  for var Item in FItems do
    AHeader.WriteBuffer(Item.FileTime, SizeOf(Item.FileTime));

  AHeader.AddByte(IdAttributes);
  AHeader.AddNumber(Int64(FItems.Count) * SizeOf(Cardinal) + 2);
  AHeader.AddByte(1);
  AHeader.AddByte(0);
  for var Item in FItems do
    AHeader.WriteBuffer(Item.Attributes, SizeOf(Item.Attributes));
  AHeader.AddByte(IdEnd);
end;

procedure TSevenZipWriter.WriteStart(AHeaderPlace, AHeaderSize: Int64; AHeaderCrc: Cardinal);
const
  { with version 0.4 }
  Signature: array[0..7] of Byte = ($37, $7A, $BC, $AF, $27, $1C, 0, 4);
begin
  var Start: array[0..StartSize - 1] of Byte;
  Move(Signature, Start, SizeOf(Signature));
  PInt64(@Start[12])^ := AHeaderPlace;
  PInt64(@Start[20])^ := AHeaderSize;
  PCardinal(@Start[28])^ := AHeaderCrc;
  PCardinal(@Start[8])^ := UpdateCrc(0, @Start[12], 20);
  FOutput.Patch(FStart, Start, SizeOf(Start));
end;

procedure TSevenZipWriter.Finish;
begin
  CloseFolder;
  if FPacker <> nil then
    FPacker.Finish;
  if FItems.Count = 0 then
  begin
    WriteStart(0, 0, 0);
    Exit;
  end;

  var Header := THeaderStream.Create;
  try
    Header.AddByte(IdHeader);
    if FFolders.Count > 0 then
    begin
      Header.AddByte(IdMainStreamsInfo);
      AddStreams(Header);
    end;
    Header.AddByte(IdFilesInfo);
    AddFiles(Header);
    Header.AddByte(IdEnd);

    var Place := FOutput.Position - FStart - StartSize;
    var Size := Header.Size;
    var Crc := UpdateCrc(0, Header.Memory, Size);
    if FPacker = nil then
    begin
      FOutput.Write(Header.Memory^, Size);
      WriteStart(Place, Size, Crc);
      Exit;
    end;

    { the header is packed like a folder, and a small one says how }
    FPacker.Write(Header.Memory^, Size);
    FPacker.EndPart;
    FPacker.Finish;
    Header.Clear;
    Header.AddByte(IdEncodedHeader);
    Header.AddByte(IdPackInfo);
    Header.AddNumber(Place);
    Header.AddNumber(1);
    Header.AddByte(IdSize);
    Header.AddNumber(FPacker.PartSizes[FFolders.Count]);
    Header.AddByte(IdEnd);
    Header.AddByte(IdUnpackInfo);
    Header.AddByte(IdFolder);
    Header.AddNumber(1);
    Header.AddByte(0);
    AddCoder(Header);
    Header.AddByte(IdCodersUnpackSize);
    Header.AddNumber(Size);
    Header.AddByte(IdCrc);
    Header.AddByte(1);
    Header.AddCrc(Crc);
    Header.AddByte(IdEnd);
    Header.AddByte(IdEnd);
    Place := FOutput.Position - FStart - StartSize;
    FOutput.Write(Header.Memory^, Header.Size);
    WriteStart(Place, Header.Size, UpdateCrc(0, Header.Memory, Header.Size));
  finally
    Header.Free;
  end;
end;

procedure WriteSevenZip(AOutput: TVolumeWriter; ALevel, AThreads: Integer; const ASources: TSourceEntries;
  AState: TJobState);
begin
  var Files := TReadAhead.Create(FilePaths(ASources));
  var Writer: TSevenZipWriter := nil;
  try
    Writer := TSevenZipWriter.Create(AOutput, ALevel, AThreads, ASources, AState);
    for var Source in ASources do
    begin
      AState.Check;
      AState.Current := Source.FullPath;
      var Content := if Source.Folder then Default(TReadFile) else Files.Take;
      try
        if Content.Failure <> '' then
          AState.AddProblem(Source.FullPath + ': ' + Content.Failure)
        else
          Writer.Add(Source, Content);
      finally
        Content.Stream.Free;
      end;
      AState.ItemDone;
    end;
    AState.Current := '압축 파일을 마무리하고 있습니다.';
    Writer.Finish;
  finally
    Writer.Free;
    Files.Free;
  end;
end;

end.
