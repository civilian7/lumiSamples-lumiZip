unit LumiZip.AppleCodecs;

{ What macOS packs its disk images and files with besides zlib and bzip2: LZFSE, LZVN, and xz around LZMA2. Each
  call unpacks one chunk, whose size is known. }

interface

{$REGION 'uses'}
uses
  System.SysUtils;
{$ENDREGION}

function UnpackLzfse(const AData: TBytes; ASize: Integer): TBytes;
function UnpackLzvn(const AData: TBytes; ASize: Integer): TBytes;
function UnpackXz(const AData: TBytes; ASize: Integer): TBytes;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  LumiZip.Types,
  LumiZip.Blocks,
  LumiZip.Decoders;
{$ENDREGION}

function Damaged: EArchiveProblem;
begin
  Result := EArchiveProblem.Create(Tr('압축 데이터가 손상되었습니다.'));
end;

{ AOutput has room for all that is said to come }
procedure CopyBack(const AOutput: TBytes; var APlace: Integer; ADistance, ACount: Integer); inline;
begin
  if (ADistance <= 0) or (ADistance > APlace) or (ACount > Length(AOutput) - APlace) then
    raise Damaged;
  for var I := 1 to ACount do
  begin
    AOutput[APlace] := AOutput[APlace - ADistance];
    Inc(APlace);
  end;
end;

procedure CopyPlain(const AData, AOutput: TBytes; var AFrom, APlace: Integer; ACount, AStop: Integer); inline;
begin
  if (ACount < 0) or (ACount > AStop - AFrom) or (ACount > Length(AOutput) - APlace) then
    raise Damaged;
  if ACount > 0 then
    Move(AData[AFrom], AOutput[APlace], ACount);
  Inc(AFrom, ACount);
  Inc(APlace, ACount);
end;

procedure DecodeLzvn(const AData, AOutput: TBytes; AFrom, AStop: Integer; var APlace: Integer);

  function ByteAt(AIndex: Integer): Integer; inline;
  begin
    if AIndex >= AStop then
      raise Damaged;
    Result := AData[AIndex];
  end;

begin
  var Distance := 0;
  while True do
  begin
    var Code := ByteAt(AFrom);
    var Literals := Code shr 6;
    var Count := (Code shr 3) and 7 + 3;
    case Code of
      $06: Exit;
      $0E, $16:
      begin
        Inc(AFrom);
        Continue;
      end;
      $1E, $26, $2E, $36, $3E, $70..$7F, $D0..$DF: raise Damaged;
      $A0..$BF:
      begin
        var Rest := ByteAt(AFrom + 1) or ByteAt(AFrom + 2) shl 8;
        Literals := (Code shr 3) and 3;
        Count := (Code and 7) shl 2 or Rest and 3 + 3;
        Distance := Rest shr 2;
        Inc(AFrom, 3);
      end;
      $E0:
      begin
        Literals := ByteAt(AFrom + 1) + 16;
        Count := 0;
        Inc(AFrom, 2);
      end;
      $E1..$EF:
      begin
        Literals := Code and 15;
        Count := 0;
        Inc(AFrom);
      end;
      $F0:
      begin
        Literals := 0;
        Count := ByteAt(AFrom + 1) + 16;
        Inc(AFrom, 2);
      end;
      $F1..$FF:
      begin
        Literals := 0;
        Count := Code and 15;
        Inc(AFrom);
      end;
    else
      case Code and 7 of
        6: Inc(AFrom);
        7:
        begin
          Distance := ByteAt(AFrom + 1) or ByteAt(AFrom + 2) shl 8;
          Inc(AFrom, 3);
        end;
      else
        Distance := (Code and 7) shl 8 or ByteAt(AFrom + 1);
        Inc(AFrom, 2);
      end;
    end;
    CopyPlain(AData, AOutput, AFrom, APlace, Literals, AStop);
    if Count > 0 then
      CopyBack(AOutput, APlace, Distance, Count);
  end;
end;

function UnpackLzvn(const AData: TBytes; ASize: Integer): TBytes;
begin
  Result := nil;
  SetLength(Result, ASize);
  var Place := 0;
  DecodeLzvn(AData, Result, 0, Length(AData), Place);
  if Place <> ASize then
    raise Damaged;
end;

{ LZFSE: blocks of literals and matches, whose numbers are coded with finite state entropy }

