unit LumiZip.Locked7z;

{ 7z archives with a password, or packed in a way the library does not know (LumiZip.Locked) }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.Generics.Collections,
  LumiZip.Coders,
  LumiZip.Crypto,
  LumiZip.Volumes,
  LumiZip.SevenZipHeader,
  LumiZip.LockedParts,
  LumiZip.Locked;
{$ENDREGION}

type
  TPackedStreams = record
    PackPlace: Int64;
    PackSizes: TArray<Int64>;
    { the packed streams without their encryption }
    Data: TArray<TViewPart>;
    Folders: TArray<TPackedFolder>;
    { the checksums of the folders, as they are in the header }
    Sums: TBytes;
  end;

  TLockedSevenZip = class(TLockedArchive)
  private
    FFileSize: Int64;
    FVersion: TBytes;
    FStreams: TPackedStreams;
    { with their encryption, as the file has them }
    FOriginal: TPackedStreams;
    { nothing but folders and empty files }
    FNoStreams: Boolean;
    { the header behind the part that is written anew }
    FRest: TBytes;
    procedure ReadStreams(var AReader: TByteReader; out AStreams: TPackedStreams);
    function Unlock(var AFolder: TPackedFolder; const ASizes: TArray<Int64>; APlace: Int64): TArray<TViewPart>;
    procedure UnlockAll(var AStreams: TPackedStreams);
    { a folder the library cannot unpack becomes one that is only stored }
    procedure Translate(var AFolder: TPackedFolder; var APart: TViewPart);
    procedure TranslateAll;
    function Unpack(AFile: TVolumeReader; const AStreams: TPackedStreams; const APassword: string): TBytes;
    { without encryption, up to the end of the folders }
    procedure AddStreams(AHeader: THeaderStream; var ADataSize: Int64);
    procedure ReadCounts(var AReader: TByteReader; var ACounts: TArray<Integer>);
    procedure GiveAllAttributes(AContent: TByteReader; AFileCount, AFirst, ABehind: Integer);
    procedure ReadFiles(var AReader: TByteReader; const ACounts: TArray<Integer>);
  protected
    function MakeKeys(const APassword: string; const ASalt: TBytes; APower: Integer): TPasswordKeys; override;
    function ReadHeaders(AFile: TVolumeReader; const APassword: string): Boolean; override;
    function Parts(AFile: TVolumeReader; const APassword: string; AListing: Boolean): TArray<TViewPart>; override;
  public
    function ListIsWhole: Boolean; override;
    { for changing the archive (LumiZip.SevenZipEdit) }
    property Original: TPackedStreams read FOriginal;
    property Rest: TBytes read FRest;
  end;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.Compress.Codec,
  LumiZip.Types,
  LumiZip.Decoders;
{$ENDREGION}

type
  TBytesSource = class(TByteSource)
  private
    FData: TBytes;
    FPlace: Integer;
  public
    constructor Create(const AData: TBytes);
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
  end;

const
  StartSize = 32;
  HighestHeader = 1 shl 29;
  CoderAes: array[0..3] of Byte = ($06, $F1, $07, $01);
  CoderLzma: array[0..2] of Byte = ($03, $01, $01);
  CoderLzma2: array[0..0] of Byte = ($21);

constructor TBytesSource.Create(const AData: TBytes);
begin
  inherited Create;
  FData := AData;
end;

function TBytesSource.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  Result := Min(ACount, Length(FData) - FPlace);
  if Result > 0 then
    Move(FData[FPlace], ABuffer^, Result);
  Inc(FPlace, Result);
end;

