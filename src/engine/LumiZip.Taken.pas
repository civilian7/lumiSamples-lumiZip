unit LumiZip.Taken;

{ What was already taken out of an archive that is extracted while its own space is given back (LumiZip.Reclaim). The
  list lies in a stream of the archive's own file, so it goes where the archive goes and is gone with it. An item is in
  the list, on the disk and not only on its way there, before the first byte of it is erased. A disk or a program that
  loses the stream leaves an archive that is only damaged: nothing is ever thought to be taken out that is not listed. }

interface

{$REGION 'uses'}
uses
  System.SysUtils;
{$ENDREGION}

type
  TTakenItem = record
    { of the item in the archive's directory; its offset and CRC say that it is still the same archive }
    Position: Integer;
    Offset: Int64;
    Crc: Cardinal;
    { where it is now }
    FileName: string;
  end;

{ nil: nothing was taken out }
function ReadTaken(const AArchive: string): TArray<TTakenItem>;
{ returns when they are on the disk, raises when they are not }
procedure AppendTaken(const AArchive: string; const AItems: TArray<TTakenItem>);

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  LumiZip.Types,
  System.Classes,
  System.SafePaths,
  Winapi.Windows;
{$ENDREGION}

const
  StreamName = ':lumizip.taken';
  Heading = 'lumiZip taken 1'#10;

function OpenList(const AArchive: string; AAccess, ADisposition: DWORD): THandle;
begin
  Result := CreateFile(PChar(LongPath(AArchive) + StreamName), AAccess, FILE_SHARE_READ, nil, ADisposition,
    FILE_ATTRIBUTE_NORMAL, 0);
end;

{ up to the last line that was written whole }
function ReadLines(AFile: TStream): TBytes;
begin
  SetLength(Result, AFile.Size);
  if Result <> nil then
    AFile.ReadBuffer(Result[0], Length(Result));
  var Size := Length(Result);
  while (Size > 0) and (Result[Size - 1] <> 10) do
    Dec(Size);
  SetLength(Result, Size);
end;

function ReadTaken(const AArchive: string): TArray<TTakenItem>;
begin
  Result := nil;
  var Handle := OpenList(AArchive, GENERIC_READ, OPEN_EXISTING);
  if Handle = INVALID_HANDLE_VALUE then
    Exit;
  var Text := '';
  var List := THandleStream.Create(Handle);
  try
    Text := TEncoding.UTF8.GetString(ReadLines(List));
  finally
    List.Free;
    CloseHandle(Handle);
  end;
  if not Text.StartsWith(Heading) then
    Exit;
  for var Line in Text.Substring(Length(Heading)).Split([#10]) do
  begin
    var Parts := Line.Split([#9]);
    var Item: TTakenItem;
    var Crc: Int64;
    if (Length(Parts) <> 4) or not TryStrToInt(Parts[0], Item.Position) or not TryStrToInt64(Parts[1], Item.Offset) or
      not TryStrToInt64(Parts[2], Crc) then
      Continue;
    Item.Crc := Cardinal(Crc);
    Item.FileName := Parts[3];
    Result := Result + [Item];
  end;
end;

procedure AppendTaken(const AArchive: string; const AItems: TArray<TTakenItem>);
begin
  var Handle := OpenList(AArchive, GENERIC_READ or GENERIC_WRITE, OPEN_ALWAYS);
  if Handle = INVALID_HANDLE_VALUE then
    RaiseLastOSError;
  try
    var List := THandleStream.Create(Handle);
    var Builder := TStringBuilder.Create;
    try
      var Before := ReadLines(List);
      if Before = nil then
        Builder.Append(Heading);
      for var Item in AItems do
        Builder.Append(Item.Position).Append(#9).Append(Item.Offset).Append(#9).Append(Int64(Item.Crc)).Append(#9)
          .Append(Item.FileName).Append(#10);
      List.Size := Length(Before);
      List.Position := Length(Before);
      var Data := TEncoding.UTF8.GetBytes(Builder.ToString);
      List.WriteBuffer(Data[0], Length(Data));
    finally
      Builder.Free;
      List.Free;
    end;
    if not FlushFileBuffers(Handle) then
      RaiseLastOSError;
  finally
    CloseHandle(Handle);
  end;
end;

end.
