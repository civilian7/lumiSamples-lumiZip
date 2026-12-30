unit LumiZip.SevenZipEdit;

{ Changes in a .7z: add, delete, rename. In 7z many files are packed as one (a folder, as the format calls it). Those that
  keep all their files are taken over as they are, with their encryption; only the list of files is written anew. Where
  a file goes, the others of its folder are unpacked and packed again, and each must have its old checksum: else nothing
  is changed. With a new password that is done to all of them. }

interface

{$REGION 'uses'}
uses
  LumiZip.Types,
  LumiZip.Zip;
{$ENDREGION}

{ writes the archive again beside itself and puts it in its place at the end; AArchive is closed (freed) by it }
procedure ModifySevenZip(AArchive: TArchive; const AChanges: TArchiveChanges; const AOptions: TZipOptions;
  AState: TJobState);

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.SysUtils,
  System.Classes,
  System.Generics.Collections,
  System.Compress.ReadAhead,
  LumiZip.Files,
  LumiZip.Volumes,
  LumiZip.Locked,
  LumiZip.Locked7z,
  LumiZip.LockedParts,
  LumiZip.SevenZipHeader,
  LumiZip.SevenZip;
{$ENDREGION}

type
  { all the header says }
  TSevenZipList = record
    Folders: TArray<TPackedFolder>;
    { where the packed streams of each folder are, one behind the other }
    Places: TArray<Int64>;
    Sizes: TArray<TArray<Int64>>;
    Items: TArray<TStoredItem>;
    { the folder of each item, -1: it has no data }
    Groups: TArray<Integer>;
    procedure Read(ASource: TLockedSevenZip);
  private
    procedure ReadStreams(var AReader: TByteReader; out AData: TArray<TStoredItem>; out AGroups: TArray<Integer>);
    procedure ReadItems(var AReader: TByteReader; const AData: TArray<TStoredItem>; const AGroups: TArray<Integer>);
  end;

  { unpacked files go straight to the writer }
  TRepackSink = class(TExtractSink)
  private
    type
      TRepackStream = class(TStream)
      private
        FSink: TRepackSink;
      public
        function Read(var ABuffer; ACount: Longint): Longint; override;
        function Write(const ABuffer; ACount: Longint): Longint; override;
        function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
      end;
  private
    FWriter: TSevenZipWriter;
    FState: TJobState;
    FList: TArray<TStoredItem>;
    FItem: TStoredItem;
    FCount: Integer;
  public
    function Open(AItem: TArchiveItem): TStream; override;
    procedure Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean); override;
  end;

{ TSevenZipList }

procedure TSevenZipList.Read(ASource: TLockedSevenZip);
const
  StartSize = 32;
begin
  Self := Default(TSevenZipList);
  Folders := ASource.Original.Folders;
  SetLength(Places, Length(Folders));
  SetLength(Sizes, Length(Folders));
  var Place := StartSize + ASource.Original.PackPlace;
  var Stream := 0;
  for var I := 0 to High(Folders) do
  begin
    Places[I] := Place;
    Sizes[I] := Copy(ASource.Original.PackSizes, Stream, Length(Folders[I].Inputs));
    Inc(Stream, Length(Folders[I].Inputs));
    for var Size in Sizes[I] do
      Inc(Place, Size);
  end;

  if ASource.Rest = nil then
    Exit;
  var Reader: TByteReader;
  Reader.Start(ASource.Rest);
  var Data: TArray<TStoredItem> := nil;
  var DataGroups: TArray<Integer> := nil;
  if Folders <> nil then
    ReadStreams(Reader, Data, DataGroups);
  if Reader.Next = IdFilesInfo then
    ReadItems(Reader, Data, DataGroups);
end;

{ the size and checksum of each file with data }
procedure TSevenZipList.ReadStreams(var AReader: TByteReader; out AData: TArray<TStoredItem>;
  out AGroups: TArray<Integer>);