{ from behind its name to its end mark }
procedure TLockedSevenZip.ReadStreams(var AReader: TByteReader; out AStreams: TPackedStreams);
begin
  AStreams := Default(TPackedStreams);
  var Id := AReader.Next;
  if Id = IdPackInfo then
  begin
    AStreams.PackPlace := AReader.Number;
    if AStreams.PackPlace < 0 then
      Damaged;
    SetLength(AStreams.PackSizes, AReader.Listed);
    Id := AReader.Next;
    if Id = IdSize then
    begin
      for var I := 0 to High(AStreams.PackSizes) do
      begin
        AStreams.PackSizes[I] := AReader.Number;
        if AStreams.PackSizes[I] < 0 then
          Damaged;
      end;
      Id := AReader.Next;
    end;
    if Id = IdCrc then
    begin
      for var Known in AReader.OptionalBits(Length(AStreams.PackSizes)) do
        if Known then
          AReader.Skip(4);
      Id := AReader.Next;
    end;
    if Id <> IdEnd then
      Damaged;
    Id := AReader.Next;
  end;
  if Id <> IdUnpackInfo then
    Damaged;

  if AReader.Next <> IdFolder then
    Damaged;
  SetLength(AStreams.Folders, AReader.Listed);
  if AReader.Next <> 0 then
    Unsupported;
  for var I := 0 to High(AStreams.Folders) do
    AStreams.Folders[I].Read(AReader);
  if AReader.Next <> IdCodersUnpackSize then
    Damaged;
  for var I := 0 to High(AStreams.Folders) do
  begin
    SetLength(AStreams.Folders[I].Sizes, Length(AStreams.Folders[I].Binds) + 1);
    for var J := 0 to High(AStreams.Folders[I].Sizes) do
    begin
      AStreams.Folders[I].Sizes[J] := AReader.Number;
      if AStreams.Folders[I].Sizes[J] < 0 then
        Damaged;
    end;
  end;
  Id := AReader.Next;
  if Id = IdCrc then
  begin
    var First := AReader.Place;
    var Known := AReader.OptionalBits(Length(AStreams.Folders));
    for var I := 0 to High(Known) do
    begin
      AStreams.Folders[I].HasCrc := Known[I];
      if Known[I] then
      begin
        var Sum := AReader.Take(4);
        AStreams.Folders[I].Crc := PCardinal(@Sum[0])^;
      end;
    end;
    AStreams.Sums := Copy(AReader.Data, First, AReader.Place - First);
    Id := AReader.Next;
  end;
  if Id <> IdEnd then
    Damaged;
end;

{ takes the decrypting coders out of a folder and gives what is left for the others to read. ASizes: of its packed
  streams, the first of which is at APlace }
function TLockedSevenZip.Unlock(var AFolder: TPackedFolder; const ASizes: TArray<Int64>;
  APlace: Int64): TArray<TViewPart>;
begin
  SetLength(Result, Length(ASizes));
  var Place := APlace;
  for var I := 0 to High(ASizes) do
  begin
    Result[I] := StretchPart(nil, Place, ASizes[I]);
    Inc(Place, ASizes[I]);
  end;

  while True do
  begin
    var Index := AFolder.IndexOf(CoderAes);
    if Index < 0 then
      Exit;
    if (AFolder.Coders[Index].InputCount <> 1) or (AFolder.Coders[Index].OutputCount <> 1) then
      Unsupported;
    var Input := 0;
    var Output := 0;
    for var I := 0 to Index - 1 do
    begin
      Inc(Input, AFolder.Coders[I].InputCount);
      Inc(Output, AFolder.Coders[I].OutputCount);
    end;
    var Stream := TArray.IndexOf<Integer>(AFolder.Inputs, Input);
    if (Stream < 0) or (Result[Stream].Run <> nil) then
      Unsupported;

    var Run := TLockedRun.Create;
    FRuns.Add(Run);
    var Reader: TByteReader;
    Reader.Start(AFolder.Coders[Index].Properties);
    var Flags := Reader.Next;
    Run.Power := Flags and $3F;
    if Flags and $C0 <> 0 then
    begin
      var Lengths := Reader.Next;
      Run.Salt := Reader.Take(Flags shr 7 + Lengths shr 4);
      Run.Vector := Reader.Take((Flags shr 6) and 1 + Lengths and $F);
    end;
    SetLength(Run.Vector, BlockSize);
    Run.Add(Result[Stream].Place, Result[Stream].Size);
    { without the padding }
    var ClearSize := AFolder.Sizes[Output];
    if (ClearSize < 0) or (ClearSize > Run.Size) then
      Damaged;
    Result[Stream] := StretchPart(Run, 0, ClearSize);

    { what reads its output }
    var Reads := -1;
    for var I := 0 to High(AFolder.Binds) do
      if AFolder.Binds[I].Output = Output then
        Reads := I;
    if Reads < 0 then
    begin
      { nothing does: the data is encrypted, but not packed. A coder that copies takes its place }
      AFolder.Coders[Index].Id := [0];
      AFolder.Coders[Index].HasProperties := False;
      AFolder.Coders[Index].Properties := nil;
      Continue;
    end;
    AFolder.Inputs[Stream] := AFolder.Binds[Reads].Input;
    Delete(AFolder.Binds, Reads, 1);
    Delete(AFolder.Sizes, Output, 1);
    Delete(AFolder.Coders, Index, 1);
    for var I := 0 to High(AFolder.Inputs) do
      if AFolder.Inputs[I] > Input then
        Dec(AFolder.Inputs[I]);
    for var I := 0 to High(AFolder.Binds) do
    begin
      if AFolder.Binds[I].Input > Input then
        Dec(AFolder.Binds[I].Input);
      if AFolder.Binds[I].Output > Output then
        Dec(AFolder.Binds[I].Output);
    end;
  end;