type
  TFseEntry = record
    Next: Integer;
    { read for the next state }
    Bits: Byte;
    { read for the value }
    Extra: Byte;
    Base: Integer;
  end;

  TFseTable = TArray<TFseEntry>;

  { the bits are read from the last to the first }
  TBackBits = record
    Start: Integer;
    Place: Int64;
  end;

const
  LengthCount = 20;
  DistanceCount = 64;

function ReadBack(const AData: TBytes; var ABits: TBackBits; ACount: Integer): Cardinal; inline;
begin
  Result := 0;
  if ACount = 0 then
    Exit;
  Dec(ABits.Place, ACount);
  if ABits.Place < 0 then
    raise Damaged;
  var First := ABits.Start + Integer(ABits.Place shr 3);
  var Value: UInt64 := 0;
  for var I := Min(First + 4, High(AData)) downto First do
    Value := Value shl 8 or AData[I];
  Result := Cardinal(Value shr (ABits.Place and 7)) and (Cardinal(1) shl ACount - 1);
end;

{ how many bits come before the highest one that is set }
function LeadingZeros(AValue: Integer): Integer;
begin
  Result := 32;
  while AValue > 0 do
  begin
    Dec(Result);
    AValue := AValue shr 1;
  end;
end;

function MakeFse(AStates: Integer; const AWeights, AExtra, ABases: TArray<Integer>): TFseTable;
begin
  Result := nil;
  SetLength(Result, AStates);
  var Place := 0;
  for var Symbol := 0 to High(AWeights) do
  begin
    var Weight := AWeights[Symbol];
    if Weight = 0 then
      Continue;
    if Weight > AStates - Place then
      raise Damaged;
    var Bits := LeadingZeros(Weight) - LeadingZeros(AStates);
    var Long := (2 * AStates) shr Bits - Weight;
    for var I := 0 to Weight - 1 do
    begin
      if I < Long then
      begin
        Result[Place].Bits := Bits;
        Result[Place].Next := (Weight + I) shl Bits - AStates;
      end
      else
      begin
        Result[Place].Bits := Bits - 1;
        Result[Place].Next := (I - Long) shl (Bits - 1);
      end;
      if AExtra <> nil then
      begin
        Result[Place].Extra := AExtra[Symbol];
        Result[Place].Base := ABases[Symbol];
      end
      else
        Result[Place].Base := Symbol;
      Inc(Place);
    end;
  end;
end;

function NextValue(const AData: TBytes; var ABits: TBackBits; const ATable: TFseTable; var AState: Integer): Integer; inline;
begin
  if Cardinal(AState) >= Cardinal(Length(ATable)) then
    raise Damaged;
  var Entry := ATable[AState];
  AState := Entry.Next + Integer(ReadBack(AData, ABits, Entry.Bits));
  Result := Entry.Base + Integer(ReadBack(AData, ABits, Entry.Extra));
end;

type
  TLzfseHead = record
    Literals, LiteralBytes, Matches, MatchBytes: Integer;
    LiteralBits, MatchBits: Integer;
    LiteralStates: array[0..3] of Integer;
    States: array[0..2] of Integer;
    { of lengths, match lengths, distances and literals }
    Weights: array[0..3] of TArray<Integer>;
    Size: Integer;
  end;

function ReadHead(const AData: TBytes; APlace: Integer; APacked: Boolean): TLzfseHead;
const
  Counts: array[0..3] of Integer = (LengthCount, LengthCount, DistanceCount, 256);
