unit LumiZip.Compare;

{ What an archive has against a folder on the disk. Files of the same size are unpacked in memory and compared with the
  one on the disk byte by byte: neither times nor checksums are trusted, for the user may delete the folder after it. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.SafePaths,
  LumiZip.Types;
{$ENDREGION}

type
  TDifference = (dfChanged, dfOnlyArchive, dfOnlyFolder,
    { could not be read, or is a link }
    dfUnknown, dfSame);

  TComparedFile = record
    Difference: TDifference;
    { below the folder, with '/' }
    Path: string;
    { '': there is none }
    DiskPath: string;
    { -1: not there, or not known }
    ArchiveSize, DiskSize: Int64;
    { 0: none }
    ArchiveTime, DiskTime: TDateTime;
  end;

{ files only, by TDifference and then by path. The archive may have the folder itself at its top or only what is in it }
function CompareWithFolder(AArchive: TArchive; const AFolder: string; AState: TJobState): TArray<TComparedFile>;
function CountOf(const AFiles: TArray<TComparedFile>; ADifference: TDifference): Integer;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Classes,
  System.Math,
  System.Generics.Collections,
  System.Generics.Defaults,
  System.Compress.ReadAhead,
  LumiZip.Engine,
  LumiZip.MailNames,
  LumiZip.Sources,
  LumiZip.Volumes,
  LumiZip.Zip;
{$ENDREGION}

type
  { an item goes here; what it is compared with is read beside it }
  TEqualStream = class(TStream)
  private
    FFile: TFileStream;
    FBuffer: TBytes;
    FCount: Int64;
    FDiffers: Boolean;
    FProblem: string;
  public
    constructor Create(const APath: string);
    destructor Destroy; override;
    function Read(var ABuffer; ACount: Longint): Longint; override;
    function Write(const ABuffer; ACount: Longint): Longint; override;
    function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
    { nothing is left in the file either }
    procedure Finish;
  end;

  TCompareSink = class(TExtractSink)
  private
    { by TArchiveItem.Position; each entry is written by one thread }
    FPlaces: TDictionary<Integer, Integer>;
    FFiles: TArray<TComparedFile>;
    FState: TJobState;
  public
    constructor Create(AState: TJobState);
    destructor Destroy; override;
    function Open(AItem: TArchiveItem): TStream; override;
    procedure Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean); override;
  end;

constructor TEqualStream.Create(const APath: string);
begin
  inherited Create;
  FFile := TFileStream.Create(LongPath(APath), fmOpenRead or fmShareDenyNone);
end;

destructor TEqualStream.Destroy;
begin
  FFile.Free;
  inherited;
end;

function TEqualStream.Read(var ABuffer; ACount: Longint): Longint;
begin
  Result := 0;
end;

function TEqualStream.Write(const ABuffer; ACount: Longint): Longint;
begin
  Result := ACount;
  Inc(FCount, ACount);
  if FDiffers or (FProblem <> '') then
    Exit;
  if Length(FBuffer) < ACount then
    SetLength(FBuffer, ACount);
  var Place := 0;
  try
    while Place < ACount do
    begin
      var Got := ReadPart(FFile, FBuffer[Place], ACount - Place);
      if Got <= 0 then
      begin
        FDiffers := True;
        Exit;
      end;
      Inc(Place, Got);
    end;
  except
    on Problem: Exception do
    begin
      FProblem := Problem.Message;
      Exit;
    end;
  end;
  FDiffers := (ACount > 0) and not CompareMem(@FBuffer[0], @ABuffer, ACount);
end;

function TEqualStream.Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64;
begin
  Result := FCount;
end;

procedure TEqualStream.Finish;
var
  Rest: Byte;
begin
  if FDiffers or (FProblem <> '') then
    Exit;
  try
    FDiffers := ReadPart(FFile, Rest, 1) > 0;
  except
    on Problem: Exception do
      FProblem := Problem.Message;
  end;
end;

constructor TCompareSink.Create(AState: TJobState);
begin
  inherited Create;
  FPlaces := TDictionary<Integer, Integer>.Create;
  FState := AState;
end;

destructor TCompareSink.Destroy;
begin
  FPlaces.Free;
  inherited;
end;

function TCompareSink.Open(AItem: TArchiveItem): TStream;
begin
  Result := nil;
  var Place: Integer;
  if not FPlaces.TryGetValue(AItem.Position, Place) then
    Exit;
  try
    Result := TEqualStream.Create(FFiles[Place].DiskPath);
  except
    on Problem: Exception do
      FState.AddProblem(FFiles[Place].DiskPath + ': ' + Problem.Message);
  end;
end;

procedure TCompareSink.Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean);
begin
  var Equal := TEqualStream(AStream);
  try
    var Place := FPlaces[AItem.Position];
    if AComplete then
      Equal.Finish;
    if Equal.FProblem <> '' then
      FState.AddProblem(FFiles[Place].DiskPath + ': ' + Equal.FProblem)
    { an item that breaks off says nothing, even when it was different until there: it may be damaged }
    else if AComplete then
      FFiles[Place].Difference := if Equal.FDiffers then dfChanged else dfSame;
    if FFiles[Place].ArchiveSize < 0 then
      FFiles[Place].ArchiveSize := if AComplete then Equal.FCount else -1;
  finally
    Equal.Free;
  end;
end;

function KeyOf(const APath: string): string;
begin
  Result := ComposedName(APath).ToLower;
end;

