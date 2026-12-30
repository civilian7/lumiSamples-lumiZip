unit LumiZip.DragOut;

{ Files and folders of an archive dragged to Explorer and other programs. Nothing is extracted before the button is
  let go: a large archive takes long, and a button let go meanwhile dropped nothing. Explorer takes the files of a ZIP
  straight to where they are dropped (LumiZip.VirtualFiles). For other targets and archives they are extracted into the
  temporary folder at the drop, empty files and folders with their names being dragged until then. When they are
  dropped on a window of Explorer on another drive, the folder is made on that drive, so that they are moved and not
  written twice. }

interface

{$REGION 'uses'}
uses
  System.SafePaths,
  LumiZip.Types;
{$ENDREGION}

{ drags the items out until the button is let go. Called while the left button is down. ABase: the folder inside the
  archive that is left out of the paths }
procedure DragItemsOut(AArchive: TArchive; const APaths: TArray<string>; const ABase: string);

implementation

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.StrUtils,
  System.IOUtils,
  System.Generics.Collections,
  System.Variants,
  System.Win.ComObj,
  Winapi.Windows,
  Winapi.ActiveX,
  Winapi.ShlObj,
  Vcl.Shell.DragFiles,
  Vcl.Shell.VirtualFiles,
  LumiZip.Engine,
  LumiZip.Sinks,
  LumiZip.Files,
  LumiZip.Settings,
  LumiZip.Operations,
  LumiZip.VirtualFiles;
{$ENDREGION}

type
  TItemsDropSource = class(TInterfacedObject, IDropSource)
  private
    FData: TVirtualFilesData;
    FFill: TFunc<Boolean>;
    FEffect: Longint;
    FFilling: Boolean;
  public
    constructor Create(AData: TVirtualFilesData; const AFill: TFunc<Boolean>);
    function QueryContinueDrag(fEscapePressed: BOOL; grfKeyState: Longint): HRESULT; stdcall;
    function GiveFeedback(dwEffect: Longint): HRESULT; stdcall;
  end;

constructor TItemsDropSource.Create(AData: TVirtualFilesData; const AFill: TFunc<Boolean>);
begin
  inherited Create;
  FData := AData;
  FFill := AFill;
end;

