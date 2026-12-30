unit LumiZip.Reclaim;

{ Extracts a ZIP on a disk that has no room for the archive and its files side by side: what is on the disk is erased
  from the archive, and Windows gives that space back at once (a sparse file). At the end the archive is deleted.

  The archive is destroyed by it, so at every moment each file is whole in the archive or whole on the disk:
  - all of the archive is read and checked first; with any problem it stays as it is;
  - files are extracted in groups. Each is flushed to the disk, gets its name, and is read from the disk again, past
    Windows' cache, and compared with what came out of the archive;
  - only then it is noted as taken out (LumiZip.Taken), the note is flushed, and its bytes are erased;
  - the archive's directory is never touched: after a stop, a crash or a power cut the rest can be extracted. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Generics.Collections,
  System.SafePaths,
  LumiZip.Types,
  LumiZip.Zip,
  LumiZip.Sinks;
{$ENDREGION}

const
  { NTFS gives back space in these steps: a unit is free when all of it was zeroed by one call }
  SpaceUnit = 65536;

type
  { what an item has in the archive's file, up to where the next one begins }
  TItemSpan = record
    Item: TZipItem;
    Start, Stop: Int64;
  end;

  { which units become free when parts of the file go one after the other }
  TUnitMap = class
  private
    { bytes in each unit that are still needed }
    FNeeded: TArray<Integer>;
  public
    constructor Create(ASize: Int64);
    { AErase: what is to be zeroed for it, whole units where they are free by now. The bytes that become free }
    function Remove(AStart, AStop: Int64; out AEraseStart, AEraseStop: Int64): Int64;
  end;

  TReclaimGroup = record
    Spans: TArray<TItemSpan>;
    { on the disk, while it is extracted }
    Need: Int64;
  end;

  TReclaimPlan = record
    Groups: TArray<TReclaimGroup>;
    { free space that is enough for all of it, with the reserve }
    Need: Int64;
  end;

{ '' or why this archive cannot be extracted into AFolder that way }
function WhyNotReclaim(AArchive: TArchive; const AFolder: string): string;
{ in an order that takes the least room. Raises when the items lie over one another in the file }
function PlanReclaim(const AItems: TArray<TZipItem>; ADirectoryStart, AFileSize: Int64): TReclaimPlan;
{ the same for an archive, without what was taken out before }
function PlanOfArchive(AArchive: TZipArchive): TReclaimPlan;
{ for the quota of the user, where AFolder is or will be }
function FreeSpaceAt(const AFolder: string): Int64;
{ on the disk, without an archive that goes meanwhile }
function SpaceFor(const AItems: TArchiveItems): Int64;

{ an archive that nothing is left in. Raises when it cannot be deleted }
procedure DeleteTakenOut(AArchive: TZipArchive);

{ all that is left in the archive. ASink must be Durable. True: everything is on the disk and the archive is deleted.
  ATaken: how many items the archive does not have any more, also when it raises }
function ExtractReclaiming(AArchive: TZipArchive; ASink: TDiskSink; const AFolder: string; AState: TJobState;
  var ATaken: Integer): Boolean;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Classes,
  System.Math,
  System.Generics.Defaults,
  System.Compress.Codec,
  System.Compress.Workers,
  Winapi.Windows,
  LumiZip.Files,
  LumiZip.Taken;
{$ENDREGION}

const
  { small files go together: each group is flushed and noted once }
  GroupBytes = 64 shl 20;
  GroupItems = 512;
  { what is never used: Windows and the other programs go on working }
  Reserve = 128 shl 20;
  { a file's entry in the directory and in NTFS' table, and its last cluster }
  FileOverhead = 8192;

  SignatureSize = 4;

  FsctlSetSparse = $000900C4;
  FsctlSetZeroData = $000980C8;
  SupportsSparse = $40;
  { of files that a cloud drive has only a name of }
  RecallAttributes = $00040000 or $00400000 or FILE_ATTRIBUTE_OFFLINE;

{ ---- space ---- }

function VolumeOf(const APath: string): string;
begin
  Result := '';
  var Existing := ExcludeTrailingPathDelimiter(ExpandFileName(APath));
  while (Existing <> '') and not PathExists(Existing) do
  begin
    var Parent := ExtractFileDir(Existing);
    if Parent = Existing then
      Break;
    Existing := Parent;
  end;
  var Buffer: array[0..MAX_PATH] of Char;
  if GetVolumePathName(PChar(LongPath(Existing)), Buffer, Length(Buffer)) then
    Result := IncludeTrailingPathDelimiter(Buffer);
end;

{ a volume has many paths (subst, a folder it is mounted in) but one name }
function VolumeName(const APath: string): string;
begin
  var Root := VolumeOf(APath);
  var Buffer: array[0..MAX_PATH] of Char;
  Result := if (Root <> '') and GetVolumeNameForVolumeMountPoint(PChar(Root), Buffer, Length(Buffer)) then string(Buffer)
    else '';
end;

function FreeSpaceAt(const AFolder: string): Int64;
var
  Available, Total, Free: UInt64;
begin
  { for the tests: a full disk without filling one }
  Result := StrToInt64Def(GetEnvironmentVariable('LUMIZIP_TEST_FREE'), -1);
  if Result >= 0 then
    Exit;
  if GetDiskFreeSpaceEx(PChar(VolumeOf(AFolder)), Available, Total, Free) then
    Result := Available
  else
    Result := -1;
end;

function SpaceOf(ASize: Int64): Int64;
begin
  Result := Max(ASize, 0) + FileOverhead;
end;

function SpaceFor(const AItems: TArchiveItems): Int64;
begin
  Result := 0;
  for var Item in AItems do
    Inc(Result, SpaceOf(Item.Size));
end;

constructor TUnitMap.Create(ASize: Int64);
begin
  inherited Create;
  SetLength(FNeeded, (ASize + SpaceUnit - 1) div SpaceUnit);
  for var I := 0 to High(FNeeded) do
    FNeeded[I] := Min(ASize - Int64(I) * SpaceUnit, SpaceUnit);
end;

function TUnitMap.Remove(AStart, AStop: Int64; out AEraseStart, AEraseStop: Int64): Int64;
begin
  Result := 0;
  AEraseStart := AStart;
  AEraseStop := AStop;
  if AStop <= AStart then
    Exit;
  var First := AStart div SpaceUnit;
  var Last := (AStop - 1) div SpaceUnit;
  for var I := First to Last do
  begin
    var UnitStart := I * SpaceUnit;
    Dec(FNeeded[I], Min(AStop, UnitStart + SpaceUnit) - Max(AStart, UnitStart));
    if FNeeded[I] < 0 then
      raise EArchiveProblem.Create(Tr('파일의 헤더가 손상되어서 파일을 열 수 없습니다.'));
    if FNeeded[I] = 0 then
      Inc(Result, SpaceUnit);
  end;
  { the neighbours have left the rest of a unit before }
  if FNeeded[First] = 0 then
    AEraseStart := First * SpaceUnit;
  if FNeeded[Last] = 0 then
    AEraseStop := (Last + 1) * SpaceUnit;
end;

{ ---- the plan ---- }

{ in the order of the file }
function SpansOf(const AItems: TArray<TZipItem>; ADirectoryStart: Int64): TArray<TItemSpan>;
begin
  var Sorted := Copy(AItems);
  TArray.Sort<TZipItem>(Sorted, TComparer<TZipItem>.Construct(
    function(const ALeft, ARight: TZipItem): Integer
    begin
      Result := CompareValue(ALeft.HeaderOffset, ARight.HeaderOffset);
    end));
  SetLength(Result, Length(Sorted));
  for var I := 0 to High(Sorted) do
  begin
    Result[I].Item := Sorted[I];
    Result[I].Start := Sorted[I].HeaderOffset;
    Result[I].Stop := if I < High(Sorted) then Sorted[I + 1].HeaderOffset else ADirectoryStart;
    { its header has 30 bytes and the name at least }
    if (Result[I].Start < 0) or (Sorted[I].PackedSize < 0) or
      (Result[I].Start + 30 + Length(Sorted[I].RawName) + Sorted[I].PackedSize > Result[I].Stop) then
      raise EArchiveProblem.Create(Tr('압축 파일 안의 파일들이 겹쳐 있습니다.'));
  end;
end;

function ZipItemsOf(AArchive: TZipArchive): TArray<TZipItem>;
begin
  SetLength(Result, AArchive.Items.Count);
  for var I := 0 to High(Result) do
    Result[I] := TZipItem(AArchive.Items[I]);
end;

function PlanReclaim(const AItems: TArray<TZipItem>; ADirectoryStart, AFileSize: Int64): TReclaimPlan;
begin
  Result := Default(TReclaimPlan);
  var Spans := SpansOf(AItems, ADirectoryStart);

  { those that were taken out before are only there for where the others end }
  var Left := TList<TItemSpan>.Create;
  var Groups := TList<TReclaimGroup>.Create;
  var Map := TUnitMap.Create(AFileSize);
  try
    var EraseStart, EraseStop: Int64;
    for var Span in Spans do
      if Span.Item.Taken then
        Map.Remove(Span.Start, Span.Stop, EraseStart, EraseStop)
      else
        Left.Add(Span);
    { first those that give back more than they take, the smallest first; then the others by what they give back, the
      largest first: no order needs less }
    Left.Sort(TComparer<TItemSpan>.Construct(
      function(const ALeft, ARight: TItemSpan): Integer
      begin
        var LeftGives := ALeft.Stop - ALeft.Start;
        var RightGives := ARight.Stop - ARight.Start;
        var LeftGains := LeftGives >= SpaceOf(ALeft.Item.Size);
        var RightGains := RightGives >= SpaceOf(ARight.Item.Size);
        if LeftGains <> RightGains then
          Exit(if LeftGains then -1 else 1);
        Result := if LeftGains then CompareValue(ALeft.Item.Size, ARight.Item.Size)
          else CompareValue(RightGives, LeftGives);
        if Result = 0 then
          Result := CompareValue(ALeft.Start, ARight.Start);
      end));

    var Place := 0;
    { free space against that at the beginning }
    var Balance: Int64 := 0;
    while Place < Left.Count do
    begin
      var Group := Default(TReclaimGroup);
      while (Place < Left.Count) and (Length(Group.Spans) < GroupItems) and ((Group.Spans = nil) or
        (Group.Need + SpaceOf(Left[Place].Item.Size) <= GroupBytes)) do
      begin
        Inc(Group.Need, SpaceOf(Left[Place].Item.Size));
        Group.Spans := Group.Spans + [Left[Place]];
        Inc(Place);
      end;
      Result.Need := Max(Result.Need, Group.Need - Balance);
      Dec(Balance, Group.Need);
      for var Span in Group.Spans do
        Inc(Balance, Map.Remove(Span.Start, Span.Stop, EraseStart, EraseStop));
      Groups.Add(Group);
    end;
    Inc(Result.Need, Reserve);
    Result.Groups := Groups.ToArray;
  finally
    Map.Free;
    Groups.Free;
    Left.Free;
  end;
end;

function PlanOfArchive(AArchive: TZipArchive): TReclaimPlan;
begin
  Result := PlanReclaim(ZipItemsOf(AArchive), AArchive.DirectoryStart, AArchive.FileSize);
end;

function WhyNotReclaim(AArchive: TArchive; const AFolder: string): string;
var
  Info: TByHandleFileInformation;
  Serial, MaxName, Flags: DWORD;
begin
  if not (AArchive is TZipArchive) then
    Exit(Tr('ZIP 파일만 원본을 지우면서 풀 수 있습니다.'));
  var Zip := TZipArchive(AArchive);
  { also a program with a ZIP behind it: that program would be deleted }
  if not Zip.IsPlain then
    Exit(Tr('나누어 압축한 파일과 스스로 풀리는 파일은 원본을 지우면서 풀 수 없습니다.'));
  for var Item in Zip.Items do
    if not CanDecode(TZipItem(Item)) or (Item.Size < 0) then
      Exit(Tr('이 압축 방식은 원본을 지우면서 풀 수 없습니다: ') + Item.Method);

  var Archive := VolumeName(Zip.FileName);
  if (Archive = '') or not GetVolumeInformation(PChar(VolumeOf(Zip.FileName)), nil, 0, Serial, MaxName, Flags, nil, 0) or
    (Flags and SupportsSparse = 0) or (GetDriveType(PChar(VolumeOf(Zip.FileName))) = DRIVE_REMOTE) then
    Exit(Tr('이 디스크에서는 파일의 일부만 지울 수 없습니다. NTFS로 포맷한 이 컴퓨터의 디스크여야 합니다.'));
  if VolumeName(AFolder) <> Archive then
    Exit(Tr('압축 파일과 같은 디스크에 풀 때만 원본을 지우면서 풀 수 있습니다.'));

  var Handle := CreateFile(PChar(LongPath(Zip.FileName)), FILE_READ_ATTRIBUTES, FILE_SHARE_READ or FILE_SHARE_WRITE or
    FILE_SHARE_DELETE, nil, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, 0);
  if Handle = INVALID_HANDLE_VALUE then
    Exit(SysErrorMessage(GetLastError));
  try
    if not GetFileInformationByHandle(Handle, Info) then
      Exit(SysErrorMessage(GetLastError));
  finally
    CloseHandle(Handle);
  end;
  if Info.dwFileAttributes and FILE_ATTRIBUTE_READONLY <> 0 then
    Exit(Tr('압축 파일이 읽기 전용입니다.'));
  if Info.dwFileAttributes and (FILE_ATTRIBUTE_REPARSE_POINT or RecallAttributes) <> 0 then
    Exit(Tr('클라우드에 있거나 다른 파일을 가리키는 압축 파일은 원본을 지우면서 풀 수 없습니다.'));
  if Info.dwFileAttributes and (FILE_ATTRIBUTE_COMPRESSED or FILE_ATTRIBUTE_ENCRYPTED) <> 0 then
    Exit(Tr('Windows가 압축하거나 암호화해 저장한 파일은 원본을 지우면서 풀 수 없습니다.'));
  { the other name would be left with a ruin, and no space would come back at the end }
  if Info.nNumberOfLinks > 1 then
    Exit(Tr('압축 파일에 다른 이름(하드 링크)이 있어 원본을 지우면서 풀 수 없습니다.'));
  try
    PlanOfArchive(Zip);
  except
    on Problem: EArchiveProblem do
      Exit(Problem.Message);
  end;
  Result := '';
end;

{ ---- the work ---- }

{ as the disk has it, not Windows' cache }
function IsOnDisk(const AFile: TPlacedFile; AState: TJobState): Boolean;
const
  BlockSize = 1 shl 20;
begin
  Result := False;
  if not AFile.Known then
    Exit;
  if not AFile.Flushed then
  begin
    { it was there before: with the same contents }
    var Writing := CreateFile(PChar(LongPath(AFile.Path)), GENERIC_WRITE, FILE_SHARE_READ or FILE_SHARE_WRITE, nil,
      OPEN_EXISTING, 0, 0);
    if Writing = INVALID_HANDLE_VALUE then
      Exit;
    var Flushed := FlushFileBuffers(Writing);
    CloseHandle(Writing);
    if not Flushed then
      Exit;
  end;
  var Handle := CreateFile(PChar(LongPath(AFile.Path)), GENERIC_READ, FILE_SHARE_READ, nil, OPEN_EXISTING,
    FILE_FLAG_NO_BUFFERING or FILE_FLAG_SEQUENTIAL_SCAN, 0);
  if Handle = INVALID_HANDLE_VALUE then
    Exit;
  { it has to begin where a sector could }
  var Block := VirtualAlloc(nil, BlockSize, MEM_COMMIT or MEM_RESERVE, PAGE_READWRITE);
  try
    if Block = nil then
      Exit;
    var Crc: Cardinal := 0;
    var Size: Int64 := 0;
    while True do
    begin
      AState.Check;
      var Count: DWORD := 0;
      if not ReadFile(Handle, Block^, BlockSize, Count, nil) then
      begin
        if GetLastError <> ERROR_HANDLE_EOF then
          Exit;
        Count := 0;
      end;
      if Count = 0 then
        Break;
      Crc := UpdateCrc(Crc, Block, Count);
      Inc(Size, Count);
      if Count < BlockSize then
        Break;
    end;
    Result := (Size = AFile.Size) and (Crc = AFile.Crc);
  finally
    if Block <> nil then
      VirtualFree(Block, 0, MEM_RELEASE);
    CloseHandle(Handle);
  end;
end;

type
  { the archive's file, kept for us }
  TErasedFile = class
  private
    FHandle: THandle;
    FInfo: TByHandleFileInformation;
  public
    { it waits a little: a virus scanner may look at it just now. AErase False: others may read it too, but nobody can
      change, replace or delete it }
    constructor Create(const AFileName: string; AErase: Boolean);
    destructor Destroy; override;
    { is it the file that was read: not another one that was put there since }
    function IsSameAs(const AOther: TByHandleFileInformation): Boolean;
    procedure MakeSparse;
    procedure Erase(AStart, AStop: Int64);
    { when it was written says nothing about what was erased }
    procedure Finish;
    property Info: TByHandleFileInformation read FInfo;
  end;

constructor TErasedFile.Create(const AFileName: string; AErase: Boolean);
begin
  inherited Create;
  for var Attempt := 1 to 20 do
  begin
    FHandle := CreateFile(PChar(LongPath(AFileName)), if AErase then GENERIC_READ or GENERIC_WRITE else GENERIC_READ,
      if AErase then 0 else FILE_SHARE_READ, nil, OPEN_EXISTING, 0, 0);
    if (FHandle <> INVALID_HANDLE_VALUE) or (GetLastError <> ERROR_SHARING_VIOLATION) then
      Break;
    Sleep(100);
  end;
  if FHandle = INVALID_HANDLE_VALUE then
    raise EArchiveProblem.Create(Tr('다른 프로그램이 압축 파일을 사용하고 있어 원본을 지울 수 없습니다. ') +
      SysErrorMessage(GetLastError));
  if not GetFileInformationByHandle(FHandle, FInfo) then
    RaiseLastOSError;
end;

destructor TErasedFile.Destroy;
begin
  if (FHandle <> 0) and (FHandle <> INVALID_HANDLE_VALUE) then
    CloseHandle(FHandle);
  inherited;
end;

function TErasedFile.IsSameAs(const AOther: TByHandleFileInformation): Boolean;
begin
  Result := (FInfo.dwVolumeSerialNumber = AOther.dwVolumeSerialNumber) and
    (FInfo.nFileIndexHigh = AOther.nFileIndexHigh) and (FInfo.nFileIndexLow = AOther.nFileIndexLow) and
    (FInfo.nFileSizeHigh = AOther.nFileSizeHigh) and (FInfo.nFileSizeLow = AOther.nFileSizeLow) and
    (FInfo.ftLastWriteTime.dwLowDateTime = AOther.ftLastWriteTime.dwLowDateTime) and
    (FInfo.ftLastWriteTime.dwHighDateTime = AOther.ftLastWriteTime.dwHighDateTime);
end;

procedure TErasedFile.MakeSparse;
begin
  var Returned: DWORD := 0;
  if not DeviceIoControl(FHandle, FsctlSetSparse, nil, 0, nil, 0, Returned, nil) then
    raise EArchiveProblem.Create(Tr('이 디스크에서는 파일의 일부만 지울 수 없습니다. NTFS로 포맷한 이 컴퓨터의 디스크여야 합니다.'));
end;

procedure TErasedFile.Erase(AStart, AStop: Int64);
begin
  var Range: array[0..1] of Int64 := [AStart, AStop];
  var Returned: DWORD := 0;
  if not DeviceIoControl(FHandle, FsctlSetZeroData, @Range, SizeOf(Range), nil, 0, Returned, nil) then
    RaiseLastOSError;
end;

procedure TErasedFile.Finish;
begin
  SetFileTime(FHandle, nil, nil, @FInfo.ftLastWriteTime);
end;

{ reads all that is left, before anything is touched }
procedure CheckWhole(AArchive: TZipArchive; const AItems: TArchiveItems; AState: TJobState);
begin
  var Before := AState.ProblemCount;
  var Sink := TTestSink.Create;
  try
    var Total: Int64 := 0;
    for var Item in AItems do
      Inc(Total, Max(Item.Size, 0));
    AState.Start(Total, Length(AItems));
    AArchive.ExtractPart(AItems, Sink, AState);
  finally
    Sink.Free;
  end;
  AState.Check;
  if AState.ProblemCount > Before then
    raise EArchiveProblem.Create(Tr('압축 파일에 문제가 있어 풀지 않았습니다. 원본은 그대로입니다.'));
end;

procedure DeleteTakenOut(AArchive: TZipArchive);
begin
  if (AArchive.TakenCount = 0) or (AArchive.TakenCount < AArchive.Items.Count) then
    raise EArchiveProblem.Create(Tr('압축 파일을 삭제할 수 없습니다: ') + AArchive.FileName);
  AArchive.CloseFile;
  if not System.SysUtils.DeleteFile(LongPath(AArchive.FileName)) then
    raise EArchiveProblem.Create(Tr('압축 파일을 삭제할 수 없습니다: ') + AArchive.FileName);
end;

function ExtractReclaiming(AArchive: TZipArchive; ASink: TDiskSink; const AFolder: string; AState: TJobState;
  var ATaken: Integer): Boolean;
begin
  Result := False;
  var Reason := WhyNotReclaim(AArchive, AFolder);
  if Reason <> '' then
    raise EArchiveProblem.Create(Reason);
  var Plan := PlanOfArchive(AArchive);
  var Items: TArchiveItems := nil;
  var Total: Int64 := 0;
  SetLength(Items, AArchive.Items.Count);
  var Count := 0;
  for var Item in AArchive.Items do
    if not TZipItem(Item).Taken then
    begin
      Items[Count] := Item;
      Inc(Count);
      Inc(Total, Max(Item.Size, 0));
    end;
  SetLength(Items, Count);

  var Title := AState.Title;
  AState.Title := Tr('%s 확인하는 중', [ExtractFileName(AArchive.FileName)]);
  if Items <> nil then
    AArchive.NeedPassword(AState, Items);
  { the directory may say one thing and the items another: data that goes on into the next one would go with it }
  var AllSpans := SpansOf(ZipItemsOf(AArchive), AArchive.DirectoryStart);
  for var Span in AllSpans do
    if not Span.Item.Taken and (AArchive.DataStop(Span.Item) > Span.Stop) then
      raise EArchiveProblem.Create(Tr('압축 파일 안의 파일들이 겹쳐 있습니다.'));
  AArchive.CloseFile;
  { no program may use it, and we may write to it: better known now than after the first file }
  TErasedFile.Create(AArchive.FileName, True).Free;
  { what is checked is what is erased later: nobody else gets at it meanwhile }
  var Guard := TErasedFile.Create(AArchive.FileName, False);
  var Known := Guard.Info;
  try
    if Items <> nil then
      CheckWhole(AArchive, Items, AState);
  except
    Guard.Free;
    raise;
  end;
  AState.Title := Title;
  AState.Start(Total, Count);
  { an item may have the name of the archive, or of a file that was taken out before a stop }
  ASink.Claim(ExpandFileName(AArchive.FileName));
  for var Before in ReadTaken(AArchive.FileName) do
    ASink.Claim(Before.FileName);

  var Left := Count;
  var Map := TUnitMap.Create(AArchive.FileSize);
  try
    var EraseStart, EraseStop: Int64;
    for var Span in AllSpans do
      if Span.Item.Taken then
        Map.Remove(Span.Start, Span.Stop, EraseStart, EraseStop);

    for var Group in Plan.Groups do
    begin
      AState.Check;
      { others write to the disk too, and a shadow copy keeps what was erased }
      if FreeSpaceAt(AFolder) < Group.Need + Reserve div 2 then
        raise EArchiveProblem.Create(Tr('디스크에 남은 공간이 모자라 멈췄습니다.'));
      var Wanted: TArchiveItems;
      SetLength(Wanted, Length(Group.Spans));
      for var I := 0 to High(Wanted) do
        Wanted[I] := Group.Spans[I].Item;
      AArchive.ExtractPart(Wanted, ASink, AState);
      AState.Check;

      { what is not there stays in the archive: the user skipped it, or it could not be written }
      var Spans := Group.Spans;
      var Fits: TArray<Boolean>;
      var Wrong: TArray<Boolean>;
      var Places: TArray<string>;
      SetLength(Fits, Length(Spans));
      SetLength(Wrong, Length(Spans));
      SetLength(Places, Length(Spans));
      ForEachIndex(Length(Spans), 4,
        procedure(AIndex: Integer)
        begin
          var Placed: TPlacedFile;
          if not ASink.FindPlaced(Spans[AIndex].Item, Placed) then
            Exit;
          Places[AIndex] := Placed.Path;
          Fits[AIndex] := if Placed.Folder then DirectoryExists(LongPath(Placed.Path)) else IsOnDisk(Placed, AState);
          Wrong[AIndex] := not Fits[AIndex] and not Placed.Folder and Placed.Flushed;
        end);
      for var I := 0 to High(Spans) do
        if Wrong[I] then
          { the disk does not keep what it is given: nothing more is erased, of this group neither }
          raise EArchiveProblem.Create(Tr('디스크에 쓴 파일이 압축 파일의 내용과 다릅니다. 디스크를 검사하세요: ') + Places[I]);

      var Notes: TArray<TTakenItem> := nil;
      for var I := 0 to High(Spans) do
        if Fits[I] then
        begin
          var Note: TTakenItem;
          Note.Position := Spans[I].Item.Position;
          Note.Offset := Spans[I].Item.HeaderOffset;
          Note.Crc := Spans[I].Item.Crc;
          Note.FileName := Places[I];
          Notes := Notes + [Note];
        end;
      if Notes = nil then
        Continue;
      FreeAndNil(Guard);
      var Archive := TErasedFile.Create(AArchive.FileName, True);
      try
        if not Archive.IsSameAs(Known) then
          raise EArchiveProblem.Create(Tr('압축 파일이 그동안 바뀌어 멈췄습니다.'));
        Archive.MakeSparse;
        AppendTaken(AArchive.FileName, Notes);
        for var I := 0 to High(Spans) do
          if Fits[I] then
          begin
            Spans[I].Item.Taken := True;
            Inc(ATaken);
            Dec(Left);
            Map.Remove(Spans[I].Start, Spans[I].Stop, EraseStart, EraseStop);
            { its first bytes say that it is a ZIP: without them nobody could open the rest }
            Archive.Erase(Max(EraseStart, SignatureSize), EraseStop);
          end;
      finally
        Archive.Finish;
        Archive.Free;
      end;
      Guard := TErasedFile.Create(AArchive.FileName, False);
      if not Guard.IsSameAs(Known) then
        raise EArchiveProblem.Create(Tr('압축 파일이 그동안 바뀌어 멈췄습니다.'));
    end;
  finally
    Guard.Free;
    Map.Free;
  end;
  if Left > 0 then
    Exit;
  Result := System.SysUtils.DeleteFile(LongPath(AArchive.FileName));
  if not Result then
    AState.AddProblem(Tr('압축 파일을 삭제할 수 없습니다: ') + AArchive.FileName);
end;

end.
