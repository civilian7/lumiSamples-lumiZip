unit LumiZip.Update;

{ Brings a ZIP up to date with files on disk: only what is new or has changed is read and packed, and it is written behind
  what is there already, with a new directory after it. Many small files on a network drive are so one short write instead
  of a new archive. What was replaced stays in the file, unseen, until it is too much; then the archive is written anew.

  While it is written the old size is kept in a file beside the archive. When the program or the connection breaks off,
  the next one that opens the archive cuts off what was added. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.SafePaths,
  LumiZip.Types,
  LumiZip.Zip;
{$ENDREGION}

type
  TUpdateCounts = record
    Added: Integer;
    Changed: Integer;
    Removed: Integer;
    { another time, the same contents: only the directory changes }
    Touched: Integer;
    { files only }
    Same: Integer;
    { the archive was written anew }
    Rewritten: Boolean;
    function Any: Boolean;
  end;

{ APassword opens the archive when it has one: new files get the same.
  ARemoveMissing: items in the folders of ASources that are gone from the disk are taken out.
  ARoot: a folder the archive must have already, or it is not the one that was meant }
function UpdateZip(const AFileName: string; const ASources: TSourceEntries; const AOptions: TZipOptions;
  ARemoveMissing: Boolean; AState: TJobState; const ARoot: string = ''): TUpdateCounts;

{ undoes an update that was broken off; nothing when there is none, or when one is running }
procedure RecoverZip(const AFileName: string);

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.DateUtils,
  System.Generics.Collections,
  System.Compress.Codec,
  System.Compress.ReadAhead,
  System.Compress.Workers,
  Winapi.Windows,
  LumiZip.MailNames,
  LumiZip.Volumes;
{$ENDREGION}

const
  JournalExtension = '.lumizip.undo';
  TailSize = 65536;
  { this much unused data is not worth writing the archive anew }
  SlackMin = 16 * 1024 * 1024;
  SlackPercent = 30;

function TUpdateCounts.Any: Boolean;
begin
  Result := Added + Changed + Removed + Touched > 0;
end;

{ the journal: the size to go back to, and what the file ends with there, so that another file is never cut }

function TailCrc(AStream: TStream; ASize: Int64): Cardinal;
begin
  var Tail: TBytes;
  SetLength(Tail, Min(ASize, TailSize));
  AStream.Position := ASize - Length(Tail);
  AStream.ReadBuffer(Tail[0], Length(Tail));
  Result := UpdateCrc(0, @Tail[0], Length(Tail));
end;

procedure WriteJournal(const AFileName: string; ASize: Int64; ACrc: Cardinal);
begin
  var Text := TEncoding.ASCII.GetBytes(IntToStr(ASize) + ' ' + IntToHex(ACrc, 8));
  var Journal := TFileStream.Create(LongPath(AFileName + JournalExtension), fmCreate);
  try
    Journal.WriteBuffer(Text[0], Length(Text));
    FlushFileBuffers(Journal.Handle);
  finally
    Journal.Free;
  end;
end;

procedure DeleteJournal(const AFileName: string);
begin
  System.SysUtils.DeleteFile(LongPath(AFileName + JournalExtension));
end;

procedure RecoverZip(const AFileName: string);
begin
  if not FileExists(LongPath(AFileName + JournalExtension)) then
    Exit;
  var Archive: TFileStream := nil;
  var Journal: TStringList := nil;
  try
    try
      { an update that is running has it open }
      Archive := TFileStream.Create(LongPath(AFileName), fmOpenReadWrite or fmShareExclusive);
      Journal := TStringList.Create;
      Journal.LoadFromFile(LongPath(AFileName + JournalExtension));
    except
      on EStreamError do
        Exit;
    end;
    var Parts := Journal.Text.Trim.Split([' ']);
    var Size: Int64 := 0;
    if (Length(Parts) = 2) and TryStrToInt64(Parts[0], Size) and (Size > 0) and (Archive.Size > Size) and
      SameText(Parts[1], IntToHex(TailCrc(Archive, Size), 8)) then
      Archive.Size := Size;
    DeleteJournal(AFileName);
  finally
    Journal.Free;
    Archive.Free;
  end;
end;

{ comparing }

function IsSame(const ASource: TSourceEntry; AItem: TZipItem): Boolean;
begin
  if ASource.Folder then
    Exit(AItem.Kind = ikFolder);
  if (AItem.Kind <> ikFile) or (AItem.Size <> ASource.Size) then
    Exit(False);
  if (ASource.Modified <= 0) or (AItem.Modified <= 0) then
    Exit(False);
  { DOS times have steps of two seconds }
  Result := if AItem.UnixTime <> 0 then ASource.UnixTime = AItem.UnixTime
    else Abs(DateTimeToUnix(ASource.Modified, False) - DateTimeToUnix(AItem.Modified, False)) <= 2;
end;

function MayHaveSameContents(const ASource: TSourceEntry; AItem: TZipItem): Boolean;
begin
  Result := not ASource.Folder and (AItem.Kind = ikFile) and (AItem.Size = ASource.Size) and AItem.HasCrc and
    not AItem.Encrypted and (ASource.Modified > 0);
end;

{ the time tells of a change, but the contents are what the archive has (a checkout, a copy of the folder): reading it
  here is cheaper than sending it again }
function HasSameContents(const ASource: TSourceEntry; AItem: TZipItem; AState: TJobState): Boolean;
begin
  AState.Current := ASource.FullPath;
  try
    var Input := TFileStream.Create(LongPath(ASource.FullPath), fmOpenRead or fmShareDenyNone);
    try
      var Buffer: TBytes;
      SetLength(Buffer, Max(Min(ASource.Size, 1024 * 1024), 1));
      var Crc: Cardinal := 0;
      var Total: Int64 := 0;
      while True do
      begin
        AState.Check;
        var Count := ReadPart(Input, Buffer[0], Length(Buffer));
        if Count <= 0 then
          Break;
        Crc := UpdateCrc(Crc, @Buffer[0], Count);
        Inc(Total, Count);
        AState.Advance(Count);
      end;
      Result := (Total = AItem.Size) and (Crc = AItem.Crc);
    finally
      Input.Free;
    end;
  except
    { it is reported when it is to be packed }
    on EStreamError do
      Result := False;
    on ECompressReadError do
      Result := False;
  end;
end;

{ really gone, not merely left out, out of reach or not readable }
function IsGone(const APath: string): Boolean;
begin
  Result := False;
  if GetFileAttributes(PChar(LongPath(APath))) = INVALID_FILE_ATTRIBUTES then
  begin
    var Reason := GetLastError;
    Result := (Reason = ERROR_FILE_NOT_FOUND) or (Reason = ERROR_PATH_NOT_FOUND);
  end;
end;

{ the place on disk an item belongs to, by the source folder it is in; '': in none of them }
function PlaceOf(const APath: string; AFolders: TDictionary<string, string>): string;
begin
  var Cut := APath.LastIndexOf('/');
  while Cut > 0 do
  begin
    if AFolders.TryGetValue(ComposedName(Copy(APath, 1, Cut)).ToLower, Result) then
      Exit(Result + '\' + Copy(APath, Cut + 2, MaxInt).Replace('/', '\'));
    Cut := Copy(APath, 1, Cut).LastIndexOf('/');
  end;
  Result := '';
end;

{ is an item without a source gone from the disk. It may have another name there: with its letters taken apart, or the one
  it had before the archive was made for mail }
function HasLeft(AItem: TArchiveItem; AFolders: TDictionary<string, string>; ASources: TItemNames): Boolean;
begin
  var Place := PlaceOf(AItem.Path, AFolders);
  if (Place = '') or not IsGone(Place) then
    Exit(False);
  if (AItem.GivenPath <> AItem.Path) and not IsGone(PlaceOf(AItem.GivenPath, AFolders)) then
    Exit(False);
  var Plain := WithoutMailName(AItem.Path);
  Result := (Plain = AItem.Path) or ASources.HasMark(Plain) or IsGone(PlaceOf(Plain, AFolders));
end;

type
  TUpdatePlan = class
  public
    Counts: TUpdateCounts;
    Add: TSourceEntries;
    { items that go when no file takes their place }
    Remove: TDictionary<TArchiveItem, Boolean>;
    { items with the file whose time they get }
    Touch: TDictionary<TArchiveItem, TSourceEntry>;
    constructor Create(AArchive: TZipArchive; const ASources: TSourceEntries; ARemoveMissing: Boolean; AState: TJobState);
    destructor Destroy; override;
  end;

constructor TUpdatePlan.Create(AArchive: TZipArchive; const ASources: TSourceEntries; ARemoveMissing: Boolean;
  AState: TJobState);
begin
  inherited Create;
  Remove := TDictionary<TArchiveItem, Boolean>.Create;
  Touch := TDictionary<TArchiveItem, TSourceEntry>.Create;
  var Existing := TItemNames.Create(AArchive.Items);
  var Folders := TDictionary<string, string>.Create;
  { files that were folders }
  var Flattened := TDictionary<string, string>.Create;
  var Wanted := TList<TSourceEntry>.Create;
  { of the same size, but with another time }
  var Doubtful := TList<TPair<TSourceEntry, TZipItem>>.Create;
  try
    for var Source in ASources do
    begin
      AState.Check;
      Existing.Mark(Source.ItemPath);
      var Key := ComposedName(Source.ItemPath).ToLower;
      if Source.Folder then
        Folders.AddOrSetValue(Key, Source.FullPath);
      var Item := TZipItem(Existing.Find(Source.ItemPath));
      if Item = nil then
        Inc(Counts.Added)
      else if IsSame(Source, Item) then
      begin
        if not Source.Folder then
          Inc(Counts.Same);
        Continue;
      end
      else if MayHaveSameContents(Source, Item) then
      begin
        Doubtful.Add(TPair<TSourceEntry, TZipItem>.Create(Source, Item));
        Continue;
      end
      else
      begin
        Inc(Counts.Changed);
        if not Source.Folder and (Item.Kind = ikFolder) then
          Flattened.AddOrSetValue(Key, Source.FullPath);
      end;
      Wanted.Add(Source);
    end;
    var Pairs := Doubtful.ToArray;
    var Same: TArray<Boolean>;
    SetLength(Same, Length(Pairs));
    var Total: Int64 := 0;
    for var Pair in Pairs do
      Inc(Total, Pair.Key.Size);
    AState.Start(Total, Length(Pairs));
    ForEachIndex(Length(Pairs), Max(TThread.ProcessorCount, 8),
      procedure(APlace: Integer)
      begin
        Same[APlace] := HasSameContents(Pairs[APlace].Key, Pairs[APlace].Value, AState);
        AState.ItemDone;
      end);
    for var I := 0 to High(Pairs) do
      if Same[I] then
      begin
        Inc(Counts.Touched);
        Touch.AddOrSetValue(Pairs[I].Value, Pairs[I].Key);
      end
      else
      begin
        Inc(Counts.Changed);
        Wanted.Add(Pairs[I].Key);
      end;
    Add := Wanted.ToArray;

    if ARemoveMissing or (Flattened.Count > 0) then
      for var Item in AArchive.Items do
      begin
        AState.Check;
        if (PlaceOf(Item.Path, Flattened) <> '') or
          (ARemoveMissing and not Existing.IsMarked(Item) and HasLeft(Item, Folders, Existing)) then
        begin
          Remove.AddOrSetValue(Item, True);
          Inc(Counts.Removed);
        end;
      end;
    { a drive that was pulled out meanwhile looks as if everything were deleted }
    if ARemoveMissing and (Counts.Removed > 0) then
      for var Source in ASources do
        if (Source.ItemPath.IndexOf('/') < 0) and IsGone(Source.FullPath) then
          raise EArchiveProblem.Create(Tr('폴더를 찾을 수 없습니다: ') + Source.FullPath);
  finally
    Doubtful.Free;
    Wanted.Free;
    Flattened.Free;
    Folders.Free;
    Existing.Free;
  end;
end;

destructor TUpdatePlan.Destroy;
begin
  Touch.Free;
  Remove.Free;
  inherited;
end;

{ True: there is so much unused data in it now that it should be written anew }
function Append(AArchive: TZipArchive; APlan: TUpdatePlan; const AOptions: TZipOptions; AState: TJobState): Boolean;
begin
  var FileName := AArchive.FileName;
  var OldSize := AArchive.Stream.Size;
  { the items stay, the file is opened for writing }
  AArchive.CloseFile;
  var Output := TVolumeWriter.CreateAppend(FileName, OldSize);
  var Writer: TZipWriter := nil;
  try
    WriteJournal(FileName, OldSize, Output.TailCrc(TailSize));
    try
      Writer := TZipWriter.Create(Output, AOptions);
      Writer.AddFiles(APlan.Add, AState);
      { one that could not be read keeps what the archive has of it }
      var Replaced := TItemNames.Create(AArchive.Items);
      var Live: Int64 := 0;
      try
        for var Path in Writer.WrittenPaths do
          Replaced.Mark(Path);
        for var Item in AArchive.Items do
          if not Replaced.IsMarked(Item) and not APlan.Remove.ContainsKey(Item) then
          begin
            var Source: TSourceEntry;
            if APlan.Touch.TryGetValue(Item, Source) then
              Writer.KeepItemAt(TZipItem(Item), Source)
            else
              Writer.KeepItem(TZipItem(Item));
            Inc(Live, Item.PackedSize);
          end;
      finally
        Replaced.Free;
      end;
      Writer.Comment := AArchive.Comment;
      Writer.Finish;
      Output.Flush;
      Result := OldSize - Live > Max(SlackMin, Output.Position * SlackPercent div 100);
      { before the file is let go: nobody may take this for an update that was broken off }
      DeleteJournal(FileName);
      Output.Finish;
    except
      { when even this fails (the connection is gone), the journal stays }
      Output.Discard;
      DeleteJournal(FileName);
      raise;
    end;
  finally
    Writer.Free;
    Output.Free;
  end;
end;

function HasRoot(AArchive: TZipArchive; const ARoot: string): Boolean;
begin
  var Root := ComposedName(ARoot);
  for var Item in AArchive.Items do
    if SameText(Item.Path, Root) or Item.Path.StartsWith(Root + '/', True) then
      Exit(True);
  Result := False;
end;

function UpdateZip(const AFileName: string; const ASources: TSourceEntries; const AOptions: TZipOptions;
  ARemoveMissing: Boolean; AState: TJobState; const ARoot: string): TUpdateCounts;
begin
  for var Source in ASources do
    if SameText(Source.FullPath, AFileName) then
      raise EArchiveProblem.Create(Tr('압축 파일이 담을 파일 목록에 들어 있습니다: ') + AFileName);
  RecoverZip(AFileName);

  var Options := AOptions;
  var Rewrite := False;
  var Plan: TUpdatePlan := nil;
  var Archive := TZipArchive.Create(AFileName);
  try
    if not Archive.CanModify then
      raise EArchiveProblem.Create(Tr('이 압축 파일은 갱신할 수 없습니다. 분할되지 않은 ZIP 파일만 갱신할 수 있습니다.'));
    if (ARoot <> '') and not HasRoot(Archive, ARoot) then
      raise EArchiveProblem.Create(Tr('이 폴더를 보관한 파일이 아닙니다: ') + AFileName);
    Plan := TUpdatePlan.Create(Archive, ASources, ARemoveMissing, AState);
    Result := Plan.Counts;
    if not Result.Any then
      Exit;
    if Archive.HasEncrypted and (Plan.Add <> nil) then
    begin
      Archive.Password := AOptions.Password;
      Archive.NeedPassword(AState, nil);
      Options.Password := Archive.Password;
    end;
    var Total: Int64 := 0;
    for var Source in Plan.Add do
      Inc(Total, Source.Size);
    AState.Start(Total, Length(Plan.Add));
    Rewrite := Append(Archive, Plan, Options, AState);
  finally
    Plan.Free;
    Archive.Free;
  end;

  if Rewrite then
  begin
    ModifyZip(TZipArchive.Create(AFileName), Default(TArchiveChanges), Options, AState);
    Result.Rewritten := True;
  end;
end;

end.
