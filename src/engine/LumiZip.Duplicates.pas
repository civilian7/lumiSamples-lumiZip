unit LumiZip.Duplicates;

{ Files with the same contents. Only those of one size are read: first their beginning and end, and the whole of those
  that are still alike. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.SafePaths,
  LumiZip.Types;
{$ENDREGION}

type
  TFoundFile = record
    Path: string;
    Size: Int64;
    { a FILETIME }
    Time: Int64;
  end;

  { the same contents, two files or more }
  TDuplicateGroup = TArray<TFoundFile>;

{ those with the most to gain first. Left out: empty files, those smaller than ASmallest, what is behind links, files that
  are only in the cloud, Windows' own folders, and further names (hard links) of a file: they need no room }
function FindDuplicates(const AFolders: TArray<string>; ASmallest: Int64; AState: TJobState): TArray<TDuplicateGroup>;
{ still as it was when it was found }
function IsUnchanged(const AFile: TFoundFile): Boolean;
{ what is gained when one of each is left }
function WastedSize(const AGroups: TArray<TDuplicateGroup>): Int64;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.SyncObjs,
  System.Generics.Collections,
  System.Generics.Defaults,
  System.Compress.Workers,
  Winapi.Windows,
  LumiZip.Crypto;
{$ENDREGION}

const
  { files up to twice this are read whole at once }
  EdgeSize = 32 * 1024;
  Readers = 6;
  AttributeRecallOnOpen = $40000;
  AttributeRecallOnData = $400000;

function TimeOf(const ATime: TFileTime): Int64;
begin
  Result := Int64(ATime.dwHighDateTime) shl 32 or ATime.dwLowDateTime;
end;

procedure Scan(const AFolder: string; ASmallest: Int64; const AWindows: string; AFound: TList<TFoundFile>;
  ASeen: TDictionary<string, Boolean>; AState: TJobState);
var
  Data: TWin32FindData;
begin
  AState.Check;
  AState.Current := AFolder;
  if SameText(AFolder, AWindows) or not ASeen.TryAdd(AFolder.ToLower, True) then
    Exit;
  var Base := IncludeTrailingPathDelimiter(AFolder);
  var Handle := FindFirstFileEx(PChar(LongPath(Base + '*')), FindExInfoBasic, @Data, FindExSearchNameMatch, nil,
    FIND_FIRST_EX_LARGE_FETCH);
  if Handle = INVALID_HANDLE_VALUE then
    Exit;
  var Below: TArray<string> := nil;
  try
    repeat
      var Name := string(PChar(@Data.cFileName[0]));
      var Attributes := Data.dwFileAttributes;
      if (Name = '.') or (Name = '..') or
        (Attributes and (AttributeRecallOnOpen or AttributeRecallOnData or FILE_ATTRIBUTE_OFFLINE) <> 0) then
        Continue;
      if Attributes and FILE_ATTRIBUTE_DIRECTORY <> 0 then
      begin
        { $Recycle.Bin and the like. A link's target is somewhere else, or found by its own name }
        if Attributes and (FILE_ATTRIBUTE_SYSTEM or FILE_ATTRIBUTE_REPARSE_POINT) = 0 then
          Below := Below + [Base + Name];
        Continue;
      end;
      if Attributes and FILE_ATTRIBUTE_REPARSE_POINT <> 0 then
        Continue;
      var Entry: TFoundFile;
      Entry.Path := Base + Name;
      Entry.Size := Int64(Data.nFileSizeHigh) shl 32 or Data.nFileSizeLow;
      Entry.Time := TimeOf(Data.ftLastWriteTime);
      if Entry.Size >= Max(ASmallest, 1) then
        AFound.Add(Entry);
    until not FindNextFile(Handle, Data);
  finally
    Winapi.Windows.FindClose(Handle);
  end;
  for var Folder in Below do
    Scan(Folder, ASmallest, AWindows, AFound, ASeen, AState);
end;

function OpenForReading(const APath: string): THandle;
begin
  Result := CreateFile(PChar(LongPath(APath)), GENERIC_READ, FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE,
    nil, OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN, 0);
end;

{ of the first and the last bytes, or of all; '' when it cannot be read }
function KeyOf(const AFile: TFoundFile; AWhole: Boolean; out AIdentity: string; AState: TJobState): string;
var
  About: TByHandleFileInformation;
begin
  Result := '';
  AIdentity := '';
  var Handle := OpenForReading(AFile.Path);
  if Handle = INVALID_HANDLE_VALUE then
    Exit;
  var Hash := THash.Create(AlgorithmSha256, nil);
  try
    if GetFileInformationByHandle(Handle, About) then
      AIdentity := Format('%x-%x-%x', [About.dwVolumeSerialNumber, About.nFileIndexHigh, About.nFileIndexLow]);
    var Buffer: TBytes;
    SetLength(Buffer, if AWhole then 1 shl 20 else 2 * EdgeSize);
    var Left := AFile.Size;
    var Skips := not AWhole and (AFile.Size > 2 * EdgeSize);
    if Skips then
      Left := 2 * EdgeSize;
    while Left > 0 do
    begin
      AState.Check;
      var Wanted := Cardinal(Min(Left, if Skips then EdgeSize else Length(Buffer)));
      var Count: Cardinal := 0;
      { shorter than it was a moment ago: somebody writes to it }
      if not ReadFile(Handle, Buffer[0], Wanted, Count, nil) or (Count <> Wanted) then
        Exit;
      Hash.Add(@Buffer[0], Count);
      Dec(Left, Count);
      if AWhole then
        AState.Advance(Count)
      else if Skips and (Left > 0) and not SetFilePointerEx(Handle, AFile.Size - EdgeSize, nil, FILE_BEGIN) then
        Exit;
    end;
    for var Value in Hash.Value(32) do
      Result := Result + IntToHex(Value, 2);
  finally
    Hash.Free;
    CloseHandle(Handle);
  end;
end;

{ AGroups split by what is read of each file; what is alone then is left out }
function Split(const AGroups: TArray<TDuplicateGroup>; AWhole: Boolean; var AUnread: Integer;
  AState: TJobState): TArray<TDuplicateGroup>;
begin
  var Files := TList<TFoundFile>.Create;
  var Starts: TArray<Integer> := nil;
  var Kept := TList<TDuplicateGroup>.Create;
  var ByKey := TObjectDictionary<string, TList<TFoundFile>>.Create([doOwnsValues]);
  var Known := TDictionary<string, Boolean>.Create;
  try
    SetLength(Starts, Length(AGroups));
    for var I := 0 to High(AGroups) do
    begin
      Starts[I] := Files.Count;
      Files.AddRange(AGroups[I]);
    end;
    var Keys, Identities: TArray<string>;
    SetLength(Keys, Files.Count);
    SetLength(Identities, Files.Count);
    ForEachIndex(Files.Count, Readers,
      procedure(AIndex: Integer)
      begin
        AState.Check;
        Keys[AIndex] := KeyOf(Files[AIndex], AWhole, Identities[AIndex], AState);
      end);
    for var I := 0 to High(AGroups) do
    begin
      ByKey.Clear;
      Known.Clear;
      var Order: TArray<string> := nil;
      for var K := Starts[I] to Starts[I] + High(AGroups[I]) do
      begin
        if Keys[K] = '' then
        begin
          Inc(AUnread);
          Continue;
        end;
        if (Identities[K] <> '') and not Known.TryAdd(Identities[K], True) then
          Continue;
        var Alike: TList<TFoundFile>;
        if not ByKey.TryGetValue(Keys[K], Alike) then
        begin
          Alike := TList<TFoundFile>.Create;
          ByKey.Add(Keys[K], Alike);
          Order := Order + [Keys[K]];
        end;
        Alike.Add(Files[K]);
      end;
      for var Key in Order do
        if ByKey[Key].Count > 1 then
          Kept.Add(ByKey[Key].ToArray);
    end;
    Result := Kept.ToArray;
  finally
    Known.Free;
    ByKey.Free;
    Kept.Free;
    Files.Free;
  end;
end;

function FindDuplicates(const AFolders: TArray<string>; ASmallest: Int64; AState: TJobState): TArray<TDuplicateGroup>;
var
  Windows: array[0..MAX_PATH] of Char;
begin
  Result := nil;
  var Found := TList<TFoundFile>.Create;
  var Seen := TDictionary<string, Boolean>.Create;
  var Groups := TList<TDuplicateGroup>.Create;
  var Rest := TList<TDuplicateGroup>.Create;
  try
    AState.Title := Tr('파일 목록을 만드는 중');
    GetWindowsDirectory(@Windows[0], MAX_PATH);
    for var Folder in AFolders do
    begin
      var Path := ExpandFileName(Folder);
      if not DirectoryExists(Path) then
        raise EArchiveProblem.Create(Tr('폴더를 찾을 수 없습니다: ') + Folder);
      if Length(Path) > 3 then
        Path := ExcludeTrailingPathDelimiter(Path);
      Scan(Path, ASmallest, string(PChar(@Windows[0])), Found, Seen, AState);
    end;
    Found.Sort(TComparer<TFoundFile>.Construct(
      function(const ALeft, ARight: TFoundFile): Integer
      begin
        Result := CompareValue(ALeft.Size, ARight.Size);
        if Result = 0 then
          Result := CompareText(ALeft.Path, ARight.Path);
      end));
    var First := 0;
    for var I := 1 to Found.Count do
      if (I = Found.Count) or (Found[I].Size <> Found[First].Size) then
      begin
        if I - First > 1 then
        begin
          var Group: TDuplicateGroup := nil;
          SetLength(Group, I - First);
          for var K := First to I - 1 do
            Group[K - First] := Found[K];
          Groups.Add(Group);
        end;
        First := I;
      end;

    AState.Title := Tr('크기가 같은 파일을 비교하는 중');
    AState.Start(0);
    var Unread := 0;
    var Total: Int64 := 0;
    var Alike := Split(Groups.ToArray, False, Unread, AState);
    Groups.Clear;
    for var Group in Alike do
      if Group[0].Size <= 2 * EdgeSize then
        Groups.Add(Group)
      else
      begin
        Rest.Add(Group);
        Inc(Total, Group[0].Size * Length(Group));
      end;
    AState.Start(Total);
    Groups.AddRange(Split(Rest.ToArray, True, Unread, AState));
    Result := Groups.ToArray;
    if Unread > 0 then
      AState.AddNote(Format(Tr('읽을 수 없어 비교하지 못한 파일이 %s개 있습니다.'), [NumberText(Unread)]));
    TArray.Sort<TDuplicateGroup>(Result, TComparer<TDuplicateGroup>.Construct(
      function(const ALeft, ARight: TDuplicateGroup): Integer
      begin
        Result := CompareValue(ARight[0].Size * High(ARight), ALeft[0].Size * High(ALeft));
        if Result = 0 then
          Result := CompareText(ALeft[0].Path, ARight[0].Path);
      end));
  finally
    Rest.Free;
    Groups.Free;
    Seen.Free;
    Found.Free;
  end;
end;

function IsUnchanged(const AFile: TFoundFile): Boolean;
var
  Data: TWin32FileAttributeData;
begin
  Result := GetFileAttributesEx(PChar(LongPath(AFile.Path)), GetFileExInfoStandard, @Data) and
    (Int64(Data.nFileSizeHigh) shl 32 or Data.nFileSizeLow = AFile.Size) and (TimeOf(Data.ftLastWriteTime) = AFile.Time);
end;

function WastedSize(const AGroups: TArray<TDuplicateGroup>): Int64;
begin
  Result := 0;
  for var Group in AGroups do
    Inc(Result, Group[0].Size * High(Group));
end;

end.
