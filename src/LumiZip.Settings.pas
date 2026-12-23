unit LumiZip.Settings;

{ What the user chose, kept by Application.LoadSettings in %APPDATA%\Lumi\lumiZip\settings.json. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.Settings;
{$ENDREGION}

type
  TPasswordEntry = record
    Caption: string;
    Password: string;
  end;

  TPasswordEntries = TArray<TPasswordEntry>;

  [Persistent('settings', 1)]
  TZipSettings = class(TPersistent)
  private
    function GetRecent: TArray<string>;
    function GetPasswordList: TPasswordEntries;
    procedure SetPasswordList(const AValue: TPasswordEntries);
  public
    procedure AddRecent(const AFileName: string);
    procedure RemoveRecent(const AFileName: string);
    { '' when the folder has none }
    function StoredArchive(const AFolder: string): string;
    procedure SetStoredArchive(const AFolder, AArchive: string);
    property Recent: TArray<string> read GetRecent;
    { stored encrypted for this Windows account (DPAPI) }
    property PasswordList: TPasswordEntries read GetPasswordList write SetPasswordList;
  published
    property RecentFiles: string;
    property KeepRecent: Boolean = True;
    property Passwords: string;

    { the main window }
    { of the start page, a TStartStyle }
    property StartStyle: Integer = 1;
    { behind its place for files, a TStartPicture; and where the user's own came from: LogoFile is a copy of it }
    property StartPicture: Integer = 0;
    property StartPictureFile: string;
    property ColorScheme: Integer = 0;
    property CheckUpdates: Boolean = True;
    property AlwaysOnTop: Boolean;
    property FullPathInTitle: Boolean;
    property ShowTree: Boolean = True;
    property ShowDetails: Boolean = True;
    property DetailsWidth: Integer = 300;
    property ShowStatusBar: Boolean = True;
    property ViewStyle: Integer = 3;
    property TreeWidth: Integer = 200;
    { '1' shown, '0' not, by position in MainForm's tables }
    property Columns: string = '110111000000';

    { extracting }
    property ExtractFolder: string;
    property ExtractToOwnFolder: Boolean = True;
    property ExtractDeleteArchive: Boolean;
    property ExtractOpenFolder: Boolean = True;
    property ExtractCloseProgram: Boolean;
    { 0 ask, 1 skip, 2 overwrite, 3 rename, 4 overwrite older ones }
    property ConflictAction: Integer = 0;
    property SkipSameFiles: Boolean = True;
    { names from macOS: NFD to NFC }
    property ComposeNames: Boolean = True;

    { compressing }
    property Format: Integer = 0;
    property Level: Integer = 5;
    property TestAfter: Boolean;
    property DeleteSources: Boolean;
    { masks with ';' between them, as CollectSources takes them }
    property Excludes: string = '.DS_Store;Thumbs.db';
    property SkipLinks: Boolean = True;
    property UseGitIgnore: Boolean = False;
    property ShowAdvanced: Boolean;
    property StoreCompressed: Boolean = True;
    property Utf8Names: Boolean = True;
    property Threads: Integer = 0;

    { storing folders: where to, '' beside the folder; and which archive there belongs to which folder }
    property StoreFolder: string;
    property StoredFolders: string;

    { security and the rest }
    property CopyZone: Boolean = True;
    property ScanBeforeExtract: Boolean;
    property UseRecycleBin: Boolean = True;
    property TempFolder: string;
  end;

function Settings: TZipSettings;
procedure SaveSettings;
const
  LogoFilter = '그림 파일|*.png;*.jpg;*.jpeg;*.bmp;*.gif|모든 파일|*.*';
  LogoUnreadable = '그림을 읽을 수 없습니다. PNG, JPG, BMP, GIF 파일을 고르세요.'#13#10;

{ the user's own picture for the start page }
function LogoFile: string;
{ makes LogoFile of a picture. False: it cannot be read, or not be kept }
function KeepLogo(const APicture: string): Boolean;
{ for files that are opened from an archive; gone when the program ends }
function WorkFolder: string;
{ AFile of it is open in another program: the folder stays when this program ends, and is deleted by a later start only
  when the file is as it is now }
procedure NoteOpened(const AFile: string);

implementation

{$REGION 'uses'}
uses
  Winapi.Windows,
  System.IOUtils,
  System.NetEncoding,
  System.Crypt,
  System.AppInfo,
  Vcl.Graphics,
  Vcl.Wic,
  Vcl.Forms;
{$ENDREGION}

const
  { neither can be in a file's name }
  FileSeparator = '|';
  FieldSeparator = #9;
  RecentMax = 15;

var
  GSettings: TZipSettings;
  GWorkFolder: string;
  { files with their times }
  GOpened: TStringList;

function Settings: TZipSettings;
begin
  if GSettings = nil then
  begin
    GSettings := TZipSettings.Create;
    Application.LoadSettings(GSettings);
  end;
  Result := GSettings;
end;

procedure SaveSettings;
begin
  Application.SaveSettings(Settings);
end;

function LogoFile: string;
begin
  Result := TPath.Combine(TAppInfo.Paths.Config, 'start-logo.png');
end;

function KeepLogo(const APicture: string): Boolean;
const
  { a photo would be read for every start }
  MaxWidth = 1200;
  MaxHeight = 800;
begin
  Result := False;
  var Picture := TWic.LoadThumbnail(APicture, MaxWidth, MaxHeight);
  if Picture = nil then
    Exit;
  try
    { the old one stays until the new one is whole }
    var Made := LogoFile + '.tmp';
    try
      ForceDirectories(ExtractFileDir(Made));
      Result := TWic.SaveToFile(Picture, Made) and
        MoveFileEx(PChar(Made), PChar(LogoFile), MOVEFILE_REPLACE_EXISTING);
    finally
      if FileExists(Made) then
        System.SysUtils.DeleteFile(Made);
    end;
  finally
    Picture.Free;
  end;
end;

const
  OpenedList = 'opened.txt';

function AgeText(const AFile: string): string;
begin
  var Age: TDateTime;
  Result := if FileAge(AFile, Age) then FormatDateTime('yyyymmddhhnnsszzz', Age) else '';
end;

procedure NoteOpened(const AFile: string);
begin
  if GOpened = nil then
    GOpened := TStringList.Create;
  for var I := GOpened.Count - 1 downto 0 do
    if GOpened[I].StartsWith(AFile + FileSeparator, True) then
      GOpened.Delete(I);
  GOpened.Add(AFile + FileSeparator + AgeText(AFile));
end;

{ folders that were left for files that were open; one with a changed file is the only place that has the change }
procedure DeleteOldFolders(const ABase: string);
begin
  for var Folder in TDirectory.GetDirectories(ABase, 'lumiZip-*') do
    try
      var List := TPath.Combine(Folder, OpenedList);
      var Made: TDateTime;
      if not FileAge(List, Made) or (Now - Made < 1) then
        Continue;
      var Changed := False;
      for var Line in TFile.ReadAllText(List, TEncoding.UTF8).Replace(#13, '').Split([#10]) do
      begin
        var Parts := Line.Split([FileSeparator]);
        Changed := Changed or (Length(Parts) = 2) and FileExists(Parts[0]) and (AgeText(Parts[0]) <> Parts[1]);
      end;
      if not Changed then
        TDirectory.Delete(Folder, True);
    except
      { of another user, or still in use }
      on Exception do ;
    end;
end;

procedure DeleteWorkFolder;
begin
  if GOpened = nil then
  begin
    TDirectory.Delete(GWorkFolder, True);
    Exit;
  end;
  GOpened.SaveToFile(TPath.Combine(GWorkFolder, OpenedList), TEncoding.UTF8);
  for var Folder in TDirectory.GetDirectories(GWorkFolder) do
  begin
    var Needed := False;
    for var Line in GOpened do
      Needed := Needed or Line.StartsWith(Folder + '\', True);
    if not Needed then
      TDirectory.Delete(Folder, True);
  end;
end;

function WorkFolder: string;
begin
  if GWorkFolder = '' then
  begin
    var Base := if DirectoryExists(Settings.TempFolder) then Settings.TempFolder else TPath.GetTempPath;
    GWorkFolder := TPath.Combine(Base, 'lumiZip-' + TGUID.NewGuid.ToString.Trim(['{', '}']));
    ForceDirectories(GWorkFolder);
    DeleteOldFolders(Base);
  end;
  Result := GWorkFolder;
end;

function TZipSettings.GetRecent: TArray<string>;
begin
  Result := if RecentFiles = '' then nil else RecentFiles.Split([FileSeparator]);
end;

procedure TZipSettings.AddRecent(const AFileName: string);
begin
  if not KeepRecent then
    Exit;
  var Names := AFileName;
  var Count := 1;
  for var Name in Recent do
    if (Count < RecentMax) and not SameText(Name, AFileName) then
    begin
      Names := Names + FileSeparator + Name;
      Inc(Count);
    end;
  RecentFiles := Names;
end;

procedure TZipSettings.RemoveRecent(const AFileName: string);
begin
  var Names := '';
  for var Name in Recent do
    if not SameText(Name, AFileName) then
      Names := if Names = '' then Name else Names + FileSeparator + Name;
  RecentFiles := Names;
end;

function TZipSettings.GetPasswordList: TPasswordEntries;
begin
  Result := nil;
  if Passwords = '' then
    Exit;
  try
    var Text := TEncoding.UTF8.GetString(TCrypt.UnprotectData(TNetEncoding.Base64.DecodeStringToBytes(Passwords)));
    for var Line in Text.Split([#10]) do
    begin
      var Fields := Line.Split([FieldSeparator]);
      if Length(Fields) = 2 then
      begin
        var Entry: TPasswordEntry;
        Entry.Caption := Fields[0];
        Entry.Password := Fields[1];
        Result := Result + [Entry];
      end;
    end;
  except
    { settings copied from another account: its passwords cannot be read here }
    Result := nil;
  end;
end;

function TZipSettings.StoredArchive(const AFolder: string): string;
begin
  for var Line in StoredFolders.Split([#10]) do
  begin
    var Parts := Line.Split([FileSeparator]);
    if (Length(Parts) = 2) and SameText(Parts[0], AFolder) then
      Exit(Parts[1]);
  end;
  Result := '';
end;

procedure TZipSettings.SetStoredArchive(const AFolder, AArchive: string);
begin
  if SameText(StoredArchive(AFolder), AArchive) then
    Exit;
  var Lines := '';
  for var Line in StoredFolders.Split([#10]) do
    if (Line <> '') and not Line.StartsWith(AFolder + FileSeparator, True) then
      Lines := Lines + Line + #10;
  StoredFolders := Lines + AFolder + FileSeparator + AArchive;
end;

procedure TZipSettings.SetPasswordList(const AValue: TPasswordEntries);
begin
  var Text := '';
  for var Entry in AValue do
    Text := Text + Entry.Caption + FieldSeparator + Entry.Password + #10;
  Passwords := if Text = '' then ''
    else TNetEncoding.Base64.EncodeBytesToString(TCrypt.ProtectData(TEncoding.UTF8.GetBytes(Text)))
      .Replace(#13, '').Replace(#10, '');
end;

initialization

finalization
  if GWorkFolder <> '' then
    try
      DeleteWorkFolder;
    except
      { a file in it is still open in its program }
    end;
  GOpened.Free;
  GSettings.Free;

end.
