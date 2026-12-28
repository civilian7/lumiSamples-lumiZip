unit LumiZip.VirtualFiles;

{ What is dragged out of a ZIP to Explorer: only names and sizes, and each file's contents when Explorer asks for them,
  which it then writes to where they were dropped - no copy in the temporary folder (the shell's "virtual files":
  CFSTR_FILEDESCRIPTOR and CFSTR_FILECONTENTS). Every other target gets the shell's data object of files on the disk,
  which the caller makes; this object passes everything on to it then. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Generics.Collections,
  Winapi.Windows,
  Winapi.ActiveX,
  LumiZip.Types;
{$ENDREGION}

type
  { one file or folder that is offered. Name: below the folder it is dropped on, with '\' }
  TVirtualEntry = record
    Name: string;
    Folder: Boolean;
    { in the archive's Items; -1: a folder the archive has no item for }
    Index: Integer;
    Size: Int64;
    Modified: TDateTime;
  end;

  TDragData = class(TInterfacedObject, IDataObject, IDataObjectAsyncCapability)
  private
    FFiles: IDataObject;
    FMoveFiles: Boolean;
    FArchiveName: string;
    FCodePage: Integer;
    { opened anew when the first file is asked for: the program may close its own meanwhile }
    FArchive: TArchive;
    FEntries: TArray<TVirtualEntry>;
    FPossible: Boolean;
    FWanted: TFunc<Boolean>;
    FDropped: Boolean;
    FVirtualDrop: Boolean;
    FZone: Integer;
    FAsync: Boolean;
    FInOperation: Boolean;
    FDescriptorFormat: Word;
    FContentsFormat: Word;
    FEffectFormat: Word;
    FZoneFormat: Word;
    FFileFormats: TArray<Word>;
    procedure Collect(AArchive: TArchive; const APaths: TArray<string>; const ABase: string; ACompose: Boolean);
    function Descriptors: HGLOBAL;
    function OpenEntry(AIndex: Integer; out AStream: Pointer): HRESULT;
  public
    { AFiles: for other targets. AZone: the archive's mark of the web, -1: none. AWanted: is what is under the pointer
      a target of virtual files }
    constructor Create(const AFiles: IDataObject; AArchive: TArchive; const APaths: TArray<string>;
      const ABase: string; ACompose: Boolean; AZone: Integer; const AWanted: TFunc<Boolean>);
    destructor Destroy; override;
    { whether the target under the pointer gets virtual files }
    function IsVirtual: Boolean;
    { the button was let go: what was answered now stays. True: virtual files, nothing is to be extracted }
    function Drop: Boolean;
    { other files on the disk in place of those the drag began with, on the drive they are dropped on: the target is
      asked to move them. Before the drop is told }
    procedure ReplaceFiles(const AFiles: IDataObject);

    function GetData(constref pformatetcIn: FORMATETC; out pmedium: STGMEDIUM): HRESULT; stdcall;
    function GetDataHere(constref pformatetc: FORMATETC; out pmedium: STGMEDIUM): HRESULT; stdcall;
    function QueryGetData(constref pformatetc: FORMATETC): HRESULT; stdcall;
    function GetCanonicalFormatEtc(constref pformatectIn: FORMATETC; out pformatetcOut: FORMATETC): HRESULT; stdcall;
    function SetData(constref pformatetc: FORMATETC; var pmedium: STGMEDIUM; fRelease: BOOL): HRESULT; stdcall;
    function EnumFormatEtc(dwDirection: Longint; out ppenumFormatEtc: IEnumFORMATETC): HRESULT; stdcall;
    function DAdvise(constref pformatetc: FORMATETC; aAdvf: Longint; const pAdvSink: IAdviseSink;
      out pdwConnection: Longint): HRESULT; stdcall;
    function DUnadvise(dwConnection: Longint): HRESULT; stdcall;
    function EnumDAdvise(out ppenumAdvise: IEnumSTATDATA): HRESULT; stdcall;

    function SetAsyncMode(fDoOpAsync: BOOL): HRESULT; stdcall;
    function GetAsyncMode(out pfIsOpAsync: BOOL): HRESULT; stdcall;
    function StartOperation(pbcReserved: IBindCtx): HRESULT; stdcall;
    function InOperation(out pfInAsyncOp: BOOL): HRESULT; stdcall;
    function EndOperation(aHResult: HRESULT; pbcReserved: IBindCtx; dwEffects: Cardinal): HRESULT; stdcall;
  end;

implementation

{$REGION 'uses'}
uses
  System.Classes,
  System.DateUtils,
  Winapi.ShlObj,
  LumiZip.Zip,
  LumiZip.Engine,
  LumiZip.Sinks;
{$ENDREGION}

const
  { FD_ATTRIBUTES, FD_WRITESTIME, FD_FILESIZE, FD_PROGRESSUI, FD_UNICODE }
  DescriptorFlags = Cardinal($00000004 or $00000020 or $00000040 or $00004000 or $80000000);
  { a file's name in a descriptor, with its end }
  NameRoom = 260;

type
  { the writing end of the pipe, as the engine sees it }
  TPipeWriter = class(TStream)
  private
    FPipe: THandle;
    FCount: Int64;
  public
    constructor Create(APipe: THandle);
    function Read(var ABuffer; ACount: Longint): Longint; override;
    function Write(const ABuffer; ACount: Longint): Longint; override;
    function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
  end;

  TPipeSink = class(TExtractSink)
  private
    FPipe: THandle;
    FComplete: Boolean;
  public
    function Open(AItem: TArchiveItem): TStream; override;
    procedure Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean); override;
  end;

  { one file's contents: a thread unpacks into a pipe, Explorer reads from it }
  TEntryStream = class(TInterfacedObject, IStream)
  private
    { it keeps the archive }
    FOwner: IDataObject;
    FRead: THandle;
    FWrite: THandle;
    FSize: Int64;
    FPosition: Int64;
    FState: TJobState;
    FSink: TPipeSink;
    FWorker: TThread;
    function Fill(ABuffer: PByte; ACount: Cardinal): Cardinal;
  public
    constructor Create(const AOwner: IDataObject; AArchive: TArchive; AItem: TArchiveItem);
    destructor Destroy; override;
    function Read(pv: Pointer; cb: DWORD; pcbRead: PDWORD): HRESULT; stdcall;
    function Write(pv: Pointer; cb: DWORD; pcbWritten: PDWORD): HRESULT; stdcall;
    function Seek(dlibMove: LargeInt; dwOrigin: DWORD; out libNewPosition: LargeUInt): HRESULT; stdcall;
    function SetSize(libNewSize: LargeUInt): HRESULT; stdcall;
    function CopyTo(stm: IStream; cb: LargeUInt; out cbRead: LargeUInt; out cbWritten: LargeUInt): HRESULT; stdcall;
    function Commit(grfCommitFlags: DWORD): HRESULT; stdcall;
    function Revert: HRESULT; stdcall;
    function LockRegion(libOffset: LargeUInt; cb: LargeUInt; dwLockType: DWORD): HRESULT; stdcall;
    function UnlockRegion(libOffset: LargeUInt; cb: LargeUInt; dwLockType: DWORD): HRESULT; stdcall;
    function Stat(out statstg: TStatStg; grfStatFlag: DWORD): HRESULT; stdcall;
    function Clone(out stm: IStream): HRESULT; stdcall;
  end;

{ TPipeWriter }

constructor TPipeWriter.Create(APipe: THandle);
begin
  inherited Create;
  FPipe := APipe;
end;

function TPipeWriter.Read(var ABuffer; ACount: Longint): Longint;
begin
  Result := 0;
end;

function TPipeWriter.Write(const ABuffer; ACount: Longint): Longint;
begin
  var Place := PByte(@ABuffer);
  var Left := ACount;
  while Left > 0 do
  begin
    var Written: DWORD := 0;
    { fails when the reader has gone }
    if not WriteFile(FPipe, Place^, Left, Written, nil) then
      raise EJobCancelled.Create('');
    Inc(Place, Written);
    Dec(Left, Written);
  end;
  Inc(FCount, ACount);
  Result := ACount;
end;

function TPipeWriter.Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64;
begin
  Result := FCount;
end;

{ TPipeSink }

function TPipeSink.Open(AItem: TArchiveItem): TStream;
begin
  Result := if AItem.Kind = ikFolder then nil else TPipeWriter.Create(FPipe);
end;

procedure TPipeSink.Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean);
begin
  FComplete := AComplete;
  AStream.Free;
end;

{ TEntryStream }

constructor TEntryStream.Create(const AOwner: IDataObject; AArchive: TArchive; AItem: TArchiveItem);
begin
  inherited Create;
  FOwner := AOwner;
  FSize := AItem.Size;
  if not CreatePipe(FRead, FWrite, nil, 1 shl 20) then
    RaiseLastOSError;
  FState := TJobState.Create;
  FSink := TPipeSink.Create;
  FSink.FPipe := FWrite;
  var Archive := AArchive;
  var Item := AItem;
  FWorker := TThread.CreateAnonymousThread(
    procedure
    begin
      try
        try
          ExtractItems(Archive, [Item], FSink, FState);
        except
          on Problem: Exception do
            FState.AddProblem(Problem.Message);
        end;
      finally
        { the reader sees the end }
        CloseHandle(FWrite);
      end;
    end);
  FWorker.FreeOnTerminate := False;
  FWorker.Start;
end;

destructor TEntryStream.Destroy;
begin
  if FWorker <> nil then
  begin
    FState.Cancel;
    { a writer that waits for room fails now }
    CloseHandle(FRead);
    FWorker.WaitFor;
    FWorker.Free;
  end;
  FSink.Free;
  FState.Free;
  inherited;
end;

function TEntryStream.Fill(ABuffer: PByte; ACount: Cardinal): Cardinal;
begin
  Result := 0;
  while Result < ACount do
  begin
    var Got: DWORD := 0;
    if not ReadFile(FRead, ABuffer[Result], ACount - Result, Got, nil) or (Got = 0) then
      Break;
    Inc(Result, Got);
  end;
end;

function TEntryStream.Read(pv: Pointer; cb: DWORD; pcbRead: PDWORD): HRESULT;
begin
  if pcbRead <> nil then
    pcbRead^ := 0;
  var Got := Fill(pv, cb);
  Inc(FPosition, Got);
  { the checksum is compared after the last byte: that one is not given before it is known to be right }
  if (Got < cb) or (FPosition >= FSize) then
  begin
    FWorker.WaitFor;
    if not FSink.FComplete or (FState.ProblemCount > 0) or (FPosition <> FSize) then
      Exit(STG_E_READFAULT);
  end;
  if pcbRead <> nil then
    pcbRead^ := Got;
  Result := if Got = cb then S_OK else S_FALSE;
end;

function TEntryStream.Seek(dlibMove: LargeInt; dwOrigin: DWORD; out libNewPosition: LargeUInt): HRESULT;
begin
  libNewPosition := FPosition;
  { only where it is already }
  var Target := case dwOrigin of STREAM_SEEK_SET: dlibMove; STREAM_SEEK_CUR: FPosition + dlibMove; else FSize + dlibMove;
  Result := if Target = FPosition then S_OK else STG_E_INVALIDFUNCTION;
end;

function TEntryStream.Stat(out statstg: TStatStg; grfStatFlag: DWORD): HRESULT;
begin
  statstg := Default(TStatStg);
  statstg.dwType := 2; { STGTY_STREAM }
  statstg.cbSize := LargeUInt(FSize);
  Result := S_OK;
end;

function TEntryStream.CopyTo(stm: IStream; cb: LargeUInt; out cbRead: LargeUInt; out cbWritten: LargeUInt): HRESULT;
begin
  cbRead := 0;
  cbWritten := 0;
  var Buffer: TBytes;
  SetLength(Buffer, 1 shl 16);
  while cb > 0 do
  begin
    var Got: DWORD := 0;
    var Wanted: DWORD := if cb > LargeUInt(Length(Buffer)) then DWORD(Length(Buffer)) else DWORD(cb);
    Result := Read(@Buffer[0], Wanted, @Got);
    if Failed(Result) then
      Exit;
    if Got = 0 then
      Break;
    var Written: DWORD := 0;
    Result := stm.Write(@Buffer[0], Got, @Written);
    if Failed(Result) then
      Exit;
    Inc(cbRead, Got);
    Inc(cbWritten, Written);
    Dec(cb, Got);
  end;
  Result := S_OK;
end;

function TEntryStream.Write(pv: Pointer; cb: DWORD; pcbWritten: PDWORD): HRESULT;
begin
  Result := STG_E_ACCESSDENIED;
end;

function TEntryStream.SetSize(libNewSize: LargeUInt): HRESULT;
begin
  Result := STG_E_ACCESSDENIED;
end;

function TEntryStream.Commit(grfCommitFlags: DWORD): HRESULT;
begin
  Result := S_OK;
end;

function TEntryStream.Revert: HRESULT;
begin
  Result := S_OK;
end;

function TEntryStream.LockRegion(libOffset: LargeUInt; cb: LargeUInt; dwLockType: DWORD): HRESULT;
begin
  Result := STG_E_INVALIDFUNCTION;
end;

function TEntryStream.UnlockRegion(libOffset: LargeUInt; cb: LargeUInt; dwLockType: DWORD): HRESULT;
begin
  Result := STG_E_INVALIDFUNCTION;
end;

function TEntryStream.Clone(out stm: IStream): HRESULT;
begin
  stm := nil;
  Result := E_NOTIMPL;
end;

{ TDragData }

constructor TDragData.Create(const AFiles: IDataObject; AArchive: TArchive; const APaths: TArray<string>;
  const ABase: string; ACompose: Boolean; AZone: Integer; const AWanted: TFunc<Boolean>);
begin
  inherited Create;
  FFiles := AFiles;
  FArchiveName := AArchive.FileName;
  FCodePage := AArchive.CodePage;
  FZone := AZone;
  FWanted := AWanted;
  FAsync := True;
  FDescriptorFormat := RegisterClipboardFormat('FileGroupDescriptorW');
  FContentsFormat := RegisterClipboardFormat('FileContents');
  FEffectFormat := RegisterClipboardFormat('Preferred DropEffect');
  FZoneFormat := RegisterClipboardFormat('ZoneIdentifier');
  FFileFormats := [CF_HDROP, RegisterClipboardFormat('Shell IDList Array'), RegisterClipboardFormat('FileName'),
    RegisterClipboardFormat('FileNameW')];
  Collect(AArchive, APaths, ABase, ACompose);
end;

destructor TDragData.Destroy;
begin
  FArchive.Free;
  inherited;
end;

{ only a ZIP gives a file without the ones before it. Not with a password (nobody can be asked then), a name that is too
  long for a descriptor, or two files of one name (extracting renames one) }
procedure TDragData.Collect(AArchive: TArchive; const APaths: TArray<string>; const ABase: string; ACompose: Boolean);
begin
  if not (AArchive is TZipArchive) then
    Exit;
  var Base := if ABase = '' then '' else ABase + '/';
  var Places := TDictionary<TArchiveItem, Integer>.Create;
  var Seen := TDictionary<string, Boolean>.Create;
  var Entries := TList<TVirtualEntry>.Create;
  try
    for var I := 0 to AArchive.Items.Count - 1 do
      Places.AddOrSetValue(AArchive.Items[I], I);
    for var Item in ItemsUnder(AArchive, APaths) do
    begin
      var Below := PathBelow(Item, Base, ACompose);
      if Below = '' then
        Continue;
      if Item.Encrypted or (Length(Below) >= NameRoom) or (Item.Size < 0) then
        Exit;

      { the folders above it first, each once }
      var Cut := Below.IndexOf('\');
      while Cut >= 0 do
      begin
        var Above := Copy(Below, 1, Cut);
        if not Seen.ContainsKey(Above.ToUpper) then
        begin
          Seen.Add(Above.ToUpper, True);
          var Folder := Default(TVirtualEntry);
          Folder.Name := Above;
          Folder.Folder := True;
          Folder.Index := -1;
          Entries.Add(Folder);
        end;
        Cut := Below.IndexOf('\', Cut + 1);
      end;

      var IsFolder: Boolean;
      if Seen.TryGetValue(Below.ToUpper, IsFolder) then
      begin
        if IsFolder and (Item.Kind = ikFolder) then
          Continue;
        Exit;
      end;
      Seen.Add(Below.ToUpper, Item.Kind = ikFolder);
      var Entry := Default(TVirtualEntry);
      Entry.Name := Below;
      Entry.Folder := Item.Kind = ikFolder;
      Entry.Index := Places[Item];
      Entry.Size := Item.Size;
      Entry.Modified := Item.Modified;
      Entries.Add(Entry);
    end;
    FEntries := Entries.ToArray;
    FPossible := FEntries <> nil;
  finally
    Entries.Free;
    Seen.Free;
    Places.Free;
  end;
end;

function TDragData.IsVirtual: Boolean;
begin
  Result := if FDropped then FVirtualDrop else FPossible and FWanted();
end;

function TDragData.Drop: Boolean;
begin
  Result := IsVirtual;
  FVirtualDrop := Result;
  FDropped := True;
end;

procedure TDragData.ReplaceFiles(const AFiles: IDataObject);
begin
  FFiles := AFiles;
  FMoveFiles := True;
end;

function TDragData.Descriptors: HGLOBAL;
begin
  var Bytes := SizeOf(Cardinal) + Length(FEntries) * SizeOf(FILEDESCRIPTORW);
  Result := GlobalAlloc(GMEM_MOVEABLE or GMEM_ZEROINIT, Bytes);
  if Result = 0 then
    Exit;
  var Start := PByte(GlobalLock(Result));
  PCardinal(Start)^ := Length(FEntries);
  for var I := 0 to High(FEntries) do
  begin
    var Target := PByte(Start + SizeOf(Cardinal) + I * SizeOf(FILEDESCRIPTORW));
    var Descriptor := Default(FILEDESCRIPTORW);
    var Entry := FEntries[I];
    Descriptor.dwFlags := DescriptorFlags;
    Descriptor.dwFileAttributes := if Entry.Folder then FILE_ATTRIBUTE_DIRECTORY else FILE_ATTRIBUTE_NORMAL;
    Descriptor.nFileSizeHigh := Cardinal(Entry.Size shr 32);
    Descriptor.nFileSizeLow := Cardinal(Entry.Size);
    if Entry.Modified > 0 then
    begin
      { 100 ns steps since 1601, UTC }
      var Ticks: Int64 := (DateTimeToUnix(Entry.Modified, False) + 11644473600) * 10000000;
      Descriptor.ftLastWriteTime := PFileTime(@Ticks)^;
    end
    else
      Descriptor.dwFlags := Descriptor.dwFlags and not Cardinal($00000020);
    Move(PChar(Entry.Name)^, Descriptor.cFileName[0], Length(Entry.Name) * SizeOf(Char));
    Move(Descriptor, Target^, SizeOf(Descriptor));
  end;
  GlobalUnlock(Result);
end;

function Number(AValue: Cardinal): HGLOBAL;
begin
  Result := GlobalAlloc(GMEM_MOVEABLE, SizeOf(AValue));
  if Result = 0 then
    Exit;
  PCardinal(GlobalLock(Result))^ := AValue;
  GlobalUnlock(Result);
end;

function TDragData.OpenEntry(AIndex: Integer; out AStream: Pointer): HRESULT;
begin
  AStream := nil;
  if (AIndex < 0) or (AIndex > High(FEntries)) or FEntries[AIndex].Folder then
    Exit(DV_E_LINDEX);
  try
    if FArchive = nil then
    begin
      var State := TJobState.Create;
      try
        FArchive := OpenArchive(FArchiveName, FCodePage, State, '');
      finally
        State.Free;
      end;
    end;
    var Entry := FEntries[AIndex];
    { it may have been changed since }
    if (Entry.Index >= FArchive.Items.Count) or (FArchive.Items[Entry.Index].Size <> Entry.Size) then
      Exit(STG_E_READFAULT);
    var Stream: IStream := TEntryStream.Create(Self, FArchive, FArchive.Items[Entry.Index]);
    IStream(AStream) := Stream;
    Result := S_OK;
  except
    Result := STG_E_READFAULT;
  end;
end;

function TDragData.GetData(constref pformatetcIn: FORMATETC; out pmedium: STGMEDIUM): HRESULT;
begin
  FillChar(pmedium, SizeOf(pmedium), 0);
  var Format := pformatetcIn.cfFormat;
  { asked for after the drop, wherever the pointer is by then }
  if FPossible and (Format = FContentsFormat) then
  begin
    if pformatetcIn.tymed and TYMED_ISTREAM = 0 then
      Exit(DV_E_TYMED);
    var Stream: Pointer;
    Result := OpenEntry(pformatetcIn.lindex, Stream);
    if Result = S_OK then
    begin
      pmedium.tymed := TYMED_ISTREAM;
      pmedium.u.pstm := Stream;
    end;
    Exit;
  end;
  if not IsVirtual then
  begin
    { chosen while the files were on another drive, the target would copy them }
    if FMoveFiles and (Format = FEffectFormat) then
    begin
      var Effect := Number(DROPEFFECT_MOVE);
      if Effect = 0 then
        Exit(E_OUTOFMEMORY);
      pmedium.tymed := TYMED_HGLOBAL;
      pmedium.u.hGlobal := Effect;
      Exit(S_OK);
    end;
    Exit(FFiles.GetData(pformatetcIn, pmedium));
  end;

  for var FileFormat in FFileFormats do
    if Format = FileFormat then
      Exit(DV_E_FORMATETC);
  var Data: HGLOBAL := 0;
  if Format = FDescriptorFormat then
    Data := Descriptors
  else if Format = FEffectFormat then
    Data := Number(DROPEFFECT_COPY)
  else if (Format = FZoneFormat) and (FZone >= 0) then
    Data := Number(FZone)
  else
    Exit(FFiles.GetData(pformatetcIn, pmedium));
  if Data = 0 then
    Exit(E_OUTOFMEMORY);
  pmedium.tymed := TYMED_HGLOBAL;
  pmedium.u.hGlobal := Data;
  Result := S_OK;
end;

function TDragData.QueryGetData(constref pformatetc: FORMATETC): HRESULT;
begin
  var Format := pformatetc.cfFormat;
  if not IsVirtual then
  begin
    if FMoveFiles and (Format = FEffectFormat) then
      Exit(S_OK);
    Exit(FFiles.QueryGetData(pformatetc));
  end;
  for var FileFormat in FFileFormats do
    if Format = FileFormat then
      Exit(DV_E_FORMATETC);
  if (Format = FDescriptorFormat) or (Format = FContentsFormat) or (Format = FEffectFormat) or
    (Format = FZoneFormat) and (FZone >= 0) then
    Exit(S_OK);
  Result := FFiles.QueryGetData(pformatetc);
end;

function TDragData.EnumFormatEtc(dwDirection: Longint; out ppenumFormatEtc: IEnumFORMATETC): HRESULT;
begin
  if (dwDirection <> DATADIR_GET) or not IsVirtual then
    Exit(FFiles.EnumFormatEtc(dwDirection, ppenumFormatEtc));
  var Formats: array[0..3] of FORMATETC;
  var Count := 0;
  var Add: TProc<Word, Cardinal> := procedure(AFormat: Word; AKind: Cardinal)
    begin
      Formats[Count].cfFormat := AFormat;
      Formats[Count].ptd := nil;
      Formats[Count].dwAspect := DVASPECT_CONTENT;
      Formats[Count].lindex := -1;
      Formats[Count].tymed := AKind;
      Inc(Count);
    end;
  Add(FDescriptorFormat, TYMED_HGLOBAL);
  Add(FContentsFormat, TYMED_ISTREAM);
  Add(FEffectFormat, TYMED_HGLOBAL);
  if FZone >= 0 then
    Add(FZoneFormat, TYMED_HGLOBAL);
  Result := SHCreateStdEnumFmtEtc(Count, PFORMATETC(@Formats[0]), ppenumFormatEtc);
end;

function TDragData.GetDataHere(constref pformatetc: FORMATETC; out pmedium: STGMEDIUM): HRESULT;
begin
  Result := FFiles.GetDataHere(pformatetc, pmedium);
end;

function TDragData.GetCanonicalFormatEtc(constref pformatectIn: FORMATETC; out pformatetcOut: FORMATETC): HRESULT;
begin
  Result := FFiles.GetCanonicalFormatEtc(pformatectIn, pformatetcOut);
end;

function TDragData.SetData(constref pformatetc: FORMATETC; var pmedium: STGMEDIUM; fRelease: BOOL): HRESULT;
begin
  { the shell keeps the picture of the drag and what was done in the data object }
  Result := FFiles.SetData(pformatetc, pmedium, fRelease);
end;

function TDragData.DAdvise(constref pformatetc: FORMATETC; aAdvf: Longint; const pAdvSink: IAdviseSink;
  out pdwConnection: Longint): HRESULT;
begin
  Result := FFiles.DAdvise(pformatetc, aAdvf, pAdvSink, pdwConnection);
end;

function TDragData.DUnadvise(dwConnection: Longint): HRESULT;
begin
  Result := FFiles.DUnadvise(dwConnection);
end;

function TDragData.EnumDAdvise(out ppenumAdvise: IEnumSTATDATA): HRESULT;
begin
  Result := FFiles.EnumDAdvise(ppenumAdvise);
end;

{ Explorer copies on a thread of its own then, and this program's windows stay usable }
function TDragData.SetAsyncMode(fDoOpAsync: BOOL): HRESULT;
begin
  FAsync := fDoOpAsync;
  Result := S_OK;
end;

function TDragData.GetAsyncMode(out pfIsOpAsync: BOOL): HRESULT;
begin
  pfIsOpAsync := FAsync and IsVirtual;
  Result := S_OK;
end;

function TDragData.StartOperation(pbcReserved: IBindCtx): HRESULT;
begin
  FInOperation := True;
  Result := S_OK;
end;

function TDragData.InOperation(out pfInAsyncOp: BOOL): HRESULT;
begin
  pfInAsyncOp := FInOperation;
  Result := S_OK;
end;

function TDragData.EndOperation(aHResult: HRESULT; pbcReserved: IBindCtx; dwEffects: Cardinal): HRESULT;
begin
  FInOperation := False;
  Result := S_OK;
end;

end.
