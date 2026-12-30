unit LumiZip.Secrets;

{ What should not leave the computer by accident in an archive: keys, tokens, passwords written into a file, numbers of
  persons and of cards. The names of the files are looked at, and the beginning of those that are text. What is packed
  itself (a Word or Excel document, a PDF) is not read. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.SafePaths,
  LumiZip.Types,
  LumiZip.Zip;
{$ENDREGION}

type
  TSecretFinding = record
    { on the disk }
    Path: string;
    { what it is, in Korean: a key for Tr }
    What: string;
    { the first line with it; 0: the name of the file says it }
    Line: Integer;
    { how often in the file }
    Count: Integer;
  end;

  TSecretFindings = TArray<TSecretFinding>;

{ in the order of ASources; folders are passed over, and so are files that cannot be read (packing them tells) }
function FindSecrets(const ASources: TSourceEntries; AState: TJobState): TSecretFindings;
{ in the first ACount bytes of a text; Path is left empty }
function SecretsInText(const AData: TBytes; ACount: Integer): TSecretFindings;
{ what a file of this name is taken to be, '' for any other }
function SecretName(const AName: string): string;
{ files in AFindings, each once }
function SecretFileCount(const AFindings: TSecretFindings): Integer;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.StrUtils,
  System.Compress.Workers,
  Winapi.Windows;
{$ENDREGION}

const
  { of a file: a key or a password is not far into a log of gigabytes }
  ScanLimit = 4 * 1024 * 1024;
  { a zero byte in these: not a text }
  SniffSize = 8192;
  Readers = 8;
  LongestPassword = 200;

type
  TTokenRule = record
    Prefix: string;
    { how many letters and digits follow: at least, and at most (0: any number) }
    Least, Most: Integer;
    { '-' and '_' are part of it }
    Marks: Boolean;
    What: string;
  end;

const
  TokenRules: array[0..18] of TTokenRule = (
    (Prefix: 'AKIA'; Least: 16; Most: 16; Marks: False; What: 'AWS 액세스 키'),
    (Prefix: 'ASIA'; Least: 16; Most: 16; Marks: False; What: 'AWS 액세스 키'),
    (Prefix: 'ghp_'; Least: 36; Most: 0; Marks: False; What: 'GitHub 토큰'),
    (Prefix: 'gho_'; Least: 36; Most: 0; Marks: False; What: 'GitHub 토큰'),
    (Prefix: 'ghu_'; Least: 36; Most: 0; Marks: False; What: 'GitHub 토큰'),
    (Prefix: 'ghs_'; Least: 36; Most: 0; Marks: False; What: 'GitHub 토큰'),
    (Prefix: 'ghr_'; Least: 36; Most: 0; Marks: False; What: 'GitHub 토큰'),
    (Prefix: 'github_pat_'; Least: 40; Most: 0; Marks: True; What: 'GitHub 토큰'),
    (Prefix: 'glpat-'; Least: 20; Most: 0; Marks: True; What: 'GitLab 토큰'),
    (Prefix: 'xoxb-'; Least: 20; Most: 0; Marks: True; What: 'Slack 토큰'),
    (Prefix: 'xoxp-'; Least: 20; Most: 0; Marks: True; What: 'Slack 토큰'),
    (Prefix: 'xoxa-'; Least: 20; Most: 0; Marks: True; What: 'Slack 토큰'),
    (Prefix: 'AIza'; Least: 35; Most: 35; Marks: True; What: 'Google API 키'),
    (Prefix: 'sk-ant-'; Least: 40; Most: 0; Marks: True; What: 'Anthropic API 키'),
    (Prefix: 'sk-proj-'; Least: 40; Most: 0; Marks: True; What: 'OpenAI API 키'),
    (Prefix: 'sk_live_'; Least: 20; Most: 0; Marks: False; What: 'Stripe 키'),
    (Prefix: 'rk_live_'; Least: 20; Most: 0; Marks: False; What: 'Stripe 키'),
    (Prefix: 'npm_'; Least: 36; Most: 36; Marks: False; What: 'npm 토큰'),
    (Prefix: '_authToken='; Least: 20; Most: 0; Marks: True; What: 'npm 토큰'));

  { names that are given a value in quotes: password = "..." }
  PasswordWords: array[0..6] of string = ('password', 'passwd', 'secret', 'api_key', 'apikey', 'access_key', 'token');
  { what stands where a password is to be put in }
  Placeholders: array[0..9] of string = ('password', 'passwd', 'secret', 'example', 'changeme', 'your', 'xxxx', '****',
    '....', '12345678');

  WhatKeyFile = '개인 키';
  WhatPassword = '코드에 적힌 암호';
  WhatResident = '주민등록번호';
  WhatCard = '카드 번호';

var
  { a rule or a word begins with this byte }
  TokenStart, WordStart: array[Byte] of Boolean;

type
  TFound = record
    Items: TSecretFindings;
    procedure Add(const AWhat: string; ALine: Integer);
  end;

procedure TFound.Add(const AWhat: string; ALine: Integer);
begin
  for var I := 0 to High(Items) do
    if Items[I].What = AWhat then
    begin
      Inc(Items[I].Count);
      Exit;
    end;
  var Finding := Default(TSecretFinding);
  Finding.What := AWhat;
  Finding.Line := ALine;
  Finding.Count := 1;
  Items := Items + [Finding];
end;

function IsDigit(AByte: Byte): Boolean; inline;
begin
  Result := (AByte >= Ord('0')) and (AByte <= Ord('9'));
end;

function IsLetter(AByte: Byte): Boolean; inline;
begin
  Result := ((AByte or $20) >= Ord('a')) and ((AByte or $20) <= Ord('z'));
end;

{ of a name in a program }
function IsWord(AByte: Byte): Boolean; inline;
begin
  Result := IsLetter(AByte) or IsDigit(AByte) or (AByte = Ord('_'));
end;

function StartsAt(const AData: TBytes; ACount, AAt: Integer; const AText: string; AAnyCase: Boolean = False): Boolean;
begin
  if AAt + Length(AText) > ACount then
    Exit(False);
  for var I := 1 to Length(AText) do
  begin
    var Value := AData[AAt + I - 1];
    if AAnyCase and IsLetter(Value) then
      Value := Value or $20;
    if Value <> Ord(AText[I]) then
      Exit(False);
  end;
  Result := True;
end;

{ -----BEGIN RSA PRIVATE KEY-----, also OPENSSH, EC, DSA, ENCRYPTED and none }
function IsKeyHeader(const AData: TBytes; ACount, AAt: Integer): Boolean;
begin
  for var I := AAt + 11 to Min(AAt + 40, ACount - 1) do
  begin
    if AData[I] in [10, 13] then
      Break;
    if StartsAt(AData, ACount, I, 'PRIVATE KEY-----') then
      Exit(True);
  end;
  Result := False;
end;

function DigitsFrom(const AData: TBytes; ACount, AAt: Integer): Integer;
begin
  Result := 0;
  while (AAt + Result < ACount) and IsDigit(AData[AAt + Result]) do
    Inc(Result);
end;

{ 900101-1234567 with a date and the check digit; those given out since October 2020 have none and are not found }
function IsResidentNumber(const AData: TBytes; ACount, AAt: Integer): Boolean;
const
  Weights: array[0..11] of Integer = (2, 3, 4, 5, 6, 7, 8, 9, 2, 3, 4, 5);
var
  Digits: array[0..12] of Integer;
begin
  if (AAt + 14 > ACount) or (AData[AAt + 6] <> Ord('-')) or (DigitsFrom(AData, ACount, AAt + 7) <> 7) then
    Exit(False);
  for var I := 0 to 12 do
    Digits[I] := AData[AAt + I + (if I >= 6 then 1 else 0)] - Ord('0');
  var Month := Digits[2] * 10 + Digits[3];
  var Day := Digits[4] * 10 + Digits[5];
  if (Month < 1) or (Month > 12) or (Day < 1) or (Day > 31) or (Digits[6] < 1) or (Digits[6] > 8) then
    Exit(False);
  var Sum := 0;
  for var I := 0 to 11 do
    Inc(Sum, Digits[I] * Weights[I]);
  { those of foreigners (5 to 8) are two further }
  Result := (11 - Sum mod 11 + (if Digits[6] >= 5 then 2 else 0)) mod 10 = Digits[12];
end;

{ 1234-5678-9012-3456 or with spaces, and Luhn's sum. Sixteen digits in a row are in too many files that mean nothing }
function IsCardNumber(const AData: TBytes; ACount, AAt: Integer): Boolean;
begin
  if (AAt + 19 > ACount) or not (AData[AAt] in [Ord('3')..Ord('6'), Ord('9')]) or
    not (AData[AAt + 4] in [Ord('-'), Ord(' ')]) or (AData[AAt + 9] <> AData[AAt + 4]) or (AData[AAt + 14] <> AData[AAt + 4]) or
    (DigitsFrom(AData, ACount, AAt + 5) <> 4) or (DigitsFrom(AData, ACount, AAt + 10) <> 4) or
    (DigitsFrom(AData, ACount, AAt + 15) <> 4) or ((AAt > 0) and (AData[AAt - 1] = AData[AAt + 4])) or
    ((AAt + 19 < ACount) and (AData[AAt + 19] = AData[AAt + 4]) and (AAt + 20 < ACount) and IsDigit(AData[AAt + 20])) then
    Exit(False);
  var Sum := 0;
  var Place := 0;
  for var I := AAt + 18 downto AAt do
    if IsDigit(AData[I]) then
    begin
      var Value := AData[I] - Ord('0');
      if Odd(Place) then
      begin
        Value := Value * 2;
        if Value > 9 then
          Dec(Value, 9);
      end;
      Inc(Sum, Value);
      Inc(Place);
    end;
  Result := Sum mod 10 = 0;
end;

{ ALength: of all of it }
function IsToken(const AData: TBytes; ACount, AAt: Integer; out AWhat: string; out ALength: Integer): Boolean;
begin
  for var Rule in TokenRules do
  begin
    if (AData[AAt] <> Ord(Rule.Prefix[1])) or not StartsAt(AData, ACount, AAt, Rule.Prefix) then
      Continue;
    var Start := AAt + Length(Rule.Prefix);
    var Run := 0;
    while (Start + Run < ACount) and (IsLetter(AData[Start + Run]) or IsDigit(AData[Start + Run]) or
      (Rule.Marks and (AData[Start + Run] in [Ord('-'), Ord('_')]))) do
      Inc(Run);
    if (Run >= Rule.Least) and ((Rule.Most = 0) or (Run <= Rule.Most)) then
    begin
      AWhat := Rule.What;
      ALength := Length(Rule.Prefix) + Run;
      Exit(True);
    end;
  end;
  Result := False;
end;

{ db_password = "s3cr3t-word", "apiKey": 'abc123def', Password := 'hunter22'. Only a value in quotes that could be a real
  one: of eight or more, not letters alone, no blank, nothing that stands for one to be put in }
function IsStoredPassword(const AData: TBytes; ACount, AAt: Integer; out ALength: Integer): Boolean;
begin
  Result := False;
  var Place := -1;
  for var Name in PasswordWords do
    if StartsAt(AData, ACount, AAt, Name, True) then
    begin
      Place := AAt + Length(Name);
      Break;
    end;
  if Place < 0 then
    Exit;
  var Limit := Min(ACount, Place + 24);
  while (Place < Limit) and IsWord(AData[Place]) do
    Inc(Place);
  if (Place < ACount) and (AData[Place] in [Ord('"'), Ord('''')]) then
    Inc(Place);
  while (Place < ACount) and (AData[Place] in [9, 32]) do
    Inc(Place);
  var Given := Place;
  if (Place < ACount) and (AData[Place] = Ord(':')) then
    Inc(Place);
  if (Place < ACount) and (AData[Place] = Ord('=')) then
    Inc(Place);
  if Place = Given then
    Exit;
  if (Place < ACount) and (AData[Place] = Ord('>')) then
    Inc(Place);
  while (Place < ACount) and (AData[Place] in [9, 32]) do
    Inc(Place);
  if (Place >= ACount) or not (AData[Place] in [Ord('"'), Ord('''')]) then
    Exit;
  var Quote := AData[Place];
  var Start := Place + 1;
  var Stop := Start;
  var Plain := True;
  while (Stop < ACount) and (AData[Stop] <> Quote) do
  begin
    if (AData[Stop] in [9, 10, 13, 32]) or (Stop - Start > LongestPassword) then
      Exit;
    Plain := Plain and IsLetter(AData[Stop]);
    Inc(Stop);
  end;
  if (Stop >= ACount) or (Stop - Start < 8) or Plain or (AData[Start] in [Ord('$'), Ord('%'), Ord('{'), Ord('<'), Ord('#')]) then
    Exit;
  var Value := '';
  for var I := Start to Stop - 1 do
    Value := Value + (if AData[I] < 128 then Char(AData[I]) else '?');
  Value := Value.ToLower;
  for var Placeholder in Placeholders do
    if Pos(Placeholder, Value) > 0 then
      Exit;
  ALength := Stop + 1 - AAt;
  Result := True;
end;

function SecretsInText(const AData: TBytes; ACount: Integer): TSecretFindings;
begin
  var Found := Default(TFound);
  var Line := 1;
  var Place := 0;
  ACount := Min(ACount, Length(AData));
  while Place < ACount do
  begin
    var Value := AData[Place];
    var Step := 1;
    var What := '';
    if Value = 10 then
      Inc(Line)
    else if (Value = Ord('-')) and StartsAt(AData, ACount, Place, '-----BEGIN ') then
    begin
      if IsKeyHeader(AData, ACount, Place) then
        Found.Add(WhatKeyFile, Line);
      Step := 11;
    end
    else if IsDigit(Value) then
    begin
      Step := DigitsFrom(AData, ACount, Place);
      if (Step = 6) and IsResidentNumber(AData, ACount, Place) then
      begin
        Found.Add(WhatResident, Line);
        Step := 14;
      end
      else if (Step = 4) and IsCardNumber(AData, ACount, Place) then
      begin
        Found.Add(WhatCard, Line);
        Step := 19;
      end;
    end
    else if TokenStart[Value] and ((Place = 0) or not IsWord(AData[Place - 1])) and IsToken(AData, ACount, Place, What, Step) then
      Found.Add(What, Line)
    else if WordStart[Value] and IsStoredPassword(AData, ACount, Place, Step) then
      Found.Add(WhatPassword, Line)
    else
      Step := 1;
    Inc(Place, Step);
  end;
  Result := Found.Items;
end;

function SecretName(const AName: string): string;
begin
  var Name := AName.ToLower;
  var Extension := ExtractFileExt(Name);
  if (Name = '.env') or StartsStr('.env.', Name) then
    { those that are filled in by who takes them }
    Result := if MatchStr(Extension, ['.example', '.sample', '.template', '.dist', '.defaults']) then '' else '환경 변수 파일(.env)'
  else if MatchStr(Name, ['id_rsa', 'id_dsa', 'id_ecdsa', 'id_ed25519']) or (Extension = '.ppk') then
    Result := 'SSH 개인 키'
  else if MatchStr(Name, ['signpri.key', 'kmpri.key']) then
    Result := '공동인증서 개인 키'
  else if MatchStr(Extension, ['.pfx', '.p12', '.jks', '.keystore']) then
    Result := '인증서와 개인 키'
  else if Extension = '.kdbx' then
    Result := '암호 관리자 파일'
  else if MatchStr(Name, ['.netrc', '_netrc', '.git-credentials', '.pgpass']) then
    Result := '로그인 정보 파일'
  else
    Result := '';
end;

{ UTF-16 with its mark as bytes: what is not ASCII becomes '?' }
function Narrowed(const AData: TBytes; var ACount: Integer): TBytes;
begin
  if (ACount < 2) or not (((AData[0] = $FF) and (AData[1] = $FE)) or ((AData[0] = $FE) and (AData[1] = $FF))) then
    Exit(AData);
  var First := if AData[0] = $FF then 0 else 1;
  SetLength(Result, ACount div 2);
  for var I := 1 to ACount div 2 - 1 do
    Result[I - 1] := if AData[2 * I + 1 - First] = 0 then AData[2 * I + First] else Ord('?');
  ACount := Max(ACount div 2 - 1, 0);
end;

function SecretsInFile(const ASource: TSourceEntry): TSecretFindings;
begin
  var Found := Default(TFound);
  var Named := SecretName(ExtractFileName(ASource.FullPath));
  if Named <> '' then
  begin
    Found.Add(Named, 0);
    Found.Items[0].Path := ASource.FullPath;
  end;
  Result := Found.Items;
  if ASource.Size = 0 then
    Exit;
  var Handle := CreateFile(PChar(LongPath(ASource.FullPath)), GENERIC_READ, FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE,
    nil, OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN, 0);
  if Handle = INVALID_HANDLE_VALUE then
    Exit;
  var Data: TBytes;
  var Count: Cardinal := 0;
  try
    SetLength(Data, Min(ASource.Size, ScanLimit));
    if not ReadFile(Handle, Data[0], Length(Data), Count, nil) then
      Exit;
  finally
    CloseHandle(Handle);
  end;
  var Size := Integer(Count);
  Data := Narrowed(Data, Size);
  for var I := 0 to Min(Size, SniffSize) - 1 do
    if Data[I] = 0 then
      Exit;
  for var Finding in SecretsInText(Data, Size) do
  begin
    var Entry := Finding;
    Entry.Path := ASource.FullPath;
    Result := Result + [Entry];
  end;
end;

function FindSecrets(const ASources: TSourceEntries; AState: TJobState): TSecretFindings;
begin
  Result := nil;
  { there may be very many: not an array that grows by one }
  var Files: TArray<Integer>;
  SetLength(Files, Length(ASources));
  var Count := 0;
  var Total: Int64 := 0;
  for var I := 0 to High(ASources) do
    if not ASources[I].Folder then
    begin
      Files[Count] := I;
      Inc(Count);
      Inc(Total, Min(ASources[I].Size, ScanLimit));
    end;
  SetLength(Files, Count);
  AState.Title := Tr('민감 정보를 찾는 중');
  AState.Start(Total);
  var Each: TArray<TSecretFindings>;
  SetLength(Each, Length(Files));
  ForEachIndex(Length(Files), Readers,
    procedure(AIndex: Integer)
    begin
      AState.Check;
      var Source := ASources[Files[AIndex]];
      AState.Current := Source.FullPath;
      Each[AIndex] := SecretsInFile(Source);
      AState.Advance(Min(Source.Size, ScanLimit));
    end);
  for var Found in Each do
    if Found <> nil then
      Result := Result + Found;
end;

function SecretFileCount(const AFindings: TSecretFindings): Integer;
begin
  Result := 0;
  for var I := 0 to High(AFindings) do
    if (I = 0) or (AFindings[I].Path <> AFindings[I - 1].Path) then
      Inc(Result);
end;

procedure PrepareStarts;
begin
  for var Rule in TokenRules do
    TokenStart[Ord(Rule.Prefix[1])] := True;
  for var Name in PasswordWords do
  begin
    WordStart[Ord(Name[1])] := True;
    WordStart[Ord(Name[1]) - 32] := True;
  end;
end;

initialization
  PrepareStarts;

end.
