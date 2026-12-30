unit LumiZip.Recovery;

{ Recovery files (PAR 2.0, .par2): beside an archive, with what is needed to put it together again when a part of it is
  damaged or lost. The archive itself is not touched, so every format can have one, and other programs know them too.

  All files are cut into slices of one size. A recovery slice is a sum over all of them, each times a factor of its own
  in GF(2^16); as many slices can be computed again as there are recovery slices. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.Generics.Collections,
  System.SafePaths,
  LumiZip.Types;
{$ENDREGION}

type
  TRecoveryReport = record
    Slices: Integer;
    { slices that are nowhere }
    Missing: Integer;
    { recovery slices }
    Available: Integer;
    { those that were not as they should be }
    DamagedFiles: TArray<string>;
    { what was written; nil: nothing was damaged }
    Written: TArray<string>;
  end;

const
  RecoveryExtension = '.par2';

{ where it is made: 'name.zip.par2', for all parts of a split archive one }
function RecoveryNameOf(const AArchive: string): string;
{ '': there is none. AArchive may be one itself }
function FindRecovery(const AArchive: string): string;
{ APercent: how much of the files may be damaged. What has the name now is replaced when the new one is whole }
procedure CreateRecovery(const AFiles: TArray<string>; const AName: string; APercent: Integer; AState: TJobState);
{ after a change of the archive, when there is one that lumiZip made. The change itself is done: what goes wrong here is
  only told }
procedure RenewRecovery(const AArchive: string; AState: TJobState);
{ ARecovery: one of the .par2 files. ADamaged: the archive, whose name may have changed. The repaired files go to
  ATarget: a file; several files go to a folder, that one or one with its name without the extension. It raises when there are too few recovery slices }
function RepairByRecovery(const ARecovery, ADamaged, ATarget: string; AState: TJobState): TRecoveryReport;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.StrUtils,
  System.Generics.Defaults,
  System.Compress.Codec,
  System.Compress.Workers,
  Winapi.Windows,
  LumiZip.Blocks,
  LumiZip.Codec,
  LumiZip.Volumes,
  LumiZip.Files;
{$ENDREGION}

const
  Magic = 'PAR2'#0'PKT';
  HeadSize = 64;
  KindMain = 'PAR 2.0'#0'Main'#0#0#0#0;
  KindFile = 'PAR 2.0'#0'FileDesc';
  KindSums = 'PAR 2.0'#0'IFSC'#0#0#0#0;
  KindName = 'PAR 2.0'#0'UniFileN';
  KindData = 'PAR 2.0'#0'RecvSlic';
  KindMaker = 'PAR 2.0'#0'Creator'#0;
  Maker = 'lumiZip';
  { small slices lose less to one wrong byte, but there are more of them to compute with }
  SliceGoal = 2000;
  SliceLeast = 4096;
  SliceMost = 32768;
  { what is read before it is computed with, and what one processor works on at a time }
  BatchSize = 64 * 1024 * 1024;
  TileSize = 32 * 1024;
  FirstPart = 16 * 1024;

type
  TDigest = array[0..15] of Byte;

  TSlice = record
    Digest: TDigest;
    Crc: Cardinal;
  end;

  TSetFile = record
    Id: TDigest;
    Name: string;
    Size: Int64;
    Digest: TDigest;
    Start: TDigest;
    { the number of its first slice }
    First: Integer;
    Slices: TArray<TSlice>;
  end;

  { where something is; what is missing to a slice are zeros }
  TPiece = record
    Source: Integer;
    Position: Int64;
    Size: Int64;
  end;

  TRecoverySlice = record
    Exponent: Cardinal;
    Piece: TPiece;
  end;

  TSources = class
  private
    FNames: TList<string>;
    FStreams: TObjectList<TStream>;
  public
    constructor Create;
    destructor Destroy; override;
    function Add(const AName: string): Integer;
    procedure Read(const APiece: TPiece; AFrom: Int64; ABuffer: PByte; ACount: Integer);
    property Names: TList<string> read FNames;
  end;

  TFactor = reference to function(AOutput, AInput: Integer): Word;
  { AColumn: where in the slice AData begins }
  TOutputWork = reference to procedure(AOutput: Integer; AColumn: Int64; AData: PByte; ACount: Integer);
  { the first is the number of an input; whole slices only }
  TInputWork = reference to procedure(AInput: Integer; AData: PByte);

{$REGION 'numbers'}

var
  Powers: array[0..65535] of Word;
  Logs: array[0..65535] of Word;

procedure MakeTables;
begin
  var Value: Cardinal := 1;
  for var I := 0 to 65534 do
  begin
    Powers[I] := Value;
    Logs[Value] := I;
    Value := Value shl 1;
    if Value and $10000 <> 0 then
      Value := Value xor $1100B;
  end;
  Powers[65535] := 1;
end;

function Product(ALeft, ARight: Word): Word; inline;
begin
  if (ALeft = 0) or (ARight = 0) then
    Exit(0);
  Result := Powers[(Cardinal(Logs[ALeft]) + Logs[ARight]) mod 65535];
end;

{ the logarithms of the slices' factors: those numbers whose powers of 2 go through the whole field }
function FactorLogs(ACount: Integer): TArray<Cardinal>;
begin
  Result := nil;
  SetLength(Result, ACount);
  var Number: Cardinal := 0;
  for var I := 0 to ACount - 1 do
  begin
    repeat
      Inc(Number);
    until (Number mod 3 <> 0) and (Number mod 5 <> 0) and (Number mod 17 <> 0) and (Number mod 257 <> 0);
    Result[I] := Number;
  end;
end;

function PowerOf(ALog, AExponent: Cardinal): Word; inline;
begin
  Result := Powers[UInt64(ALog) * AExponent mod 65535];
end;

function DigestOf(AData: Pointer; ASize: Int64): TDigest;
begin
  var Context: TMd5;
  StartMd5(Context);
  AddMd5(Context, AData, ASize);
  EndMd5(Context, @Result);
end;

function Same(const ALeft, ARight: TDigest): Boolean;
begin
  Result := CompareMem(@ALeft, @ARight, SizeOf(TDigest));
end;

function TextOf(const ADigest: TDigest): string;
begin
  Result := '';
  for var Value in ADigest do
    Result := Result + IntToHex(Value, 2);
end;
{$ENDREGION}

function ProcessorCount: Integer;
begin
  Result := Max(TThread.ProcessorCount, 1);
end;

{ an even part of a slice, so that all the outputs fit into the memory }
function ColumnSize(ASliceSize: Int64; AOutputs: Integer): Int64;
var
  Memory: TMemoryStatusEx;
begin
  Memory.dwLength := SizeOf(Memory);
  var Room: Int64 := 1 shl 30;
  if GlobalMemoryStatusEx(Memory) then
    Room := EnsureRange(Int64(Memory.ullAvailPhys) div 4, 1 shl 26, Int64(1) shl 31);
  Result := Min(ASliceSize, Max(Room div Max(AOutputs, 1) div TileSize, 1) * TileSize);
end;

{ TSources }

constructor TSources.Create;
begin
  inherited Create;
  FNames := TList<string>.Create;
  FStreams := TObjectList<TStream>.Create;
end;

destructor TSources.Destroy;
begin
  FStreams.Free;
  FNames.Free;
  inherited;
end;

function TSources.Add(const AName: string): Integer;
begin
  FStreams.Add(TFileStream.Create(LongPath(AName), fmOpenRead or fmShareDenyWrite));
  Result := FNames.Add(AName);
end;

procedure TSources.Read(const APiece: TPiece; AFrom: Int64; ABuffer: PByte; ACount: Integer);
begin
  var Count := Integer(EnsureRange(APiece.Size - AFrom, 0, ACount));
  if Count > 0 then
  begin
    FStreams[APiece.Source].Position := APiece.Position + AFrom;
    FStreams[APiece.Source].ReadBuffer(ABuffer^, Count);
  end;
  if Count < ACount then
    FillChar(ABuffer[Count], ACount - Count, 0);
end;

{ every output is the sum of all inputs times their factors. AState moves on by the size of the inputs.
  AColumn: ColumnSize, which is another one each time it is asked. AOnInputs: called for each input in turn while others are computed with; only when a column is a whole slice }
procedure Combine(ASources: TSources; const AInputs: TArray<TPiece>; AOutputs: Integer; ASliceSize, AColumn: Int64;
  const AFactor: TFactor; const AOnInput: TInputWork; const AOnOutput: TOutputWork; AState: TJobState);
begin
  var Column := AColumn;
  var Room: Int64 := EnsureRange(BatchSize div Column, 1, 4 * ProcessorCount);
  var Outputs, Batch: TBytes;
  SetLength(Outputs, Column * AOutputs);
  SetLength(Batch, Column * Room);
  var From: Int64 := 0;
  while From < ASliceSize do
  begin
    var Count := Integer(Min(Column, ASliceSize - From));
    if Outputs <> nil then
      FillChar(Outputs[0], Length(Outputs), 0);
    var First := 0;
    while First < Length(AInputs) do
    begin
      AState.Check;
      var Loaded := Min(Integer(Room), Length(AInputs) - First);
      for var I := 0 to Loaded - 1 do
        ASources.Read(AInputs[First + I], From, @Batch[I * Column], Count);
      var Start := First;
      { the inputs one after the other are one task }
      var Extra := Ord(Assigned(AOnInput));
      ForEachIndex((Count + TileSize - 1) div TileSize + Extra, ProcessorCount,
        procedure(AIndex: Integer)
        begin
          AState.Check;
          if AIndex < Extra then
          begin
            for var I := 0 to Loaded - 1 do
              AOnInput(Start + I, @Batch[I * Column]);
            Exit;
          end;
          var Tile := Int64(AIndex - Extra) * TileSize;
          var Part := Min(TileSize, Count - Tile);
          for var I := 0 to Loaded - 1 do
            for var J := 0 to AOutputs - 1 do
              AddProduct(@Outputs[J * Column + Tile], @Batch[I * Column + Tile], Part, AFactor(J, Start + I));
        end);
      AState.Advance(Int64(Loaded) * Count);
      Inc(First, Loaded);
    end;
    for var I := 0 to AOutputs - 1 do
      AOnOutput(I, From, @Outputs[I * Column], Count);
    Inc(From, Count);
  end;
end;

{ making }

function BytesOf(const AText: AnsiString): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(AText));
  if Result <> nil then
    Move(AText[1], Result[0], Length(AText));
end;

function BytesOfNumber(AValue: UInt64; ASize: Integer): TBytes;
begin
  Result := nil;
  SetLength(Result, ASize);
  Move(AValue, Result[0], ASize);
end;

function BytesOfDigest(const ADigest: TDigest): TBytes;
begin
  Result := nil;
  SetLength(Result, SizeOf(ADigest));
  Move(ADigest, Result[0], SizeOf(ADigest));
end;

function Filled(const AData: TBytes): TBytes;
begin
  Result := Copy(AData);
  SetLength(Result, (Length(AData) + 3) and not 3);
end;

function PacketOf(const ASet: TDigest; const AKind: AnsiString; const ABody: TBytes): TBytes;
begin
  var Known := BytesOfDigest(ASet) + BytesOf(AKind) + ABody;
  Result := BytesOf(Magic) + BytesOfNumber(HeadSize + Length(ABody), 8) +
    BytesOfDigest(DigestOf(@Known[0], Length(Known))) + Known;
end;

function RecoveryNameOf(const AArchive: string): string;
begin
  var Main := TVolumes.MainPart(ExpandFileName(AArchive));
  if SameText(ExtractFileExt(Main), '.001') then
    Main := ChangeFileExt(Main, '');
  Result := Main + RecoveryExtension;
end;

function FindRecovery(const AArchive: string): string;
begin
  if SameText(ExtractFileExt(AArchive), RecoveryExtension) then
    Exit(AArchive);
  Result := RecoveryNameOf(AArchive);
  if not FileExists(Result) then
    Result := ChangeFileExt(TVolumes.MainPart(ExpandFileName(AArchive)), RecoveryExtension);
  { the first part may be the one that is lost }
  var Extension := ExtractFileExt(AArchive);
  if not FileExists(Result) and (Length(Extension) = 4) then
    if StrToIntDef(Copy(Extension, 2), 0) > 0 then
      Result := ExpandFileName(ChangeFileExt(AArchive, '')) + RecoveryExtension
    else if (LowerCase(Extension)[2] = 'z') and (StrToIntDef(Copy(Extension, 3), 0) > 0) then
      Result := ExpandFileName(ChangeFileExt(AArchive, '.zip')) + RecoveryExtension;
  if not FileExists(Result) then
    Result := '';
end;

procedure NeedLibrary;
begin
  if not HasRecovery then
    raise EArchiveProblem.Create(Tr('lumiarc.dll이 없거나 이전 버전이라 복구 파일을 쓸 수 없습니다.'));
end;

procedure CreateRecovery(const AFiles: TArray<string>; const AName: string; APercent: Integer; AState: TJobState);
begin
  NeedLibrary;
  var Total: Int64 := 0;
  var Files: TArray<TSetFile> := nil;
  var Sources := TSources.Create;
  var Target: TFileStream := nil;
  var Temporary := AName + TemporaryExtension;
  try
    { their order is that of their numbers, which come from what they are called and begin with }
    var Paths := TDictionary<string, string>.Create;
    try
      for var Path in AFiles do
      begin
        var Entry := Default(TSetFile);
        var Stream := TFileStream.Create(LongPath(Path), fmOpenRead or fmShareDenyWrite);
        try
          Entry.Name := ExtractFileName(Path);
          Entry.Size := Stream.Size;
          var Head: TBytes;
          SetLength(Head, Min(Entry.Size, FirstPart));
          if Head <> nil then
            Stream.ReadBuffer(Head[0], Length(Head));
          Entry.Start := DigestOf(Pointer(Head), Length(Head));
        finally
          Stream.Free;
        end;
        var Known := BytesOfDigest(Entry.Start) + BytesOfNumber(Entry.Size, 8) + TEncoding.UTF8.GetBytes(Entry.Name);
        Entry.Id := DigestOf(@Known[0], Length(Known));
        Paths.AddOrSetValue(TextOf(Entry.Id), Path);
        Files := Files + [Entry];
        Inc(Total, Entry.Size);
      end;
      if Total = 0 then
        raise EArchiveProblem.Create(Tr('복구 파일을 만들 내용이 없습니다.'));
      TArray.Sort<TSetFile>(Files, TComparer<TSetFile>.Construct(
        function(const ALeft, ARight: TSetFile): Integer
        begin
          Result := 0;
          for var I := 15 downto 0 do
            if ALeft.Id[I] <> ARight.Id[I] then
              Exit(Integer(ALeft.Id[I]) - ARight.Id[I]);
        end));
      for var Entry in Files do
        Sources.Add(Paths[TextOf(Entry.Id)]);
    finally
      Paths.Free;
    end;

    var SliceSize := Max((Total div SliceGoal + SliceLeast - 1) div SliceLeast, 1) * SliceLeast;
    var Inputs: TArray<TPiece> := nil;
    for var I := 0 to High(Files) do
    begin
      Files[I].First := Length(Inputs);
      var Count := (Files[I].Size + SliceSize - 1) div SliceSize;
      SetLength(Files[I].Slices, Count);
      SetLength(Inputs, Length(Inputs) + Count);
      for var J := 0 to Count - 1 do
      begin
        Inputs[Files[I].First + J].Source := I;
        Inputs[Files[I].First + J].Position := J * SliceSize;
        Inputs[Files[I].First + J].Size := Min(SliceSize, Files[I].Size - J * SliceSize);
      end;
    end;
    if Length(Inputs) > SliceMost then
      raise EArchiveProblem.Create(Tr('파일이 너무 많아 복구 파일을 만들 수 없습니다.'));
    { a wrong byte at the end of a slice is often one at the start of the next too }
    var Outputs := EnsureRange((Int64(Length(Inputs)) * APercent + 99) div 100, Min(2, Length(Inputs)), Length(Inputs));
    var InputLogs := FactorLogs(Length(Inputs));

    var Main := BytesOfNumber(SliceSize, 8) + BytesOfNumber(Length(Files), 4);
    for var Entry in Files do
      Main := Main + BytesOfDigest(Entry.Id);
    var SetId := DigestOf(@Main[0], Length(Main));

    { all that is known about the files; its size does not depend on what is in it }
    var Describe: TFunc<TBytes> :=
      function: TBytes
      begin
        Result := PacketOf(SetId, KindMain, Main);
        for var Entry in Files do
        begin
          Result := Result + PacketOf(SetId, KindFile, BytesOfDigest(Entry.Id) + BytesOfDigest(Entry.Digest) +
            BytesOfDigest(Entry.Start) + BytesOfNumber(Entry.Size, 8) + Filled(TEncoding.UTF8.GetBytes(Entry.Name)));
          var Sums: TBytes;
          SetLength(Sums, 16 + Length(Entry.Slices) * 20);
          Move(Entry.Id, Sums[0], 16);
          for var I := 0 to High(Entry.Slices) do
          begin
            Move(Entry.Slices[I].Digest, Sums[16 + I * 20], 16);
            Move(Entry.Slices[I].Crc, Sums[32 + I * 20], 4);
          end;
          Result := Result + PacketOf(SetId, KindSums, Sums);
        end;
        Result := Result + PacketOf(SetId, KindMaker, Filled(BytesOf(Maker)));
      end;
    var DescriptionSize: Int64 := Length(Describe());
    var PacketSize := HeadSize + 4 + SliceSize;

    { what the slices are known by, and the sums of whole files }
    var Column := ColumnSize(SliceSize, Outputs);
    var Whole := Column = SliceSize;
    var FileSum: TMd5;
    var OnInput: TInputWork := procedure(AInput: Integer; AData: PByte)
      begin
        var Place := Inputs[AInput].Source;
        var Number := AInput - Files[Place].First;
        if Number = 0 then
          StartMd5(FileSum);
        AddMd5(FileSum, AData, Inputs[AInput].Size);
        Files[Place].Slices[Number].Digest := DigestOf(AData, SliceSize);
        Files[Place].Slices[Number].Crc := UpdateCrc(0, AData, SliceSize);
        if Number = High(Files[Place].Slices) then
          EndMd5(FileSum, @Files[Place].Digest);
      end;
    for var I := 0 to High(Files) do
      if Files[I].Size = 0 then
        Files[I].Digest := DigestOf(nil, 0);
    AState.Start(Length(Inputs) * SliceSize * (if Whole then 1 else 2));
    if not Whole then
    begin
      var Buffer: TBytes;
      SetLength(Buffer, SliceSize);
      for var I := 0 to High(Inputs) do
      begin
        AState.Check;
        Sources.Read(Inputs[I], 0, @Buffer[0], SliceSize);
        OnInput(I, @Buffer[0]);
        AState.Advance(SliceSize);
      end;
      OnInput := nil;
    end;

    Target := TFileStream.Create(LongPath(Temporary), fmCreate);
    var Contexts: TArray<TMd5>;
    SetLength(Contexts, Outputs);
    var Heads: TArray<TBytes>;
    SetLength(Heads, Outputs);
    for var I := 0 to Outputs - 1 do
    begin
      Heads[I] := BytesOfDigest(SetId) + BytesOf(KindData) + BytesOfNumber(I, 4);
      StartMd5(Contexts[I]);
      AddMd5(Contexts[I], @Heads[I][0], Length(Heads[I]));
    end;
    Combine(Sources, Inputs, Outputs, SliceSize, Column,
      function(AOutput, AInput: Integer): Word
      begin
        Result := PowerOf(InputLogs[AInput], AOutput);
      end, OnInput,
      procedure(AOutput: Integer; AColumn: Int64; AData: PByte; ACount: Integer)
      begin
        AState.Check;
        AddMd5(Contexts[AOutput], AData, ACount);
        Target.Position := DescriptionSize + AOutput * PacketSize + HeadSize + 4 + AColumn;
        Target.WriteBuffer(AData^, ACount);
      end, AState);
    for var I := 0 to Outputs - 1 do
    begin
      var Sum: TDigest;
      EndMd5(Contexts[I], @Sum);
      var Head := BytesOf(Magic) + BytesOfNumber(PacketSize, 8) + BytesOfDigest(Sum) + Heads[I];
      Target.Position := DescriptionSize + I * PacketSize;
      Target.WriteBuffer(Head[0], Length(Head));
    end;
    { at both ends: this file may be damaged too }
    var Description := Describe();
    Target.Position := 0;
    Target.WriteBuffer(Description[0], Length(Description));
    Target.Position := DescriptionSize + Outputs * PacketSize;
    Target.WriteBuffer(Description[0], Length(Description));
    FreeAndNil(Target);
    if not MoveFileEx(PChar(LongPath(Temporary)), PChar(LongPath(AName)), MOVEFILE_REPLACE_EXISTING) then
      raise EArchiveProblem.Create(Tr('파일을 만들 수 없습니다: ') + AName + ' ' + SysErrorMessage(GetLastError));
  except
    Target.Free;
    Winapi.Windows.DeleteFile(PChar(LongPath(Temporary)));
    Sources.Free;
    raise;
  end;
  Sources.Free;
end;

{ reading }

type
  TRecoverySet = class
  private
    FId: TDigest;
    FHasId: Boolean;
    FSliceSize: Int64;
    FOrder: TArray<TDigest>;
    FFound: TDictionary<string, TSetFile>;
    FSums: TDictionary<string, TArray<TSlice>>;
    FNames: TDictionary<string, string>;
    FMaker: string;
    procedure Take(const AKind: string; const ABody: TBytes);
    procedure ReadFile(const AName: string; AState: TJobState);
  public
    Files: TArray<TSetFile>;
    SliceCount: Integer;
    Slices: TArray<TRecoverySlice>;
    Sources: TSources;
    constructor Create(const AName: string; AState: TJobState);
    destructor Destroy; override;
    property SliceSize: Int64 read FSliceSize;
    property Maker: string read FMaker;
  end;

constructor TRecoverySet.Create(const AName: string; AState: TJobState);
begin
  inherited Create;
  NeedLibrary;
  FFound := TDictionary<string, TSetFile>.Create;
  FSums := TDictionary<string, TArray<TSlice>>.Create;
  FNames := TDictionary<string, string>.Create;
  Sources := TSources.Create;
  ReadFile(AName, AState);
  { others keep the recovery slices in files of their own: name.vol03+04.par2 }
  var Stem := ChangeFileExt(ExtractFileName(AName), '');
  if ContainsText(ExtractFileExt(Stem), '.vol') then
    Stem := ChangeFileExt(Stem, '');
  var Folder := ExtractFilePath(ExpandFileName(AName));
  var Search: TSearchRec;
  if FindFirst(Folder + '*' + RecoveryExtension, faAnyFile, Search) = 0 then
    try
      repeat
        if StartsText(Stem + '.', Search.Name) and not SameText(Search.Name, ExtractFileName(AName)) then
          ReadFile(Folder + Search.Name, AState);
      until FindNext(Search) <> 0;
    finally
      System.SysUtils.FindClose(Search);
    end;

  if FOrder = nil then
    raise EArchiveProblem.Create(Tr('복구 파일이 아니거나 손상되었습니다.'));
  var Listed := TDictionary<string, Boolean>.Create;
  try
    for var Id in FOrder do
      if not Listed.TryAdd(TextOf(Id), True) then
        raise EArchiveProblem.Create(Tr('복구 파일이 아니거나 손상되었습니다.'));
  finally
    Listed.Free;
  end;
  for var Id in FOrder do
  begin
    var Entry: TSetFile;
    if not FFound.TryGetValue(TextOf(Id), Entry) or not FSums.TryGetValue(TextOf(Id), Entry.Slices) or
      (Length(Entry.Slices) <> (Entry.Size + FSliceSize - 1) div FSliceSize) then
      raise EArchiveProblem.Create(Tr('복구 파일이 아니거나 손상되었습니다.'));
    var Name: string;
    if FNames.TryGetValue(TextOf(Id), Name) then
      Entry.Name := Name;
    { a name, never a path }
    Entry.Name := PlainName(ExtractFileName(StringReplace(Entry.Name, '/', '\', [rfReplaceAll])));
    Entry.First := SliceCount;
    Inc(SliceCount, Length(Entry.Slices));
    if SliceCount > SliceMost then
      raise EArchiveProblem.Create(Tr('복구 파일이 아니거나 손상되었습니다.'));
    Files := Files + [Entry];
  end;
  if SliceCount = 0 then
    raise EArchiveProblem.Create(Tr('복구 파일이 아니거나 손상되었습니다.'));
  { each once, and of the right size }
  var Kept := TList<TRecoverySlice>.Create;
  var Seen := TDictionary<Cardinal, Boolean>.Create;
  try
    for var Slice in Slices do
      if (Slice.Piece.Size = FSliceSize) and Seen.TryAdd(Slice.Exponent, True) then
        Kept.Add(Slice);
    Slices := Kept.ToArray;
  finally
    Seen.Free;
    Kept.Free;
  end;
end;

destructor TRecoverySet.Destroy;
begin
  Sources.Free;
  FNames.Free;
  FSums.Free;
  FFound.Free;
  inherited;
end;

procedure TRecoverySet.Take(const AKind: string; const ABody: TBytes);
begin
  if (AKind = KindMain) and (FOrder = nil) and (Length(ABody) >= 12) then
  begin
    FSliceSize := Le64(ABody, 0);
    var Count := Integer(Le32(ABody, 8));
    if (FSliceSize < 4) or (FSliceSize and 3 <> 0) or (FSliceSize > 1 shl 30) or (Count < 1) or
      (Count > (Length(ABody) - 12) div 16) then
      Exit;
    SetLength(FOrder, Count);
    Move(ABody[12], FOrder[0], Count * 16);
  end
  else if (AKind = KindFile) and (Length(ABody) >= 56) then
  begin
    var Entry := Default(TSetFile);
    Move(ABody[0], Entry.Id, 16);
    Move(ABody[16], Entry.Digest, 16);
    Move(ABody[32], Entry.Start, 16);
    Entry.Size := Le64(ABody, 48);
    var Count := Length(ABody) - 56;
    while (Count > 0) and (ABody[55 + Count] = 0) do
      Dec(Count);
    { older ones in the computer's page }
    try
      Entry.Name := TEncoding.UTF8.GetString(ABody, 56, Count);
    except
      Entry.Name := '';
    end;
    if (Entry.Name = '') or Entry.Name.Contains(#$FFFD) then
      Entry.Name := TEncoding.ANSI.GetString(ABody, 56, Count);
    if Entry.Size >= 0 then
      FFound.AddOrSetValue(TextOf(Entry.Id), Entry);
  end
  else if (AKind = KindSums) and (Length(ABody) >= 16) then
  begin
    var Id: TDigest;
    Move(ABody[0], Id, 16);
    var Sums: TArray<TSlice>;
    SetLength(Sums, (Length(ABody) - 16) div 20);
    for var I := 0 to High(Sums) do
    begin
      Move(ABody[16 + I * 20], Sums[I].Digest, 16);
      Move(ABody[32 + I * 20], Sums[I].Crc, 4);
    end;
    FSums.AddOrSetValue(TextOf(Id), Sums);
  end
  else if (AKind = KindName) and (Length(ABody) > 16) then
  begin
    var Id: TDigest;
    Move(ABody[0], Id, 16);
    FNames.AddOrSetValue(TextOf(Id), Utf16At(ABody, 16, (Length(ABody) - 16) div 2).TrimRight([#0]));
  end
  else if AKind = KindMaker then
    FMaker := TEncoding.ANSI.GetString(ABody).TrimRight([#0]);
end;

procedure TRecoverySet.ReadFile(const AName: string; AState: TJobState);
const
  BodyMost = 1 shl 26;
begin
  var Number := Sources.Add(AName);
  var Source := Sources.FStreams[Number];
  var Size := Source.Size;
  var Buffer: TBytes;
  SetLength(Buffer, 1 shl 18);
  var Head: TBytes;
  SetLength(Head, HeadSize);
  var Place: Int64 := 0;
  while Place + HeadSize <= Size do
  begin
    AState.Check;
    Source.Position := Place;
    Source.ReadBuffer(Head[0], HeadSize);
    var Count := Le64(Head, 8);
    if not HasMark(Head, 0, Magic) or (Count < HeadSize) or (Count and 3 <> 0) or (Count > Size - Place) then
    begin
      { damaged here: the next packet is somewhere behind }
      Source.Position := Place + 1;
      var Loaded := Source.Read(Buffer[0], Length(Buffer));
      var Next := -1;
      for var I := 0 to Loaded - 8 do
        if (Buffer[I] = Ord('P')) and HasMark(Buffer, I, Magic) then
        begin
          Next := I;
          Break;
        end;
      if Next >= 0 then
        Inc(Place, 1 + Next)
      else if Loaded < Length(Buffer) then
        Break
      else
        Inc(Place, Loaded - 7);
      Continue;
    end;

    var Kind := '';
    for var I := 48 to 63 do
      Kind := Kind + Char(Head[I]);
    var Known: TDigest;
    Move(Head[16], Known, 16);
    var Id: TDigest;
    Move(Head[32], Id, 16);
    var IsData := Kind = KindData;
    var Body: TBytes := nil;
    if not IsData and (Count <= BodyMost) then
      SetLength(Body, Count - HeadSize);
    var Sum: TMd5;
    StartMd5(Sum);
    AddMd5(Sum, @Head[32], 32);
    var Left := Count - HeadSize;
    var Exponent: Cardinal := 0;
    var Done := 0;
    while Left > 0 do
    begin
      AState.Check;
      var Part := Integer(Min(Left, Length(Buffer)));
      Source.ReadBuffer(Buffer[0], Part);
      AddMd5(Sum, @Buffer[0], Part);
      if IsData and (Done = 0) and (Part >= 4) then
        Exponent := PCardinal(@Buffer[0])^;
      if Body <> nil then
        Move(Buffer[0], Body[Done], Part);
      Done := Min(Int64(Done) + Part, High(Integer) - Length(Buffer));
      Dec(Left, Part);
    end;
    var Found: TDigest;
    EndMd5(Sum, @Found);
    if not Same(Known, Found) then
    begin
      Inc(Place);
      Continue;
    end;
    if not FHasId then
    begin
      FId := Id;
      FHasId := True;
    end;
    if Same(FId, Id) then
      if IsData then
      begin
        var Slice: TRecoverySlice;
        Slice.Exponent := Exponent;
        Slice.Piece.Source := Number;
        Slice.Piece.Position := Place + HeadSize + 4;
        Slice.Piece.Size := Count - HeadSize - 4;
        if Exponent < 65535 then
          Slices := Slices + [Slice];
      end
      else
        Take(Kind, Body);
    Inc(Place, Count);
  end;
end;

procedure RenewRecovery(const AArchive: string; AState: TJobState);
begin
  var Name := RecoveryNameOf(AArchive);
  if not FileExists(Name) then
    Exit;
  var Percent := 0;
  try
    var Known := TRecoverySet.Create(Name, AState);
    try
      if Known.Maker = Maker then
        Percent := Max(Round(Length(Known.Slices) * 100 / Known.SliceCount), 1);
    finally
      Known.Free;
    end;
    if Percent > 0 then
    begin
      AState.Title := Tr('복구 파일 만드는 중');
      CreateRecovery(TVolumes.PartsOf(AArchive), Name, Percent, AState);
      Exit;
    end;
  except
    { damaged, or cancelled }
    on Exception do ;
  end;
  AState.AddNote(Tr('복구 파일은 바꾸기 전의 내용으로 만든 것입니다. 새로 만드세요: ') + ExtractFileName(Name));
end;

{ repairing }

type
  TFinder = class
  private
    FSet: TRecoverySet;
    FSources: TSources;
    FState: TJobState;
    { slices that look the same: the first of them, and each one's next }
    FByDigest: TDictionary<string, Integer>;
    FNext: TArray<Integer>;
    FLock: TObject;
    function Take(const ADigest: TDigest; const APiece: TPiece): Boolean;
    procedure LookAside(ASource: Integer; const ACovered: TArray<Int64>);
  public
    { Source -1: nowhere }
    Places: TArray<TPiece>;
    constructor Create(ASet: TRecoverySet; ASources: TSources; AState: TJobState);
    destructor Destroy; override;
    { AFile: which one it should be }
    procedure Look(const APath: string; AFile: Integer);
    function Missing: TArray<Integer>;
  end;

constructor TFinder.Create(ASet: TRecoverySet; ASources: TSources; AState: TJobState);
begin
  inherited Create;
  FSet := ASet;
  FSources := ASources;
  FState := AState;
  FLock := TObject.Create;
  FByDigest := TDictionary<string, Integer>.Create;
  SetLength(FNext, ASet.SliceCount);
  SetLength(Places, ASet.SliceCount);
  for var Entry in ASet.Files do
    for var I := 0 to High(Entry.Slices) do
    begin
      var Number := Entry.First + I;
      Places[Number].Source := -1;
      var Key := TextOf(Entry.Slices[I].Digest);
      if not FByDigest.TryGetValue(Key, FNext[Number]) then
        FNext[Number] := -1;
      FByDigest.AddOrSetValue(Key, Number);
    end;
end;

destructor TFinder.Destroy;
begin
  FByDigest.Free;
  FLock.Free;
  inherited;
end;

function TFinder.Take(const ADigest: TDigest; const APiece: TPiece): Boolean;
begin
  var Number: Integer;
  Result := FByDigest.TryGetValue(TextOf(ADigest), Number);
  if not Result then
    Exit;
  TMonitor.Enter(FLock);
  try
    while Number >= 0 do
    begin
      if Places[Number].Source < 0 then
        Places[Number] := APiece;
      Number := FNext[Number];
    end;
  finally
    TMonitor.Exit(FLock);
  end;
end;

function TFinder.Missing: TArray<Integer>;
begin
  Result := nil;
  for var I := 0 to High(Places) do
    if Places[I].Source < 0 then
      Result := Result + [I];
end;

procedure TFinder.Look(const APath: string; AFile: Integer);
begin
  var Number := FSources.Add(APath);
  var Size := FSources.FStreams[Number].Size;
  var Entry := FSet.Files[AFile];
  var SliceSize := FSet.SliceSize;
  { first where they should be }
  var Covered: TArray<Int64>;
  SetLength(Covered, Length(Entry.Slices));
  var Runs := Min(ProcessorCount, 8);
  var Next := -1;
  { a place the disk does not give is one that is missing }
  var Unreadable := False;
  ForEachIndex(Runs, Runs,
    procedure(ARun: Integer)
    begin
      var Stream := TFileStream.Create(LongPath(APath), fmOpenRead or fmShareDenyWrite);
      try
        var Buffer: TBytes;
        SetLength(Buffer, SliceSize);
        while True do
        begin
          FState.Check;
          var I := AtomicIncrement(Next);
          if I > High(Entry.Slices) then
            Break;
          Covered[I] := -1;
          var Piece: TPiece;
          Piece.Source := Number;
          Piece.Position := I * SliceSize;
          Piece.Size := Min(SliceSize, Entry.Size - Piece.Position);
          if Piece.Position + Piece.Size <= Size then
          begin
            var Loaded := False;
            try
              Stream.Position := Piece.Position;
              Stream.ReadBuffer(Buffer[0], Piece.Size);
              Loaded := True;
            except
              on EStreamError do
                Unreadable := True;
            end;
            if Piece.Size < SliceSize then
              FillChar(Buffer[Piece.Size], SliceSize - Piece.Size, 0);
            if Loaded and Take(DigestOf(@Buffer[0], SliceSize), Piece) then
              Covered[I] := Piece.Position;
          end;
          FState.Advance(Piece.Size);
        end;
      finally
        Stream.Free;
      end;
    end);

  { its end is where the file ends, when something is missing or too much before it }
  var Tail := Entry.Size mod SliceSize;
  if (Size <> Entry.Size) and (Tail > 0) and (Size >= Tail) and (Places[Entry.First + High(Entry.Slices)].Source < 0) then
  begin
    var Piece: TPiece;
    Piece.Source := Number;
    Piece.Position := Size - Tail;
    Piece.Size := Tail;
    var Buffer: TBytes;
    SetLength(Buffer, SliceSize);
    try
      FSources.Read(Piece, 0, @Buffer[0], SliceSize);
      Take(DigestOf(@Buffer[0], SliceSize), Piece);
    except
      on EStreamError do
        Unreadable := True;
    end;
  end;
  { through a mapping such a place would end the program }
  if Unreadable then
    Exit;
  for var I := 0 to High(Entry.Slices) do
    if Places[Entry.First + I].Source < 0 then
    begin
      LookAside(Number, Covered);
      Break;
    end;
end;

{ between the slices that were found: some bytes too many or too few move all that follows }
procedure TFinder.LookAside(ASource: Integer; const ACovered: TArray<Int64>);
const
  StepSize = 1 shl 26;
begin
  var SliceSize := FSet.SliceSize;
  var Size := FSources.FStreams[ASource].Size;
  if Size < SliceSize then
    Exit;
  var Crcs: TArray<Cardinal> := nil;
  for var Entry in FSet.Files do
    for var I := 0 to High(Entry.Slices) do
      if (Places[Entry.First + I].Source < 0) and ((I + 1) * SliceSize <= Entry.Size) then
        Crcs := Crcs + [Entry.Slices[I].Crc];
  if Crcs = nil then
    Exit;

  var Mapping := CreateFileMapping(TFileStream(FSources.FStreams[ASource]).Handle, nil, PAGE_READONLY, 0, 0, nil);
  if Mapping = 0 then
    Exit;
  var Data: PByte := MapViewOfFile(Mapping, FILE_MAP_READ, 0, 0, 0);
  var Search := OpenSearch(SliceSize, Crcs);
  try
    if (Data = nil) or (Search = nil) then
      Exit;
    var From: Int64 := 0;
    var Index := 0;
    while From + SliceSize <= Size do
    begin
      while (Index <= High(ACovered)) and (ACovered[Index] < From) do
        Inc(Index);
      var Stop := if Index <= High(ACovered) then ACovered[Index] else Size;
      while From + SliceSize <= Stop do
      begin
        FState.Check;
        var Crc: Cardinal;
        var Limit := From + StepSize;
        var Place := StepSearch(Search, Data, Stop, From, Limit, Crc);
        if Place = -1 then
          Break;
        if Place = -2 then
        begin
          From := Limit;
          Continue;
        end;
        var Piece: TPiece;
        Piece.Source := ASource;
        Piece.Position := Place;
        Piece.Size := SliceSize;
        From := if Take(DigestOf(Data + Place, SliceSize), Piece) then Place + SliceSize else Place + 1;
      end;
      if Stop = Size then
        Break;
      From := Stop + SliceSize;
    end;
  finally
    if Search <> nil then
      CloseSearch(Search);
    if Data <> nil then
      UnmapViewOfFile(Data);
    CloseHandle(Mapping);
  end;
end;

{ rows of AUsed recovery slices: what each of them counts in each of the missing slices. AUsed is chosen here }
function Solve(const AMissing: TArray<Integer>; const AInputLogs: TArray<Cardinal>; const ASlices: TArray<TRecoverySlice>;
  out AUsed: TArray<Integer>; AState: TJobState): TArray<TArray<Word>>;
begin
  var Count := Length(AMissing);
  { the left half becomes the unit matrix, the right half what is looked for }
  var Rows: TArray<TArray<Word>>;
  SetLength(Rows, Count);
  SetLength(AUsed, Count);
  var Taken := 0;
  { the pivots' columns are in order; a recovery slice that brings nothing new is left out }
  var Lead: TArray<Integer>;
  SetLength(Lead, Count);
  for var Candidate := 0 to High(ASlices) do
  begin
    AState.Check;
    if Taken = Count then
      Break;
    var Row: TArray<Word> := nil;
    SetLength(Row, Count * 2);
    for var I := 0 to Count - 1 do
      Row[I] := PowerOf(AInputLogs[AMissing[I]], ASlices[Candidate].Exponent);
    Row[Count + Taken] := 1;
    for var I := 0 to Taken - 1 do
      AddProduct(@Row[0], @Rows[I][0], Count * 4, Row[Lead[I]]);
    var Place := 0;
    while (Place < Count) and (Row[Place] = 0) do
      Inc(Place);
    if Place = Count then
      Continue;
    var Inverse := Powers[(65535 - Logs[Row[Place]]) mod 65535];
    for var I := 0 to Count * 2 - 1 do
      Row[I] := Product(Row[I], Inverse);
    for var I := 0 to Taken - 1 do
      AddProduct(@Rows[I][0], @Row[0], Count * 4, Rows[I][Place]);
    Rows[Taken] := Row;
    Lead[Taken] := Place;
    AUsed[Taken] := Candidate;
    Inc(Taken);
  end;
  if Taken < Count then
    raise EArchiveProblem.Create(Tr('복구 파일이 부족해 복구할 수 없습니다.'));
  Result := nil;
  SetLength(Result, Count);
  for var I := 0 to Count - 1 do
    Result[Lead[I]] := Copy(Rows[I], Count, Count);
end;

function RepairByRecovery(const ARecovery, ADamaged, ATarget: string; AState: TJobState): TRecoveryReport;
var
  Targets: TObjectList<TFileStream>;
  Temporaries: TArray<string>;
begin
  Result := Default(TRecoveryReport);
  var Sources := TSources.Create;
  var Finder: TFinder := nil;
  var Known: TRecoverySet := nil;
  Targets := TObjectList<TFileStream>.Create;
  try
    Known := TRecoverySet.Create(ARecovery, AState);
    var Total: Int64 := 0;
    for var Entry in Known.Files do
      Inc(Total, Entry.Size);
    AState.Title := Tr('손상된 곳을 찾는 중');
    AState.Start(Total);
    Finder := TFinder.Create(Known, Sources, AState);
    var Folder := ExtractFilePath(ExpandFileName(ARecovery));
    var Wrong: TArray<Boolean>;
    SetLength(Wrong, Length(Known.Files));
    for var I := 0 to High(Known.Files) do
    begin
      AState.Current := Known.Files[I].Name;
      var Path := Folder + Known.Files[I].Name;
      { it may have got another name }
      if (Length(Known.Files) = 1) and (ADamaged <> '') and not SameText(ExtractFileExt(ADamaged), RecoveryExtension) then
        Path := ADamaged;
      Wrong[I] := not FileExists(Path);
      if Wrong[I] then
        Continue;
      Finder.Look(Path, I);
      Wrong[I] := Sources.FStreams.Last.Size <> Known.Files[I].Size;
      for var J := 0 to High(Known.Files[I].Slices) do
      begin
        var Place := Finder.Places[Known.Files[I].First + J];
        { a slice like it may have been found first somewhere else }
        if Place.Source < 0 then
          Wrong[I] := True;
      end;
      if not Wrong[I] and (Sources.FStreams.Last.Size > 0) then
      begin
        { all there, but in their places? }
        var Sum: TMd5;
        StartMd5(Sum);
        var Stream := Sources.FStreams.Last;
        Stream.Position := 0;
        var Buffer: TBytes;
        SetLength(Buffer, 1 shl 20);
        while True do
        begin
          AState.Check;
          var Count := Stream.Read(Buffer[0], Length(Buffer));
          if Count <= 0 then
            Break;
          AddMd5(Sum, @Buffer[0], Count);
        end;
        var Found: TDigest;
        EndMd5(Sum, @Found);
        Wrong[I] := not Same(Found, Known.Files[I].Digest);
      end;
    end;
    for var I := 0 to High(Known.Files) do
      if Wrong[I] then
        Result.DamagedFiles := Result.DamagedFiles + [Known.Files[I].Name];
    var Missing := Finder.Missing;
    Result.Slices := Known.SliceCount;
    Result.Missing := Length(Missing);
    Result.Available := Length(Known.Slices);
    if Result.DamagedFiles = nil then
      Exit;
    if Result.Missing > Result.Available then
      raise EArchiveProblem.Create(Tr('손상된 곳이 너무 많습니다. 조각 %s개가 없는데 복구 조각은 %s개입니다.',
        [Result.Missing.ToString, Result.Available.ToString]));

    { how the missing ones come from what is there }
    var InputLogs := FactorLogs(Known.SliceCount);
    var Used: TArray<Integer>;
    var Inverse := Solve(Missing, InputLogs, Known.Slices, Used, AState);
    var Inputs: TArray<TPiece> := nil;
    var Factors: TArray<TArray<Word>>;
    SetLength(Factors, Length(Missing));
    if Missing <> nil then
    begin
      SetLength(Inputs, Known.SliceCount - Length(Missing) + Length(Used));
      { an even number: AddProduct takes four bytes at a time }
      var Width := (Length(Inputs) + 1) and not 1;
      for var I := 0 to High(Factors) do
        SetLength(Factors[I], Width);
      { what each input counts in each recovery slice }
      var Shares: TArray<TArray<Word>>;
      SetLength(Shares, Length(Used));
      for var K := 0 to High(Used) do
        SetLength(Shares[K], Width);
      var Count := 0;
      for var I := 0 to Known.SliceCount - 1 do
      begin
        if Finder.Places[I].Source < 0 then
          Continue;
        Inputs[Count] := Finder.Places[I];
        for var K := 0 to High(Used) do
          Shares[K][Count] := PowerOf(InputLogs[I], Known.Slices[Used[K]].Exponent);
        Inc(Count);
      end;
      ForEachIndex(Length(Factors), ProcessorCount,
        procedure(AIndex: Integer)
        begin
          AState.Check;
          for var K := 0 to High(Used) do
            AddProduct(@Factors[AIndex][0], @Shares[K][0], Width * 2, Inverse[AIndex][K]);
        end);
      { they are in files of their own }
      for var K := 0 to High(Used) do
      begin
        Inputs[Count] := Known.Slices[Used[K]].Piece;
        var Name := Known.Sources.Names[Inputs[Count].Source];
        var Number := Sources.Names.IndexOf(Name);
        Inputs[Count].Source := if Number >= 0 then Number else Sources.Add(Name);
        for var J := 0 to High(Factors) do
          Factors[J][Count] := Inverse[J][K];
        Inc(Count);
      end;
    end;

    { all files, also those that were whole: together they are the archive }
    var Several := Length(Known.Files) > 1;
    var Target := ATarget;
    if Several and not DirectoryExists(Target) then
      Target := UnusedPath(ChangeFileExt(Target, ''));
    var Names: TArray<string> := nil;
    for var Entry in Known.Files do
      Names := Names + [if Several then IncludeTrailingPathDelimiter(Target) + Entry.Name else Target];
    for var Name in Names do
      for var Other in Sources.Names do
        if SameText(ExpandFileName(Name), ExpandFileName(Other)) then
          raise EArchiveProblem.Create(Tr('복구된 파일은 다른 이름으로 저장해야 합니다.'));
    ForceDirectories(LongPath(ExtractFileDir(ExpandFileName(Names[0]))));
    AState.Title := Tr('복구하는 중');
    AState.Start(2 * Total + Length(Inputs) * Known.SliceSize);
    var Buffer: TBytes;
    SetLength(Buffer, Known.SliceSize);
    for var I := 0 to High(Known.Files) do
    begin
      var Temporary := Names[I] + TemporaryExtension;
      Targets.Add(TFileStream.Create(LongPath(Temporary), fmCreate));
      Temporaries := Temporaries + [Temporary];
      var Entry := Known.Files[I];
      Targets[I].Size := Entry.Size;
      for var J := 0 to High(Entry.Slices) do
      begin
        AState.Check;
        var Count := Min(Known.SliceSize, Entry.Size - J * Known.SliceSize);
        var Place := Finder.Places[Entry.First + J];
        if Place.Source >= 0 then
        begin
          Sources.Read(Place, 0, @Buffer[0], Count);
          Targets[I].Position := J * Known.SliceSize;
          Targets[I].WriteBuffer(Buffer[0], Count);
        end;
        AState.Advance(Count);
      end;
    end;
    if Missing <> nil then
      Combine(Sources, Inputs, Length(Missing), Known.SliceSize, ColumnSize(Known.SliceSize, Length(Missing)),
        function(AOutput, AInput: Integer): Word
        begin
          Result := Factors[AOutput][AInput];
        end, nil,
        procedure(AOutput: Integer; AColumn: Int64; AData: PByte; ACount: Integer)
        begin
          AState.Check;
          var Index := High(Known.Files);
          while Known.Files[Index].First > Missing[AOutput] do
            Dec(Index);
          { a file without contents has the number of the next one's first }
          while Missing[AOutput] - Known.Files[Index].First > High(Known.Files[Index].Slices) do
            Dec(Index);
          var Position := (Missing[AOutput] - Known.Files[Index].First) * Known.SliceSize + AColumn;
          var Count := Min(ACount, Known.Files[Index].Size - Position);
          if Count <= 0 then
            Exit;
          Targets[Index].Position := Position;
          Targets[Index].WriteBuffer(AData^, Count);
        end, AState);

    { only what is known to be right gets its name }
    SetLength(Buffer, 1 shl 20);
    for var I := 0 to High(Known.Files) do
    begin
      var Sum: TMd5;
      StartMd5(Sum);
      Targets[I].Position := 0;
      while True do
      begin
        AState.Check;
        var Count := Targets[I].Read(Buffer[0], Length(Buffer));
        if Count <= 0 then
          Break;
        AddMd5(Sum, @Buffer[0], Count);
        AState.Advance(Count);
      end;
      var Found: TDigest;
      EndMd5(Sum, @Found);
      if not Same(Found, Known.Files[I].Digest) then
        raise EArchiveProblem.Create(Tr('복구한 내용이 원래와 다릅니다. 복구 파일이 손상된 것 같습니다.'));
    end;
    Targets.Clear;
    for var I := 0 to High(Names) do
      if not MoveFileEx(PChar(LongPath(Temporaries[I])), PChar(LongPath(Names[I])), MOVEFILE_REPLACE_EXISTING) then
        raise EArchiveProblem.Create(Tr('파일을 만들 수 없습니다: ') + Names[I] + ' ' + SysErrorMessage(GetLastError));
    Temporaries := nil;
    Result.Written := Names;
  finally
    Targets.Free;
    for var Temporary in Temporaries do
      Winapi.Windows.DeleteFile(PChar(LongPath(Temporary)));
    Known.Free;
    Finder.Free;
    Sources.Free;
  end;
end;

initialization
  MakeTables;

end.
