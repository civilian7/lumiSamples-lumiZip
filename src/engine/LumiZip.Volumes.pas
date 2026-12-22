unit LumiZip.Volumes;

{ Archives in several files. TVolumeReader shows the parts as one stream; TVolumeWriter starts a new part each time one
  is full. Two ways of naming: ZIP's own (name.z01, name.z02 ... name.zip, the last part) and plain cuts
  (name.7z.001, name.7z.002 ...). }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.Math;
{$ENDREGION}

type
  { every part of an archive, given any of them, first to last }
  TVolumes = record
    class function PartsOf(const AFileName: string): TArray<string>; static;
    { the part a user means when a later one was picked (name.z02 -> name.zip, name.002 -> name.001) }
    class function MainPart(const AFileName: string): string; static;
  end;

  TVolumeReader = class(TStream)
  private
    FNames: TArray<string>;
    FStarts: TArray<Int64>;
    FSize: Int64;
    FPosition: Int64;
    FPart: Integer;
    FFile: THandleStream;
    procedure ClosePart;
    procedure OpenPart(APart: Integer);
  protected
    function GetSize: Int64; override;
  public
    constructor Create(const AFileName: string);
    destructor Destroy; override;
    function Read(var ABuffer; ACount: Longint): Longint; override;
    function Write(const ABuffer; ACount: Longint): Longint; override;
    function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
    { where a part begins in the whole }
    function PartStart(APart: Integer): Int64;
    function PartCount: Integer;
  end;

  TVolumeStyle = (vsZip, vsNumbered);

  TVolumeWriter = class
  private
    FFileName: string;
    FPartSize: Int64;
    FStyle: TVolumeStyle;
    FFile: TFileStream;
    FPart: Integer;
    FPartStart: Int64;
    FCreated: TStringList;
    function PartName(APart: Integer): string;
    procedure NextPart;
    function GetPosition: Int64;
  public
    { APartSize 0: one file }
    constructor Create(const AFileName: string; APartSize: Int64; AStyle: TVolumeStyle);
    destructor Destroy; override;
    procedure Write(const ABuffer; ACount: Int64);
    { what is written next, up to ACount bytes, stays in one part }
    procedure Reserve(ACount: Integer);
    { rewrites bytes that were written; only without parts }
    procedure Patch(APosition: Int64; const ABuffer; ACount: Integer);
    { the parts get their final names }
    procedure Finish;
    { deletes what was written }
    procedure Discard;
    function Split: Boolean;
    property Part: Integer read FPart;
    property PartStart: Int64 read FPartStart;
    { in the whole; PartPosition: in the current part }
    property Position: Int64 read GetPosition;
    function PartPosition: Int64;
    property Created: TStringList read FCreated;
  end;

implementation

{$REGION 'uses'}
uses
  Winapi.Windows,
  LumiZip.Types;
{$ENDREGION}

{ TVolumes }

{ '.001' -> 1, '.z07' -> 7 (APrefix 'z'), anything else 0 }
function PartNumber(const AExtension: string; const APrefix: string): Integer;
begin
  Result := 0;
  var Digits := Copy(AExtension, 2 + Length(APrefix), MaxInt);
  if (Length(Digits) >= 2) and SameText(Copy(AExtension, 2, Length(APrefix)), APrefix) then
    if not TryStrToInt(Digits, Result) then
      Result := 0;
end;

{ 'name.part03.rar' -> 'name.part%.2d.rar', '' when it is no such name }
function RarPattern(const AFileName: string): string;
begin
  Result := '';
  if not SameText(ExtractFileExt(AFileName), '.rar') then
    Exit;
  var Stem := ChangeFileExt(AFileName, '');
  var PartExtension := ExtractFileExt(Stem);
  if PartNumber('.' + Copy(PartExtension, 6, MaxInt).PadLeft(2, '0'), '') = 0 then
    Exit;
  if SameText(Copy(PartExtension, 1, 5), '.part') then
    Result := StringReplace(ChangeFileExt(Stem, ''), '%', '%%', [rfReplaceAll]) + '.part%.' + IntToStr(Length(PartExtension) - 5) + 'd.rar';
