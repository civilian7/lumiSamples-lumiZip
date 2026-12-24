unit LumiZip.ItemRows;

{ The lines of the file list: what is in a folder of an archive, what its columns say, and in which order }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.Generics.Collections,
  LumiZip.Types;
{$ENDREGION}

const
  ColumnName = 0;
  ColumnSize = 1;
  ColumnPacked = 2;
  ColumnRatio = 3;
  ColumnType = 4;
  ColumnModified = 5;
  ColumnMethod = 6;
  ColumnEncryption = 7;
  ColumnCrc = 8;
  ColumnAttributes = 9;
  ColumnComment = 10;
  ColumnFolder = 11;
  ColumnNames: array[0..11] of string = ('이름', '크기', '압축 크기', '압축률', '종류', '수정한 날짜', '압축 방식',
    '암호 방식', 'CRC', '속성', '파일 설명', '폴더');
  ColumnWidths: array[0..11] of Integer = (236, 80, 80, 88, 104, 126, 90, 90, 80, 60, 140, 160);

type
  { a line of the list. A folder need not have an item of its own in the archive }
  TRow = class
    Path: string;
    Item: TArchiveItem;
    Folder: Boolean;
    function Name: string;
    { what the list shows in one of its columns }
    function ColumnText(AColumn: Integer): string;
    { folders come first, whatever the direction }
    function CompareTo(ARow: TRow; AColumn: Integer; ADown: Boolean): Integer;
  end;

{ how much smaller it got }
function RatioText(ASize, APackedSize: Int64): string;
{ the folder a path in an archive is in }
function ParentOf(const APath: string): string;
{ what is directly in AFolder ('': at the top). The rows are the caller's }
function RowsIn(AArchive: TArchive; const AFolder: string): TArray<TRow>;
{ from the whole archive, by a part of the name }
function RowsFound(AArchive: TArchive; const AText: string): TArray<TRow>;

implementation

{$REGION 'uses'}
uses
  System.StrUtils,
  System.Math,
  Winapi.Windows,
  LumiZip.Shell,
  LumiZip.FileViews;
{$ENDREGION}

function ParentOf(const APath: string): string;
begin
  Result := Copy(APath, 1, LastDelimiter('/', APath) - 1);
end;

function TRow.Name: string;
begin
  Result := Copy(Path, LastDelimiter('/', Path) + 1);
end;

function RatioText(ASize, APackedSize: Int64): string;
begin
  Result := if (ASize <= 0) or (APackedSize < 0) then ''
    else IntToStr(Max(0, Round(100 - APackedSize * 100 / ASize))) + '%';
end;

function AttributeText(AAttributes: Cardinal): string;
begin
  Result := '';
  if AAttributes and FILE_ATTRIBUTE_READONLY <> 0 then
    Result := Result + 'R';
  if AAttributes and FILE_ATTRIBUTE_HIDDEN <> 0 then
    Result := Result + 'H';
  if AAttributes and FILE_ATTRIBUTE_SYSTEM <> 0 then
    Result := Result + 'S';
  if AAttributes and FILE_ATTRIBUTE_ARCHIVE <> 0 then
    Result := Result + 'A';
end;

function TRow.ColumnText(AColumn: Integer): string;
begin
  Result := '';
  if AColumn = ColumnType then
    Exit(FileTypeName(Name, Folder));
  if Item = nil then
    Exit;
  case AColumn of
    ColumnPacked:
      if not Folder and (Item.PackedSize >= 0) then
        Result := SizeText(Item.PackedSize);
    ColumnSize:
      if not Folder and (Item.Size >= 0) then
        Result := SizeText(Item.Size);
    ColumnRatio: Result := RatioText(Item.Size, if Folder then -1 else Item.PackedSize);
    ColumnModified:
      if Item.Modified > 0 then
        Result := FormatDateTime('yyyy-mm-dd hh:nn', Item.Modified);
    ColumnMethod: Result := Item.Method;
    ColumnEncryption: Result := Item.Encryption;
    ColumnCrc:
      if Item.HasCrc and not Folder then
        Result := IntToHex(Item.Crc, 8);
    ColumnAttributes: Result := AttributeText(Item.Attributes);
    ColumnComment: Result := Item.Comment;
    ColumnFolder: Result := ParentOf(Item.Path);
  end;
end;

{ what a row is sorted by; -1 where the column shows nothing }
function ColumnValue(ARow: TRow; AColumn: Integer): Double;
begin
  Result := -1;
  var Item := ARow.Item;
  if Item = nil then
    Exit;
  if AColumn = ColumnModified then
    Exit(if Item.Modified > 0 then Double(Item.Modified) else -1);
  if ARow.Folder then
    Exit;
  case AColumn of
    ColumnPacked: Result := Item.PackedSize;
    ColumnSize: Result := Item.Size;
    ColumnRatio:
      if (Item.Size > 0) and (Item.PackedSize >= 0) then
        Result := Max(0, 100 - Item.PackedSize * 100 / Item.Size);
  end;
end;

function TRow.CompareTo(ARow: TRow; AColumn: Integer; ADown: Boolean): Integer;
begin
  if Folder <> ARow.Folder then
    Exit(if Folder then -1 else 1);
  Result := 0;
  case AColumn of
    ColumnPacked, ColumnSize, ColumnRatio, ColumnModified:
      Result := CompareValue(ColumnValue(Self, AColumn), ColumnValue(ARow, AColumn));
    ColumnName: ;
  else
    Result := CompareNames(ColumnText(AColumn), ARow.ColumnText(AColumn));
  end;
  { what is found comes from several folders }
  if Result = 0 then
    Result := CompareNames(Name, ARow.Name);
  if Result = 0 then
    Result := CompareNames(Path, ARow.Path);
  if ADown then
    Result := -Result;
end;

function NewRow(const APath: string; AItem: TArchiveItem; AFolder: Boolean): TRow;
begin
  Result := TRow.Create;
  Result.Path := APath;
  Result.Item := AItem;
  Result.Folder := AFolder;
end;

function RowsFound(AArchive: TArchive; const AText: string): TArray<TRow>;
begin
  var Rows := TList<TRow>.Create;
  try
    for var Item in AArchive.Items do
      if ContainsText(Item.Name, AText) then
        Rows.Add(NewRow(Item.Path, Item, Item.Kind = ikFolder));
    Result := Rows.ToArray;
  finally
    Rows.Free;
  end;
end;

function RowsIn(AArchive: TArchive; const AFolder: string): TArray<TRow>;
begin
  var Prefix := if AFolder = '' then '' else AFolder + '/';
  var Rows := TList<TRow>.Create;
  { nil: a folder that is only in the paths of others }
  var Folders := TDictionary<string, TArchiveItem>.Create;
  try
    for var Item in AArchive.Items do
    begin
      if (Prefix <> '') and not StartsStr(Prefix, Item.Path) then
        Continue;
      var Slash := Pos('/', Item.Path, Length(Prefix) + 1);
      if Slash > 0 then
        Folders.TryAdd(Copy(Item.Path, 1, Slash - 1), nil)
      else if Item.Kind = ikFolder then
        Folders.AddOrSetValue(Item.Path, Item)
      else
        Rows.Add(NewRow(Item.Path, Item, False));
    end;
    for var Folder in Folders do
      Rows.Add(NewRow(Folder.Key, Folder.Value, True));
    Result := Rows.ToArray;
  finally
    Folders.Free;
    Rows.Free;
  end;
end;

end.
