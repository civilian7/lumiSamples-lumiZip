unit LumiZip.Shell;

{ Windows around the program: file types, Explorer's menu, starting files, the virus scanner (AMSI), files on the
  clipboard. The registry is written only when the user asks for it in the options, and only below HKEY_CURRENT_USER.
  In the package for the Microsoft Store the package's manifest makes the menu and the file types: Explorer does not see
  what a packaged program writes into the registry. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  LumiZip.Types;
{$ENDREGION}

type
  { an entry of Explorer's menu, for the options: native\lumizipmenu.cpp makes the menu itself }
  TShellVerb = record
    { as the menu knows it: its parameters for this program, 'open' for none }
    Code: string;
    Caption: string;
    Place: string;
  end;

const
  { a command of its own on folders, and on the empty space in one }
  StoreCode = 's';
  StoreCaption = 'lumiZip 폴더 보관';

  ShellVerbs: array[0..10] of TShellVerb = (
    (Code: 'bx -target:here'; Caption: '여기에 풀기'; Place: '압축 파일'),
    (Code: 'bx -target:auto'; Caption: '알아서 풀기'; Place: '압축 파일'),
    (Code: 'bx -target:name'; Caption: '파일명\ 에 풀기'; Place: '압축 파일'),
    (Code: 'x -target:dlg'; Caption: 'lumiZip으로 압축 풀기...'; Place: '압축 파일'),
    (Code: 'open'; Caption: 'lumiZip으로 열기'; Place: '압축 파일'),
    (Code: 'c -fmt:zip'; Caption: '파일명.zip으로 압축하기'; Place: '파일, 폴더'),
    (Code: 'c -fmt:7z'; Caption: '파일명.7z로 압축하기'; Place: '파일, 폴더'),
    (Code: 'bc -fmt:zip'; Caption: '각각 파일명/폴더명으로 압축하기'; Place: '여러 파일, 폴더'),
    (Code: 'cd'; Caption: 'lumiZip으로 압축하기...'; Place: '파일, 폴더'),
    (Code: 'h'; Caption: '체크섬 정보...'; Place: '모두'),
    (Code: StoreCode; Caption: StoreCaption; Place: '폴더'));

function FileTypeName(const AFileName: string; AFolder: Boolean): string;
{ of the platform's icons }
function FileIcon(const AFileName: string): string;
procedure OpenWithShell(const AFileName: string; const AParameters: string = '');
{ a page, from the web or a file. The program for .html files may be an editor: this is always the browser }
procedure OpenInBrowser(const APage: string);
procedure ShowInFolder(const AFileName: string);
function IsNetworkPath(const AFileName: string): Boolean;

{ this program runs from the package for the Microsoft Store (store\build.ps1) }
function IsPackaged: Boolean;
{ for that script, as JSON: what the manifest and the menu's library have to know of the program }
procedure WritePackageInfo(const AFileName: string);
{ Windows' page where the user chooses the program for each file type }
procedure OpenDefaultPrograms;

{ the archives this program may be the one to open: not programs, nor parts of split archives }
function AssociableExtensions: TArray<string>;
function IsAssociated(const AExtension: string): Boolean;
procedure Associate(const AExtension: string; AOn: Boolean);
function IsInExplorerMenu: Boolean;
procedure SetExplorerMenu(AOn: Boolean);
{ after an update: the menu this copy of the program made earlier becomes the one it makes now }
procedure RenewExplorerMenu;
{ as in Settings.Language, MenuHidden and MenuCascade: the menu's library cannot read those. Before SetExplorerMenu }
procedure SetMenuOptions(const ALanguage, AHidden: string; ACascade: Boolean);
{ AHidden is as in Settings.MenuHidden }
function IsVerbHidden(const AHidden, ACode: string): Boolean;
{ for the installer, which knows nothing of what is written: 'menu', 'files' }
procedure RegisterProgram(const AParts: TArray<string>);
{ takes out what belongs to this copy of the program }
procedure UnregisterProgram;

{ Explorer starts the program once for each selected file: the first of them gets all paths, the others none (they
  have nothing left to do) }
function GatherSelection(const ACommand: string; const APaths: TArray<string>): TArray<string>;

procedure CopyFilesToClipboard(const AFiles: TArray<string>);
function FilesOnClipboard: TArray<string>;

type
  { gives every file to the virus scanner Windows has }
  TScanSink = class(TExtractSink)
  private
    FContext: Pointer;
    FFound: TStringList;
    FSkipped: Integer;
  public
    constructor Create;
    destructor Destroy; override;
    function Open(AItem: TArchiveItem): TStream; override;
    procedure Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean); override;
    { paths of files with malware }
    property Found: TStringList read FFound;
    { too large to be given to it }
    property Skipped: Integer read FSkipped;
  end;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.StrUtils,
  System.SyncObjs,
  System.IOUtils,
  System.Hash,
  System.Win.Registry,
  System.FileAssoc,
  System.Generics.Collections,
  Winapi.Windows,
  Winapi.ShellAPI,
  Winapi.ShlObj,
  Vcl.Clipbrd,
  LumiZip.Engine;
{$ENDREGION}

const
  MenuKey = 'lumiZip';
  MenuLibrary = 'lumizipmenu.dll';
  MenuClass = '{6F0C0B5E-4C1B-4C0E-9E55-7B1D5A3C2E41}';
  { early in the alphabet: Explorer asks them in this order }
  HandlerPlaces: array[0..1] of string = ('*\shellex\ContextMenuHandlers\AAlumiZip',
    'Directory\shellex\ContextMenuHandlers\AAlumiZip');
  StorePlaces: array[0..1] of string = ('Directory\shell\lumiZipStore', 'Directory\Background\shell\lumiZipStore');
  ClassesRoot = 'Software\Classes\';

  { read by the menu's library. In a package it is a part of the registry of its own }
  PackageKey = 'Software\lumiZip';
  { only in a package }
  PackageMenuValue = 'ExplorerMenu';
  LanguageValue = 'Language';
  HiddenValue = 'MenuHidden';
  CascadeValue = 'MenuCascade';

var
  GTypeNames: TDictionary<string, string>;

function GetCurrentPackageFullName(var ALength: UINT32; AName: PChar): LONG; stdcall; external 'kernel32.dll';
function GetCurrentApplicationUserModelId(var ALength: UINT32; AId: PChar): LONG; stdcall; external 'kernel32.dll';

function IsPackaged: Boolean;
begin
  var Size: UINT32 := 0;
  Result := GetCurrentPackageFullName(Size, nil) = ERROR_INSUFFICIENT_BUFFER;
end;

procedure OpenDefaultPrograms;
begin
  var Id: array[0..255] of Char;
  var Size: UINT32 := Length(Id);
  var Page := 'ms-settings:defaultapps';
  if GetCurrentApplicationUserModelId(Size, Id) = ERROR_SUCCESS then
    Page := Page + '?registeredAUMID=' + string(PChar(@Id[0])).Replace('!', '%21');
  OpenWithShell(Page);
end;

function FileTypeName(const AFileName: string; AFolder: Boolean): string;
var
  Info: TSHFileInfo;
begin
  var Extension := if AFolder then '\' else ExtractFileExt(AFileName).ToLower;
  if GTypeNames = nil then
    GTypeNames := TDictionary<string, string>.Create;
  if GTypeNames.TryGetValue(Extension, Result) then
    Exit;
  FillChar(Info, SizeOf(Info), 0);
  SHGetFileInfo(PChar(if AFolder then 'folder' else 'file' + Extension),
    if AFolder then FILE_ATTRIBUTE_DIRECTORY else FILE_ATTRIBUTE_NORMAL, Info, SizeOf(Info),
    SHGFI_TYPENAME or SHGFI_USEFILEATTRIBUTES);
  Result := PChar(@Info.szTypeName[0]);
  GTypeNames.Add(Extension, Result);
end;

function FileIcon(const AFileName: string): string;
begin
  var Extension := ExtractFileExt(AFileName);
  if MatchText(Extension, ['.jpg', '.jpeg', '.png', '.gif', '.bmp', '.webp', '.svg', '.ico', '.tif', '.tiff']) then
    Exit('image');
  if MatchText(Extension, ['.pas', '.c', '.cpp', '.h', '.cs', '.js', '.ts', '.py', '.java', '.json', '.xml', '.html',
    '.css', '.sql', '.md']) then
    Exit('file-script');
  if MatchText(Extension, ['.xls', '.xlsx', '.csv']) then
    Exit('file-xlsx');
  if IsArchiveName(AFileName) then
    Exit('file-template');
  Result := 'file';
end;

procedure OpenWithShell(const AFileName: string; const AParameters: string);
begin
  if ShellExecute(0, nil, PChar(AFileName), PChar(AParameters), PChar(ExtractFileDir(AFileName)), SW_SHOWNORMAL) <= 32 then
    raise EArchiveProblem.Create(Tr('파일을 열 수 없습니다.') + #13#10 + ExtractFileName(AFileName));
end;

procedure OpenInBrowser(const APage: string);
begin
  var Browser: array[0..MAX_PATH] of Char;
  var Size: DWORD := Length(Browser);
  if AssocQueryString(ASSOCF_NONE, ASSOCSTR_EXECUTABLE, 'https', 'open', Browser, Size) = S_OK then
    OpenWithShell(Browser, '"' + APage + '"')
  else
    OpenWithShell(APage);
end;

function IsNetworkPath(const AFileName: string): Boolean;
begin
  Result := AFileName.StartsWith('\\') or
    (GetDriveType(PChar(IncludeTrailingPathDelimiter(ExtractFileDrive(AFileName)))) = DRIVE_REMOTE);
end;

procedure ShowInFolder(const AFileName: string);
begin
  OpenWithShell('explorer.exe', '/select,"' + AFileName + '"');
end;

{ associations }

function SpecOf(const AExtension: string): TFileAssocSpec;
begin
  Result := TFileAssocSpec.Make(AExtension, 'Lumi.lumiZip' + AExtension,
    Copy(AExtension, 2, MaxInt).ToUpper + Tr(' 압축 파일'));
end;

function AssociableExtensions: TArray<string>;
begin
  Result := nil;
  for var Extension in ArchiveExtensions do
    if not MatchText(Extension, ['.exe', '.001', '.z01', '.jar', '.apk', '.xpi', '.vhd', '.vhdx', '.img', '.msi']) then
      Result := Result + [Extension];
end;

{ of the menu: these are used for what they are, not unpacked }
function MenuExtensions: string;
begin
  Result := '';
  for var Extension in ArchiveExtensions do
    if not MatchText(Extension, ['.exe', '.jar', '.apk', '.xpi', '.msi']) then
      Result := Result + Extension + ';';
end;

procedure WritePackageInfo(const AFileName: string);
begin
  TFile.WriteAllText(AFileName, Format('{"menu": "%s", "files": ["%s"]}',
    [MenuExtensions, string.Join('", "', AssociableExtensions)]));
end;

function IsAssociated(const AExtension: string): Boolean;
begin
  Result := TFileAssoc.IsRegistered(SpecOf(AExtension));
end;

procedure Associate(const AExtension: string; AOn: Boolean);
begin
  if IsPackaged or (AOn = IsAssociated(AExtension)) then
    Exit;
  if AOn then
    TFileAssoc.Register(SpecOf(AExtension))
  else
    TFileAssoc.Unregister(SpecOf(AExtension));
end;

{ an older version may have taken them: Windows is to ask again what opens them }
procedure ReleaseDropped;
begin
  for var Extension in DroppedExtensions do
    Associate(Extension, False);
end;

{ the keys Explorer looks in: one for each kind of archive, and files and folders }
{ the menu up to 0.3, which was only in the registry }
function OldMenuPlaces: TArray<string>;
begin
  Result := ['*\shell\' + MenuKey, 'Directory\shell\' + MenuKey];
  for var Extension in ArchiveExtensions do
    Result := Result + ['SystemFileAssociations\' + Extension + '\shell\' + MenuKey];
  for var Extension in DroppedExtensions do
    Result := Result + ['SystemFileAssociations\' + Extension + '\shell\' + MenuKey];
end;

function TextAt(const AKey, AName: string): string;
begin
  var Registry := TRegistry.Create(KEY_READ);
  try
    Registry.RootKey := HKEY_CURRENT_USER;
    Result := if Registry.OpenKeyReadOnly(ClassesRoot + AKey) then Registry.ReadString(AName) else '';
  finally
    Registry.Free;
  end;
end;

{ not beside the program: Explorer keeps it open, and an update could not take the program's folder away. Each content
  has a folder of its own }
function InstalledLibrary: string;
begin
  var Source := TPath.Combine(ExtractFilePath(ParamStr(0)), MenuLibrary);
  if not FileExists(Source) then
    raise EArchiveProblem.Create(Tr('파일이 없습니다: ') + Source);
  var Base := TPath.Combine(GetEnvironmentVariable('LOCALAPPDATA'), 'lumiZip\menu');
  var Folder := TPath.Combine(Base, Copy(THashSHA2.GetHashStringFromFile(Source), 1, 12));
  Result := TPath.Combine(Folder, MenuLibrary);
  if not FileExists(Result) then
  begin
    ForceDirectories(Folder);
    TFile.Copy(Source, Result);
  end;
end;

{ those that Explorer still has open stay until the next time }
procedure DeleteLibraries(const AExcept: string);
begin
  var Base := TPath.Combine(GetEnvironmentVariable('LOCALAPPDATA'), 'lumiZip\menu');
  if not DirectoryExists(Base) then
    Exit;
  for var Folder in TDirectory.GetDirectories(Base) do
    if not SameText(Folder, ExtractFileDir(AExcept)) and
      (System.SysUtils.DeleteFile(TPath.Combine(Folder, MenuLibrary)) or
      not FileExists(TPath.Combine(Folder, MenuLibrary))) then
      RemoveDir(Folder);
end;

function IsInExplorerMenu: Boolean;
begin
  if IsPackaged then
  begin
    var Registry := TRegistry.Create(KEY_READ);
    try
      Registry.RootKey := HKEY_CURRENT_USER;
      Exit(not Registry.OpenKeyReadOnly(PackageKey) or (Registry.ReadString(PackageMenuValue) <> '0'));
    finally
      Registry.Free;
    end;
  end;
  Result := SameText(TextAt('CLSID\' + MenuClass, 'Program'), ParamStr(0));
end;

function IsVerbHidden(const AHidden, ACode: string): Boolean;
begin
  Result := AHidden.Contains(';' + ACode + ';');
end;

function MenuOption(const AName: string): string;
begin
  var Registry := TRegistry.Create(KEY_READ);
  try
    Registry.RootKey := HKEY_CURRENT_USER;
    Result := if Registry.OpenKeyReadOnly(PackageKey) then Registry.ReadString(AName) else '';
  finally
    Registry.Free;
  end;
end;

{ which of StorePlaces are wanted: under "lumiZip" the library makes the one on folders }
function IsStoreWanted(APlace: Integer): Boolean;
begin
  Result := not IsVerbHidden(MenuOption(HiddenValue), StoreCode) and
    ((APlace > 0) or (MenuOption(CascadeValue) <> '1'));
end;

procedure SetMenuOptions(const ALanguage, AHidden: string; ACascade: Boolean);
begin
  if (MenuOption(LanguageValue) = ALanguage) and (MenuOption(HiddenValue) = AHidden) and
    ((MenuOption(CascadeValue) = '1') = ACascade) then
    Exit;
  var Registry := TRegistry.Create(KEY_ALL_ACCESS);
  try
    Registry.RootKey := HKEY_CURRENT_USER;
    if not Registry.OpenKey(PackageKey, True) then
      raise EArchiveProblem.Create(Tr('레지스트리에 쓸 수 없습니다: ') + PackageKey);
    var Names: TArray<string> := [LanguageValue, HiddenValue, CascadeValue];
    var Values: TArray<string> := [ALanguage, AHidden, if ACascade then '1' else ''];
    for var I := 0 to High(Values) do
      if Values[I] <> '' then
        Registry.WriteString(Names[I], Values[I])
      else if Registry.ValueExists(Names[I]) then
        Registry.DeleteValue(Names[I]);
  finally
    Registry.Free;
  end;
end;

procedure RenewExplorerMenu;
begin
  if IsPackaged then
    Exit;
  var Renew := if IsInExplorerMenu then
      not SameText(TextAt('CLSID\' + MenuClass + '\InprocServer32', ''), InstalledLibrary) or
        (TextAt('CLSID\' + MenuClass, 'Archives') <> MenuExtensions) or
        { it was written in another language, or with other entries }
        (TextAt(StorePlaces[0], 'MUIVerb') <> (if IsStoreWanted(0) then Tr(StoreCaption) else '')) or
        (TextAt(StorePlaces[1], 'MUIVerb') <> (if IsStoreWanted(1) then Tr(StoreCaption) else ''))
    else
      { the last one that was written }
      (TextAt(OldMenuPlaces[0], 'MUIVerb') <> '') and
        ContainsText(TextAt(StorePlaces[High(StorePlaces)] + '\command', ''), '"' + ParamStr(0) + '"');
  if Renew then
    SetExplorerMenu(True);
  ReleaseDropped;
end;

procedure SetExplorerMenu(AOn: Boolean);

  procedure WriteText(ARegistry: TRegistry; const AKey, AName, AValue: string);
  begin
    if not ARegistry.OpenKey(ClassesRoot + AKey, True) then
      raise EArchiveProblem.Create(Tr('레지스트리에 쓸 수 없습니다: ') + AKey);
    ARegistry.WriteString(AName, AValue);
    ARegistry.CloseKey;
  end;

begin
  if IsPackaged then
  begin
    var Own := TRegistry.Create(KEY_ALL_ACCESS);
    try
      Own.RootKey := HKEY_CURRENT_USER;
      if not Own.OpenKey(PackageKey, True) then
        raise EArchiveProblem.Create(Tr('레지스트리에 쓸 수 없습니다: ') + PackageKey);
      Own.WriteString(PackageMenuValue, if AOn then '1' else '0');
    finally
      Own.Free;
    end;
    Exit;
  end;
  var LibraryFile := if AOn then InstalledLibrary else '';
  var Registry := TRegistry.Create(KEY_ALL_ACCESS);
  try
    Registry.RootKey := HKEY_CURRENT_USER;
    { these keys are this program's own: nobody else's entries are in them }
    for var Place in OldMenuPlaces + [HandlerPlaces[0], HandlerPlaces[1], 'CLSID\' + MenuClass] do
      if Registry.KeyExists(ClassesRoot + Place) then
        Registry.DeleteKey(ClassesRoot + Place);
    if AOn then
    begin
      var ClassPlace := 'CLSID\' + MenuClass;
      WriteText(Registry, ClassPlace, '', 'lumiZip');
      WriteText(Registry, ClassPlace, 'Program', ParamStr(0));
      WriteText(Registry, ClassPlace, 'Archives', MenuExtensions);
      WriteText(Registry, ClassPlace + '\InprocServer32', '', LibraryFile);
      WriteText(Registry, ClassPlace + '\InprocServer32', 'ThreadingModel', 'Apartment');
      for var Place in HandlerPlaces do
        WriteText(Registry, Place, '', MenuClass);
    end;
    for var I := 0 to High(StorePlaces) do
    begin
      var Place := StorePlaces[I];
      if Registry.KeyExists(ClassesRoot + Place) then
        Registry.DeleteKey(ClassesRoot + Place);
      if not AOn or not IsStoreWanted(I) then
        Continue;
      WriteText(Registry, Place, 'MUIVerb', Tr(StoreCaption));
      WriteText(Registry, Place, 'Icon', '"' + ParamStr(0) + '",0');
      WriteText(Registry, Place + '\command', '', '"' + ParamStr(0) + '" s -gather "%V"');
    end;
  finally
    Registry.Free;
  end;
  DeleteLibraries(LibraryFile);
  SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, nil, nil);
end;

procedure RegisterProgram(const AParts: TArray<string>);
begin
  if MatchText('menu', AParts) then
    SetExplorerMenu(True);
  if MatchText('files', AParts) then
    for var Extension in AssociableExtensions do
      Associate(Extension, True);
end;

procedure UnregisterProgram;
begin
  if IsInExplorerMenu then
  begin
    SetExplorerMenu(False);
    { the settings of the program keep them }
    SetMenuOptions('', '', False);
  end;
  for var Extension in AssociableExtensions do
    Associate(Extension, False);
  ReleaseDropped;
end;

function GatherSelection(const ACommand: string; const APaths: TArray<string>): TArray<string>;
const
  QuietTime = 400;
begin
  { one name for each command: a mutex guards the list, another is held by the one that collects }
  var Name := 'lumiZip-' + ACommand.Replace('\', '').Replace(':', '').Replace(' ', '');
  var ListFile := TPath.Combine(TPath.GetTempPath, Name + '.lst');
  var Guard := TMutex.Create(nil, False, 'Local\' + Name);
  var Collector: THandle := 0;
  var First := False;
  try
    Guard.Acquire;
    try
      { who is first is found out and given up only by who has the guard: no path falls between two collectors }
      Collector := CreateMutex(nil, True, PChar('Local\' + Name + '-first'));
      First := GetLastError <> ERROR_ALREADY_EXISTS;
      if First then
        TFile.WriteAllText(ListFile, '')
      else
      begin
        CloseHandle(Collector);
        Collector := 0;
      end;
      TFile.AppendAllText(ListFile, string.Join(#10, APaths) + #10, TEncoding.UTF8);
    finally
      Guard.Release;
    end;
    Result := nil;
    if not First then
      Exit;

    var Size: Int64 := -1;
    while True do
    begin
      Guard.Acquire;
      try
        var Now_ := TFile.GetSize(ListFile);
        if Now_ = Size then
        begin
          Result := TFile.ReadAllText(ListFile, TEncoding.UTF8).Trim([#10, #13]).Split([#10]);
          TFile.Delete(ListFile);
          { those that start from here on collect anew }
          CloseHandle(Collector);
          Collector := 0;
          Exit;
        end;
        Size := Now_;
      finally
        Guard.Release;
      end;
      Sleep(QuietTime);
    end;
  finally
    if Collector <> 0 then
      CloseHandle(Collector);
    Guard.Free;
  end;
end;

{ the clipboard }

procedure CopyFilesToClipboard(const AFiles: TArray<string>);
var
  Head: TDropFiles;
begin
  var Names := string.Join(#0, AFiles) + #0#0;
  FillChar(Head, SizeOf(Head), 0);
  Head.pFiles := SizeOf(Head);
  Head.fWide := True;
  var Data: TBytes;
  SetLength(Data, SizeOf(Head) + Length(Names) * SizeOf(Char));
  Move(Head, Data[0], SizeOf(Head));
  Move(PChar(Names)^, Data[SizeOf(Head)], Length(Names) * SizeOf(Char));
  Clipboard.Clear;
  Clipboard.SetBytes(CF_HDROP, Data);
end;

function FilesOnClipboard: TArray<string>;
begin
  Result := nil;
  if not Clipboard.HasFormat(CF_HDROP) then
    Exit;
  var Data := Clipboard.GetBytes(CF_HDROP);
  if Length(Data) <= SizeOf(TDropFiles) then
    Exit;
  var Start := PDropFiles(@Data[0]).pFiles;
  var Text: string;
  SetString(Text, PChar(@Data[Start]), (Length(Data) - Integer(Start)) div SizeOf(Char));
  for var Name in Text.Split([#0]) do
  begin
    if Name = '' then
      Break;
    Result := Result + [Name];
  end;
end;

{ TScanSink }

function AmsiInitialize(AName: PChar; out AContext: Pointer): HRESULT; stdcall; external 'amsi.dll';
procedure AmsiUninitialize(AContext: Pointer); stdcall; external 'amsi.dll';
function AmsiScanBuffer(AContext, ABuffer: Pointer; ASize: Cardinal; AName: PChar; ASession: Pointer;
  out AResult: Integer): HRESULT; stdcall; external 'amsi.dll';

const
  AmsiDetected = 32768;
  ScanLimit = 64 * 1024 * 1024;

constructor TScanSink.Create;
begin
  inherited Create;
  FFound := TStringList.Create;
  if Failed(AmsiInitialize('lumiZip', FContext)) then
    raise EArchiveProblem.Create(Tr('Windows 의 악성코드 검사 기능(AMSI)을 쓸 수 없습니다.'));
end;

destructor TScanSink.Destroy;
begin
  if FContext <> nil then
    AmsiUninitialize(FContext);
  FFound.Free;
  inherited;
end;

function TScanSink.Open(AItem: TArchiveItem): TStream;
begin
  if AItem.Kind <> ikFile then
    Exit(nil);
  if AItem.Size > ScanLimit then
  begin
    AtomicIncrement(FSkipped);
    Exit(nil);
  end;
  Result := TMemoryStream.Create;
end;

procedure TScanSink.Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean);
begin
  try
    if not AComplete or (AStream.Size = 0) then
      Exit;
    var Verdict := 0;
    { without an answer the file is not known to be clean }
    if Failed(AmsiScanBuffer(FContext, TMemoryStream(AStream).Memory, AStream.Size, PChar(AItem.Path), nil,
      Verdict)) then
      AtomicIncrement(FSkipped)
    else if Verdict >= AmsiDetected then
    begin
      TMonitor.Enter(FFound);
      try
        FFound.Add(AItem.Path);
      finally
        TMonitor.Exit(FFound);
      end;
    end;
  finally
    AStream.Free;
  end;
end;

initialization

finalization
  GTypeNames.Free;

end.