end;

class function TVolumes.MainPart(const AFileName: string): string;
begin
  Result := AFileName;
  var Extension := ExtractFileExt(AFileName);
  if PartNumber(Extension, 'z') > 0 then
    Result := ChangeFileExt(AFileName, '.zip')
  else if (Length(Extension) = 4) and (PartNumber(Extension, '') > 0) then
    Result := ChangeFileExt(AFileName, '.001')
  else if RarPattern(AFileName) <> '' then
    Result := Format(RarPattern(AFileName), [1]);
  if not FileExists(Result) then
    Result := AFileName;
end;

class function TVolumes.PartsOf(const AFileName: string): TArray<string>;
begin
  Result := nil;
  var Main := MainPart(AFileName);
  var Extension := ExtractFileExt(Main);

  if SameText(Extension, '.zip') or SameText(Extension, '.zipx') then
  begin
    var Number := 1;
    while FileExists(ChangeFileExt(Main, Format('.z%.2d', [Number]))) do
    begin
      Result := Result + [ChangeFileExt(Main, Format('.z%.2d', [Number]))];
      Inc(Number);
    end;
    Exit(Result + [Main]);
  end;

  if SameText(Extension, '.001') then
  begin
    var Number := 1;
    while FileExists(ChangeFileExt(Main, Format('.%.3d', [Number]))) do
    begin
      Result := Result + [ChangeFileExt(Main, Format('.%.3d', [Number]))];
      Inc(Number);
    end;
    Exit;
  end;

  var Pattern := RarPattern(Main);
  if Pattern <> '' then
  begin
    var Number := 1;
    while FileExists(Format(Pattern, [Number])) do
    begin
      Result := Result + [Format(Pattern, [Number])];
      Inc(Number);
    end;
  end;
  if Result = nil then
    Result := [Main];
end;

{ TVolumeReader }

constructor TVolumeReader.Create(const AFileName: string);
begin
  inherited Create;
  FNames := TVolumes.PartsOf(AFileName);
  FPart := -1;
  SetLength(FStarts, Length(FNames));
  for var I := 0 to High(FNames) do
  begin
    OpenPart(I);
    FStarts[I] := FSize;
    Inc(FSize, FFile.Size);
  end;
end;

destructor TVolumeReader.Destroy;
begin
  ClosePart;
  inherited;
end;

procedure TVolumeReader.ClosePart;
begin
  if FFile <> nil then
    CloseHandle(FFile.Handle);
  FreeAndNil(FFile);
  FPart := -1;
end;

procedure TVolumeReader.OpenPart(APart: Integer);
begin
  if APart = FPart then
    Exit;
  ClosePart;
  { an archive that is open here may still be deleted or renamed, which TFileStream does not allow }
  var Handle := CreateFile(PChar(LongPath(FNames[APart])), GENERIC_READ, FILE_SHARE_READ or FILE_SHARE_DELETE, nil,
    OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, 0);
  if Handle = INVALID_HANDLE_VALUE then
    raise EArchiveProblem.Create('파일을 열 수 없습니다: ' + FNames[APart] + ' ' + SysErrorMessage(GetLastError));
  FFile := THandleStream.Create(Handle);
  FPart := APart;
end;

function TVolumeReader.GetSize: Int64;
begin
  Result := FSize;
end;

function TVolumeReader.PartCount: Integer;
begin
  Result := Length(FNames);
end;

function TVolumeReader.PartStart(APart: Integer): Int64;
begin
  if (APart < 0) or (APart > High(FStarts)) then
    raise EArchiveProblem.Create('분할 압축 파일의 일부가 없습니다.');
  Result := FStarts[APart];
end;