end;

procedure TLockedSevenZip.UnlockAll(var AStreams: TPackedStreams);
begin
  var Stream := 0;
  { all of it is in the file }
  var Room := FFileSize - FBase - StartSize;
  if AStreams.PackPlace > Room then
    Damaged;
  Dec(Room, AStreams.PackPlace);
  for var Size in AStreams.PackSizes do
  begin
    if Size > Room then
      Damaged;
    Dec(Room, Size);
  end;
  var Place := FBase + StartSize + AStreams.PackPlace;
  for var I := 0 to High(AStreams.Folders) do
  begin
    var Count := Length(AStreams.Folders[I].Inputs);
    if Stream + Count > Length(AStreams.PackSizes) then
      Damaged;
    var Data := Unlock(AStreams.Folders[I], Copy(AStreams.PackSizes, Stream, Count), Place);
    for var J := 0 to Count - 1 do
    begin
      if AStreams.Folders[I].Run = nil then
        AStreams.Folders[I].Run := Data[J].Run;
      Inc(Place, AStreams.PackSizes[Stream + J]);
    end;
    AStreams.Data := AStreams.Data + Data;
    Inc(Stream, Count);
  end;
end;

procedure TLockedSevenZip.Translate(var AFolder: TPackedFolder; var APart: TViewPart);
begin
  { in the order the data goes through them }
  var Coders: TArray<TCoderUse> := nil;
  var Index := AFolder.Inputs[0];
  if Index > High(AFolder.Coders) then
    Exit;
  while (Index >= 0) and (Length(Coders) < Length(AFolder.Coders)) do
  begin
    var Coder := AFolder.Coders[Index];
    if (Coder.InputCount <> 1) or (Coder.OutputCount <> 1) or (Index > High(AFolder.Sizes)) then
      Exit;
    var Used: TCoderUse;
    Used.Id := Coder.Id;
    Used.Properties := Coder.Properties;
    Used.Size := AFolder.Sizes[Index];
    Coders := Coders + [Used];
    var Next := -1;
    for var Bind in AFolder.Binds do
      if Bind.Output = Index then
        Next := Bind.Input;
    if Next > High(AFolder.Coders) then
      Exit;
    Index := Next;
  end;
  if (Index >= 0) or (Length(Coders) <> Length(AFolder.Coders)) or not TCoderChain.IsNeeded(Coders) then
    Exit;

  APart.Coders := Coders;
  APart.PackedSize := APart.Size;
  APart.Size := AFolder.Size;
  AFolder.Sizes := [APart.Size];
  AFolder.Binds := nil;
  AFolder.Inputs := [0];
  SetLength(AFolder.Coders, 1);
  AFolder.Coders[0] := Default(TCoder);
  AFolder.Coders[0].Id := [0];
  AFolder.Coders[0].InputCount := 1;
  AFolder.Coders[0].OutputCount := 1;
  FTranslated := True;
end;

