unit LumiZip.Files;

{ Files on the disk as a whole: copying, deleting, checksums, names that are free }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.SafePaths,
  LumiZip.Types;
{$ENDREGION}

{ also a folder }
function PathExists(const APath: string): Boolean;
{ a path like APath that does not exist: 'name (2).ext' }
function UnusedPath(const APath: string): string;
{ for good: AFiles, then those of AFolders with nothing left in them. A folder that got something new stays }
procedure DeleteSources(const AFiles, AFolders: TArray<string>; AState: TJobState);
{ to the recycle bin, or for good }
procedure RemoveFiles(const APaths: TArray<string>; ARecycle: Boolean);
{ False: network and removable drives have no recycle bin }
function CanRecycle(const APaths: TArray<string>): Boolean;

type
  TChecksum = record
    Name: string;
    Value: string;
  end;

{ ANames: only these; nil: every kind }
function Checksums(const AFileName: string; AState: TJobState; const ANames: TArray<string> = nil): TArray<TChecksum>;
{ with all that Windows keeps of a file. What was at ATarget stays until the copy is whole }
procedure CopyWhole(const ASource, ATarget: string; AState: TJobState);

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.SyncObjs,
  System.Generics.Collections,
  System.Math,
  System.StrUtils,
  System.DateUtils,
  System.Hash,
  System.IOUtils,
  System.Generics.Defaults,
  System.Compress.Codec,
  System.Compress.Workers,
  System.Compress.ReadAhead,
  Winapi.Windows,
  Winapi.ShellAPI,
  LumiZip.MailNames,
  LumiZip.Volumes,
  LumiZip.Alzip,
  LumiZip.Udf,
  LumiZip.Wim,
  LumiZip.DiskImages,
  LumiZip.Cab,
  LumiZip.Ignore,
  LumiZip.Update,
  LumiZip.Native;
{$ENDREGION}

function PathExists(const APath: string): Boolean;
begin
  Result := GetFileAttributes(PChar(LongPath(APath))) <> INVALID_FILE_ATTRIBUTES;
end;

function UnusedPath(const APath: string): string;
begin
  Result := APath;
  var Extension := ExtractFileExt(APath);
  var Stem := Copy(APath, 1, Length(APath) - Length(Extension));
  var Number := 1;
  while PathExists(Result) do
  begin
    Inc(Number);
    Result := Format('%s (%d)%s', [Stem, Number, Extension]);
  end;
end;

{ 0: it is gone }
function DeleteOne(const APath: string; AFolder: Boolean): Cardinal;

  function Tried: Cardinal;
  begin
    var Name := LongPath(APath);
    var Gone := if AFolder then RemoveDirectory(PChar(Name)) else Winapi.Windows.DeleteFile(PChar(Name));
    Result := if Gone then 0 else GetLastError;
    if (Result = ERROR_FILE_NOT_FOUND) or (Result = ERROR_PATH_NOT_FOUND) then
      Result := 0;
  end;

begin
  Result := Tried;
  if Result <> ERROR_ACCESS_DENIED then
    Exit;
  var Name := LongPath(APath);
  var Attributes := GetFileAttributes(PChar(Name));
  if (Attributes = INVALID_FILE_ATTRIBUTES) or (Attributes and FILE_ATTRIBUTE_READONLY = 0) then
    Exit;
  SetFileAttributes(PChar(Name), Attributes and not FILE_ATTRIBUTE_READONLY);
  Result := Tried;
  if Result <> 0 then
    SetFileAttributes(PChar(Name), Attributes);
end;

procedure DeleteSources(const AFiles, AFolders: TArray<string>; AState: TJobState);
const
  DeleteThreads = 16;
begin
  var Files := AFiles;
  var Failed := 0;
  AState.Start(0, Length(AFiles) + Length(AFolders));
  ForEachIndex(Length(Files), DeleteThreads,
    procedure(APlace: Integer)
    begin
      AState.Check;
      AState.Current := Files[APlace];
      var Reason := DeleteOne(Files[APlace], False);
      { with very many the first ones tell enough }
      if (Reason <> 0) and (TInterlocked.Increment(Failed) <= 20) then
        AState.AddProblem(Files[APlace] + Tr(': 삭제하지 못했습니다. ') + SysErrorMessage(Reason));
      AState.ItemDone;
    end);
  if Failed > 20 then
    AState.AddProblem(Format(Tr('삭제하지 못한 파일이 모두 %s개 있습니다.'), [NumberText(Failed)]));

  { what is in a folder has a longer path than the folder }
  var Folders := Copy(AFolders);
  TArray.Sort<string>(Folders, TComparer<string>.Construct(
    function(const ALeft, ARight: string): Integer
    begin
      Result := Length(ARight) - Length(ALeft);
    end));
  var Kept := '';
  for var Folder in Folders do
  begin
    AState.Check;
    var Reason := DeleteOne(Folder, True);
    if Reason = ERROR_DIR_NOT_EMPTY then
      Kept := Folder
    else if Reason <> 0 then
      AState.AddProblem(Folder + Tr(': 삭제하지 못했습니다. ') + SysErrorMessage(Reason));
    AState.ItemDone;
  end;
  if (Kept <> '') and (Failed = 0) then
    AState.AddNote(Tr('압축하지 않은 파일이 있어 폴더를 남겨 두었습니다: ') + Kept);
end;

procedure RemoveFiles(const APaths: TArray<string>; ARecycle: Boolean);
var
  Operation: TSHFileOpStruct;