begin
  Result := Default(TLzfseHead);
  for var I := 0 to 3 do
    SetLength(Result.Weights[I], Counts[I]);
  if not APacked then
  begin
    Result.Literals := Le32(AData, APlace + 12);
    Result.Matches := Le32(AData, APlace + 16);
    Result.LiteralBytes := Le32(AData, APlace + 20);
    Result.MatchBytes := Le32(AData, APlace + 24);
    Result.LiteralBits := Integer(Le32(AData, APlace + 28));
    for var I := 0 to 3 do
      Result.LiteralStates[I] := Le16(AData, APlace + 32 + I * 2);
    Result.MatchBits := Integer(Le32(AData, APlace + 40));
    for var I := 0 to 2 do
      Result.States[I] := Le16(AData, APlace + 44 + I * 2);
    var Place := APlace + 50;
    for var I := 0 to 3 do
      for var J := 0 to Counts[I] - 1 do
      begin
        Result.Weights[I][J] := Le16(AData, Place);
        Inc(Place, 2);
      end;
    Result.Size := 772;
    Exit;
  end;

  var First := UInt64(Le64(AData, APlace + 8));
  var Second := UInt64(Le64(AData, APlace + 16));
  var Third := UInt64(Le64(AData, APlace + 24));
  Result.Literals := First and $FFFFF;
  Result.LiteralBytes := (First shr 20) and $FFFFF;
  Result.Matches := (First shr 40) and $FFFFF;
  Result.LiteralBits := Integer((First shr 60) and 7) - 7;
  for var I := 0 to 3 do
    Result.LiteralStates[I] := (Second shr (I * 10)) and $3FF;
  Result.MatchBytes := (Second shr 40) and $FFFFF;
  Result.MatchBits := Integer((Second shr 60) and 7) - 7;
  Result.Size := Integer(Third and $FFFFFFFF);
  for var I := 0 to 2 do
    Result.States[I] := (Third shr (32 + I * 10)) and $3FF;
  if (Result.Size < 32) or (Result.Size > Length(AData) - APlace) then
    raise Damaged;
  if Result.Size = 32 then
    Exit;

  { small numbers take few bits }
  var Next := APlace + 32;
  var Stop := APlace + Result.Size;
  var Bits: Cardinal := 0;
  var Count := 0;
  for var I := 0 to 3 do
    for var J := 0 to Counts[I] - 1 do
    begin
      while (Count <= 24) and (Next < Stop) do
      begin
        Bits := Bits or Cardinal(AData[Next]) shl Count;
        Inc(Count, 8);
        Inc(Next);
      end;
      var Taken: Integer;
      var Value: Integer;
      case Bits and 3 of
        0:
        begin
          Taken := 2;
          Value := 0;
        end;
        2:
        begin
          Taken := 2;
          Value := 1;
        end;
      else
        case Bits and 7 of
          1:
          begin
            Taken := 3;
            Value := 2;
          end;
          5:
          begin
            Taken := 3;
            Value := 3;
          end;
          3:
          begin
            Taken := 5;
            Value := 4 + (Bits shr 3) and 3;
          end;
        else
          if Bits and 8 = 0 then
          begin
            Taken := 8;
            Value := 8 + (Bits shr 4) and 15;
          end
          else
          begin
            Taken := 14;
            Value := 24 + (Bits shr 4) and $3FF;
          end;
        end;
      end;
      if Taken > Count then
        raise Damaged;
      Result.Weights[I][J] := Value;
      Bits := Bits shr Taken;
      Dec(Count, Taken);
    end;
end;

procedure DecodeLzfse(const AData, AOutput: TBytes; const AHead: TLzfseHead; AFrom, ASize: Integer; var APlace: Integer);
var
  LengthExtra, LengthBases, MatchExtra, MatchBases, DistanceExtra, DistanceBases: TArray<Integer>;
begin
  if (AHead.Literals > 40000) or (AHead.Matches > 10000) or (AHead.LiteralBytes < 0) or (AHead.MatchBytes < 0) or
    (Int64(AFrom) + AHead.LiteralBytes + AHead.MatchBytes > Length(AData)) or (AHead.LiteralBits < -7) or
    (AHead.LiteralBits > 0) or (AHead.MatchBits < -7) or (AHead.MatchBits > 0) or (ASize > Length(AOutput) - APlace) then
    raise Damaged;
  LengthExtra := [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 3, 5, 8];
  MatchExtra := [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 5, 8, 11];
  SetLength(LengthBases, LengthCount);
  SetLength(MatchBases, LengthCount);
  SetLength(DistanceExtra, DistanceCount);
  SetLength(DistanceBases, DistanceCount);
  for var I := 1 to LengthCount - 1 do
  begin
    LengthBases[I] := LengthBases[I - 1] + 1 shl LengthExtra[I - 1];
    MatchBases[I] := MatchBases[I - 1] + 1 shl MatchExtra[I - 1];
  end;
  for var I := 0 to DistanceCount - 1 do
  begin
    DistanceExtra[I] := I div 4;
    if I > 0 then
      DistanceBases[I] := DistanceBases[I - 1] + 1 shl DistanceExtra[I - 1];
  end;

  var Bits: TBackBits;
  var Literals: TBytes;
  { they come in fours }
  SetLength(Literals, AHead.Literals + 3);
  var States := AHead.LiteralStates;
  var Table := MakeFse(1024, AHead.Weights[3], nil, nil);
  Bits.Start := AFrom;
  Bits.Place := Int64(AHead.LiteralBytes) * 8 + AHead.LiteralBits;
  var Index := 0;
  while Index < AHead.Literals do
  begin
    for var I := 0 to 3 do
      Literals[Index + I] := NextValue(AData, Bits, Table, States[I]);
    Inc(Index, 4);
  end;

  var LengthTable := MakeFse(64, AHead.Weights[0], LengthExtra, LengthBases);
  var MatchTable := MakeFse(64, AHead.Weights[1], MatchExtra, MatchBases);
  var DistanceTable := MakeFse(256, AHead.Weights[2], DistanceExtra, DistanceBases);
  var Places := AHead.States;
  Bits.Start := AFrom + AHead.LiteralBytes;
  Bits.Place := Int64(AHead.MatchBytes) * 8 + AHead.MatchBits;
  Index := 0;
  var Distance := 0;
  var Stop := APlace + ASize;
  for var I := 1 to AHead.Matches do
  begin
    var Count := NextValue(AData, Bits, LengthTable, Places[0]);
    var MatchCount := NextValue(AData, Bits, MatchTable, Places[1]);
    var Far_ := NextValue(AData, Bits, DistanceTable, Places[2]);
    if Far_ <> 0 then
      Distance := Far_;
    CopyPlain(Literals, AOutput, Index, APlace, Count, AHead.Literals);
    if MatchCount > 0 then
      CopyBack(AOutput, APlace, Distance, MatchCount);
  end;
  if APlace <> Stop then
    raise Damaged;
