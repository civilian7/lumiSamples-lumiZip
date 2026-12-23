unit LumiZip.Native;

{ The formats lumiZip does not write or read itself: tar and its compressed kinds, iso, rar, cab, lzh, cpio ... and 7z,
  which LumiZip.SevenZip writes, through lumiarc.dll (libarchive; native\ has its source). The DLL sees files only
  through the callbacks here, so split volumes, progress and cancelling work as they do for ZIP. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  LumiZip.Types,
  LumiZip.Volumes,
  LumiZip.Decoders,
  LumiZip.Zip;
{$ENDREGION}

type
  TNativeFormat = (nf7z, nfTar, nfIso, nfRaw);
  TNativeFilter = (nlNone, nlGzip, nlXz, nlZstd);

  TNativeArchive = class(TArchive)
  private
    FFormatName: string;
    { a single compressed file (name.gz): no names or folders inside }
    FRaw: Boolean;
    { the page the names were read with }
    FNamePage: Integer;
    FMissingNames: Boolean;
    function IsTop(const AEntry): Boolean;
    function ReadList(ABridge: TObject; AState: TJobState): Integer;
    function ItemName(const AEntry; AIndex: Integer): string;
  protected
    function GetFormatName: string; override;
  public
    { reads the list of files: for a compressed tar that means reading all of it, so AState can stop it }
    constructor Create(const AFileName: string; ACodePage: Integer; AState: TJobState);
    procedure Extract(const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState); override;
    { the items of a ZIP whose compression method only the library knows, by their paths }
    class procedure ExtractPaths(const AFileName: string; const AItems: TArchiveItems; ASink: TExtractSink;
      AState: TJobState); static;
  end;

{ writes an archive; the raw format takes one file }
procedure WriteNative(AOutput: TVolumeWriter; AFormat: TNativeFormat; AFilter: TNativeFilter; ALevel, AThreads: Integer;
  const ASources: TSourceEntries; AState: TJobState);

function NativeAvailable: Boolean;

implementation

{$REGION 'uses'}
uses
  System.Math,
  System.DateUtils,
  System.StrUtils,
  System.Generics.Collections,
  Winapi.Windows,
  LumiZip.Codec,
  LumiZip.Deflate,
  LumiZip.Lzma2,
  LumiZip.ReadAhead,
  LumiZip.SevenZip,
  LumiZip.StreamPacker;
{$ENDREGION}

const
  LibraryName = 'lumiarc.dll';
  BufferSize = 1 shl 18;
  NoTime = Low(Int64);

  KindFile = 0;
  KindFolder = 1;

type
  TNativeEntry = record
    Name: PWideChar;
    RawName: PAnsiChar;
    LinkTarget: PWideChar;
    Size: Int64;
    Modified: Int64;
    Kind: Integer;
    Encrypted: Integer;
    Attributes: Cardinal;
  end;

  TReadCallback = function(AContext, ABuffer: Pointer; ASize: Int64): Int64; stdcall;
  TSeekCallback = function(AContext: Pointer; AOffset: Int64; AOrigin: Integer): Int64; stdcall;
  TWriteCallback = function(AContext, ABuffer: Pointer; ASize: Int64): Int64; stdcall;

var
  LibraryHandle: HMODULE;
  LaOpenRead: function(ARead: TReadCallback; ASeek: TSeekCallback; AContext: Pointer; ACharset: PAnsiChar;
    ARaw: Integer): Pointer; stdcall;
  LaNext: function(AHandle: Pointer; var AEntry: TNativeEntry): Integer; stdcall;
  LaRead: function(AHandle, ABuffer: Pointer; ASize: Int64): Int64; stdcall;
  LaFormatName: function(AHandle: Pointer): PWideChar; stdcall;
  LaOpenWrite: function(AWrite: TWriteCallback; AContext: Pointer; AFormat, AFilter, ALevel,
    AThreads: Integer): Pointer; stdcall;
  LaBegin: function(AHandle: Pointer; AName: PWideChar; ASize, AModified: Int64; AKind: Integer): Integer; stdcall;
  LaWrite: function(AHandle, ABuffer: Pointer; ASize: Int64): Int64; stdcall;
  LaFinish: function(AHandle: Pointer): Integer; stdcall;
  LaError: function(AHandle: Pointer): PWideChar; stdcall;
  LaClose: procedure(AHandle: Pointer); stdcall;

function NativeAvailable: Boolean;
begin
  Result := LibraryHandle <> 0;
end;

procedure LoadNative;
begin
  LibraryHandle := LoadLibrary(PChar(ExtractFilePath(ParamStr(0)) + LibraryName));
  if LibraryHandle = 0 then
    Exit;
  @LaOpenRead := GetProcAddress(LibraryHandle, 'LaOpenRead');
  @LaNext := GetProcAddress(LibraryHandle, 'LaNext');
  @LaRead := GetProcAddress(LibraryHandle, 'LaRead');
  @LaFormatName := GetProcAddress(LibraryHandle, 'LaFormatName');
  @LaOpenWrite := GetProcAddress(LibraryHandle, 'LaOpenWrite');
  @LaBegin := GetProcAddress(LibraryHandle, 'LaBegin');
  @LaWrite := GetProcAddress(LibraryHandle, 'LaWrite');
  @LaFinish := GetProcAddress(LibraryHandle, 'LaFinish');
  @LaError := GetProcAddress(LibraryHandle, 'LaError');
  @LaClose := GetProcAddress(LibraryHandle, 'LaClose');
end;

procedure NeedNative;
begin
  if not NativeAvailable then
    raise EArchiveProblem.Create('이 형식에는 lumiarc.dll 이 필요합니다. native\build.ps1 로 만들어 주세요.');
end;

type
  { what the callbacks work on. An exception cannot go through the library: it is kept and raised after the call }
  TBridge = class
    Source: TStream;
    { below Source when that unpacks it (bzip2, which the library is built without) }
    PackedFile: TVolumeReader;
    Counted: Int64;
    Output: TVolumeWriter;
    { between the library and Output, for what is packed here }
    Packer: TStreamPacker;
    State: TJobState;
    { progress by what is read, when the sizes of the files are not known }
    CountInput: Boolean;
    { the end of the archive is being written }
    CountOutput: Boolean;
    Cancelled: Boolean;
    Failure: string;
    Handle: Pointer;
    destructor Destroy; override;
    function InputSize: Int64;
    { raises the kept exception, or the library's message }
    procedure Fail(const AWhat: string);
  end;

destructor TBridge.Destroy;
begin
  if Handle <> nil then
    LaClose(Handle);
  { closing may still write }
  Packer.Free;
  Source.Free;
  PackedFile.Free;
  inherited;
end;

{ of what the file has on the disk }
function TBridge.InputSize: Int64;
begin
  Result := if PackedFile <> nil then PackedFile.Size else Source.Size;
end;

procedure TBridge.Fail(const AWhat: string);
begin
  if Cancelled then
    raise EJobCancelled.Create('사용자가 작업을 중지했습니다.');
  if Failure <> '' then
    raise EArchiveProblem.Create(Failure);
  var Text := string(LaError(Handle));
  if ContainsText(Text, 'encrypt') or ContainsText(Text, 'passphrase') then
    raise EArchiveProblem.Create('암호가 걸린 파일입니다. 이 형식의 암호는 지원하지 않습니다.');
  raise EArchiveProblem.Create(AWhat + (if Text <> '' then ' (' + Text + ')' else ''));
end;

function OnRead(AContext, ABuffer: Pointer; ASize: Int64): Int64; stdcall;
begin
  var Bridge := TBridge(AContext);
  Result := -1;
  try
    if Bridge.State <> nil then
      Bridge.State.Check;
    Result := Bridge.Source.Read(ABuffer^, ASize);
    if Bridge.CountInput and (Bridge.PackedFile <> nil) then
    begin
      Bridge.State.Advance(Bridge.PackedFile.Position - Bridge.Counted);
      Bridge.Counted := Bridge.PackedFile.Position;
    end
    else if Bridge.CountInput then
      Bridge.State.Advance(Result);
  except
    on EJobCancelled do
      Bridge.Cancelled := True;
    on Problem: Exception do
      Bridge.Failure := Problem.Message;
  end;
end;

function OnSeek(AContext: Pointer; AOffset: Int64; AOrigin: Integer): Int64; stdcall;
begin
  try
    Result := TBridge(AContext).Source.Seek(AOffset, TSeekOrigin(AOrigin));
  except
    Result := -1;
  end;
end;

function OnWrite(AContext, ABuffer: Pointer; ASize: Int64): Int64; stdcall;
begin
  var Bridge := TBridge(AContext);
  Result := -1;
  try
    Bridge.State.Check;
    if Bridge.Packer <> nil then
      Bridge.Packer.Write(ABuffer^, ASize)
    else
      Bridge.Output.Write(ABuffer^, ASize);
    if Bridge.CountOutput then
      Bridge.State.AdvanceTail(ASize);
    Result := ASize;
  except
    on EJobCancelled do
      Bridge.Cancelled := True;
    on Problem: Exception do
      Bridge.Failure := Problem.Message;
  end;
end;

function IsBZip2(AFile: TStream): Boolean;
begin
  var Mark: array[0..2] of AnsiChar;
  Result := (AFile.Read(Mark, 3) = 3) and (Mark = 'BZh');
  AFile.Position := 0;
end;

function OpenBridge(const AFileName: string; ACodePage: Integer; ARaw: Boolean; AState: TJobState): TBridge;
begin
  NeedNative;
  Result := TBridge.Create;
  try
    Result.PackedFile := TVolumeReader.Create(AFileName);
    if IsBZip2(Result.PackedFile) then
      Result.Source := TBZip2Stream.Create(Result.PackedFile)
    else
    begin
      Result.Source := Result.PackedFile;
      Result.PackedFile := nil;
    end;
    Result.State := AState;
    var Charset := AnsiString(
      if ACodePage = 65001 then 'UTF-8' else if ACodePage > 0 then 'CP' + IntToStr(ACodePage) else '');
    Result.Handle := LaOpenRead(OnRead, OnSeek, Result, PAnsiChar(Charset), Ord(ARaw));
  except
    Result.Free;
    raise;
  end;
end;

{ TNativeArchive }

function TNativeArchive.GetFormatName: string;
begin
  Result := FFormatName;
end;

function TNativeArchive.ItemName(const AEntry; AIndex: Integer): string;
begin
  var Entry: TNativeEntry := TNativeEntry(AEntry);
  if FRaw then
  begin
    { name.txt.gz holds name.txt }
    Result := ChangeFileExt(ExtractFileName(FFileName), '');
    Exit;
  end;
  Result := '';
  if Entry.Name <> nil then
    Result := Entry.Name;
  if (Result = '') and (Entry.RawName <> nil) then
    Result := string(UTF8String(Entry.RawName));
  Result := NormalizeItemPath(Result);
  if Result = '' then
    Result := Format('%d', [AIndex + 1]);
end;

{ the folder that everything is in: ISO images and some tar files list it as '.' }
function TNativeArchive.IsTop(const AEntry): Boolean;
begin
  var Entry: TNativeEntry := TNativeEntry(AEntry);
  if FRaw or (Entry.Kind <> KindFolder) then
    Exit(False);
  var Name := '';
  if Entry.Name <> nil then
    Name := Entry.Name;
  Name := NormalizeItemPath(Name);
  Result := (Name = '.') or (Name = '') and (Entry.Name <> nil) and (Entry.Name^ <> #0);
end;

{ 0: to the end; -1: an error on the way }
function TNativeArchive.ReadList(ABridge: TObject; AState: TJobState): Integer;
var
  Entry: TNativeEntry;
begin
  var Bridge := TBridge(ABridge);
  Result := LaNext(Bridge.Handle, Entry);
  while Result = 1 do
  begin
    if IsTop(Entry) then
    begin
      Result := LaNext(Bridge.Handle, Entry);
      Continue;
    end;
    var Item := TArchiveItem.Create;
    FItems.Add(Item);
    Item.Position := FItems.Count - 1;
    Item.SetPath(ItemName(Entry, Item.Position));
    FMissingNames := FMissingNames or not FRaw and (Entry.Name = nil);
    case Entry.Kind of
      KindFile: Item.Kind := ikFile;
      KindFolder: Item.Kind := ikFolder;
    else
      Item.Kind := ikLink;
    end;
    Item.Size := if Item.Kind = ikFolder then 0 else Entry.Size;
    Item.PackedSize := if FRaw then Bridge.InputSize else -1;
    if Entry.Modified <> NoTime then
      Item.Modified := UnixToDateTime(Entry.Modified, False);
    Item.Encrypted := Entry.Encrypted <> 0;
    FHasEncrypted := FHasEncrypted or Item.Encrypted;
    Result := LaNext(Bridge.Handle, Entry);
  end;
end;

constructor TNativeArchive.Create(const AFileName: string; ACodePage: Integer; AState: TJobState);
begin
  inherited Create(AFileName);
  FCodePage := ACodePage;
  var Failure := '';
  { without a page given: names that are not UTF-8 are in this computer's page. The library leaves out a name it cannot
    convert, so the list is read again. Last, a single file without an archive around it }
  var Pages: TArray<Integer> := if ACodePage > 0 then [ACodePage] else [65001, Integer(GetACP)];
  for var Attempt := 0 to Length(Pages) do
  begin
    FRaw := Attempt = Length(Pages);
    if FRaw and not MatchText(ExtractFileExt(AFileName), ['.gz', '.bz2', '.xz', '.zst', '.lzma', '.lz', '.z']) then
      Break;
    FNamePage := if FRaw then 0 else Pages[Attempt];
    FItems.Clear;
    FHasEncrypted := False;
    FMissingNames := False;
    var Bridge := OpenBridge(AFileName, FNamePage, FRaw, AState);
    try
      AState.Start(Bridge.InputSize);
      Bridge.CountInput := True;
      var Status := ReadList(Bridge, AState);
      if Status < 0 then
      begin
        if Bridge.Cancelled then
          Bridge.Fail('');
        if Failure = '' then
          Failure := Bridge.Failure;
        if FItems.Count = 0 then
          Continue;
      end;
      if FMissingNames and (Attempt < High(Pages)) then
        Continue;
      FFormatName := LaFormatName(Bridge.Handle);
      if Bridge.PackedFile <> nil then
        FFormatName := FFormatName + ' + bzip2';
      if (FItems.Count = 0) and (Bridge.InputSize = 0) then
        Break;
      { what was read so far is shown }
      if Status < 0 then
        AState.AddProblem('파일이 손상되어 목록의 일부만 읽었습니다: ' + string(LaError(Bridge.Handle)));
      Exit;
    finally
      Bridge.Free;
    end;
  end;
  raise EArchiveProblem.Create(
    if Failure <> '' then Failure
    else '이 파일(' + ExtractFileName(AFileName) + ')은 압축 파일이 아니거나 지원하지 않는 포맷입니다.');
end;

{ takes the current entry's data out }
procedure ExtractEntry(ABridge: TBridge; AItem: TArchiveItem; ASink: TExtractSink; AState: TJobState;
  var ABuffer: TBytes);
begin
  AState.Check;
  AState.Current := AItem.Path;
  if AItem.Kind = ikLink then
  begin
    AState.AddProblem(AItem.Path + ': 링크는 풀지 않습니다.');
    Exit;
  end;
  var Target := ASink.Open(AItem);
  if Target = nil then
  begin
    if not ABridge.CountInput and (AItem.Kind <> ikFolder) then
      AState.Advance(Max(AItem.Size, 0));
    Exit;
  end;
  var Complete := False;
  try
    while True do
    begin
      var Count := LaRead(ABridge.Handle, @ABuffer[0], Length(ABuffer));
      if Count < 0 then
        ABridge.Fail('데이터가 손상되었습니다.');
      if Count = 0 then
        Break;
      Target.WriteBuffer(ABuffer[0], Count);
      if not ABridge.CountInput then
        AState.Advance(Count);
    end;
    Complete := True;
  finally
    ASink.Close(AItem, Target, Complete);
  end;
end;

procedure TNativeArchive.Extract(const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState);
var
  Entry: TNativeEntry;
begin
  var Wanted: TArray<Boolean>;
  SetLength(Wanted, FItems.Count);
  var Left := 0;
  var Total: Int64 := 0;
  var SizesKnown := True;
  for var Item in (if AItems = nil then FItems.ToArray else AItems) do
  begin
    Wanted[Item.Position] := True;
    Inc(Left);
    SizesKnown := SizesKnown and (Item.Size >= 0);
    Inc(Total, Max(Item.Size, 0));
  end;

  var Buffer: TBytes;
  SetLength(Buffer, BufferSize);
  var Bridge := OpenBridge(FFileName, FNamePage, FRaw, AState);
  try
    Bridge.CountInput := not SizesKnown;
    if SizesKnown then
      AState.Start(Total, Left)
    else
      AState.Start(Bridge.InputSize);
    var Index := 0;
    while Left > 0 do
    begin
      var Status := LaNext(Bridge.Handle, Entry);
      if Status < 0 then
        Bridge.Fail('파일이 손상되었습니다.');
      if (Status = 0) or (Index >= FItems.Count) then
        Break;
      if IsTop(Entry) then
        Continue;
      if Wanted[Index] then
      begin
        Dec(Left);
        try
          ExtractEntry(Bridge, FItems[Index], ASink, AState, Buffer);
        except
          on EJobCancelled do
            raise;
          on Problem: Exception do
            AState.AddProblem(FItems[Index].Path + ': ' + Problem.Message);
        end;
        AState.ItemDone;
      end;
      Inc(Index);
    end;
  finally
    Bridge.Free;
  end;
end;

class procedure TNativeArchive.ExtractPaths(const AFileName: string; const AItems: TArchiveItems; ASink: TExtractSink;
  AState: TJobState);
var
  Entry: TNativeEntry;
begin
  var Buffer: TBytes;
  SetLength(Buffer, BufferSize);
  var Wanted := TDictionary<string, TArchiveItem>.Create;
  var Bridge := OpenBridge(AFileName, 0, False, AState);
  try
    for var Item in AItems do
      Wanted.AddOrSetValue(Item.Path, Item);
    while (Wanted.Count > 0) and (LaNext(Bridge.Handle, Entry) = 1) do
    begin
      if Entry.Name = nil then
        Continue;
      var Item: TArchiveItem;
      var Path := ComposedName(NormalizeItemPath(Entry.Name));
      if not Wanted.TryGetValue(Path, Item) then
        Continue;
      Wanted.Remove(Path);
      try
        ExtractEntry(Bridge, Item, ASink, AState, Buffer);
      except
        on EJobCancelled do
          raise;
        on Problem: Exception do
          AState.AddProblem(Item.Path + ': ' + Problem.Message);
      end;
      AState.ItemDone;
    end;
    for var Item in Wanted.Values do
      AState.AddProblem(Item.Path + ': 지원하지 않는 압축 방식입니다(' + Item.Method + ').');
  finally
    Bridge.Free;
    Wanted.Free;
  end;
end;

procedure WriteNative(AOutput: TVolumeWriter; AFormat: TNativeFormat; AFilter: TNativeFilter; ALevel, AThreads: Integer;
  const ASources: TSourceEntries; AState: TJobState);
begin
  NeedNative;
  { the library packs on one core; an older lumiarc.dll leaves it no choice for LZMA }
  if (AFormat = nf7z) and HasLzma2 then
  begin
    WriteSevenZip(AOutput, ALevel, AThreads, ASources, AState);
    Exit;
  end;
  var Buffer: TBytes;
  SetLength(Buffer, BufferSize);
  var Files := TReadAhead.Create(FilePaths(ASources));
  var Bridge := TBridge.Create;
  try
    Bridge.Output := AOutput;
    Bridge.State := AState;
    var Filter := AFilter;
    var CountsLater := (AFilter = nlXz) and HasLzma2;
    if CountsLater then
    begin
      { with what tar has around each file }
      const TarShare = 1024;
      var Total: Int64 := 0;
      for var Source in ASources do
        Inc(Total, Source.Size + TarShare);
      Bridge.Packer := TStreamPacker.CreateLzma2(AOutput, TLzma2Plan.Make(ALevel, AThreads, Total), False, AState);
      Filter := nlNone;
    end;
    if (AFilter = nlGzip) or (AFilter = nlZstd) and HasZstd then
    begin
      Bridge.Packer := TStreamPacker.Create(AOutput, if AFilter = nlGzip then bcDeflate else bcZstd, ALevel, AThreads);
      Filter := nlNone;
    end;
    Bridge.Handle := LaOpenWrite(OnWrite, Bridge, Ord(AFormat) + 1, Ord(Filter), ALevel, AThreads);
    for var Source in ASources do
    begin
      AState.Check;
      AState.Current := Source.FullPath;
      { a small file is all in Data already }
      var Content := if Source.Folder then Default(TReadFile) else Files.Take;
      if Content.Failure <> '' then
      begin
        AState.AddProblem(Source.FullPath + ': ' + Content.Failure);
        AState.ItemDone;
        Continue;
      end;
      var Input := Content.Stream;
      try
        { the size goes in front of the data: exactly that many bytes follow }
        var Left: Int64 := if Input <> nil then Input.Size else Length(Content.Data);
        var Stamp: Int64 := if Source.Modified > 0 then DateTimeToUnix(Source.Modified, False) else NoTime;
        if LaBegin(Bridge.Handle, PChar(Source.ItemPath), Left, Stamp, Ord(Source.Folder)) < 0 then
          Bridge.Fail('압축하지 못했습니다.');
        while Left > 0 do
        begin
          var Part := if Input = nil then Content.Data else Buffer;
          var Count := if Input = nil then Length(Part) else Input.Read(Part[0], Min(Left, Length(Part)));
          if Count <= 0 then
            raise EArchiveProblem.Create('압축하는 동안 파일이 작아졌습니다: ' + Source.FullPath);
          var Place := 0;
          while Place < Count do
          begin
            var Taken := LaWrite(Bridge.Handle, @Part[Place], Count - Place);
            if Taken <= 0 then
              Bridge.Fail('압축하지 못했습니다.');
            Inc(Place, Taken);
          end;
          Dec(Left, Count);
          if CountsLater then
            Bridge.Packer.CountInput(Count)
          else
            AState.Advance(Count);
        end;
        AState.ItemDone;
      finally
        Input.Free;
      end;
    end;
    { an ISO image is only put together now, from a copy of everything }
    AState.Current := '압축 파일을 마무리하고 있습니다.';
    Bridge.CountOutput := True;
    if LaFinish(Bridge.Handle) < 0 then
      Bridge.Fail('압축 파일을 끝맺지 못했습니다.');
    if Bridge.Packer <> nil then
      Bridge.Packer.Finish;
  finally
    Bridge.Free;
    Files.Free;
  end;
end;

initialization
  LoadNative;

end.