begin
  var Counts: TArray<Integer> := nil;
  SetLength(Counts, Length(Folders));
  for var I := 0 to High(Counts) do
    Counts[I] := 1;
  var Id := AReader.Next;
  var HasPart := Id = IdSubStreamsInfo;
  if HasPart then
    Id := AReader.Next;
  if HasPart and (Id = IdUnpackStreamCount) then
  begin
    for var I := 0 to High(Counts) do
      Counts[I] := AReader.Count;
    Id := AReader.Next;
  end;

  var Total := 0;
  for var Count in Counts do
    Inc(Total, Count);
  SetLength(AData, Total);
  SetLength(AGroups, Total);
  var HasSizes := HasPart and (Id = IdSize);
  var Index := 0;
  { those whose checksum is not that of their folder }
  var Unknown: TArray<Integer> := nil;
  SetLength(Unknown, Total);
  var UnknownCount := 0;
  for var I := 0 to High(Counts) do
  begin
    var Left := Folders[I].Size;
    for var J := 1 to Counts[I] do
    begin
      var Item := Default(TStoredItem);
      Item.HasData := True;
      Item.Size := Left;
      if J < Counts[I] then
      begin
        if not HasSizes then
          Damaged;
        Item.Size := AReader.Number;
      end;
      if (Item.Size < 0) or (Item.Size > Left) then
        Damaged;
      Dec(Left, Item.Size);
      if (Counts[I] = 1) and Folders[I].HasCrc then
      begin
        Item.HasCrc := True;
        Item.Crc := Folders[I].Crc;
      end
      else
      begin
        Unknown[UnknownCount] := Index;
        Inc(UnknownCount);
      end;
      AData[Index] := Item;
      AGroups[Index] := I;
      Inc(Index);
    end;
  end;
  if not HasPart then
  begin
    if Id <> IdEnd then
      Damaged;
    Exit;
  end;
  if HasSizes then
    Id := AReader.Next;
  if Id = IdCrc then
  begin
    var Known := AReader.OptionalBits(UnknownCount);
    for var I := 0 to UnknownCount - 1 do
      if Known[I] then
      begin
        AData[Unknown[I]].HasCrc := True;
        AData[Unknown[I]].Crc := PCardinal(@AReader.Take(SizeOf(Cardinal))[0])^;
      end;
    Id := AReader.Next;
  end;
  if (Id <> IdEnd) or (AReader.Next <> IdEnd) then
    Damaged;
end;

procedure TSevenZipList.ReadItems(var AReader: TByteReader; const AData: TArray<TStoredItem>;
  const AGroups: TArray<Integer>);

  { data that is not in the header itself }
  procedure RefuseElsewhere(var AContent: TByteReader);
  begin
    if AContent.Next <> 0 then
      raise EArchiveProblem.Create(Tr('이 7Z 파일의 구조는 수정할 수 없습니다.'));
  end;

begin
  SetLength(Items, AReader.Listed);
  SetLength(Groups, Length(Items));
  var Count := Length(Items);
  var Empty: TArray<Boolean> := nil;
  var EmptyFile: TArray<Boolean> := nil;
  SetLength(Empty, Count);
  while True do
  begin
    var Id := AReader.Next;
    if Id = IdEnd then
      Break;
    var Content: TByteReader;
    Content.Start(AReader.Take(AReader.Number));
    case Id of
      IdEmptyStream: Empty := Content.Bits(Count);
      IdEmptyFile:
      begin
        var EmptyCount := 0;
        for var IsEmpty in Empty do
          Inc(EmptyCount, Ord(IsEmpty));
        EmptyFile := Content.Bits(EmptyCount);
      end;
      IdNames:
      begin
        RefuseElsewhere(Content);
        for var I := 0 to Count - 1 do
        begin
          var First := Content.Place;
          repeat
            Content.Skip(SizeOf(Char));
          until PWord(@Content.Data[Content.Place - SizeOf(Char)])^ = 0;
          var Name := '';
          SetLength(Name, (Content.Place - First) div SizeOf(Char) - 1);
          if Name <> '' then
            Move(Content.Data[First], Name[1], Length(Name) * SizeOf(Char));
          Items[I].Path := Name;
        end;
      end;
      IdCreated, IdAccessed, IdModified:
      begin
        var Kind := stModified;
        if Id = IdCreated then
          Kind := stCreated
        else if Id = IdAccessed then
          Kind := stAccessed;
        var Known := Content.OptionalBits(Count);
        RefuseElsewhere(Content);
        for var I := 0 to Count - 1 do
          if Known[I] then
          begin
            Items[I].HasTime[Kind] := True;
            Items[I].Times[Kind] := PInt64(@Content.Take(SizeOf(Int64))[0])^;
          end;
      end;
      IdAttributes:
      begin
        var Known := Content.OptionalBits(Count);
        RefuseElsewhere(Content);
        for var I := 0 to Count - 1 do
          if Known[I] then
          begin
            Items[I].HasAttributes := True;
            Items[I].Attributes := PCardinal(@Content.Take(SizeOf(Cardinal))[0])^;
          end;
      end;
      { "delete this" in an archive of changes }
      IdAnti: raise EArchiveProblem.Create(Tr('이 7Z 파일의 구조는 수정할 수 없습니다.'));
    end;
  end;

  var Taken := 0;
  var EmptyTaken := 0;
  for var I := 0 to Count - 1 do
  begin
    Groups[I] := -1;
    if Empty[I] then
    begin
      Items[I].Folder := (EmptyTaken >= Length(EmptyFile)) or not EmptyFile[EmptyTaken];
      Inc(EmptyTaken);
      Continue;
    end;
    if Taken = Length(AData) then
      Damaged;
    Groups[I] := AGroups[Taken];
    Items[I].HasData := True;
    Items[I].Size := AData[Taken].Size;
    Items[I].HasCrc := AData[Taken].HasCrc;
    Items[I].Crc := AData[Taken].Crc;
    Inc(Taken);
  end;
  if Taken < Length(AData) then
    Damaged;
