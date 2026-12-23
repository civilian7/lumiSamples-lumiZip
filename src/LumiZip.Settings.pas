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
    { 0 ask, 1 skip, 2 overwrite, 3 rename }
    property ConflictAction: Integer = 0;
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
{ for files that are opened from an archive; gone when the program ends }
function WorkFolder: string;

implementation

{$REGION 'uses'}
uses
  System.IOUtils,
  System.NetEncoding,
  System.Crypt,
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

function WorkFolder: string;
begin
  if GWorkFolder = '' then
  begin
    var Base := if DirectoryExists(Settings.TempFolder) then Settings.TempFolder else TPath.GetTempPath;
    GWorkFolder := TPath.Combine(Base, 'lumiZip-' + TGUID.NewGuid.ToString.Trim(['{', '}']));
    ForceDirectories(GWorkFolder);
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
      TDirectory.Delete(GWorkFolder, True);
    except
      { a file in it is still open in its program }
    end;
  GSettings.Free;

end.