procedure TLockedSevenZip.TranslateAll;
begin
  var Stream := 0;
  for var I := 0 to High(FStreams.Folders) do
  begin
    var Count := Length(FStreams.Folders[I].Inputs);
    if Count = 1 then
      Translate(FStreams.Folders[I], FStreams.Data[Stream]);
    Inc(Stream, Count);
  end;
end;

{ a header that is packed itself }
function TLockedSevenZip.Unpack(AFile: TVolumeReader; const AStreams: TPackedStreams; const APassword: string): TBytes;
begin
  if (Length(AStreams.Folders) <> 1) or (Length(AStreams.Data) <> 1) or
    (Length(AStreams.Folders[0].Coders) <> 1) then
    Unsupported;
  var Folder := AStreams.Folders[0];
  var Source := AStreams.Data[0];
  if (Source.Size > HighestHeader) or (Folder.Size < 0) or (Folder.Size > HighestHeader) then
    Damaged;
  if Source.Run = nil then
    Result := ReadAt(AFile, Source.Place, Source.Size)
  else
  begin
    var Reader := TRunReader.Create(AFile, Source.Run, KeysOf(APassword, Source.Run.Salt, Source.Run.Power));
    try
      SetLength(Result, Source.Size);
      SetLength(Result, Reader.Read(0, PByte(Result), Length(Result)));
    finally
      Reader.Free;
    end;
  end;

  if (Folder.IndexOf(CoderLzma) = 0) or (Folder.IndexOf(CoderLzma2) = 0) then
  begin
    var Padding: TBytes := [0, 0, 0, 0];
    var IsLzma2 := Folder.IndexOf(CoderLzma2) = 0;
    var Input := TBytesSource.Create(if IsLzma2 then Result else Padding + Folder.Coders[0].Properties + Result);
    var Decoder: TLzmaDecoder := nil;
    try
      Decoder := if IsLzma2 then TLzmaDecoder(TLzma2Decoder.CreateWhole(Input, Folder.Size))
        else TLzmaDecoder.CreateSized(Input, Folder.Size);
      SetLength(Result, Folder.Size);
      SetLength(Result, Decoder.Read(PByte(Result), Length(Result)));
    finally
      Decoder.Free;
      Input.Free;
    end;
  end
  else if Folder.IndexOf([0]) < 0 then
    Unsupported;
  if (Length(Result) <> Folder.Size) or
    Folder.HasCrc and (UpdateCrc(0, PByte(Result), Length(Result)) <> Folder.Crc) then
    Damaged;
end;

{ of the files in each folder; AReader: behind the folders }
procedure TLockedSevenZip.ReadCounts(var AReader: TByteReader; var ACounts: TArray<Integer>);
const
  Most = 1 shl 26;
begin
  var Counts: TArray<Integer> := nil;
  SetLength(Counts, Length(FStreams.Folders));
  for var I := 0 to High(Counts) do
    Counts[I] := 1;
  var Id := AReader.Next;
  if Id = IdSubStreamsInfo then
  begin
    Id := AReader.Next;
    if Id = IdUnpackStreamCount then
    begin
      for var I := 0 to High(Counts) do
        Counts[I] := AReader.Count;
      Id := AReader.Next;
    end;
    if Id = IdSize then
    begin
      for var Count in Counts do
        for var I := 1 to Count - 1 do
          AReader.Number;
      Id := AReader.Next;
    end;
    if Id = IdCrc then
    begin
      var Unknown := 0;
      for var I := 0 to High(Counts) do
        if (Counts[I] <> 1) or not FStreams.Folders[I].HasCrc then
        begin
          Inc(Unknown, Counts[I]);
          if Unknown > Most then
            Damaged;
        end;
      for var Known in AReader.OptionalBits(Unknown) do
        if Known then
          AReader.Skip(4);
      Id := AReader.Next;
    end;
    if Id <> IdEnd then
      Damaged;
    Id := AReader.Next;
  end;
  if Id <> IdEnd then
    Damaged;
  ACounts := Counts;
end;

{ the library reads them wrong when only some files have attributes: then the others get 0. The list is in FRest from
  AFirst to ABehind bytes before its end }