{ the one folder everything in the archive is in; '': there is more at its top }
function TopFolder(AArchive: TArchive): string;
begin
  Result := '';
  for var Item in AArchive.Items do
  begin
    var Cut := Item.Path.IndexOf('/');
    if (Cut < 0) and (Item.Kind <> ikFolder) then
      Exit('');
    var First := if Cut < 0 then Item.Path else Copy(Item.Path, 1, Cut);
    if Result = '' then
      Result := First
    else if not SameText(Result, First) then
      Exit('');
  end;
end;

function CompareWithFolder(AArchive: TArchive; const AFolder: string; AState: TJobState): TArray<TComparedFile>;
begin
  var Folder := ExcludeTrailingPathDelimiter(ExpandFileName(AFolder));
  if Folder.EndsWith(':') then
    Folder := Folder + '\';
  if not DirectoryExists(LongPath(Folder)) then
    raise EArchiveProblem.Create(Tr('폴더를 찾을 수 없습니다: ') + Folder);
  AState.Current := Folder;
  var Sources := CollectSources([Folder], '', TSourceFilter.Make(''), False, True, AState);
  { the archive may be in the folder itself }
  var Own := TVolumes.PartsOf(ExpandFileName(AArchive.FileName));

  var OnDisk := TDictionary<string, Integer>.Create;
  var Met := TDictionary<Integer, Boolean>.Create;
  var Files := TList<TComparedFile>.Create;
  var Wanted := TList<TArchiveItem>.Create;
  var Sink := TCompareSink.Create(AState);
  try
    for var I := 0 to High(Sources) do
      if not Sources[I].Folder then
        OnDisk.AddOrSetValue(KeyOf(Sources[I].ItemPath), I);
    for var Name in Own do
      for var I := 0 to High(Sources) do
        if SameText(Sources[I].FullPath, Name) then
          Met.AddOrSetValue(I, True);

    { is the folder that was chosen the one at the top of the archive, or the one that is in }
    var Base := TopFolder(AArchive);
    if Base <> '' then
    begin
      var Inside := 0;
      var Above := 0;
      for var Item in AArchive.Items do
        if Item.Kind <> ikFolder then
        begin
          if OnDisk.ContainsKey(KeyOf(Copy(Item.Path, Length(Base) + 2, MaxInt))) then
            Inc(Inside);
          if OnDisk.ContainsKey(KeyOf(Item.Path)) then
            Inc(Above);
        end;
      if (Above > Inside) or ((Inside = 0) and not SameText(ComposedName(ExtractFileName(Folder)), ComposedName(Base))) then
        Base := '';
    end;

    for var Item in AArchive.Items do
    begin
      AState.Check;
      if Item.Kind = ikFolder then
        Continue;
      var Entry := Default(TComparedFile);
      Entry.Path := if Base = '' then Item.Path else Copy(Item.Path, Length(Base) + 2, MaxInt);
      Entry.ArchiveSize := Item.Size;
      Entry.ArchiveTime := Item.Modified;
      Entry.DiskSize := -1;
      var Place: Integer;
      if not OnDisk.TryGetValue(KeyOf(Entry.Path), Place) and
        not OnDisk.TryGetValue(KeyOf(WithoutMailName(Entry.Path)), Place) then
        Entry.Difference := dfOnlyArchive
      else
      begin
        Met.AddOrSetValue(Place, True);
        Entry.DiskPath := Sources[Place].FullPath;
        Entry.DiskSize := Sources[Place].Size;
        Entry.DiskTime := Sources[Place].Modified;
        if (Item.Kind = ikFile) and (Item.Size >= 0) and (Item.Size <> Entry.DiskSize) then
          Entry.Difference := dfChanged
        else
        begin
          { until it has been read }
          Entry.Difference := dfUnknown;
          if Item.Kind = ikFile then
          begin
            Sink.FPlaces.AddOrSetValue(Item.Position, Files.Count);
            Wanted.Add(Item);
          end;
        end;
      end;
      Files.Add(Entry);
    end;
    for var I := 0 to High(Sources) do
      if not Sources[I].Folder and not Met.ContainsKey(I) then
      begin
        var Entry := Default(TComparedFile);
        Entry.Difference := dfOnlyFolder;
        Entry.Path := Sources[I].ItemPath;
        Entry.DiskPath := Sources[I].FullPath;
        Entry.ArchiveSize := -1;
        Entry.DiskSize := Sources[I].Size;
        Entry.DiskTime := Sources[I].Modified;
        Files.Add(Entry);
      end;

    Sink.FFiles := Files.ToArray;
    if Wanted.Count > 0 then
      ExtractItems(AArchive, Wanted.ToArray, Sink, AState);
    Result := Sink.FFiles;
  finally
    Sink.Free;
    Wanted.Free;
    Files.Free;
    Met.Free;
    OnDisk.Free;
  end;
  TArray.Sort<TComparedFile>(Result, TComparer<TComparedFile>.Construct(
    function(const ALeft, ARight: TComparedFile): Integer
    begin
      Result := Ord(ALeft.Difference) - Ord(ARight.Difference);
      if Result = 0 then
        Result := CompareText(ALeft.Path, ARight.Path);
    end));
end;

function CountOf(const AFiles: TArray<TComparedFile>; ADifference: TDifference): Integer;
begin
  Result := 0;
  for var Entry in AFiles do
    if Entry.Difference = ADifference then
      Inc(Result);
end;

end.