end;

{ TRepackSink }

function TRepackSink.TRepackStream.Read(var ABuffer; ACount: Longint): Longint;
begin
  Result := 0;
end;

function TRepackSink.TRepackStream.Write(const ABuffer; ACount: Longint): Longint;
begin
  FSink.FWriter.Put(ABuffer, ACount, FSink.FItem);
  Result := ACount;
end;

function TRepackSink.TRepackStream.Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64;
begin
  Result := FSink.FItem.Size;
end;

function TRepackSink.Open(AItem: TArchiveItem): TStream;
begin
  FItem := FList[AItem.Position];
  FItem.Size := 0;
  FItem.HasData := False;
  FItem.HasCrc := False;
  FItem.Crc := 0;
  FState.Current := AItem.Path;
  Result := TRepackStream.Create;
  TRepackStream(Result).FSink := Self;
end;

procedure TRepackSink.Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean);
begin
  AStream.Free;
  var Old := FList[AItem.Position];
  if not AComplete or (FItem.Size <> Old.Size) or Old.HasCrc and (FItem.Crc <> Old.Crc) then
    Exit;
  FWriter.Close(FItem);
  Inc(FCount);
  FState.ItemDone;
end;

{ ---- the change ---- }

type
  TEditor = class
  private
    FArchive: TArchive;
    FState: TJobState;
    FSource: TLockedSevenZip;
    FList: TSevenZipList;
    { by item: what becomes of it }
    FGone, FReplaced: TArray<Boolean>;
    { folders that lose a file, but not all }
    FRepacked: TArray<Boolean>;
    FKept: TArray<Integer>;
    procedure CompareLists;
    procedure Choose(const AChanges: TArchiveChanges);
    procedure CopyKept(AWriter: TSevenZipWriter; AFile: TStream);
    procedure Repack(AWriter: TSevenZipWriter; const AItems: TArchiveItems);
    procedure AddNew(AWriter: TSevenZipWriter; const ASources: TSourceEntries);
  public
    destructor Destroy; override;
    procedure Run(AOutput: TVolumeWriter; const AChanges: TArchiveChanges; const AOptions: TZipOptions);
  end;

destructor TEditor.Destroy;
begin
  FSource.Free;
  inherited;
end;

{ the list that was read here must be the one the library showed }
procedure TEditor.CompareLists;
begin
  var Fits := Length(FList.Items) = FArchive.Items.Count;
  for var I := 0 to High(FList.Items) do
    Fits := Fits and (FArchive.Items[I].Position = I) and
      (ComposedName(NormalizeItemPath(FList.Items[I].Path)) = FArchive.Items[I].Path);
  if not Fits then
    raise EArchiveProblem.Create(Tr('이 7Z 파일의 구조는 수정할 수 없습니다.'));
end;