{ a drop on this program's own windows adds nothing: nothing has to be extracted for it }
function OverOwnWindow: Boolean;
begin
  var Point: TPoint;
  if not GetCursorPos(Point) then
    Exit(False);
  var Process: DWORD := 0;
  GetWindowThreadProcessId(WindowFromPoint(Point), @Process);
  Result := Process = GetCurrentProcessId;
end;

function TItemsDropSource.QueryContinueDrag(fEscapePressed: BOOL; grfKeyState: Longint): HRESULT;
begin
  { the progress window has a message loop of its own }
  if FFilling then
    Exit(S_OK);
  if fEscapePressed then
    Exit(DRAGDROP_S_CANCEL);
  if (Cardinal(grfKeyState) and Cardinal(MK_LBUTTON)) <> 0 then
    Exit(S_OK);
  if (FEffect = DROPEFFECT_NONE) or OverOwnWindow then
    Exit(DRAGDROP_S_CANCEL);
  if FData.Drop then
    Exit(DRAGDROP_S_DROP);
  { the target reads the files only when this has returned }
  FFilling := True;
  try
    Result := if FFill() then DRAGDROP_S_DROP else DRAGDROP_S_CANCEL;
  finally
    FFilling := False;
  end;
end;

function TItemsDropSource.GiveFeedback(dwEffect: Longint): HRESULT;
begin
  FEffect := dwEffect;
  Result := DRAGDROP_S_USEDEFAULTCURSORS;
end;

type
  TPlace = (plElsewhere, plDesktop, plExplorer);

{ what is under the pointer. AWindow: Explorer's }
function PlaceUnderPointer(out AWindow: HWND): TPlace;
begin
  AWindow := 0;
  var Point: TPoint;
  if not GetCursorPos(Point) then
    Exit(plElsewhere);
  AWindow := GetAncestor(WindowFromPoint(Point), GA_ROOT);
  var Name: array[0..63] of Char;
  var Length := GetClassName(AWindow, @Name[0], 64);
  var ClassName: string;
  SetString(ClassName, PChar(@Name[0]), Length);
  Result := if ClassName = 'CabinetWClass' then plExplorer
    else if MatchStr(ClassName, ['Progman', 'WorkerW']) then plDesktop
    else plElsewhere;
end;

{ the drive ('D:') of the folder shown under the pointer; '': not known. A window's tabs share its handle: they count
  when they are all on one drive }
function DriveUnderPointer: string;
begin
  Result := '';
  var Window: HWND;
  case PlaceUnderPointer(Window) of
    plElsewhere:
      Exit;
    plDesktop:
      begin
        var Path: array[0..MAX_PATH] of Char;
        if Succeeded(SHGetFolderPath(0, CSIDL_DESKTOPDIRECTORY, 0, 0, @Path[0])) then
          Result := ExtractFileDrive(string(PChar(@Path[0])));
        Exit;
      end;
    plExplorer:
      ;
  end;
  try
    var Shell: OleVariant := CreateOleObject('Shell.Application');
    var Windows: OleVariant := Shell.Windows;
    var Count: Integer := Windows.Count;
    for var I := 0 to Count - 1 do
    begin
      var Item: OleVariant := Windows.Item(I);
      if VarIsClear(Item) or (NativeInt(Item.HWND) <> NativeInt(Window)) then
        Continue;
      var Path: string := Item.Document.Folder.Self.Path;
      var Drive := ExtractFileDrive(Path);
      if (Result <> '') and not SameText(Result, Drive) then
        Exit('');
      Result := Drive;
    end;
  except
    { a window that does not say: the temporary folder serves }
    on Exception do
      Result := '';
  end;
end;

var
  { folders made on other drives: deleted when they are empty, at the latest when the program ends }
  GDriveFolders: TArray<string>;

{ a hidden folder of its own on the drive; '': none can be made, or the drive is not a disk of this computer }
function FolderOnDrive(const ADrive: string): string;
begin
  Result := '';
  if (Length(ADrive) <> 2) or not (GetDriveType(PChar(ADrive + '\')) in [DRIVE_FIXED, DRIVE_REMOVABLE]) then
    Exit;
  var Folder := ADrive + '\lumiZip-tmp-' + IntToHex(Random(MaxInt), 8);
  if not CreateDir(Folder) then
    Exit;
  SetFileAttributes(PChar(Folder), FILE_ATTRIBUTE_HIDDEN);
  GDriveFolders := GDriveFolders + [Folder];
  Result := Folder;
end;

procedure RemoveEmptyDriveFolders;
begin
  for var Folder in GDriveFolders do
    RemoveDir(Folder);
end;

{ the zone of the archive's mark of the web, when it is to go to what comes out; -1: none }
function ZoneOf(const AArchive: string): Integer;
begin
  Result := -1;
  if not Settings.CopyZone then
    Exit;
  try
    var Lines := TStringList.Create;
    var Stream := TFileStream.Create(AArchive + ':Zone.Identifier', fmOpenRead or fmShareDenyNone);
    try
      Lines.LoadFromStream(Stream);
      Result := StrToIntDef(Lines.Values['ZoneId'], -1);
    finally
      Stream.Free;
      Lines.Free;
    end;
  except
    on EStreamError do
      Result := -1;
  end;
end;

{ empty files and folders where the topmost ones will be }
function MakeStandIns(AArchive: TArchive; const APaths: TArray<string>; const ABase, AFolder: string): TArray<string>;
begin
  Result := nil;
  var Base := if ABase = '' then '' else ABase + '/';
  var Made := TDictionary<string, Boolean>.Create;
  try
    ForceDirectories(LongPath(AFolder));
    for var Item in ItemsUnder(AArchive, APaths) do
    begin
      var Below := PathBelow(Item, Base, Settings.ComposeNames);
      if Below = '' then
        Continue;
      var Cut := Below.IndexOf('\');
      var Name := if Cut < 0 then Below else Copy(Below, 1, Cut);
      if Made.ContainsKey(Name.ToUpper) then
        Continue;
      Made.Add(Name.ToUpper, True);
      var Path := TPath.Combine(AFolder, Name);
      if (Cut >= 0) or (Item.Kind = ikFolder) then
        ForceDirectories(LongPath(Path))
      else
        TFile.WriteAllBytes(LongPath(Path), nil);
      Result := Result + [Path];
    end;
  finally
    Made.Free;
  end;
end;

procedure DragItemsOut(AArchive: TArchive; const APaths: TArray<string>; const ABase: string);
begin
  var Archive := AArchive;
  var Paths := APaths;
  var Base := ABase;
  var Folder := TPath.Combine(WorkFolder, IntToHex(Random(MaxInt), 8));
  var Files := ShellDataObject(MakeStandIns(Archive, Paths, Base, Folder));
  if Files = nil then
    Exit;
  var Zone := ZoneOf(Archive.FileName);
  var DragData := VirtualFilesOf(Files, Archive, Paths, Base, Settings.ComposeNames, Zone,
    function: Boolean
    begin
      { Explorer marks only programs it is given this way: a document or a script would lose the mark of a file from
        the Internet (zone 3 and above), so those archives are extracted by this program }
      var Window: HWND;
      Result := (Zone < 3) and (PlaceUnderPointer(Window) <> plElsewhere);
    end);
  var Data: IDataObject := DragData;

  { OLE's drag needs OLE, not only COM, on this thread (once more is counted and harmless) }
  OleInitialize(nil);
  var Source: IDropSource := TItemsDropSource.Create(DragData,
    function: Boolean
    begin
      var Drive := DriveUnderPointer;
      var Other := if (Drive = '') or SameText(Drive, ExtractFileDrive(Folder)) then '' else FolderOnDrive(Drive);
      if Other = '' then
        Exit(ExtractInto(Archive, Paths, Base, Folder));
      if not ExtractInto(Archive, Paths, Base, Other) then
      begin
        TDirectory.Delete(Other, True);
        Exit(False);
      end;
      var Extracted := ShellDataObject(TDirectory.GetFileSystemEntries(Other));
      Result := Extracted <> nil;
      if Result then
        DragData.ReplaceFiles(Extracted);
    end);
  var Effect: DROPEFFECT := DROPEFFECT_NONE;
  DoDragDrop(Data, Source, DROPEFFECT_COPY or DROPEFFECT_MOVE, Effect);
  RemoveEmptyDriveFolders;
end;

initialization

finalization
  { what was not taken (a conflict that was answered with no) is a copy of what the archive has }
  for var Folder in GDriveFolders do
    if DirectoryExists(Folder) then
      try
        TDirectory.Delete(Folder, True);
      except
        on Exception do
          ;
      end;

end.
