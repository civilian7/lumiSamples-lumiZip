unit LumiZip.Crypto;

{ What the encrypted archives need beyond the two encryptions of ZIP files (System.Compress.ZipCrypto): the Korean
  standard cipher LEA (KS X 3246), which EGG has in the place of AES; AES in CBC mode and the keys of 7z and RAR. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Generics.Collections,
  System.Compress.ZipCrypto;
{$ENDREGION}

const
  AesStrength256 = System.Compress.ZipCrypto.AesStrength256;
  { of BCrypt, for THash }
  AlgorithmSha256 = THandle($41);

type
  TItemCipher = System.Compress.ZipCrypto.TZipCipher;
  TZipAes = System.Compress.ZipCrypto.TZipAes;
  TZipCrypto = System.Compress.ZipCrypto.TZipCrypto;

  { 128 and 256 bits only }
  TEggLea = class(TZipAes)
  private
    FRounds: array[0..31, 0..5] of Cardinal;
    FRoundCount: Integer;
  protected
    procedure SetKey(AKey: PByte; ASize: Integer); override;
    procedure MakePad; override;
  end;

  { AES in CBC mode, as 7z and RAR use it: any run of blocks can be read when the 16 bytes before it are known }
  TCbcKey = class
  private
    FKey: THandle;
  public
    { 16 or 32 bytes }
    constructor Create(const AKey: TBytes);
    destructor Destroy; override;
    { whole blocks; AVector: the 16 encrypted bytes in front of them }
    procedure Decrypt(const AVector: TBytes; AData: PByte; ACount: Integer);
    { AVector becomes the last encrypted block: what follows goes on from there }
    procedure Encrypt(var AVector: TBytes; AData: PByte; ACount: Integer);
  end;

  { encrypts one run of data after another for a .7z, as 7-Zip does it: each has a vector of its own, and its last
    block is filled up with zeros }
  TRunLocker = class
  private
    FKey: TCbcKey;
    FVectors: TList<TBytes>;
    FVector: TBytes;
    { what does not fill a block yet }
    FRest: TBytes;
    procedure NextRun;
  public
    const
      { the password is hashed 2^19 times }
      Power = 19;
      BlockSize = 16;
  public
    constructor Create(const APassword: string);
    destructor Destroy; override;
    { the blocks that are full now }
    function Encrypt(const AData; ACount: Integer): TBytes;
    { what is left of this run; the next one begins }
    function EndRun: TBytes;
    class function PaddedSize(ASize: Int64): Int64; static;
    { of each run that has begun }
    property Vectors: TList<TBytes> read FVectors;
  end;

  THash = class
  private
    FHandle: THandle;
  public
    constructor Create(AAlgorithm: THandle; const AKey: TBytes);
    destructor Destroy; override;
    procedure Add(AData: PByte; ACount: Integer);
    { of what was added; more can follow }
    function Value(ASize: Integer): TBytes;
  end;

  { what a password gives. Vector: RAR 3 and 4 only; HashKey and Check: RAR 5 only }
  TPasswordKeys = record
    Key: TBytes;
    Vector: TBytes;
    HashKey: TBytes;
    Check: TBytes;
  end;

{ SHA-256 over the password 2^APower times }
function SevenZipKeys(const APassword: string; const ASalt: TBytes; APower: Integer): TPasswordKeys;
{ RAR 2.9 to 4.x }
function RarKeys(const APassword: string; const ASalt: TBytes): TPasswordKeys;
{ RAR 5 and later }
function Rar5Keys(const APassword: string; const ASalt: TBytes; APower: Integer): TPasswordKeys;
function HmacSha256(const AKey, AData: TBytes): TBytes;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  LumiZip.Types;
{$ENDREGION}

const
  bcrypt = 'bcrypt.dll';
  { CNG's pseudo handles (Windows 10): no provider to open and close for every file }
  AlgorithmAesCbc = THandle($1A1);
  AlgorithmSha1 = THandle($31);
  AlgorithmHmacSha256 = THandle($B1);
  BlockSize = 16;

function BCryptDeriveKeyPBKDF2(APrf: THandle; APassword: PByte; APasswordSize: Cardinal; ASalt: PByte;
  ASaltSize: Cardinal; AIterations: UInt64; AKey: PByte; AKeySize, AFlags: Cardinal): Integer; stdcall;
  external bcrypt;
function BCryptGenerateSymmetricKey(AAlgorithm: THandle; out AKey: THandle; AObject: PByte; AObjectSize: Cardinal;
  ASecret: PByte; ASecretSize, AFlags: Cardinal): Integer; stdcall; external bcrypt;
function BCryptDestroyKey(AKey: THandle): Integer; stdcall; external bcrypt;
function BCryptEncrypt(AKey: THandle; AInput: PByte; AInputSize: Cardinal; APadding: Pointer; AVector: PByte;
  AVectorSize: Cardinal; AOutput: PByte; AOutputSize: Cardinal; out AResult: Cardinal; AFlags: Cardinal): Integer;
  stdcall; external bcrypt;
function BCryptDecrypt(AKey: THandle; AInput: PByte; AInputSize: Cardinal; APadding: Pointer; AVector: PByte;
  AVectorSize: Cardinal; AOutput: PByte; AOutputSize: Cardinal; out AResult: Cardinal; AFlags: Cardinal): Integer;
  stdcall; external bcrypt;
function BCryptDuplicateHash(AHash: THandle; out ACopy: THandle; AObject: PByte; AObjectSize, AFlags: Cardinal): Integer;
  stdcall; external bcrypt;
function BCryptCreateHash(AAlgorithm: THandle; out AHash: THandle; AObject: PByte; AObjectSize: Cardinal;
  ASecret: PByte; ASecretSize, AFlags: Cardinal): Integer; stdcall; external bcrypt;
function BCryptHashData(AHash: THandle; AInput: PByte; AInputSize, AFlags: Cardinal): Integer; stdcall;
  external bcrypt;
function BCryptFinishHash(AHash: THandle; AOutput: PByte; AOutputSize, AFlags: Cardinal): Integer; stdcall;
  external bcrypt;
function BCryptDestroyHash(AHash: THandle): Integer; stdcall; external bcrypt;

procedure CheckStatus(AStatus: Integer);
begin
  if AStatus < 0 then
    raise EArchiveProblem.CreateFmt(Tr('Windows 암호화 기능 오류 (0x%.8x)'), [Cardinal(AStatus)]);
end;

{ TEggLea }

{$PUSH}{$Q-}{$R-}
function RotateLeft(AValue: Cardinal; ACount: Integer): Cardinal; inline;
begin
  Result := (AValue shl (ACount and 31)) or (AValue shr ((32 - ACount) and 31));
end;

procedure TEggLea.SetKey(AKey: PByte; ASize: Integer);
const
  Deltas: array[0..7] of Cardinal = ($C3EFE9DB, $44626B02, $79E27C8A, $78DF30EC, $715EA49E, $C785DA0A, $E04EF22A,
    $E5C40957);
  Turns: array[0..5] of Integer = (1, 3, 6, 11, 13, 17);
var
  Words: array[0..7] of Cardinal;
begin
  if (ASize <> 16) and (ASize <> 32) then
    raise EArchiveProblem.Create(Tr('지원하지 않는 암호 알고리즘입니다.'));
  Move(AKey^, Words, ASize);
  var WordCount := ASize div 4;
  FRoundCount := 16 + ASize div 2;
  for var I := 0 to FRoundCount - 1 do
  begin
    var Delta := Deltas[I mod WordCount];
    if WordCount = 4 then
    begin
      for var J := 0 to 3 do
        Words[J] := RotateLeft(Words[J] + RotateLeft(Delta, I + J), Turns[J]);
      FRounds[I, 0] := Words[0];
      FRounds[I, 1] := Words[1];
      FRounds[I, 2] := Words[2];
      FRounds[I, 3] := Words[1];
      FRounds[I, 4] := Words[3];
      FRounds[I, 5] := Words[1];
    end
    else
      for var J := 0 to 5 do
      begin
        var Place := (6 * I + J) and 7;
        Words[Place] := RotateLeft(Words[Place] + RotateLeft(Delta, I + J), Turns[J]);
        FRounds[I, J] := Words[Place];
      end;
  end;
  FillChar(Words, SizeOf(Words), 0);
end;

{ the usual counter: big-endian, from 0 }
procedure TEggLea.MakePad;
begin
  var Target := PCardinal(@FPad[0]);
  for var I := 1 to Length(FPad) div BlockSize do
  begin
    var First: Cardinal := 0;
    var Second: Cardinal := 0;
    var Third := SwapEndian(Cardinal(FCounter shr 32));
    var Fourth := SwapEndian(Cardinal(FCounter));
    Inc(FCounter);
    for var J := 0 to FRoundCount - 1 do
    begin
      var Before := First;
      First := RotateLeft((First xor FRounds[J, 0]) + (Second xor FRounds[J, 1]), 9);
      Second := RotateLeft((Second xor FRounds[J, 2]) + (Third xor FRounds[J, 3]), 27);
      Third := RotateLeft((Third xor FRounds[J, 4]) + (Fourth xor FRounds[J, 5]), 29);
      Fourth := Before;
    end;
    Target[0] := First;
    Target[1] := Second;
    Target[2] := Third;
    Target[3] := Fourth;
    Inc(Target, 4);
  end;
  FPadUsed := 0;
end;
{$POP}

{ TCbcKey }

constructor TCbcKey.Create(const AKey: TBytes);
begin
  inherited Create;
  CheckStatus(BCryptGenerateSymmetricKey(AlgorithmAesCbc, FKey, nil, 0, @AKey[0], Length(AKey), 0));
end;

destructor TCbcKey.Destroy;
begin
  if FKey <> 0 then
    BCryptDestroyKey(FKey);
  inherited;
end;

procedure TCbcKey.Decrypt(const AVector: TBytes; AData: PByte; ACount: Integer);
begin
  if ACount = 0 then
    Exit;
  { it is written to }
  var Vector := Copy(AVector);
  var Written: Cardinal := 0;
  CheckStatus(BCryptDecrypt(FKey, AData, ACount, nil, @Vector[0], BlockSize, AData, ACount, Written, 0));
end;

procedure TCbcKey.Encrypt(var AVector: TBytes; AData: PByte; ACount: Integer);
begin
  if ACount = 0 then
    Exit;
  var Vector := Copy(AVector);
  var Written: Cardinal := 0;
  CheckStatus(BCryptEncrypt(FKey, AData, ACount, nil, @Vector[0], BlockSize, AData, ACount, Written, 0));
  Move(AData[ACount - BlockSize], AVector[0], BlockSize);
end;

{ TRunLocker }

constructor TRunLocker.Create(const APassword: string);
begin
  inherited Create;
  FVectors := TList<TBytes>.Create;
  FKey := TCbcKey.Create(SevenZipKeys(APassword, nil, Power).Key);
  NextRun;
end;

destructor TRunLocker.Destroy;
begin
  FKey.Free;
  FVectors.Free;
  inherited;
end;

procedure TRunLocker.NextRun;
begin
  { as long as a block }
  FVector := TZipAes.RandomSalt(AesStrength256);
  FVectors.Add(Copy(FVector));
end;

function TRunLocker.Encrypt(const AData; ACount: Integer): TBytes;
begin
  Result := nil;
  var Kept := Length(FRest);
  var Whole := (Kept + ACount) and not (BlockSize - 1);
  if Whole = 0 then
  begin
    SetLength(FRest, Kept + ACount);
    if ACount > 0 then
      Move(AData, FRest[Kept], ACount);
    Exit;
  end;
  SetLength(Result, Whole);
  if Kept > 0 then
    Move(FRest[0], Result[0], Kept);
  Move(AData, Result[Kept], Whole - Kept);
  var Left := Kept + ACount - Whole;
  FRest := nil;
  SetLength(FRest, Left);
  if Left > 0 then
    Move(PByte(@AData)[ACount - Left], FRest[0], Left);
  FKey.Encrypt(FVector, @Result[0], Whole);
end;

function TRunLocker.EndRun: TBytes;
begin
  Result := FRest;
  FRest := nil;
  if Result <> nil then
  begin
    SetLength(Result, BlockSize);
    FKey.Encrypt(FVector, @Result[0], BlockSize);
  end;
  NextRun;
end;

class function TRunLocker.PaddedSize(ASize: Int64): Int64;
begin
  Result := (ASize + BlockSize - 1) and not Int64(BlockSize - 1);
end;

{ passwords }

constructor THash.Create(AAlgorithm: THandle; const AKey: TBytes);
begin
  inherited Create;
  CheckStatus(BCryptCreateHash(AAlgorithm, FHandle, nil, 0, PByte(AKey), Length(AKey), 0));
end;

destructor THash.Destroy;
begin
  if FHandle <> 0 then
    BCryptDestroyHash(FHandle);
  inherited;
end;

procedure THash.Add(AData: PByte; ACount: Integer);
begin
  if ACount > 0 then
    CheckStatus(BCryptHashData(FHandle, AData, ACount, 0));
end;

function THash.Value(ASize: Integer): TBytes;
begin
  var Copied: THandle := 0;
  CheckStatus(BCryptDuplicateHash(FHandle, Copied, nil, 0, 0));
  try
    SetLength(Result, ASize);
    CheckStatus(BCryptFinishHash(Copied, @Result[0], ASize, 0));
  finally
    BCryptDestroyHash(Copied);
  end;
end;

{ ARounds times: AText and the number of the round, in ACounterSize bytes from the lowest }
procedure AddRounds(AHash: THash; const AText: TBytes; ACounterSize: Integer; AFirst, ARounds: Integer);
const
  RoundsAtOnce = 1024;
var
  Buffer: TBytes;
begin
  var Step := Length(AText) + ACounterSize;
  SetLength(Buffer, Step * RoundsAtOnce);
  for var I := 0 to RoundsAtOnce - 1 do
    if AText <> nil then
      Move(AText[0], Buffer[I * Step], Length(AText));
  var Round := AFirst;
  while Round < AFirst + ARounds do
  begin
    var Count := 0;
    while (Count < RoundsAtOnce) and (Round < AFirst + ARounds) do
    begin
      { a round number has 24 bits at most: the bytes above are 0 }
      var Place := Count * Step + Length(AText);
      Buffer[Place] := Byte(Round);
      Buffer[Place + 1] := Byte(Round shr 8);
      Buffer[Place + 2] := Byte(Round shr 16);
      Inc(Count);
      Inc(Round);
    end;
    AHash.Add(@Buffer[0], Count * Step);
  end;
  FillChar(Buffer[0], Length(Buffer), 0);
end;

function SevenZipKeys(const APassword: string; const ASalt: TBytes; APower: Integer): TPasswordKeys;
const
  { the format has room for more, but 7-Zip refuses it too }
  HighestPower = 24;
  Unhashed = $3F;
begin
  Result := Default(TPasswordKeys);
  var Text := ASalt + TEncoding.Unicode.GetBytes(APassword);
  if APower = Unhashed then
  begin
    SetLength(Text, 32);
    Result.Key := Text;
    Exit;
  end;
  if APower > HighestPower then
    raise EArchiveProblem.Create(Tr('지원하지 않는 암호 알고리즘입니다.'));
  var Hash := THash.Create(AlgorithmSha256, nil);
  try
    AddRounds(Hash, Text, 8, 0, 1 shl APower);
    Result.Key := Hash.Value(32);
  finally
    Hash.Free;
  end;
end;

function RarKeys(const APassword: string; const ASalt: TBytes): TPasswordKeys;
const
  Rounds = $40000;
  VectorSize = 16;
  { RAR's SHA-1 spoils longer texts while it reads them }
  LongestPassword = 28;
begin
  Result := Default(TPasswordKeys);
  if Length(APassword) > LongestPassword then
    raise EArchiveProblem.CreateFmt(Tr('RAR 4 형식에서 %d자를 넘는 암호는 지원하지 않습니다.'), [LongestPassword]);
  var Text := TEncoding.Unicode.GetBytes(APassword) + ASalt;
  SetLength(Result.Vector, VectorSize);
  var Hash := THash.Create(AlgorithmSha1, nil);
  try
    for var I := 0 to VectorSize - 1 do
    begin
      var First := I * (Rounds div VectorSize);
      AddRounds(Hash, Text, 3, First, 1);
      Result.Vector[I] := Hash.Value(20)[19];
      AddRounds(Hash, Text, 3, First + 1, Rounds div VectorSize - 1);
    end;
    { its words are kept the other way round }
    var Digest := Hash.Value(20);
    SetLength(Result.Key, 16);
    for var I := 0 to 15 do
      Result.Key[I] := Digest[I xor 3];
  finally
    Hash.Free;
  end;
end;

function Rar5Keys(const APassword: string; const ASalt: TBytes; APower: Integer): TPasswordKeys;
const
  HighestPower = 24;
var
  Password: TBytes;

  function Derive(AIterations: Integer): TBytes;
  begin
    SetLength(Result, 32);
    CheckStatus(BCryptDeriveKeyPBKDF2(AlgorithmHmacSha256, PByte(Password), Length(Password), @ASalt[0], Length(ASalt),
      AIterations, @Result[0], Length(Result), 0));
  end;

begin
  Result := Default(TPasswordKeys);
  if APower > HighestPower then
    raise EArchiveProblem.Create(Tr('지원하지 않는 암호 알고리즘입니다.'));
  Password := TEncoding.UTF8.GetBytes(APassword);
  Result.Key := Derive(1 shl APower);
  Result.HashKey := Derive(1 shl APower + 16);
  var Long := Derive(1 shl APower + 32);
  SetLength(Result.Check, 8);
  for var I := 0 to High(Long) do
    Result.Check[I and 7] := Result.Check[I and 7] xor Long[I];
end;

function HmacSha256(const AKey, AData: TBytes): TBytes;
begin
  var Hash := THash.Create(AlgorithmHmacSha256, AKey);
  try
    Hash.Add(PByte(AData), Length(AData));
    Result := Hash.Value(32);
  finally
    Hash.Free;
  end;
end;

end.
