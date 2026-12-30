unit LumiZip.Volumes;

{ Archives in several files. TVolumeReader shows the parts as one stream; TVolumeWriter starts a new part each time one
  is full. Two ways of naming: ZIP's own (name.z01, name.z02 ... name.zip, the last part) and plain cuts
  (name.7z.001, name.7z.002 ...). Read only: ALZ (name.alz, name.a00, name.a01 ...) and EGG (name.vol1.egg ..., where
  each part has a number and names the next one's), whose parts have a frame of their own that is left out. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.Math,
  System.Compress.StreamPacker;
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
    { bytes in front of each part that are not the archive's }
    FHeads: TArray<Integer>;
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
    { where each part begins; only with parts }
    FPartStarts: TArray<Int64>;
    FCreated: TStringList;
    { the size to go back to, -1: a new file }
    FKept: Int64;
    function PartName(APart: Integer): string;
    procedure NextPart;
    function GetPosition: Int64;
  public
    { APartSize 0: one file }
    constructor Create(const AFileName: string; APartSize: Int64; AStyle: TVolumeStyle);
    { behind what is in the file, which must have the size it had when it was read }
    constructor CreateAppend(const AFileName: string; ASize: Int64);
    destructor Destroy; override;
    procedure Write(const ABuffer; ACount: Int64);
    { Write, for the platform's packer }
    function AsOutput: TPackedWrite;
    { what is written next, up to ACount bytes, stays in one part }
    procedure Reserve(ACount: Integer);
    { rewrites bytes that were written, all in one part }
    procedure Patch(APosition: Int64; const ABuffer; ACount: Integer);
    { the parts get their final names }
    procedure Finish;
    { deletes what was written }
    procedure Discard;
    { on the disk, not only on its way there }
    procedure Flush;
    { of the last bytes of the file as it is }
    function TailCrc(ASize: Integer): Cardinal;
    function Split: Boolean;
    property Part: Integer read FPart;
    property PartStart: Int64 read FPartStart;
    { in the whole; PartPosition: in the current part }
    property Position: Int64 read GetPosition;
    function PartPosition: Int64;
    property Created: TStringList read FCreated;
  end;

{ the finished ATemporary in the place of the archive it was made from; it is deleted when that does not go }
{ ACheck, if there is one, gets ATemporary first; when it raises, the original stays }
procedure ReplaceArchive(const ATemporary, AOriginal: string; const ACheck: TProc<string> = nil);

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Generics.Collections,
  System.SafePaths,
  System.Compress.Codec,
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

{ name.alz, name.a00 ... name.a99, name.b00 ... }
function AlzPartName(const AMain: string; APart: Integer): string;
begin
  Result := ChangeFileExt(AMain, Format('.%s%.2d', [Char(Ord('a') + (APart - 1) div 100), (APart - 1) mod 100]));
end;

{ '.a07' -> 8; 0 when it is no such name. .z07 is ZIP's }
function AlzPart(const AFileName: string): Integer;
begin
  Result := 0;
  var Extension := ExtractFileExt(AFileName).ToLower;
  if (Length(Extension) = 4) and CharInSet(Extension[2], ['a'..'j']) and CharInSet(Extension[3], ['0'..'9']) and
    CharInSet(Extension[4], ['0'..'9']) then
    Result := (Ord(Extension[2]) - Ord('a')) * 100 + StrToInt(Copy(Extension, 3, 2)) + 1;
end;

type
  TEggPart = record
    Name: string;
    Number, Previous, Next: Cardinal;
    { up to the end of its own header }
    Head: Integer;
  end;

function ReadEggPart(const AFileName: string): TEggPart;
const
  SignatureEgg = $41474745;
  SignatureSplit = $24F5A262;
  SignatureEnd = $08E28222;
var
  Buffer: array[0..255] of Byte;
begin
  Result := Default(TEggPart);
  Result.Name := AFileName;
  var Handle := CreateFile(PChar(LongPath(AFileName)), GENERIC_READ, FILE_SHARE_READ or FILE_SHARE_WRITE or
    FILE_SHARE_DELETE, nil, OPEN_EXISTING, 0, 0);
  if Handle = INVALID_HANDLE_VALUE then
    Exit;
  var Count: DWORD := 0;
  ReadFile(Handle, Buffer, SizeOf(Buffer), Count, nil);
  CloseHandle(Handle);
  if (Count < 18) or (PCardinal(@Buffer)^ <> SignatureEgg) then
    Exit;
  Result.Number := PCardinal(@Buffer[6])^;
  var Place := 14;
  while Place + 7 <= Integer(Count) do
  begin
    var Signature := PCardinal(@Buffer[Place])^;
    if Signature = SignatureEnd then
    begin
      Result.Head := Place + 4;
      Exit;
    end;
    if (Signature = SignatureSplit) and (Place + 15 <= Integer(Count)) then
    begin
      Result.Previous := PCardinal(@Buffer[Place + 7])^;
      Result.Next := PCardinal(@Buffer[Place + 11])^;
    end;
    Inc(Place, 7 + PWord(@Buffer[Place + 5])^);
  end;
end;

{ the names do not matter: the parts are looked for among the .egg files of the folder by their numbers }
function EggParts(const AFileName: string): TArray<string>;
begin
  Result := [AFileName];
  var Given := ReadEggPart(AFileName);
  if (Given.Previous = 0) and (Given.Next = 0) then
    Exit;
  var Folder := ExtractFilePath(AFileName);
  var Others := TDictionary<Cardinal, TEggPart>.Create;
  try
    var Found: TSearchRec;
    if FindFirst(Folder + '*.egg', faAnyFile, Found) = 0 then
      try
        repeat
          var Part := ReadEggPart(Folder + Found.Name);
          if (Part.Number <> 0) and ((Part.Previous <> 0) or (Part.Next <> 0)) then
            Others.TryAdd(Part.Number, Part);
        until FindNext(Found) <> 0;
      finally
        FindClose(Found);
      end;
    Others.AddOrSetValue(Given.Number, Given);

    var First := Given;
    var Steps := 0;
    while (First.Previous <> 0) and (Steps <= Others.Count) do
    begin
      if not Others.TryGetValue(First.Previous, First) then
        raise EArchiveProblem.Create(Tr('분할 압축 파일의 일부가 없습니다.'));
      Inc(Steps);
    end;
    Result := [First.Name];
    while (First.Next <> 0) and (Length(Result) <= Others.Count) do
    begin
      if not Others.TryGetValue(First.Next, First) then
        raise EArchiveProblem.Create(Tr('분할 압축 파일의 일부가 없습니다.'));
      Result := Result + [First.Name];
    end;
  finally
    Others.Free;
  end;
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
  if AlzPart(AFileName) > 0 then
  begin
    if FileExists(ChangeFileExt(AFileName, '.alz')) then
      Result := ChangeFileExt(AFileName, '.alz');
  end
  else if SameText(Extension, '.egg') then
    Result := EggParts(AFileName)[0];
end;

{ how many files are in front of the last one of a ZIP, as its end says; a file beside it with such a name may be
  anybody's. High(Integer) when it does not say }
function ZipPartsBefore(const AMain: string): Integer;
begin
  Result := High(Integer);
  var Handle := CreateFile(PChar(LongPath(AMain)), GENERIC_READ, FILE_SHARE_READ or FILE_SHARE_WRITE or
    FILE_SHARE_DELETE, nil, OPEN_EXISTING, 0, 0);
  if Handle = INVALID_HANDLE_VALUE then
    Exit;
  var Source := THandleStream.Create(Handle);
  try
    const EndSize = 22;
    const EndSignature = $06054B50;
    var Tail: TBytes;
    SetLength(Tail, Min(Source.Size, EndSize + 65535));
    Source.Position := Source.Size - Length(Tail);
    if (Tail = nil) or (Source.Read(Tail[0], Length(Tail)) <> Length(Tail)) then
      Exit;
    for var I := Length(Tail) - EndSize downto 0 do
      if PCardinal(@Tail[I])^ = EndSignature then
      begin
        var Disk := PWord(@Tail[I + 4])^;
        if Disk <> $FFFF then
          Result := Disk;
        Exit;
      end;
  finally
    Source.Free;
    CloseHandle(Handle);
  end;
end;

class function TVolumes.PartsOf(const AFileName: string): TArray<string>;
begin
  Result := nil;
  var Main := MainPart(AFileName);
  var Extension := ExtractFileExt(Main);

  if SameText(Extension, '.zip') or SameText(Extension, '.zipx') then
  begin
    var Number := 1;
    var Before := if FileExists(ChangeFileExt(Main, '.z01')) then ZipPartsBefore(Main) else 0;
    while (Number <= Before) and FileExists(ChangeFileExt(Main, Format('.z%.2d', [Number]))) do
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

  if SameText(Extension, '.alz') then
  begin
    repeat
      Result := Result + [if Result = nil then Main else AlzPartName(Main, Length(Result))];
    until not FileExists(AlzPartName(Main, Length(Result)));
    Exit;
  end;
  if SameText(Extension, '.egg') then
    Exit(EggParts(Main));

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

const
  { around each part of an ALZ but before the first and behind the last }
  AlzHead = 8;
  AlzTail = 16;

constructor TVolumeReader.Create(const AFileName: string);
begin
  inherited Create;
  FNames := TVolumes.PartsOf(AFileName);
  FPart := -1;
  SetLength(FStarts, Length(FNames));
  SetLength(FHeads, Length(FNames));
  var Extension := ExtractFileExt(FNames[0]);
  for var I := 0 to High(FNames) do
  begin
    OpenPart(I);
    FStarts[I] := FSize;
    var Size := FFile.Size;
    if SameText(Extension, '.alz') then
    begin
      FHeads[I] := if I = 0 then 0 else AlzHead;
      if I < High(FNames) then
        Dec(Size, AlzTail);
    end
    else if SameText(Extension, '.egg') and (I > 0) then
      FHeads[I] := ReadEggPart(FNames[I]).Head;
    Inc(FSize, Max(Size - FHeads[I], 0));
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
    raise EArchiveProblem.Create(Tr('파일을 열 수 없습니다: ') + FNames[APart] + ' ' + SysErrorMessage(GetLastError));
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
    raise EArchiveProblem.Create(Tr('분할 압축 파일의 일부가 없습니다.'));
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
    var Place := FPosition - FStarts[Wanted] + FHeads[Wanted];
    if FFile.Position <> Place then
      FFile.Position := Place;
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

procedure ReplaceArchive(const ATemporary, AOriginal: string; const ACheck: TProc<string>);
begin
  if Assigned(ACheck) then
    try
      ACheck(ATemporary);
    except
      System.SysUtils.DeleteFile(LongPath(ATemporary));
      raise;
    end;
  if MoveFileEx(PChar(LongPath(ATemporary)), PChar(LongPath(AOriginal)),
    MOVEFILE_REPLACE_EXISTING or MOVEFILE_WRITE_THROUGH) then
    Exit;
  var Reason := SysErrorMessage(GetLastError);
  System.SysUtils.DeleteFile(LongPath(ATemporary));
  raise EArchiveProblem.Create(Tr('압축 파일을 바꿀 수 없습니다. ') + Reason);
end;

constructor TVolumeWriter.Create(const AFileName: string; APartSize: Int64; AStyle: TVolumeStyle);
begin
  inherited Create;
  FFileName := AFileName;
  FPartSize := APartSize;
  FStyle := AStyle;
  FCreated := TStringList.Create;
  FPart := -1;
  FKept := -1;
  NextPart;
end;

constructor TVolumeWriter.CreateAppend(const AFileName: string; ASize: Int64);
begin
  inherited Create;
  FFileName := AFileName;
  FCreated := TStringList.Create;
  FKept := ASize;
  FFile := TFileStream.Create(LongPath(AFileName), fmOpenReadWrite or fmShareDenyWrite);
  if FFile.Size <> ASize then
    raise EArchiveProblem.Create(Tr('다른 프로그램이 파일을 바꾸었습니다: ') + AFileName);
  FFile.Position := ASize;
end;

procedure TVolumeWriter.Flush;
begin
  if not FlushFileBuffers(FFile.Handle) then
    RaiseLastOSError;
end;

function TVolumeWriter.TailCrc(ASize: Integer): Cardinal;
begin
  var Back := FFile.Position;
  var Tail: TBytes;
  SetLength(Tail, Min(FFile.Size, ASize));
  FFile.Position := FFile.Size - Length(Tail);
  FFile.ReadBuffer(Tail[0], Length(Tail));
  FFile.Position := Back;
  Result := UpdateCrc(0, @Tail[0], Length(Tail));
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
  FPartStarts := FPartStarts + [FPartStart];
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

function TVolumeWriter.AsOutput: TPackedWrite;
begin
  Result := procedure(AData: Pointer; ACount: Int64)
    begin
      Write(AData^, ACount);
    end;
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
  if APosition < FPartStart then
  begin
    var Wanted := 0;
    while FPartStarts[Wanted + 1] <= APosition do
      Inc(Wanted);
    if APosition + ACount > FPartStarts[Wanted + 1] then
      raise EArchiveProblem.Create('Patch');
    var Before := TFileStream.Create(LongPath(PartName(Wanted)), fmOpenReadWrite or fmShareDenyWrite);
    try
      Before.Position := APosition - FPartStarts[Wanted];
      Before.WriteBuffer(ABuffer, ACount);
    finally
      Before.Free;
    end;
    Exit;
  end;
  var Back := FFile.Position;
  FFile.Position := APosition - FPartStart;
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
      raise EArchiveProblem.Create(Tr('파일을 만들 수 없습니다: ') + FFileName);
    FCreated[FCreated.Count - 1] := FFileName;
  end;
end;

procedure TVolumeWriter.Discard;
begin
  if FKept >= 0 then
  begin
    if FFile <> nil then
      FFile.Size := FKept;
    FreeAndNil(FFile);
    Exit;
  end;
  FreeAndNil(FFile);
  for var Name in FCreated do
    System.SysUtils.DeleteFile(LongPath(Name));
end;

end.
