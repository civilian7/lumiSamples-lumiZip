unit LumiZip.LockedParts;

{ What an archive with a password is put together from for the library (LumiZip.Locked): stretches of its file, decrypted
  and unpacked as they are read, and headers written anew. And the reader for the fields of the old ones. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.Generics.Collections,
  LumiZip.Coders,
  LumiZip.Crypto,
  LumiZip.Volumes;
{$ENDREGION}

const
  BlockSize = 16;
  SevenZipMark: array[0..5] of Byte = ($37, $7A, $BC, $AF, $27, $1C);
  RarMark: array[0..6] of Byte = ($52, $61, $72, $21, $1A, $07, $00);
  Rar5Mark: array[0..7] of Byte = ($52, $61, $72, $21, $1A, $07, $01, $00);

type
  { data that was encrypted in one go. RAR's goes on in the next volume }
  TLockedRun = class
  public
    type
      TPiece = record
        Place, Size: Int64;
      end;
  public
    Salt: TBytes;
    { RAR 3 and 4 get it from the password }
    Vector: TBytes;
    Power: Integer;
    { what the password must give; nil: not told }
    Check: TBytes;
    Pieces: TArray<TPiece>;
    procedure Add(APlace, ASize: Int64);
    function Size: Int64;
  end;

  TSolidFiles = class;

  { a stretch of the view: Data, or Size bytes of a run from Place, or (no run) of the file from Place }
  TViewPart = record
    Data: TBytes;
    Run: TLockedRun;
    Place: Int64;
    Size: Int64;
    { nil: as it is. Else PackedSize bytes are there, and Size is what these make of them }
    Coders: TArray<TCoderUse>;
    PackedSize: Int64;
    { nil: as above. Else Size is the unpacked size of its file SolidIndex }
    Solid: TSolidFiles;
    SolidIndex: Integer;
  end;

  { the files of a solid RAR 4: one goes on where the one before it ended, so they are unpacked in a row }
  TSolidFile = record
    { its packed bytes, one stretch in each volume }
    Pieces: TArray<TViewPart>;
    Size: Int64;
    GoesOn: Boolean;
  end;

  TSolidFiles = class(TList<TSolidFile>)
  end;

  { decrypts any stretch of a run }
  TRunReader = class
  private
    FFile: TStream;
    FRun: TLockedRun;
    FKey: TCbcKey;
    FVector: TBytes;
    FBuffer: TBytes;
    function ReadRaw(APlace: Int64; ABuffer: PByte; ACount: Integer): Integer;
  public
    constructor Create(AFile: TStream; ARun: TLockedRun; const AKeys: TPasswordKeys);
    destructor Destroy; override;
    function Read(APlace: Int64; ABuffer: PByte; ACount: Integer): Integer;
  end;

  TKeysOfRun = reference to function(ARun: TLockedRun): TPasswordKeys;

  { the fields of a header; past its end is an error }
  TByteReader = record
    Data: TBytes;
    Place: Integer;
    procedure Start(const AData: TBytes);
    procedure Skip(ACount: Int64);
    function Take(ACount: Int64): TBytes;
    function Next: Byte;
    { 7z: the high bits of the first byte tell how many follow }
    function Number: Int64;
    { a number of things that are there one by one }
    function Count: Integer;
    { the same, of things each of which takes a byte or more of what follows }
    function Listed: Integer;
    { RAR 5: 7 bits in each byte, the lowest first }
    function Variable: Int64;
    function Bits(ACount: Integer): TArray<Boolean>;
    { 7z: one for all when they are all set }
    function OptionalBits(ACount: Integer): TArray<Boolean>;
    function Ended: Boolean;
  end;

procedure Damaged;
procedure Unsupported;
function PaddedSize(ASize: Int64): Int64;
function DataPart(const AData: TBytes): TViewPart;
{ fewer at the end of the file }
function ReadAt(AFile: TStream; APlace: Int64; ACount: Integer): TBytes;
{ ARun nil: of the file }
function StretchPart(ARun: TLockedRun; APlace, ASize: Int64): TViewPart;
{ takes the file over, unless it raises. AKeysOf nil: only what is not encrypted will be read }
function OpenView(AFile: TVolumeReader; const AParts: TArray<TViewPart>; const AKeysOf: TKeysOfRun): TStream;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  LumiZip.Types,
  LumiZip.Codec,
  LumiZip.Decoders;
{$ENDREGION}

procedure Damaged;
begin
  raise EArchiveProblem.Create(Tr('파일이 손상되었습니다.'));
end;

procedure Unsupported;
begin
  raise EArchiveProblem.Create(Tr('지원하지 않는 암호 알고리즘입니다.'));
end;

function PaddedSize(ASize: Int64): Int64;
begin
  Result := (ASize + BlockSize - 1) and not Int64(BlockSize - 1);
end;

function ReadAt(AFile: TStream; APlace: Int64; ACount: Integer): TBytes;
begin
  SetLength(Result, ACount);
  AFile.Position := APlace;
  if ACount > 0 then
    SetLength(Result, Max(AFile.Read(Result[0], ACount), 0));
end;

function DataPart(const AData: TBytes): TViewPart;
begin
  Result := Default(TViewPart);
  Result.Data := AData;
  Result.Size := Length(AData);
end;

function StretchPart(ARun: TLockedRun; APlace, ASize: Int64): TViewPart;
begin
  Result := Default(TViewPart);
  Result.Run := ARun;
  Result.Place := APlace;
  Result.Size := ASize;
end;

{ TLockedRun }

procedure TLockedRun.Add(APlace, ASize: Int64);
begin
  var Piece: TPiece;
  Piece.Place := APlace;
  Piece.Size := ASize;
  Pieces := Pieces + [Piece];
end;

function TLockedRun.Size: Int64;
begin
  Result := 0;
  for var Piece in Pieces do
    Inc(Result, Piece.Size);
end;

{ TRunReader }

constructor TRunReader.Create(AFile: TStream; ARun: TLockedRun; const AKeys: TPasswordKeys);
begin
  inherited Create;
  FFile := AFile;
  FRun := ARun;
  FVector := if AKeys.Vector <> nil then AKeys.Vector else ARun.Vector;
  FKey := TCbcKey.Create(AKeys.Key);
end;

destructor TRunReader.Destroy;
begin
  FKey.Free;
  inherited;
end;

function TRunReader.ReadRaw(APlace: Int64; ABuffer: PByte; ACount: Integer): Integer;
begin
  Result := 0;
  var Start: Int64 := 0;
  for var Piece in FRun.Pieces do
  begin
    if (Result < ACount) and (APlace + Result < Start + Piece.Size) then
    begin
      var Within := APlace + Result - Start;
      var Count := Min(Int64(ACount - Result), Piece.Size - Within);
      FFile.Position := Piece.Place + Within;
      var Taken := FFile.Read(ABuffer[Result], Count);
      Inc(Result, Max(Taken, 0));
      if Taken < Count then
        Exit;
    end;
    Inc(Start, Piece.Size);
  end;
end;

function TRunReader.Read(APlace: Int64; ABuffer: PByte; ACount: Integer): Integer;
begin
  { from the block before the first one, whose bytes are needed to decrypt that }
  var First := APlace and not Int64(BlockSize - 1);
  var Before := if First = 0 then 0 else BlockSize;
  var Wanted := Integer(PaddedSize(APlace + ACount) - First) + Before;
  if Length(FBuffer) < Wanted then
    SetLength(FBuffer, Wanted);
  var Count := ReadRaw(First - Before, @FBuffer[0], Wanted) - Before;
  Count := Count and not (BlockSize - 1);
  var Skipped := Integer(APlace - First);
  Result := EnsureRange(Count - Skipped, 0, ACount);
  if Result = 0 then
    Exit;
  FKey.Decrypt(if Before = 0 then FVector else Copy(FBuffer, 0, BlockSize), @FBuffer[Before], Count);
  Move(FBuffer[Before + Skipped], ABuffer^, Result);
end;

{ TLockedView }

type
  { the packed bytes of a part with coders }
  TPartInput = class(TByteSource)
  private
    FFile: TStream;
    { nil: not encrypted }
    FReader: TRunReader;
    FPlace, FLeft: Int64;
  public
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
  end;

  { what comes out of them, read from the start to the end }
  TUnpackedPart = class
  private
    FInput: TPartInput;
    FChain: TCoderChain;
    FPosition: Int64;
  public
    constructor Create(AFile: TStream; AReader: TRunReader; const APart: TViewPart);
    destructor Destroy; override;
    function Read(APlace: Int64; ABuffer: PByte; ACount: Integer): Integer;
  end;

  TSolidReader = class;

  TLockedView = class(TStream)
  private
    FFile: TVolumeReader;
    FSolid: TSolidReader;
    FParts: TArray<TViewPart>;
    { where each part begins, and the end }
    FStarts: TArray<Int64>;
    FReaders: TObjectDictionary<TLockedRun, TRunReader>;
    { the part with coders that was read last: one may need much memory }
    FUnpacked: TUnpackedPart;
    FUnpackedIndex: Integer;
    FPosition: Int64;
    function ReadUnpacked(AIndex: Integer; AReader: TRunReader; APlace: Int64; ABuffer: PByte;
      ACount: Integer): Integer;
  protected
    function GetSize: Int64; override;
  public
    constructor Create(AFile: TVolumeReader; const AParts: TArray<TViewPart>);
    destructor Destroy; override;
    function Read(var ABuffer; ACount: Longint): Longint; override;
    function Write(const ABuffer; ACount: Longint): Longint; override;
    function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
  end;

  { unpacks the files of a solid archive from the first to the last; back to one before means from the start again }
  TSolidReader = class
  private
    FView: TLockedView;
    FFiles: TSolidFiles;
    FContext: Pointer;
    { the file that is being unpacked, and how far }
    FIndex: Integer;
    FPosition: Int64;
    FPiece: Integer;
    FInput: TPartInput;
    { from here on nothing comes out: zeros, which the checksums tell }
    FDamaged: Boolean;
    FUnsupported: Boolean;
    { of reading the packed bytes }
    FFailure: string;
    FPassed: TBytes;
    procedure StartFile(AIndex: Integer);
    function NextPacked(ABuffer: PByte; ACount: Integer): Integer;
    function Unpack(ABuffer: PByte; ACount: Integer): Integer;
    procedure Pass(ATo: Int64);
  public
    constructor Create(AView: TLockedView; AFiles: TSolidFiles);
    destructor Destroy; override;
    procedure Read(AIndex: Integer; APlace: Int64; ABuffer: PByte; ACount: Integer);
  end;

function TPartInput.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  var Count := Integer(Min(Int64(ACount), FLeft));
  if Count <= 0 then
    Exit(0);
  if FReader <> nil then
    Result := FReader.Read(FPlace, ABuffer, Count)
  else
  begin
    FFile.Position := FPlace;
    Result := Max(FFile.Read(ABuffer^, Count), 0);
  end;
  Inc(FPlace, Result);
  Dec(FLeft, Result);
end;

constructor TUnpackedPart.Create(AFile: TStream; AReader: TRunReader; const APart: TViewPart);
begin
  inherited Create;
  FInput := TPartInput.Create;
  FInput.FFile := AFile;
  FInput.FReader := AReader;
  FInput.FPlace := APart.Place;
  FInput.FLeft := APart.PackedSize;
  FChain := TCoderChain.Create(FInput, APart.Coders);
end;

destructor TUnpackedPart.Destroy;
begin
  FChain.Free;
  FInput.Free;
  inherited;
end;

{ APlace: not before FPosition }
function TUnpackedPart.Read(APlace: Int64; ABuffer: PByte; ACount: Integer): Integer;
begin
  if FPosition < APlace then
  begin
    var Passed: TBytes;
    SetLength(Passed, 1 shl 16);
    while FPosition < APlace do
    begin
      var Count := FChain.Read(@Passed[0], Min(APlace - FPosition, Length(Passed)));
      if Count <= 0 then
        Damaged;
      Inc(FPosition, Count);
    end;
  end;
  Result := 0;
  while Result < ACount do
  begin
    var Count := FChain.Read(ABuffer + Result, ACount - Result);
    if Count <= 0 then
      Damaged;
    Inc(Result, Count);
    Inc(FPosition, Count);
  end;
end;

function TLockedView.ReadUnpacked(AIndex: Integer; AReader: TRunReader; APlace: Int64; ABuffer: PByte;
  ACount: Integer): Integer;
begin
  if (FUnpacked = nil) or (FUnpackedIndex <> AIndex) or (FUnpacked.FPosition > APlace) then
  begin
    FreeAndNil(FUnpacked);
    FUnpacked := TUnpackedPart.Create(FFile, AReader, FParts[AIndex]);
    FUnpackedIndex := AIndex;
  end;
  Result := FUnpacked.Read(APlace, ABuffer, ACount);
end;

{ TSolidReader }

function ReadSolid(AContext, ABuffer: Pointer; ASize: Int64): Int64; stdcall;
begin
  var Reader := TSolidReader(AContext);
  try
    Result := Reader.NextPacked(ABuffer, Min(ASize, Int64(High(Integer))));
  except
    { no exception goes through the library }
    on Problem: Exception do
    begin
      Reader.FFailure := Problem.Message;
      Result := -1;
    end;
  end;
end;

constructor TSolidReader.Create(AView: TLockedView; AFiles: TSolidFiles);
begin
  inherited Create;
  FView := AView;
  FFiles := AFiles;
  FIndex := -1;
  FInput := TPartInput.Create;
  SetLength(FPassed, 1 shl 16);
  FContext := OpenRar(ReadSolid, Self);
  if FContext = nil then
    raise EArchiveProblem.Create(Tr('데이터가 손상되었거나 메모리가 모자랍니다.'));
end;

destructor TSolidReader.Destroy;
begin
  CloseRar(FContext);
  FInput.Free;
  inherited;
end;

function TSolidReader.NextPacked(ABuffer: PByte; ACount: Integer): Integer;
begin
  Result := 0;
  while Result = 0 do
  begin
    Result := FInput.Read(ABuffer, ACount);
    if (Result > 0) or (FPiece = Length(FFiles[FIndex].Pieces)) then
      Exit;
    var Piece := FFiles[FIndex].Pieces[FPiece];
    Inc(FPiece);
    FInput.FFile := FView.FFile;
    if Piece.Run = nil then
      FInput.FReader := nil
    else
      FInput.FReader := FView.FReaders[Piece.Run];
    FInput.FPlace := Piece.Place;
    FInput.FLeft := Piece.Size;
  end;
end;

procedure TSolidReader.StartFile(AIndex: Integer);
begin
  FIndex := AIndex;
  FPosition := 0;
  FPiece := 0;
  FInput.FLeft := 0;
  if not FFiles[AIndex].GoesOn then
    FDamaged := False;
  if not FDamaged then
    StartRar(FContext, FFiles[AIndex].Size, FFiles[AIndex].GoesOn);
end;

function TSolidReader.Unpack(ABuffer: PByte; ACount: Integer): Integer;
begin
  Result := if FDamaged then -1 else StepRar(FContext, ABuffer, ACount);
  if FFailure <> '' then
    raise EArchiveProblem.Create(FFailure);
  FUnsupported := FUnsupported or (Result = -2);
  if FUnsupported then
    raise EArchiveProblem.Create(Tr('지원하지 않는 압축 방식입니다.'));
  if Result > 0 then
    Exit;
  FDamaged := True;
  FillChar(ABuffer^, ACount, 0);
  Result := ACount;
end;

procedure TSolidReader.Pass(ATo: Int64);
begin
  while FPosition < ATo do
    Inc(FPosition, Unpack(@FPassed[0], Min(ATo - FPosition, Int64(Length(FPassed)))));
end;

procedure TSolidReader.Read(AIndex: Integer; APlace: Int64; ABuffer: PByte; ACount: Integer);
begin
  if (FIndex < 0) or (AIndex < FIndex) or (AIndex = FIndex) and (APlace < FPosition) then
  begin
    var First := AIndex;
    while (First > 0) and FFiles[First].GoesOn do
      Dec(First);
    StartFile(First);
  end;
  while FIndex < AIndex do
  begin
    Pass(FFiles[FIndex].Size);
    { its end mark tells how the next one begins }
    if not FDamaged then
      StepRar(FContext, @FPassed[0], 1);
    StartFile(FIndex + 1);
  end;
  Pass(APlace);
  while ACount > 0 do
  begin
    var Count := Unpack(ABuffer, ACount);
    Inc(FPosition, Count);
    Inc(ABuffer, Count);
    Dec(ACount, Count);
  end;
end;

constructor TLockedView.Create(AFile: TVolumeReader; const AParts: TArray<TViewPart>);
begin
  inherited Create;
  FReaders := TObjectDictionary<TLockedRun, TRunReader>.Create([doOwnsValues]);
  FParts := AParts;
  SetLength(FStarts, Length(FParts) + 1);
  for var I := 0 to High(FParts) do
  begin
    if (FParts[I].Size < 0) or (FParts[I].Size > High(Int64) - FStarts[I]) then
      Damaged;
    FStarts[I + 1] := FStarts[I] + FParts[I].Size;
  end;
  { from here on it is the view's }
  FFile := AFile;
end;

destructor TLockedView.Destroy;
begin
  FSolid.Free;
  FUnpacked.Free;
  FReaders.Free;
  FFile.Free;
  inherited;
end;

function TLockedView.GetSize: Int64;
begin
  Result := FStarts[High(FStarts)];
end;

function TLockedView.Read(var ABuffer; ACount: Longint): Longint;
begin
  Result := 0;
  if FPosition >= Size then
    Exit;
  var Low := 0;
  var High := Length(FParts) - 1;
  while Low < High do
  begin
    var Middle := (Low + High + 1) div 2;
    if FStarts[Middle] <= FPosition then
      Low := Middle
    else
      High := Middle - 1;
  end;

  while (Result < ACount) and (Low < Length(FParts)) do
  begin
    var Part := FParts[Low];
    var Within := FPosition - FStarts[Low];
    var Count := Integer(EnsureRange(Part.Size - Within, 0, ACount - Result));
    var Target := PByte(@ABuffer) + Result;
    var Taken := Count;
    if Count > 0 then
      if Part.Data <> nil then
        Move(Part.Data[Within], Target^, Count)
      else
      begin
        var Reader: TRunReader := nil;
        if (Part.Run <> nil) and not FReaders.TryGetValue(Part.Run, Reader) then
          Reader := nil;
        if Part.Solid <> nil then
        begin
          if (Part.Run <> nil) and (Reader = nil) then
            FillChar(Target^, Count, 0)
          else
          begin
            if FSolid = nil then
              FSolid := TSolidReader.Create(Self, Part.Solid);
            FSolid.Read(Part.SolidIndex, Within, Target, Count);
          end;
        end
        else if Part.Coders <> nil then
        begin
          if (Part.Run <> nil) and (Reader = nil) then
            FillChar(Target^, Count, 0)
          else
            Taken := ReadUnpacked(Low, Reader, Within, Target, Count);
        end
        else if Reader <> nil then
          Taken := Reader.Read(Part.Place + Within, Target, Count)
        else
        begin
          { of a run without a key: as it is, to be passed over }
          FFile.Position := Part.Place + Within;
          Taken := Max(FFile.Read(Target^, Count), 0);
        end;
      end;
    Inc(Result, Taken);
    Inc(FPosition, Taken);
    if Taken < Count then
      Exit;
    Inc(Low);
  end;
end;

function TLockedView.Write(const ABuffer; ACount: Longint): Longint;
begin
  raise EStreamError.Create('TLockedView is read-only');
end;

function TLockedView.Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64;
begin
  case AOrigin of
    soBeginning: FPosition := AOffset;
    soCurrent: Inc(FPosition, AOffset);
    soEnd: FPosition := Size + AOffset;
  end;
  FPosition := Max(FPosition, 0);
  Result := FPosition;
end;

function OpenView(AFile: TVolumeReader; const AParts: TArray<TViewPart>; const AKeysOf: TKeysOfRun): TStream;
begin
  var View := TLockedView.Create(AFile, AParts);
  Result := View;
  if not Assigned(AKeysOf) then
    Exit;
  try
    for var Part in AParts do
      if (Part.Run <> nil) and not View.FReaders.ContainsKey(Part.Run) then
        View.FReaders.Add(Part.Run, TRunReader.Create(AFile, Part.Run, AKeysOf(Part.Run)));
  except
    { the caller has the file still }
    View.FFile := nil;
    View.Free;
    raise;
  end;
end;

{ TByteReader }

procedure TByteReader.Start(const AData: TBytes);
begin
  Data := AData;
  Place := 0;
end;

procedure TByteReader.Skip(ACount: Int64);
begin
  if (ACount < 0) or (ACount > Length(Data) - Place) then
    Damaged;
  Inc(Place, ACount);
end;

function TByteReader.Take(ACount: Int64): TBytes;
begin
  var First := Place;
  Skip(ACount);
  Result := Copy(Data, First, ACount);
end;

function TByteReader.Next: Byte;
begin
  Skip(1);
  Result := Data[Place - 1];
end;

function TByteReader.Number: Int64;
begin
  var First := Next;
  var Mask := $80;
  Result := 0;
  for var I := 0 to 7 do
  begin
    if First and Mask = 0 then
      Exit(Result or (Int64(First and (Mask - 1)) shl (8 * I)));
    Result := Result or (Int64(Next) shl (8 * I));
    Mask := Mask shr 1;
  end;
end;

function TByteReader.Count: Integer;
const
  { more than any archive has; keeps nonsense from taking all the memory }
  Most = 1 shl 26;
begin
  var Value := Number;
  if (Value < 0) or (Value > Most) then
    Damaged;
  Result := Value;
end;

function TByteReader.Listed: Integer;
begin
  Result := Count;
  if Result > Length(Data) - Place then
    Damaged;
end;

function TByteReader.Variable: Int64;
begin
  Result := 0;
  for var I := 0 to 9 do
  begin
    var Value := Next;
    Result := Result or (Int64(Value and $7F) shl (7 * I));
    if Value and $80 = 0 then
      Exit;
  end;
  Damaged;
end;

function TByteReader.Bits(ACount: Integer): TArray<Boolean>;
begin
  var Source := Take((Int64(ACount) + 7) div 8);
  SetLength(Result, ACount);
  for var I := 0 to ACount - 1 do
    Result[I] := Source[I div 8] and ($80 shr (I mod 8)) <> 0;
end;

function TByteReader.OptionalBits(ACount: Integer): TArray<Boolean>;
begin
  if Next = 0 then
    Exit(Bits(ACount));
  SetLength(Result, ACount);
  for var I := 0 to ACount - 1 do
    Result[I] := True;
end;

function TByteReader.Ended: Boolean;
begin
  Result := Place >= Length(Data);
end;

end.
