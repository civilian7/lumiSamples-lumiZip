unit LumiZip.Coders;

{ What 7-Zip packs with and libarchive does not unpack, or not together: bzip2 and Deflate64, and these and PPMd behind a
  filter. A filter changes the data so that it packs better: jumps in programs (x86, ARM64), sound (delta).
  The coders of a folder stand in a row, each reads what the one before it gives. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Generics.Collections,
  LumiZip.Decoders;
{$ENDREGION}

type
  { as the header of a .7z has it }
  TCoderUse = record
    Id: TBytes;
    Properties: TBytes;
    { of what comes out }
    Size: Int64;
  end;

  TCoderChain = class(TByteSource)
  private
    { the last one gives the unpacked data }
    FSteps: TObjectList<TByteSource>;
  public
    { ACoders: the first one reads AInput, which stays its owner's }
    constructor Create(AInput: TByteSource; const ACoders: TArray<TCoderUse>);
    destructor Destroy; override;
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
    { the library cannot take these, and they are known here }
    class function IsNeeded(const ACoders: TArray<TCoderUse>): Boolean; static;
  end;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  LumiZip.Types,
  LumiZip.Codec;
{$ENDREGION}

type
  TCoderKind = (ckOther, ckBZip2, ckDeflate64, ckPpmd, ckX86, ckArm64, ckDelta);

function KindOf(const ACoder: TCoderUse): TCoderKind;
begin
  var Number: Cardinal := 0;
  if Length(ACoder.Id) <= SizeOf(Number) then
    for var Value in ACoder.Id do
      Number := Number shl 8 or Value;
  case Number of
    $040202: Result := ckBZip2;
    $040109: Result := ckDeflate64;
    $030401: Result := if HasPpmd and (Length(ACoder.Properties) >= 5) then ckPpmd else ckOther;
    $03030103, $04: Result := ckX86;
    $0A: Result := if ACoder.Properties = nil then ckArm64 else ckOther;
    $03: Result := if Length(ACoder.Properties) = 1 then ckDelta else ckOther;
  else
    Result := ckOther;
  end;
end;

type
  TPpmdSource = class(TByteSource)
  private
    FInput: TByteSource;
    FContext: Pointer;
    { PPMd does not tell its end }
    FLeft: Int64;
    FFailure: string;
  public
    constructor Create(AInput: TByteSource; const ACoder: TCoderUse);
    destructor Destroy; override;
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
  end;

  TFilterSource = class abstract(TByteSource)
  private
    const
      BufferSize = 1 shl 16;
  private
    FInput: TByteSource;
    FBuffer: TBytes;
    FTaken, FReady, FFilled: Integer;
    { how much was converted before what is in the buffer }
    FPlace: Cardinal;
  protected
    { how many bytes are done; the others are shown again with more behind them, or stay as they are at the end }
    function Convert(AData: PByte; ACount: Integer): Integer; virtual; abstract;
  public
    constructor Create(AInput: TByteSource);
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
  end;

  TX86Source = class(TFilterSource)
  private
    FMask: Integer;
  protected
    function Convert(AData: PByte; ACount: Integer): Integer; override;
  end;

  TArm64Source = class(TFilterSource)
  protected
    function Convert(AData: PByte; ACount: Integer): Integer; override;
  end;

  TDeltaSource = class(TFilterSource)
  private
    FDistance: Integer;
    FHistory: array[Byte] of Byte;
    FNext: Byte;
  protected
    function Convert(AData: PByte; ACount: Integer): Integer; override;
  end;

{ TPpmdSource }

function ReadPacked(AContext, ABuffer: Pointer; ASize: Int64): Int64; stdcall;
begin
  var Source := TPpmdSource(AContext);
  try
    Result := Source.FInput.Read(ABuffer, ASize);
  except
    { no exception goes through the library }
    on Problem: Exception do
    begin
      Source.FFailure := Problem.Message;
      Result := -1;
    end;
  end;
end;

constructor TPpmdSource.Create(AInput: TByteSource; const ACoder: TCoderUse);
begin
  inherited Create;
  FInput := AInput;
  FLeft := ACoder.Size;
  FContext := OpenPpmd(ReadPacked, Self, ACoder.Properties[0], PCardinal(@ACoder.Properties[1])^);
  if FContext = nil then
    raise EArchiveProblem.Create(Tr('데이터가 손상되었거나 메모리가 모자랍니다.'));
end;

destructor TPpmdSource.Destroy;
begin
  ClosePpmd(FContext);
  inherited;
end;

function TPpmdSource.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  Result := StepPpmd(FContext, ABuffer, Min(Int64(ACount), FLeft));
  if Result < 0 then
    raise EArchiveProblem.Create(if FFailure <> '' then FFailure else Tr('압축 데이터가 손상되었습니다.'));
  Dec(FLeft, Result);
end;

{ TFilterSource }

constructor TFilterSource.Create(AInput: TByteSource);
begin
  inherited Create;
  FInput := AInput;
  SetLength(FBuffer, BufferSize);
end;

function TFilterSource.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  Result := 0;
  while Result < ACount do
  begin
    if FTaken = FReady then
    begin
      Dec(FFilled, FReady);
      Move(FBuffer[FReady], FBuffer[0], FFilled);
      Inc(FPlace, FReady);
      FTaken := 0;
      var Ended := False;
      while (FFilled < BufferSize) and not Ended do
      begin
        var Count := FInput.Read(@FBuffer[FFilled], BufferSize - FFilled);
        Ended := Count <= 0;
        Inc(FFilled, Max(Count, 0));
      end;
      FReady := Convert(@FBuffer[0], FFilled);
      if Ended then
        FReady := FFilled;
      if FReady = 0 then
        Exit;
    end;
    var Count := Min(FReady - FTaken, ACount - Result);
    Move(FBuffer[FTaken], ABuffer[Result], Count);
    Inc(FTaken, Count);
    Inc(Result, Count);
  end;
end;

{ from absolute targets of calls and jumps back to relative ones (Bra86.c of the LZMA SDK, public domain) }
{$PUSH}{$Q-}{$R-}
function TX86Source.Convert(AData: PByte; ACount: Integer): Integer;
const
  Allowed: array[0..7] of Boolean = (True, True, True, False, True, False, False, False);
  Numbers: array[0..7] of Integer = (0, 1, 2, 2, 3, 3, 3, 3);

  function IsEnd(AValue: Byte): Boolean; inline;
  begin
    Result := (AValue = 0) or (AValue = $FF);
  end;

begin
  Result := 0;
  if ACount < 5 then
    Exit;
  var Mask := FMask;
  var Before := -1;
  while True do
  begin
    while (Result < ACount - 4) and (AData[Result] and $FE <> $E8) do
      Inc(Result);
    if Result >= ACount - 4 then
      Break;
    var Gap := Result - Before;
    Before := Result;
    if Gap > 3 then
      Mask := 0
    else
    begin
      Mask := (Mask shl (Gap - 1)) and 7;
      if (Mask <> 0) and (not Allowed[Mask] or IsEnd(AData[Result + 4 - Numbers[Mask]])) then
      begin
        Mask := (Mask shl 1) and 7 or 1;
        Inc(Result);
        Continue;
      end;
    end;
    if not IsEnd(AData[Result + 4]) then
    begin
      Mask := (Mask shl 1) and 7 or 1;
      Inc(Result);
      Continue;
    end;

    var Target := PCardinal(AData + Result + 1);
    var Source: Cardinal := Target^;
    var Address: Cardinal := 0;
    while True do
    begin
      Address := Source - (FPlace + Cardinal(Result) + 5);
      if Mask = 0 then
        Break;
      var Shift := Numbers[Mask] * 8;
      if not IsEnd(Byte(Address shr (24 - Shift))) then
        Break;
      Source := Address xor (Cardinal(1) shl (32 - Shift) - 1);
    end;
    Target^ := if Address and $01000000 <> 0 then Address or $FF000000 else Address and $00FFFFFF;
    Inc(Result, 5);
  end;
  var Gap := Result - Before;
  FMask := if Gap > 3 then 0 else (Mask shl (Gap - 1)) and 7;
end;

{ BL and ADRP }
function TArm64Source.Convert(AData: PByte; ACount: Integer): Integer;
begin
  Result := 0;
  while Result + 4 <= ACount do
  begin
    var Code := PCardinal(AData + Result);
    var Place: Cardinal := FPlace + Cardinal(Result);
    var Value: Cardinal := Code^;
    if Value shr 26 = $25 then
      Code^ := $94000000 or (Value - Place shr 2) and $03FFFFFF
    else if Value and $9F000000 = $90000000 then
    begin
      var Source: Cardinal := (Value shr 29) and 3 or (Value shr 3) and $001FFFFC;
      { only near targets were converted }
      if (Source + $00020000) and $001C0000 = 0 then
      begin
        var Page: Cardinal := Source - Place shr 12;
        Code^ := Value and $9000001F or (Page and 3) shl 29 or (Page and $0003FFFC) shl 3 or
          (Cardinal(0) - Page and $00020000) and $00E00000;
      end;
    end;
    Inc(Result, 4);
  end;
end;

function TDeltaSource.Convert(AData: PByte; ACount: Integer): Integer;
begin
  for var I := 0 to ACount - 1 do
  begin
    AData[I] := Byte(AData[I] + FHistory[Byte(FNext - FDistance)]);
    FHistory[FNext] := AData[I];
    Inc(FNext);
  end;
  Result := ACount;
end;
{$POP}

{ TCoderChain }

constructor TCoderChain.Create(AInput: TByteSource; const ACoders: TArray<TCoderUse>);
begin
  inherited Create;
  FSteps := TObjectList<TByteSource>.Create;
  var Input := AInput;
  for var Coder in ACoders do
  begin
    var Step: TByteSource := nil;
    case KindOf(Coder) of
      ckBZip2: Step := TBZip2Decoder.Create(Input);
      ckDeflate64: Step := TDeflate64Decoder.Create(Input);
      ckPpmd: Step := TPpmdSource.Create(Input, Coder);
      ckX86: Step := TX86Source.Create(Input);
      ckArm64: Step := TArm64Source.Create(Input);
      ckDelta:
      begin
        Step := TDeltaSource.Create(Input);
        TDeltaSource(Step).FDistance := Coder.Properties[0] + 1;
      end;
    else
      raise EArchiveProblem.Create(Tr('지원하지 않는 압축 방식입니다.'));
    end;
    FSteps.Add(Step);
    Input := Step;
  end;
end;

destructor TCoderChain.Destroy;
begin
  FSteps.Free;
  inherited;
end;

function TCoderChain.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  Result := FSteps.Last.Read(ABuffer, ACount);
end;

class function TCoderChain.IsNeeded(const ACoders: TArray<TCoderUse>): Boolean;
begin
  if ACoders = nil then
    Exit(False);
  var Main := KindOf(ACoders[0]);
  { PPMd alone is the library's }
  Result := (Main in [ckBZip2, ckDeflate64]) or (Main = ckPpmd) and (Length(ACoders) > 1);
  for var I := 1 to High(ACoders) do
    Result := Result and (KindOf(ACoders[I]) in [ckX86, ckArm64, ckDelta]);
end;

end.