begin
  if APaths = nil then
    Exit;
  { and one more at the end }
  var Names := string.Join(#0, APaths) + #0#0;
  FillChar(Operation, SizeOf(Operation), 0);
  Operation.wFunc := FO_DELETE;
  Operation.pFrom := PChar(Names);
  Operation.fFlags := FOF_NOCONFIRMATION or FOF_SILENT or FOF_NOERRORUI;
  { Windows asks before it deletes for good what the recycle bin cannot take }
  if ARecycle then
    Operation.fFlags := FOF_NOCONFIRMATION or FOF_SILENT or FOF_ALLOWUNDO or FOF_WANTNUKEWARNING;
  if (SHFileOperation(Operation) <> 0) or Operation.fAnyOperationsAborted then
    raise EArchiveProblem.Create(Tr('삭제하지 못한 파일이 있습니다.'));
end;

function CanRecycle(const APaths: TArray<string>): Boolean;
begin
  for var Path in APaths do
  begin
    var Full := ExpandFileName(Path);
    if Full.StartsWith('\\') or
      (GetDriveType(PChar(IncludeTrailingPathDelimiter(ExtractFileDrive(Full)))) <> DRIVE_FIXED) then
      Exit(False);
  end;
  Result := True;
end;

function Checksums(const AFileName: string; AState: TJobState; const ANames: TArray<string>): TArray<TChecksum>;
var
  Sums: TArray<TChecksum>;

  function Wanted(const AName: string): Boolean;
  begin
    Result := (ANames = nil) or MatchText(AName, ANames);
  end;

  procedure Add(const AName, AValue: string);
  begin
    var Sum: TChecksum;
    Sum.Name := AName;
    Sum.Value := AValue.ToLower;
    Sums := Sums + [Sum];
  end;

const
  NameCrc = 'CRC32';
  NameMd5 = 'MD5';
  NameSha1 = 'SHA-1';
  NameSha256 = 'SHA-256';
  NameSha512 = 'SHA-512';
begin
  Sums := nil;
  var WithCrc := Wanted(NameCrc);
  var WithMd5 := Wanted(NameMd5);
  var WithSha1 := Wanted(NameSha1);
  var WithSha256 := Wanted(NameSha256);
  var WithSha512 := Wanted(NameSha512);
  var Source := TFileStream.Create(LongPath(AFileName), fmOpenRead or fmShareDenyNone);
  try
    AState.Start(Source.Size);
    var Crc: Cardinal := 0;
    var Md5 := THashMD5.Create;
    var Sha1 := THashSHA1.Create;
    var Sha256 := THashSHA2.Create(THashSHA2.TSHA2Version.SHA256);
    var Sha512 := THashSHA2.Create(THashSHA2.TSHA2Version.SHA512);
    var Buffer: TBytes;
    SetLength(Buffer, 1 shl 20);
    while True do
    begin
      var Count := ReadPart(Source, Buffer[0], Length(Buffer));
      if Count = 0 then
        Break;
      if WithCrc then
        Crc := UpdateCrc(Crc, @Buffer[0], Count);
      if WithMd5 then
        Md5.Update(Buffer, Count);
      if WithSha1 then
        Sha1.Update(Buffer, Count);
      if WithSha256 then
        Sha256.Update(Buffer, Count);
      if WithSha512 then
        Sha512.Update(Buffer, Count);
      AState.Advance(Count);
    end;
    if WithCrc then
      Add(NameCrc, IntToHex(Crc, 8));
    if WithMd5 then
      Add(NameMd5, Md5.HashAsString);
    if WithSha1 then
      Add(NameSha1, Sha1.HashAsString);
    if WithSha256 then
      Add(NameSha256, Sha256.HashAsString);
    if WithSha512 then
      Add(NameSha512, Sha512.HashAsString);
  finally
    Source.Free;
  end;
  Result := Sums;
end;

type
  TCopying = record
    State: TJobState;
    Done: Int64;
  end;
  PCopying = ^TCopying;

const
  ProgressContinue = 0;
  ProgressCancel = 1;

function CopyFileExW(ASource, ATarget: PWideChar; AProgress, AData: Pointer; ACancel: PBOOL; AFlags: DWORD): BOOL;
  stdcall; external 'kernel32.dll';

{ no exception may leave it: Windows is the caller }
function CopyProgress(ATotal, ADone, AStreamSize, AStreamDone: Int64; AStream, AReason: DWORD; ASource, ATarget: THandle;
  AData: Pointer): DWORD; stdcall;
begin
  Result := ProgressContinue;
  var Copying := PCopying(AData);
  try
    var New := ADone - Copying.Done;
    Copying.Done := ADone;
    Copying.State.Advance(New);
  except
    Result := ProgressCancel;
  end;
end;

procedure CopyWhole(const ASource, ATarget: string; AState: TJobState);
begin
  var Temporary := ATarget + TemporaryExtension;
  var Copying: TCopying;
  Copying.State := AState;
  Copying.Done := 0;
  AState.Start(TFile.GetSize(LongPath(ASource)));
  try
    if not CopyFileExW(PWideChar(LongPath(ASource)), PWideChar(LongPath(Temporary)), @CopyProgress, @Copying, nil, 0) then
    begin
      var Problem := GetLastError;
      AState.Check;
      raise EArchiveProblem.Create(ATarget + ': ' + SysErrorMessage(Problem));
    end;
    { what is there is replaced only when nobody has stopped it }
    AState.Check;
    if not MoveFileEx(PChar(LongPath(Temporary)), PChar(LongPath(ATarget)), MOVEFILE_REPLACE_EXISTING) then
      raise EArchiveProblem.Create(ATarget + ': ' + SysErrorMessage(GetLastError));
  except
    Winapi.Windows.DeleteFile(PChar(LongPath(Temporary)));
    raise;
  end;
end;

end.