procedure TLockedSevenZip.GiveAllAttributes(AContent: TByteReader; AFileCount, AFirst, ABehind: Integer);
begin
  var Known := AContent.OptionalBits(AFileCount);
  if AContent.Next <> 0 then
    Exit;
  var Whole := THeaderStream.Create;
  try
    Whole.WriteBuffer(FRest[0], AFirst);
    Whole.AddByte(IdAttributes);
    Whole.AddNumber(Int64(AFileCount) * SizeOf(Cardinal) + 2);
    Whole.AddByte(1);
    Whole.AddByte(0);
    for var HasOne in Known do
      Whole.AddCrc(if HasOne then PCardinal(@AContent.Take(SizeOf(Cardinal))[0])^ else 0);
    if ABehind > 0 then
      Whole.WriteBuffer(FRest[Length(FRest) - ABehind], ABehind);
    var Data: TBytes := nil;
    SetLength(Data, Whole.Size);
    Move(Whole.Memory^, Data[0], Length(Data));
    FRest := Data;
  finally
    Whole.Free;
  end;
  FTranslated := True;
end;

{ which folder each file is in }
procedure TLockedSevenZip.ReadFiles(var AReader: TByteReader; const ACounts: TArray<Integer>);
begin
  if AReader.Next <> IdFilesInfo then
    Exit;

  var Empty: TArray<Boolean> := nil;
  { each has a name }
  SetLength(Empty, AReader.Listed);
  var FileCount := Length(Empty);
  while True do
  begin
    var First := AReader.Place;
    var Id := AReader.Next;
    if Id = IdEnd then
      Break;
    var Content: TByteReader;
    Content.Start(AReader.Take(AReader.Number));
    if Id = IdEmptyStream then
      Empty := Content.Bits(FileCount)
    else if (Id = IdAttributes) and (Content.Data <> nil) and (Content.Data[0] = 0) then
      GiveAllAttributes(Content, FileCount, First - (Length(AReader.Data) - Length(FRest)),
        Length(AReader.Data) - AReader.Place);
  end;

  var Folder := 0;
  var Taken := 0;
  for var I := 0 to FileCount - 1 do
  begin
    var Entry := Default(TLockedEntry);
    Entry.Group := -1;
    if not Empty[I] then
    begin
      while (Folder < Length(ACounts)) and (Taken = ACounts[Folder]) do
      begin
        Inc(Folder);
        Taken := 0;
      end;
      if Folder = Length(ACounts) then
        Damaged;
      Inc(Taken);
      Entry.Run := FStreams.Folders[Folder].Run;
      Entry.Group := Folder;
      Entry.ToldEarly := (FStreams.Folders[Folder].IndexOf(CoderLzma) >= 0) or
        (FStreams.Folders[Folder].IndexOf(CoderLzma2) >= 0);
    end;
    FEntries.Add(Entry);
  end;
end;

function TLockedSevenZip.ListIsWhole: Boolean;
begin
  Result := True;
end;

function TLockedSevenZip.MakeKeys(const APassword: string; const ASalt: TBytes; APower: Integer): TPasswordKeys;
begin
  Result := SevenZipKeys(APassword, ASalt, APower);
end;

function TLockedSevenZip.ReadHeaders(AFile: TVolumeReader; const APassword: string): Boolean;
const
  { one is usual; a header may say of itself that it is packed in itself }
  MostPacked = 4;