procedure TEditor.Choose(const AChanges: TArchiveChanges);
begin
  SetLength(FGone, Length(FList.Items));
  SetLength(FReplaced, Length(FList.Items));
  for var Item in AChanges.Delete do
    FGone[Item.Position] := True;
  { a file that is added takes the place of the one with its name }
  var Added := TItemNames.Create(FArchive.Items);
  try
    for var Source in AChanges.Add do
      Added.Mark(Source.ItemPath);
    for var Item in FArchive.Items do
      if not FGone[Item.Position] and Added.IsMarked(Item) then
      begin
        FGone[Item.Position] := True;
        FReplaced[Item.Position] := True;
      end;
  finally
    Added.Free;
  end;

  if AChanges.Rename <> nil then
    for var Pair in AChanges.Rename do
      FList.Items[Pair.Key.Position].Path := Pair.Value;

  SetLength(FKept, Length(FList.Folders));
  SetLength(FRepacked, Length(FList.Folders));
  for var I := 0 to High(FList.Items) do
    if (FList.Groups[I] >= 0) and not FGone[I] then
      Inc(FKept[FList.Groups[I]]);
  for var I := 0 to High(FList.Items) do
    if (FList.Groups[I] >= 0) and (FGone[I] or AChanges.SetPassword) and (FKept[FList.Groups[I]] > 0) then
      FRepacked[FList.Groups[I]] := True;
end;

{ and what has no data }
procedure TEditor.CopyKept(AWriter: TSevenZipWriter; AFile: TStream);
begin
  var Next := 0;
  for var I := 0 to High(FList.Items) do
  begin
    var Group := FList.Groups[I];
    if Group < 0 then
    begin
      if not FGone[I] then
      begin
        AWriter.Close(FList.Items[I]);
        FState.ItemDone;
      end;
      Continue;
    end;
    { the first file of a folder brings all of it }
    if Group < Next then
      Continue;
    Next := Group + 1;
    if FRepacked[Group] or (FKept[Group] = 0) then
      Continue;
    var Items: TArray<TStoredItem> := nil;
    SetLength(Items, FKept[Group]);
    var Count := 0;
    var Place := I;
    while Count < Length(Items) do
    begin
      if FList.Groups[Place] = Group then
      begin
        Items[Count] := FList.Items[Place];
        Inc(Count);
      end;
      Inc(Place);
    end;
    FState.Current := FList.Items[I].Path;
    AWriter.AddGiven(FList.Folders[Group], FList.Sizes[Group], AFile, FList.Places[Group], Items);
    for var J := 1 to Count do
      FState.ItemDone;
  end;
end;

procedure TEditor.Repack(AWriter: TSevenZipWriter; const AItems: TArchiveItems);
begin
  if AItems = nil then
    Exit;
  { it counts bytes and files its own way }
  var State := FState;
  var Inner := TJobState.Create;
  var Sink := TRepackSink.Create;
  try
    Inner.Stopped := function: Boolean
      begin
        Result := State.Cancelled;
      end;
    Sink.FWriter := AWriter;
    Sink.FState := FState;
    Sink.FList := FList.Items;
    FArchive.Extract(AItems, Sink, Inner);
    { a file less would be a file lost }
    if Sink.FCount <> Length(AItems) then
    begin
      var Problems := Inner.Problems;
      raise EArchiveProblem.Create(Tr('함께 압축된 다른 파일을 온전히 풀 수 없어 수정하지 않았습니다.') +
        (if Problems <> nil then ' ' + Problems[0] else ''));
    end;
  finally
    Sink.Free;
    Inner.Free;
  end;
end;

procedure TEditor.AddNew(AWriter: TSevenZipWriter; const ASources: TSourceEntries);
begin
  var Files := TReadAhead.Create(FilePaths(ASources));
  var Failed := TItemNames.Create(FArchive.Items);
  try
    for var Source in ASources do
    begin
      FState.Check;
      FState.Current := Source.FullPath;
      var Content := if Source.Folder then Default(TReadFile) else Files.Take;
      try
        if Content.Failure <> '' then
        begin
          FState.AddProblem(Source.FullPath + ': ' + Content.Failure);
          Failed.Mark(Source.ItemPath);
        end
        else if not AWriter.Add(Source, Content) then
          Failed.Mark(Source.ItemPath);
      finally
        Content.Stream.Free;
      end;
      FState.ItemDone;
    end;
    { what it was to replace is left out already }
    for var Item in FArchive.Items do
      if FReplaced[Item.Position] and Failed.IsMarked(Item) then
        raise EArchiveProblem.Create(Tr('바꿀 파일을 읽지 못해 압축 파일을 그대로 두었습니다: ') + Item.Path);
  finally
    Failed.Free;
    Files.Free;
  end;