function TVolumeReader.Read(var ABuffer; ACount: Longint): Longint;
begin
  Result := 0;
  while (Result < ACount) and (FPosition < FSize) do
  begin
    var Wanted := High(FStarts);
    while FStarts[Wanted] > FPosition do
      Dec(Wanted);
    OpenPart(Wanted);
    var PartEnd := if Wanted = High(FStarts) then FSize else FStarts[Wanted + 1];
    var Count := Min(Int64(ACount - Result), PartEnd - FPosition);
    if FFile.Position <> FPosition - FStarts[Wanted] then
      FFile.Position := FPosition - FStarts[Wanted];
    var Taken := FFile.Read((PByte(@ABuffer) + Result)^, Count);
    if Taken <= 0 then
      Exit;
    Inc(Result, Taken);
    Inc(FPosition, Taken);
  end;
end;

function TVolumeReader.Write(const ABuffer; ACount: Longint): Longint;
begin
  raise EStreamError.Create('TVolumeReader is read-only');
end;

function TVolumeReader.Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64;
begin
  case AOrigin of
    soBeginning: FPosition := AOffset;
    soCurrent: Inc(FPosition, AOffset);
    soEnd: FPosition := FSize + AOffset;
  end;
  if FPosition < 0 then
    FPosition := 0;
  Result := FPosition;
end;

{ TVolumeWriter }

constructor TVolumeWriter.Create(const AFileName: string; APartSize: Int64; AStyle: TVolumeStyle);
begin
  inherited Create;
  FFileName := AFileName;
  FPartSize := APartSize;
  FStyle := AStyle;
  FCreated := TStringList.Create;
  FPart := -1;
  NextPart;
end;

destructor TVolumeWriter.Destroy;
begin
  FFile.Free;
  FCreated.Free;
  inherited;
end;

function TVolumeWriter.Split: Boolean;
begin
  Result := FPartSize > 0;
end;

{ while writing: ZIP's last part is not known yet, so it is name.zNN too until Finish }
function TVolumeWriter.PartName(APart: Integer): string;
begin
  if not Split then
    Result := FFileName
  else if FStyle = vsZip then
    Result := ChangeFileExt(FFileName, Format('.z%.2d', [APart + 1]))
  else
    Result := FFileName + Format('.%.3d', [APart + 1]);
end;

procedure TVolumeWriter.NextPart;
begin
  if FFile <> nil then
    Inc(FPartStart, FFile.Size);
  FreeAndNil(FFile);
  Inc(FPart);
  var Name := PartName(FPart);
  FFile := TFileStream.Create(LongPath(Name), fmCreate);
  FCreated.Add(Name);
end;

function TVolumeWriter.PartPosition: Int64;
begin
  Result := FFile.Position;
end;

function TVolumeWriter.GetPosition: Int64;
begin
  Result := FPartStart + FFile.Position;
end;

procedure TVolumeWriter.Reserve(ACount: Integer);
begin
  if Split and (FFile.Position > 0) and (FPartSize - FFile.Position < ACount) then
    NextPart;
end;

procedure TVolumeWriter.Write(const ABuffer; ACount: Int64);
begin
  var Source := PByte(@ABuffer);
  while ACount > 0 do
  begin
    if Split and (FFile.Position >= FPartSize) then
      NextPart;
    var Count := Min(ACount, Int64(1) shl 26);
    if Split then
      Count := Min(Count, FPartSize - FFile.Position);
    FFile.WriteBuffer(Source^, Count);
    Inc(Source, Count);
    Dec(ACount, Count);
  end;
end;

procedure TVolumeWriter.Patch(APosition: Int64; const ABuffer; ACount: Integer);
begin
  var Back := FFile.Position;
  FFile.Position := APosition;
  FFile.WriteBuffer(ABuffer, ACount);
  FFile.Position := Back;
end;

procedure TVolumeWriter.Finish;
begin
  FreeAndNil(FFile);
  if Split and (FStyle = vsZip) then
  begin
    if FileExists(FFileName) then
      DeleteFile(FFileName);
    var Last := FCreated[FCreated.Count - 1];
    if not RenameFile(Last, FFileName) then
      raise EArchiveProblem.Create('파일을 만들 수 없습니다: ' + FFileName);
    FCreated[FCreated.Count - 1] := FFileName;
  end;
end;

procedure TVolumeWriter.Discard;
begin
  FreeAndNil(FFile);
  for var Name in FCreated do
    System.SysUtils.DeleteFile(LongPath(Name));
end;

end.
