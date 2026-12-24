unit LumiZip.Msi;

{ Windows Installer packages (.msi, .msm), read by Windows' own msi.dll: a database says how the files are called and in
  which folder they go; the files are in cabinets, inside the package or beside it, under other names. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Generics.Collections,
  LumiZip.Types;
{$ENDREGION}

type
  TMsiArchive = class(TArchive)
  private
    { of a file with these numbers in the package; '#name': inside }
    FCabinets: TArray<string>;
    function ReadFolders(ADatabase: Cardinal): TDictionary<string, string>;
    procedure ReadItems(ADatabase: Cardinal; AState: TJobState);
  protected
    function GetFormatName: string; override;
  public
    constructor Create(const AFileName: string; AState: TJobState);
    procedure Extract(const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState); override;
    { Word documents begin the same }
    class function Recognize(const AFileName: string): Boolean; static;
  end;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.Classes,
  System.IOUtils,
  LumiZip.Blocks,
  LumiZip.Cab;
{$ENDREGION}

const
  msi = 'msi.dll';
  NoMore = 259;
  NoTable = 1615;

function MsiOpenDatabase(AFileName: PChar; AMode: PChar; out AHandle: Cardinal): Cardinal; stdcall;
  external msi name 'MsiOpenDatabaseW';
function MsiDatabaseOpenView(ADatabase: Cardinal; AQuery: PChar; out AView: Cardinal): Cardinal; stdcall;
  external msi name 'MsiDatabaseOpenViewW';
function MsiViewExecute(AView, ARecord: Cardinal): Cardinal; stdcall; external msi;
function MsiViewFetch(AView: Cardinal; out ARecord: Cardinal): Cardinal; stdcall; external msi;
function MsiRecordGetString(ARecord, AField: Cardinal; ABuffer: PChar; var ASize: Cardinal): Cardinal; stdcall;
  external msi name 'MsiRecordGetStringW';
function MsiRecordGetInteger(ARecord, AField: Cardinal): Integer; stdcall; external msi;
function MsiRecordReadStream(ARecord, AField: Cardinal; ABuffer: PByte; var ASize: Cardinal): Cardinal; stdcall;
  external msi;
function MsiCloseHandle(AHandle: Cardinal): Cardinal; stdcall; external msi;

type
  TMsiItem = class(TArchiveItem)
  public
    { its name in the cabinet }
    Key: string;
    { in FCabinets, -1: in none }
    Cabinet: Integer;
  end;

function TextOf(ARecord, AField: Cardinal): string;
begin
  var Size: Cardinal := 0;
  var Nothing: Char := #0;
  MsiRecordGetString(ARecord, AField, @Nothing, Size);
  Inc(Size);
  var Buffer: TArray<Char>;
  SetLength(Buffer, Size);
  if MsiRecordGetString(ARecord, AField, @Buffer[0], Size) <> 0 then
    Exit('');
  SetString(Result, PChar(@Buffer[0]), Size);
end;

{ a table that is not there has no rows }
procedure ForEachRow(ADatabase: Cardinal; const AQuery: string; const AProc: TProc<Cardinal>);
begin
  var View: Cardinal;
  var Status := MsiDatabaseOpenView(ADatabase, PChar(AQuery), View);
  if Status = NoTable then
    Exit;
  if Status <> 0 then
    raise ImageDamaged;
  try
    if MsiViewExecute(View, 0) <> 0 then
      raise ImageDamaged;
    while True do
    begin
      var Row: Cardinal;
      Status := MsiViewFetch(View, Row);
      if Status = NoMore then
        Break;
      if Status <> 0 then
        raise ImageDamaged;
      try
        AProc(Row);
      finally
        MsiCloseHandle(Row);
      end;
    end;
  finally
    MsiCloseHandle(View);
  end;
end;

{ 'short|long' }
function LongNameOf(const AName: string): string;
begin
  Result := Copy(AName, AName.IndexOf('|') + 2, MaxInt);
end;

{ the thread that opens it closes it }
function OpenPackage(const AFileName: string): Cardinal;
begin
  if MsiOpenDatabase(PChar(AFileName), nil, Result) <> 0 then
    raise ImageDamaged;
end;

class function TMsiArchive.Recognize(const AFileName: string): Boolean;
begin
  var Database: Cardinal;
  Result := MsiOpenDatabase(PChar(AFileName), nil, Database) = 0;
  if Result then
    MsiCloseHandle(Database);
end;

constructor TMsiArchive.Create(const AFileName: string; AState: TJobState);
begin
  inherited Create(AFileName);
  var Database := OpenPackage(AFileName);
  try
    ReadItems(Database, AState);
  finally
    MsiCloseHandle(Database);
  end;
end;

function TMsiArchive.GetFormatName: string;
begin
  Result := 'MSI';
end;

{ the path of each folder, '' or with a / behind it }
function TMsiArchive.ReadFolders(ADatabase: Cardinal): TDictionary<string, string>;
begin
  var Parents := TDictionary<string, string>.Create;
  var Names := TDictionary<string, string>.Create;
  var Paths := TDictionary<string, string>.Create;
  try
    ForEachRow(ADatabase, 'SELECT `Directory`, `Directory_Parent`, `DefaultDir` FROM `Directory`',
      procedure(ARow: Cardinal)
      begin
        var Id := TextOf(ARow, 1);
        var Parent := TextOf(ARow, 2);
        { 'where it goes:where it comes from' }
        var Name := TextOf(ARow, 3);
        if Name.Contains(':') then
          Name := Copy(Name, 1, Name.IndexOf(':'));
        Name := LongNameOf(Name);
        if (Parent = '') or (Parent = Id) then
        begin
          Parent := '';
          Name := '';
        end;
        Parents.AddOrSetValue(Id, Parent);
        Names.AddOrSetValue(Id, Name);
      end);
    for var Id in Parents.Keys do
      if Names[Id] = '.' then
      begin
        { the same folder as above; at the top ProgramFiles64Folder and the like, whose names only Windows knows }
        var Above: string;
        var AtTop := Parents.TryGetValue(Parents[Id], Above) and (Above = '');
        Names[Id] := if AtTop and Id.EndsWith('Folder') then Copy(Id, 1, Length(Id) - 6) else '';
      end;
    for var Id in Parents.Keys do
    begin
      var Path := '';
      var Way := Id;
      var Steps := 0;
      while (Way <> '') and (Steps < 100) do
      begin
        var Name: string;
        if not Names.TryGetValue(Way, Name) then
          Break;
        if Name <> '' then
          Path := PlainName(Name) + '/' + Path;
        Way := Parents[Way];
        Inc(Steps);
      end;
      Paths.Add(Id, Path);
    end;
    Result := Paths;
    Paths := nil;
  finally
    Paths.Free;
    Names.Free;
    Parents.Free;
  end;
end;

procedure TMsiArchive.ReadItems(ADatabase: Cardinal; AState: TJobState);
begin
  var Lasts: TArray<Integer> := nil;
  ForEachRow(ADatabase, 'SELECT `LastSequence`, `Cabinet` FROM `Media` ORDER BY `LastSequence`',
    procedure(ARow: Cardinal)
    begin
      Lasts := Lasts + [MsiRecordGetInteger(ARow, 1)];
      FCabinets := FCabinets + [TextOf(ARow, 2)];
    end);
  { a merge module has no such table }
  if FCabinets = nil then
  begin
    Lasts := [MaxInt];
    FCabinets := ['#MergeModule.CABinet'];
  end;

  var Folders := ReadFolders(ADatabase);
  var Places := TDictionary<string, string>.Create;
  var Known := TDictionary<string, Boolean>.Create;
  try
    ForEachRow(ADatabase, 'SELECT `Component`, `Directory_` FROM `Component`',
      procedure(ARow: Cardinal)
      begin
        var Path: string;
        if Folders.TryGetValue(TextOf(ARow, 2), Path) then
          Places.AddOrSetValue(TextOf(ARow, 1), Path);
      end);
    ForEachRow(ADatabase, 'SELECT `File`, `Component_`, `FileName`, `FileSize`, `Attributes`, `Sequence` FROM `File`',
      procedure(ARow: Cardinal)
      begin
        AState.Check;
        var Item := TMsiItem.Create;
        Item.Kind := ikFile;
        Item.Key := TextOf(ARow, 1);
        Item.Size := Max(MsiRecordGetInteger(ARow, 4), 0);
        Item.PackedSize := -1;
        { read-only, hidden, system }
        Item.Attributes := Max(MsiRecordGetInteger(ARow, 5), 0) and 7;
        Item.Cabinet := -1;
        var Number := MsiRecordGetInteger(ARow, 6);
        for var I := 0 to High(Lasts) do
          if Number <= Lasts[I] then
          begin
            if FCabinets[I] <> '' then
              Item.Cabinet := I;
            Break;
          end;
        var Path := '';
        Places.TryGetValue(TextOf(ARow, 2), Path);
        Path := Path + PlainName(LongNameOf(TextOf(ARow, 3)));
        { one of several that are installed under a condition: for another processor, or another language }
        if not Known.TryAdd(Path.ToLower, True) then
        begin
          var Folder := Copy(Path, 1, Path.LastIndexOf('/') + 1);
          Path := Folder + PlainName(Item.Key) + ' ' + Copy(Path, Length(Folder) + 1);
          Known.TryAdd(Path.ToLower, True);
        end;
        Item.Position := FItems.Count;
        Item.SetPath(Path);
        FItems.Add(Item);
      end);
  finally
    Known.Free;
    Places.Free;
    Folders.Free;
  end;
end;

procedure SaveStream(ADatabase: Cardinal; const AName, AFileName: string; AState: TJobState);
begin
  var Found := False;
  ForEachRow(ADatabase, 'SELECT `Data` FROM `_Streams` WHERE `Name` = ''' + AName.Replace('''', '') + '''',
    procedure(ARow: Cardinal)
    begin
      Found := True;
      var Target := TFileStream.Create(AFileName, fmCreate);
      try
        var Buffer: TBytes;
        SetLength(Buffer, 1 shl 18);
        while True do
        begin
          AState.Check;
          var Count := Cardinal(Length(Buffer));
          if MsiRecordReadStream(ARow, 1, @Buffer[0], Count) <> 0 then
            raise ImageDamaged;
          if Count = 0 then
            Break;
          Target.WriteBuffer(Buffer[0], Count);
        end;
      finally
        Target.Free;
      end;
    end);
  if not Found then
    raise EArchiveProblem.Create(Tr('내용이 이 파일에 없습니다.'));
end;

procedure TMsiArchive.Extract(const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState);

  procedure TakeFrom(ACabinet: Integer; const AWanted: TArchiveItems);
  begin
    var Names: TArray<string>;
    SetLength(Names, Length(AWanted));
    for var I := 0 to High(AWanted) do
      Names[I] := TMsiItem(AWanted[I]).Key;
    if ACabinet < 0 then
      raise EArchiveProblem.Create(Tr('내용이 이 파일에 없습니다.'));
    var Name := FCabinets[ACabinet];
    if not Name.StartsWith('#') then
    begin
      var Beside := ExtractFilePath(FFileName) + Name;
      { only a name: the package is not to lead anywhere else }
      if (ExtractFileName(Name) <> Name) or not FileExists(Beside) then
        raise EArchiveProblem.Create(Tr('함께 있어야 할 파일이 없습니다: ') + Name);
      TCabArchive.ExtractNamed(Beside, Names, AWanted, ASink, AState);
      Exit;
    end;
    var Folder := TPath.Combine(TPath.GetTempPath, 'lumiZip-msi-' + TGUID.NewGuid.ToString.Trim(['{', '}']));
    TDirectory.CreateDirectory(Folder);
    try
      var Cabinet := TPath.Combine(Folder, 'files.cab');
      var Database := OpenPackage(FFileName);
      try
        SaveStream(Database, Copy(Name, 2), Cabinet, AState);
      finally
        MsiCloseHandle(Database);
      end;
      TCabArchive.ExtractNamed(Cabinet, Names, AWanted, ASink, AState);
    finally
      TDirectory.Delete(Folder, True);
    end;
  end;

begin
  var Wanted := if AItems = nil then FItems.ToArray else AItems;
  var Total: Int64 := 0;
  for var Item in Wanted do
    Inc(Total, Item.Size);
  AState.Start(Total, Length(Wanted));
  for var Cabinet := -1 to High(FCabinets) do
  begin
    var Here := TList<TArchiveItem>.Create;
    try
      for var Item in Wanted do
        if TMsiItem(Item).Cabinet = Cabinet then
          Here.Add(Item);
      if Here.Count = 0 then
        Continue;
      try
        TakeFrom(Cabinet, Here.ToArray);
      except
        on EJobCancelled do
          raise;
        on Problem: Exception do
          AState.AddProblem((if Here.Count = 1 then Here[0].Path else
            Tr('파일 %s개', [Here.Count.ToString])) + ': ' + Problem.Message);
      end;
    finally
      Here.Free;
    end;
  end;
end;

end.