end;

procedure TEditor.Run(AOutput: TVolumeWriter; const AChanges: TArchiveChanges; const AOptions: TZipOptions);
begin
  var Found := TLockedArchive.Find(FArchive.FileName, True);
  if not (Found is TLockedSevenZip) then
  begin
    Found.Free;
    raise EArchiveProblem.Create(Tr('이 7Z 파일의 구조는 수정할 수 없습니다.'));
  end;
  FSource := TLockedSevenZip(Found);
  if FSource.HeadersLocked and not FSource.Open(FArchive.FileName, FArchive.Password) then
    raise EPasswordProblem.Create(Tr('암호가 틀렸습니다.'));
  FList.Read(FSource);
  CompareLists;
  Choose(AChanges);

  var Total: Int64 := 0;
  var Packed_: Int64 := 0;
  var Count := 0;
  for var I := 0 to High(FList.Folders) do
    if (FKept[I] > 0) and not FRepacked[I] then
      for var Size in FList.Sizes[I] do
        Inc(Total, Size);
  var Repacked: TArchiveItems := nil;
  var RepackedCount := 0;
  SetLength(Repacked, Length(FList.Items));
  for var I := 0 to High(FList.Items) do
  begin
    if FGone[I] then
      Continue;
    Inc(Count);
    if (FList.Groups[I] < 0) or not FRepacked[FList.Groups[I]] then
      Continue;
    Repacked[RepackedCount] := FArchive.Items[I];
    Inc(RepackedCount);
    Inc(Total, FList.Items[I].Size);
    Inc(Packed_, FList.Items[I].Size + TSevenZipWriter.ItemShare);
  end;
  SetLength(Repacked, RepackedCount);
  for var Source in AChanges.Add do
  begin
    Inc(Total, Source.Size);
    Inc(Packed_, Source.Size + TSevenZipWriter.ItemShare);
  end;

  { what was encrypted stays so, with its password }
  var Password := AOptions.Password;
  if Repacked <> nil then
    FArchive.NeedPassword(FState, Repacked);
  for var Item in Repacked do
    if Item.Encrypted then
      Password := FArchive.Password;
  if FSource.HeadersLocked then
    Password := FArchive.Password;
  if AChanges.SetPassword then
    Password := AChanges.NewPassword;

  FState.Start(Total, Count + Length(AChanges.Add));
  { all is packed again: what was packed is not to be stored now }
  var Level := if AChanges.SetPassword and (AOptions.Level = 0) then TZipOptions.Standard.Level else AOptions.Level;
  var Writer := TSevenZipWriter.Create(AOutput, Level, AOptions.Threads, Password, Packed_, FState);
  var Input: TVolumeReader := nil;
  try
    { an empty archive does not say how it was: with a password it becomes what a new one is }
    Writer.LocksNames := FSource.HeadersLocked or (FList.Items = nil) or AChanges.SetPassword;
    Input := TVolumeReader.Create(FArchive.FileName);
    CopyKept(Writer, Input);
    Repack(Writer, Repacked);
    AddNew(Writer, AChanges.Add);
    FState.Current := Tr('압축 파일을 마무리하고 있습니다.');
    Writer.Finish;
  finally
    Input.Free;
    Writer.Free;
  end;
end;

procedure ModifySevenZip(AArchive: TArchive; const AChanges: TArchiveChanges; const AOptions: TZipOptions;
  AState: TJobState);
begin
  var Original := AArchive.FileName;
  var Temporary := Original + TemporaryExtension;
  var Output: TVolumeWriter := nil;
  var Editor: TEditor := nil;
  try
    try
      Editor := TEditor.Create;
      Editor.FArchive := AArchive;
      Editor.FState := AState;
      Output := TVolumeWriter.Create(Temporary, 0, vsNumbered);
      Editor.Run(Output, AChanges, AOptions);
      Output.Finish;
    except
      if Output <> nil then
        Output.Discard;
      raise;
    end;
  finally
    Editor.Free;
    Output.Free;
    AArchive.Free;
  end;
  ReplaceArchive(Temporary, Original, AChanges.Check);
end;

end.