end;

function UnpackLzfse(const AData: TBytes; ASize: Integer): TBytes;
const
  MarkPlain = $2D787662;
  MarkTables = $31787662;
  MarkPacked = $32787662;
  MarkLzvn = $6E787662;
  MarkEnd = $24787662;
begin
  Result := nil;
  SetLength(Result, ASize);
  var From := 0;
  var Place := 0;
  while Place < ASize do
  begin
    var Mark := Le32(AData, From);
    if Mark = MarkEnd then
      Break;
    var Size := Integer(Le32(AData, From + 4));
    if (Size < 0) or (Size > ASize - Place) then
      raise Damaged;
    case Mark of
      MarkPlain:
      begin
        Inc(From, 8);
        CopyPlain(AData, Result, From, Place, Size, Length(AData));
      end;
      MarkLzvn:
      begin
        var Count := Integer(Le32(AData, From + 8));
        Inc(From, 12);
        if (Count < 0) or (Count > Length(AData) - From) then
          raise Damaged;
        { what it says of distances is about its own block }
        var Block: TBytes := nil;
        SetLength(Block, Size);
        var Done := 0;
        DecodeLzvn(AData, Block, From, From + Count, Done);
        if Done <> Size then
          raise Damaged;
        if Size > 0 then
          Move(Block[0], Result[Place], Size);
        Inc(Place, Size);
        Inc(From, Count);
      end;
      MarkTables, MarkPacked:
      begin
        var Head := ReadHead(AData, From, Mark = MarkPacked);
        Inc(From, Head.Size);
        DecodeLzfse(AData, Result, Head, From, Size, Place);
        Inc(From, Head.LiteralBytes + Head.MatchBytes);
      end;
    else
      raise Damaged;
    end;
  end;
  if Place <> ASize then
    raise Damaged;
end;

{ one stream; its checksums are not looked at, the image has its own }
function UnpackXz(const AData: TBytes; ASize: Integer): TBytes;
begin
  if not HasMark(AData, 1, '7zXZ') or (Length(AData) < 24) then
    raise Damaged;
  Result := nil;
  var HeadSize := (Integer(AData[12]) + 1) * 4;
  var Flags := AData[13];
  var Place := 14;
  { the sizes, when they are told }
  for var I := 6 to 7 do
    if Flags and (1 shl I) <> 0 then
    begin
      while (Place < High(AData)) and (AData[Place] and $80 <> 0) do
        Inc(Place);
      Inc(Place);
    end;
  { LZMA2 alone }
  if (AData[12] = 0) or (Flags and 3 <> 0) or (Place > High(AData)) or (AData[Place] <> $21) then
    raise EArchiveProblem.Create(Tr('지원하지 않는 압축 방식입니다.'));
  SetLength(Result, ASize);
  var Memory := TMemorySource.Create(Copy(AData, 12 + HeadSize));
  var Decoder: TLzma2Decoder := nil;
  try
    Decoder := TLzma2Decoder.CreateWhole(Memory, ASize);
    if Decoder.Read(@Result[0], ASize) <> ASize then
      raise Damaged;
  finally
    Decoder.Free;
    Memory.Free;
  end;
end;

end.
