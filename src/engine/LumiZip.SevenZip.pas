unit LumiZip.SevenZip;

{ Writes .7z on every core. The files go one after another into folders (in 7z that is a run of data that is packed as
  one), each an LZMA2 stream made of blocks that are packed side by side (System.Compress.StreamPacker), or as they are
  at level 0. With a password each folder is encrypted, and the list of files too: their names cannot be seen. The list
  of files is at the end, and the first 32 bytes, which say where it is, are written last.
  Reading is libarchive's work (LumiZip.Native). }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.Generics.Collections,
  System.Compress.Lzma2,
  System.Compress.ReadAhead,
  System.Compress.StreamPacker,
  LumiZip.Types,
  LumiZip.Volumes,
  LumiZip.Crypto,
  LumiZip.SevenZipHeader,
  LumiZip.Zip;
{$ENDREGION}

type
  { the times are those of Windows: 100 ns since 1601, UTC }
  TStoredTime = (stCreated, stAccessed, stModified);

  TStoredItem = record
    Path: string;
    Folder: Boolean;
    Size: Int64;
    { its data is in a folder; else there is none }
    HasData: Boolean;
    HasCrc: Boolean;
    Crc: Cardinal;
    HasTime: array[TStoredTime] of Boolean;
    Times: array[TStoredTime] of Int64;
    HasAttributes: Boolean;
    Attributes: Cardinal;
  end;

  { files with something in them that are packed as one }
  TFolderInfo = record
    FileCount: Integer;
    Size: Int64;
    { taken over from another archive as it was packed there }
    Given: TPackedFolder;
    GivenSizes: TArray<Int64>;
  end;

  TSevenZipWriter = class
  public
    const
      { about what one file takes in the header, which is packed too }
      ItemShare = 128;
  private
    FOutput: TVolumeWriter;
    FState: TJobState;
    { nil: stored }
    FPacker: TStreamPacker;
    { nil: no password }
    FLocker: TRunLocker;
    FLocksNames: Boolean;
    { those with Given; they are before the others }
    FGivenCount: Integer;
    FPlan: TLzma2Plan;
    FItems: TList<TStoredItem>;
    FFolders: TList<TFolderInfo>;
    { the one that is being filled }
    FCurrent: TFolderInfo;
    FFolderLimit: Int64;
    FStart: Int64;
    FBuffer: TBytes;
    procedure PutStream(AInput: TFileStream; const APath: string; var AItem: TStoredItem);
    procedure CloseFolder;
    procedure WriteBytes(const AData: TBytes);
    { of a folder, or of the header behind the last one: the size before it is encrypted, and as it is in the file }
    function PackedSize(AIndex: Integer; AUnpacked: Int64): Int64;
    function StoredSize(AIndex: Integer; AUnpacked: Int64): Int64;
    function IsLocked(AIndex: Integer): Boolean;
    procedure AddTimes(AHeader: THeaderStream; AKind: TStoredTime; AId: Byte);
    { one bit for each item, or one byte for all }
    procedure AddKnown(AHeader: THeaderStream; const AKnown: TArray<Boolean>);
    procedure AddCoders(AHeader: THeaderStream; AIndex: Integer);
    procedure AddCoderSizes(AHeader: THeaderStream; AIndex: Integer; AUnpacked: Int64);
    procedure AddStreams(AHeader: THeaderStream);
    procedure AddFiles(AHeader: THeaderStream);
    procedure WriteStart(AHeaderPlace, AHeaderSize: Int64; AHeaderCrc: Cardinal);
  public
    { ATotal: about how much will be packed, with ItemShare for each file }
    constructor Create(AOutput: TVolumeWriter; ALevel, AThreads: Integer; const APassword: string;
      ATotal: Int64; AState: TJobState);
    destructor Destroy; override;
    { AContent: the opened file; nothing for a folder. False: it could not be read, and is not in the archive }
    function Add(const ASource: TSourceEntry; const AContent: TReadFile): Boolean;
    { the same in pieces: AItem starts without a size, Put for each piece, then Close }
    procedure Put(const AData; ACount: Integer; var AItem: TStoredItem);
    procedure Close(const AItem: TStoredItem);
    { before all others: AFolder as it lies at APlace of ASource, in streams of ASizes, with the files in it. The items
      without data go in through Close }
    procedure AddGiven(const AFolder: TPackedFolder; const ASizes: TArray<Int64>; ASource: TStream; APlace: Int64;
      const AItems: TArray<TStoredItem>);
    procedure Finish;
    { with a password: the names cannot be read without it either. True, unless it is changed }
    property LocksNames: Boolean read FLocksNames write FLocksNames;
  end;

{ needs HasLzma2 (System.Compress.Codec), for any level but 0 }
procedure WriteSevenZip(AOutput: TVolumeWriter; ALevel, AThreads: Integer; const APassword: string;
  const ASources: TSourceEntries; AState: TJobState);

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.Compress.Codec;
{$ENDREGION}

const
  StartSize = 32;
  AttributeFolder = $10;

{ TSevenZipWriter }

constructor TSevenZipWriter.Create(AOutput: TVolumeWriter; ALevel, AThreads: Integer; const APassword: string;
  ATotal: Int64; AState: TJobState);
const
  { taking one file out means unpacking what is before it in its folder. 7-Zip has the same limit }
  FolderFactor = 128;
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
  FLocksNames := True;
  if APassword <> '' then
    FLocker := TRunLocker.Create(APassword);
  if ALevel = 0 then
    Exit;

  FPlan := TLzma2Plan.Make(ALevel, AThreads, ATotal);
  FFolderLimit := EnsureRange(Int64(FPlan.DictionarySize) * FolderFactor, Int64(1) shl 27, Int64(1) shl 32);
  FPacker := TStreamPacker.CreateLzma2(AOutput.AsOutput, FPlan, True, AState.Advance);
  if FLocker <> nil then
    FPacker.Filter := function(AData: Pointer; ACount: Integer; ALast: Boolean): TBytes
      begin
        Result := FLocker.Encrypt(AData^, ACount);
        if ALast then
          Result := Result + FLocker.EndRun;
      end;
end;

destructor TSevenZipWriter.Destroy;
begin
  FPacker.Free;
  FLocker.Free;
  FFolders.Free;
  FItems.Free;
  inherited;
end;

procedure TSevenZipWriter.WriteBytes(const AData: TBytes);
begin
  if AData <> nil then
    FOutput.Write(AData[0], Length(AData));
end;

procedure TSevenZipWriter.Put(const AData; ACount: Integer; var AItem: TStoredItem);
begin
  if ACount = 0 then
    Exit;
  AItem.Crc := UpdateCrc(AItem.Crc, @AData, ACount);
  AItem.HasCrc := True;
  AItem.HasData := True;
  Inc(AItem.Size, ACount);
  if FPacker = nil then
  begin
    if FLocker = nil then
      FOutput.Write(AData, ACount)
    else
      WriteBytes(FLocker.Encrypt(AData, ACount));
    FState.Advance(ACount);
    Exit;
  end;
  FPacker.Write(AData, ACount);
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
      FState.AddProblem(APath + Tr(': 압축하는 동안 파일이 작아졌습니다.'));
      Break;
    end;
    Put(FBuffer[0], Count, AItem);
    Dec(Left, Count);
  end;
end;

function TSevenZipWriter.Add(const ASource: TSourceEntry; const AContent: TReadFile): Boolean;
begin
  var Item := Default(TStoredItem);
  Item.Path := ASource.ItemPath;
  Item.Folder := ASource.Folder;
  Item.HasTime[stModified] := True;
  Item.Times[stModified] := ASource.FileTime;
  Item.HasAttributes := True;
  Item.Attributes := ASource.Attributes and not AttributeFolder or (if ASource.Folder then AttributeFolder else 0);
  if AContent.Stream <> nil then
    try
      PutStream(AContent.Stream, ASource.FullPath, Item);
    except
      on Problem: ECompressReadError do
      begin
        { the start of the file is behind the others already. It can be left out as long as it is not packed }
        if (Item.Size > 0) and ((FPacker = nil) or not FPacker.Undo(Item.Size)) then
          raise EArchiveProblem.Create(ASource.FullPath + ': ' + Problem.Message);
        FState.AddProblem(ASource.FullPath + ': ' + Problem.Message);
        Exit(False);
      end;
    end
  else if AContent.Data <> nil then
    Put(AContent.Data[0], Length(AContent.Data), Item);
  Close(Item);
  Result := True;
end;

procedure TSevenZipWriter.Close(const AItem: TStoredItem);
begin
  FItems.Add(AItem);
  if not AItem.HasData then
    Exit;
  Inc(FCurrent.FileCount);
  Inc(FCurrent.Size, AItem.Size);
  if FCurrent.Size >= FFolderLimit then
    CloseFolder;
end;

procedure TSevenZipWriter.AddGiven(const AFolder: TPackedFolder; const ASizes: TArray<Int64>; ASource: TStream;
  APlace: Int64; const AItems: TArray<TStoredItem>);
begin
  Assert((FCurrent.FileCount = 0) and (FFolders.Count = FGivenCount));
  var Folder := Default(TFolderInfo);
  Folder.Given := AFolder;
  Folder.GivenSizes := ASizes;
  for var Item in AItems do
  begin
    FItems.Add(Item);
    Inc(Folder.FileCount);
    Inc(Folder.Size, Item.Size);
  end;
  FFolders.Add(Folder);
  Inc(FGivenCount);

  ASource.Position := APlace;
  for var Size in ASizes do
  begin
    var Left := Size;
    while Left > 0 do
    begin
      FState.Check;
      var Count := ASource.Read(FBuffer[0], Min(Left, Int64(Length(FBuffer))));
      if Count <= 0 then
        raise EArchiveProblem.Create(Tr('파일이 손상되었습니다.'));
      FOutput.Write(FBuffer[0], Count);
      Dec(Left, Count);
      FState.Advance(Count);
    end;
  end;
end;

procedure TSevenZipWriter.CloseFolder;
begin
  if FCurrent.FileCount = 0 then
    Exit;
  FFolders.Add(FCurrent);
  FCurrent := Default(TFolderInfo);
  if FPacker <> nil then
    FPacker.EndPart
  else if FLocker <> nil then
    WriteBytes(FLocker.EndRun);
end;

function TSevenZipWriter.PackedSize(AIndex: Integer; AUnpacked: Int64): Int64;
begin
  Result := if FPacker <> nil then FPacker.PartSizes[AIndex - FGivenCount] else AUnpacked;
end;

function TSevenZipWriter.IsLocked(AIndex: Integer): Boolean;
begin
  Result := (FLocker <> nil) and (FLocksNames or (AIndex < FFolders.Count));
end;

function TSevenZipWriter.StoredSize(AIndex: Integer; AUnpacked: Int64): Int64;
begin
  Result := PackedSize(AIndex, AUnpacked);
  if IsLocked(AIndex) then
    Result := TRunLocker.PaddedSize(Result);
end;

{ how many there are, then of each: its size of properties, id and properties; last, what is bound to what }
procedure TSevenZipWriter.AddCoders(AHeader: THeaderStream; AIndex: Integer);
const
  MethodAes: array[0..3] of Byte = ($06, $F1, $07, $01);
  HasVector = $40;
  WithProperties = $20;
  MethodCopy = $00;
  MethodLzma2 = $21;
begin
  if (AIndex < FFolders.Count) and (FFolders[AIndex].GivenSizes <> nil) then
  begin
    FFolders[AIndex].Given.Write(AHeader);
    Exit;
  end;
  var Locked := IsLocked(AIndex);
  AHeader.AddNumber(if Locked and (FPacker <> nil) then 2 else 1);
  if Locked then
  begin
    var Vector := FLocker.Vectors[AIndex - FGivenCount];
    AHeader.AddByte(Length(MethodAes) or WithProperties);
    AHeader.WriteBuffer(MethodAes, SizeOf(MethodAes));
    AHeader.AddNumber(2 + Length(Vector));
    AHeader.AddByte(TRunLocker.Power or HasVector);
    { no salt; one less than the size of the vector }
    AHeader.AddByte(Length(Vector) - 1);
    AHeader.WriteBuffer(Vector[0], Length(Vector));
    if FPacker = nil then
      Exit;
  end;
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
  if not Locked then
    Exit;
  { LZMA2, the second, reads what AES, the first, gives }
  AHeader.AddNumber(1);
  AHeader.AddNumber(0);
end;

procedure TSevenZipWriter.AddCoderSizes(AHeader: THeaderStream; AIndex: Integer; AUnpacked: Int64);
begin
  if (AIndex < FFolders.Count) and (FFolders[AIndex].GivenSizes <> nil) then
  begin
    for var Size in FFolders[AIndex].Given.Sizes do
      AHeader.AddNumber(Size);
    Exit;
  end;
  if IsLocked(AIndex) and (FPacker <> nil) then
    AHeader.AddNumber(PackedSize(AIndex, AUnpacked));
  AHeader.AddNumber(AUnpacked);
end;

procedure TSevenZipWriter.AddStreams(AHeader: THeaderStream);
begin
  AHeader.AddByte(IdPackInfo);
  AHeader.AddNumber(0);
  var StreamCount := 0;
  for var Folder in FFolders do
    Inc(StreamCount, Max(Length(Folder.GivenSizes), 1));
  AHeader.AddNumber(StreamCount);
  AHeader.AddByte(IdSize);
  for var I := 0 to FFolders.Count - 1 do
    if FFolders[I].GivenSizes = nil then
      AHeader.AddNumber(StoredSize(I, FFolders[I].Size))
    else
      for var Size in FFolders[I].GivenSizes do
        AHeader.AddNumber(Size);
  AHeader.AddByte(IdEnd);

  AHeader.AddByte(IdUnpackInfo);
  AHeader.AddByte(IdFolder);
  AHeader.AddNumber(FFolders.Count);
  { not in another stream }
  AHeader.AddByte(0);
  for var I := 0 to FFolders.Count - 1 do
    AddCoders(AHeader, I);
  AHeader.AddByte(IdCodersUnpackSize);
  for var I := 0 to FFolders.Count - 1 do
    AddCoderSizes(AHeader, I, FFolders[I].Size);
  AHeader.AddByte(IdEnd);

  AHeader.AddByte(IdSubStreamsInfo);
  AHeader.AddByte(IdUnpackStreamCount);
  for var Folder in FFolders do
    AHeader.AddNumber(Folder.FileCount);
  AHeader.AddByte(IdSize);
  { the size of the last one of a folder is what is left }
  var FolderIndex := 0;
  var Place := 0;
  var Known: TArray<Boolean> := nil;
  SetLength(Known, FItems.Count);
  var Count := 0;
  for var Item in FItems do
    if Item.HasData then
    begin
      Known[Count] := Item.HasCrc;
      Inc(Count);
      Inc(Place);
      if Place < FFolders[FolderIndex].FileCount then
        AHeader.AddNumber(Item.Size)
      else
      begin
        Inc(FolderIndex);
        Place := 0;
      end;
    end;
  SetLength(Known, Count);
  AHeader.AddByte(IdCrc);
  AddKnown(AHeader, Known);
  for var Item in FItems do
    if Item.HasData and Item.HasCrc then
      AHeader.AddCrc(Item.Crc);
  AHeader.AddByte(IdEnd);
  AHeader.AddByte(IdEnd);
end;

procedure TSevenZipWriter.AddKnown(AHeader: THeaderStream; const AKnown: TArray<Boolean>);
begin
  var All := TArray.IndexOf<Boolean>(AKnown, False) < 0;
  AHeader.AddByte(Ord(All));
  if not All then
    AHeader.AddBits(AKnown);
end;

{ nothing at all when no item has one }
procedure TSevenZipWriter.AddTimes(AHeader: THeaderStream; AKind: TStoredTime; AId: Byte);
begin
  var Known: TArray<Boolean> := nil;
  SetLength(Known, FItems.Count);
  var Count := 0;
  for var I := 0 to FItems.Count - 1 do
  begin
    Known[I] := FItems[I].HasTime[AKind];
    Inc(Count, Ord(Known[I]));
  end;
  if Count = 0 then
    Exit;
  AHeader.AddByte(AId);
  AHeader.AddNumber(Int64(Count) * SizeOf(Int64) + 2 + (if Count < FItems.Count then (FItems.Count + 7) div 8 else 0));
  AddKnown(AHeader, Known);
  { not in another stream }
  AHeader.AddByte(0);
  for var Item in FItems do
    if Item.HasTime[AKind] then
      AHeader.WriteBuffer(Item.Times[AKind], SizeOf(Int64));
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
    Empty[I] := not Item.HasData;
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

  AddTimes(AHeader, stCreated, IdCreated);
  AddTimes(AHeader, stAccessed, IdAccessed);
  AddTimes(AHeader, stModified, IdModified);

  { libarchive cannot read a list in which only some have them: the others have 0 }
  var AnyAttributes := False;
  for var Item in FItems do
    AnyAttributes := AnyAttributes or Item.HasAttributes;
  if AnyAttributes then
  begin
    AHeader.AddByte(IdAttributes);
    AHeader.AddNumber(Int64(FItems.Count) * SizeOf(Cardinal) + 2);
    AHeader.AddByte(1);
    AHeader.AddByte(0);
    for var Item in FItems do
      AHeader.WriteBuffer(Item.Attributes, SizeOf(Item.Attributes));
  end;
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
  begin
    FPacker.Finish;
    if not FLocksNames then
      FPacker.Filter := nil;
  end;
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
    if (FPacker = nil) and not IsLocked(FFolders.Count) then
    begin
      FOutput.Write(Header.Memory^, Size);
      WriteStart(Place, Size, Crc);
      Exit;
    end;

    { the header is packed and encrypted like a folder, and a small one says how }
    if FPacker = nil then
    begin
      WriteBytes(FLocker.Encrypt(Header.Memory^, Size));
      WriteBytes(FLocker.EndRun);
    end
    else
    begin
      FPacker.Write(Header.Memory^, Size);
      FPacker.EndPart;
      FPacker.Finish;
    end;
    Header.Clear;
    Header.AddByte(IdEncodedHeader);
    Header.AddByte(IdPackInfo);
    Header.AddNumber(Place);
    Header.AddNumber(1);
    Header.AddByte(IdSize);
    Header.AddNumber(StoredSize(FFolders.Count, Size));
    Header.AddByte(IdEnd);
    Header.AddByte(IdUnpackInfo);
    Header.AddByte(IdFolder);
    Header.AddNumber(1);
    Header.AddByte(0);
    AddCoders(Header, FFolders.Count);
    Header.AddByte(IdCodersUnpackSize);
    AddCoderSizes(Header, FFolders.Count, Size);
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

procedure WriteSevenZip(AOutput: TVolumeWriter; ALevel, AThreads: Integer; const APassword: string;
  const ASources: TSourceEntries; AState: TJobState);
begin
  var Total: Int64 := 0;
  for var Source in ASources do
    Inc(Total, Source.Size + TSevenZipWriter.ItemShare);
  var Files := TReadAhead.Create(FilePaths(ASources));
  var Writer: TSevenZipWriter := nil;
  try
    Writer := TSevenZipWriter.Create(AOutput, ALevel, AThreads, APassword, Total, AState);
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
    AState.Current := Tr('압축 파일을 마무리하고 있습니다.');
    Writer.Finish;
  finally
    Writer.Free;
    Files.Free;
  end;
end;

end.