begin
  FFileSize := AFile.Size;
  var Start := ReadAt(AFile, FBase, StartSize);
  if (Length(Start) < StartSize) or (UpdateCrc(0, @Start[12], 20) <> PCardinal(@Start[8])^) then
    Damaged;
  FVersion := Copy(Start, 6, 2);
  var Place := PInt64(@Start[12])^;
  var Size := PInt64(@Start[20])^;
  if Size = 0 then
    Exit(True);
  if (Size < 0) or (Size > HighestHeader) or (Place < 0) or (Place > AFile.Size) then
    Damaged;
  var Header := ReadAt(AFile, FBase + StartSize + Place, Size);
  if (Length(Header) <> Size) or (UpdateCrc(0, @Header[0], Size) <> PCardinal(@Start[28])^) then
    Damaged;

  var Reader: TByteReader;
  Reader.Start(Header);
  var Id := Reader.Next;
  var Packed_ := 0;
  while Id = IdEncodedHeader do
  begin
    Inc(Packed_);
    if Packed_ > MostPacked then
      Damaged;
    var Streams: TPackedStreams;
    ReadStreams(Reader, Streams);
    UnlockAll(Streams);
    if (Streams.Folders <> nil) and (Streams.Folders[0].Run <> nil) then
    begin
      FHeadersLocked := True;
      if APassword = '' then
        Exit(False);
      try
        Header := Unpack(AFile, Streams, APassword);
      except
        { what comes out with a wrong password makes no sense }
        on EArchiveProblem do
          Exit(False);
      end;
    end
    else
      Header := Unpack(AFile, Streams, APassword);
    Reader.Start(Header);
    Id := Reader.Next;
  end;

  if Id <> IdHeader then
    Damaged;
  Id := Reader.Next;
  if Id = IdArchiveProperties then
  begin
    while Reader.Next <> IdEnd do
      Reader.Skip(Reader.Number);
    Id := Reader.Next;
  end;
  var Counts: TArray<Integer> := nil;
  FOriginal := Default(TPackedStreams);
  FNoStreams := Id = IdFilesInfo;
  if FNoStreams then
    Dec(Reader.Place)
  else if Id <> IdMainStreamsInfo then
    Unsupported
  else
  begin
    var Again := Reader;
    ReadStreams(Again, FOriginal);
    ReadStreams(Reader, FStreams);
    UnlockAll(FStreams);
    TranslateAll;
  end;
  FRest := Copy(Reader.Data, Reader.Place, Length(Reader.Data) - Reader.Place);
  if not FNoStreams then
    ReadCounts(Reader, Counts);
  ReadFiles(Reader, Counts);
  Result := True;
end;

procedure TLockedSevenZip.AddStreams(AHeader: THeaderStream; var ADataSize: Int64);
begin
  AHeader.AddByte(IdMainStreamsInfo);
  AHeader.AddByte(IdPackInfo);
  AHeader.AddNumber(0);
  AHeader.AddNumber(Length(FStreams.Data));
  AHeader.AddByte(IdSize);
  for var Part in FStreams.Data do
  begin
    AHeader.AddNumber(Part.Size);
    Inc(ADataSize, Part.Size);
  end;
  AHeader.AddByte(IdEnd);
  AHeader.AddByte(IdUnpackInfo);
  AHeader.AddByte(IdFolder);
  AHeader.AddNumber(Length(FStreams.Folders));
  AHeader.AddByte(0);
  for var Folder in FStreams.Folders do
    Folder.Write(AHeader);
  AHeader.AddByte(IdCodersUnpackSize);
  for var Folder in FStreams.Folders do
    for var Size in Folder.Sizes do
      AHeader.AddNumber(Size);
  if FStreams.Sums <> nil then
  begin
    AHeader.AddByte(IdCrc);
    AHeader.WriteBuffer(FStreams.Sums[0], Length(FStreams.Sums));
  end;
  AHeader.AddByte(IdEnd);
end;

function TLockedSevenZip.Parts(AFile: TVolumeReader; const APassword: string;
  AListing: Boolean): TArray<TViewPart>;
begin
  var Header := THeaderStream.Create;
  try
    Header.AddByte(IdHeader);
    var DataSize: Int64 := 0;
    if not FNoStreams then
      AddStreams(Header, DataSize);
    Header.WriteBuffer(FRest[0], Length(FRest));

    var Data: TBytes := nil;
    SetLength(Data, Header.Size);
    Move(Header.Memory^, Data[0], Length(Data));
    var Start: TBytes := nil;
    SetLength(Start, StartSize);
    Move(SevenZipMark, Start[0], SizeOf(SevenZipMark));
    Move(FVersion[0], Start[6], 2);
    PInt64(@Start[12])^ := DataSize;
    PInt64(@Start[20])^ := Length(Data);
    PCardinal(@Start[28])^ := UpdateCrc(0, @Data[0], Length(Data));
    PCardinal(@Start[8])^ := UpdateCrc(0, @Start[12], 20);
    Result := [DataPart(Start)] + FStreams.Data + [DataPart(Data)];
  finally
    Header.Free;
  end;
end;

end.
