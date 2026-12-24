unit LumiZip.SevenZipHeader;

{ What the header of a .7z is made of, for those who write one (LumiZip.SevenZip) and those who read one
  (LumiZip.Locked7z, LumiZip.SevenZipEdit) }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  LumiZip.LockedParts;
{$ENDREGION}

const
  { what the header is made of (7zFormat.txt of the LZMA SDK) }
  IdEnd = $00;
  IdHeader = $01;
  IdArchiveProperties = $02;
  IdMainStreamsInfo = $04;
  IdFilesInfo = $05;
  IdPackInfo = $06;
  IdUnpackInfo = $07;
  IdSubStreamsInfo = $08;
  IdSize = $09;
  IdCrc = $0A;
  IdFolder = $0B;
  IdCodersUnpackSize = $0C;
  IdUnpackStreamCount = $0D;
  IdEmptyStream = $0E;
  IdEmptyFile = $0F;
  IdAnti = $10;
  IdNames = $11;
  IdCreated = $12;
  IdAccessed = $13;
  IdModified = $14;
  IdAttributes = $15;
  IdEncodedHeader = $17;

type
  THeaderStream = class(TMemoryStream)
  public
    procedure AddByte(AValue: Byte);
    procedure AddNumber(AValue: Int64);
    { one bit for each, the highest first }
    procedure AddBits(const ABits: TArray<Boolean>);
    procedure AddCrc(AValue: Cardinal);
  end;

  TCoder = record
    Id: TBytes;
    InputCount, OutputCount: Integer;
    HasProperties: Boolean;
    Properties: TBytes;
  end;

  TBind = record
    Input, Output: Integer;
  end;

  { a chain of coders for one packed piece of data }
  TPackedFolder = record
    Coders: TArray<TCoder>;
    Binds: TArray<TBind>;
    { the inputs that are read from the file }
    Inputs: TArray<Integer>;
    Sizes: TArray<Int64>;
    HasCrc: Boolean;
    Crc: Cardinal;
    { nil: not encrypted }
    Run: TLockedRun;
    procedure Read(var AReader: TByteReader);
    procedure Write(AHeader: THeaderStream);
    function IndexOf(const AId: array of Byte): Integer;
    { the size of what comes out in the end }
    function Size: Int64;
  end;

implementation

{$REGION 'uses'}
uses
  System.Math;
{$ENDREGION}

{ THeaderStream }

procedure THeaderStream.AddByte(AValue: Byte);
begin
  WriteBuffer(AValue, 1);
end;

{ the high bits of the first byte tell how many bytes follow, its low bits are the highest of the number }
procedure THeaderStream.AddNumber(AValue: Int64);
begin
  var First := 0;
  var Mask := $80;
  var Following := 0;
  while (Following < 8) and (AValue shr (7 * (Following + 1)) <> 0) do
  begin
    First := First or Mask;
    Mask := Mask shr 1;
    Inc(Following);
  end;
  if Following < 8 then
    First := First or Integer(AValue shr (8 * Following));
  AddByte(First);
  if Following > 0 then
    WriteBuffer(AValue, Following);
end;

procedure THeaderStream.AddBits(const ABits: TArray<Boolean>);
begin
  var Data: TBytes := nil;
  SetLength(Data, (Length(ABits) + 7) div 8);
  for var I := 0 to High(ABits) do
    if ABits[I] then
      Data[I div 8] := Data[I div 8] or ($80 shr (I mod 8));
  if Data <> nil then
    WriteBuffer(Data[0], Length(Data));
end;

procedure THeaderStream.AddCrc(AValue: Cardinal);
begin
  WriteBuffer(AValue, SizeOf(AValue));
end;

{ TPackedFolder }

procedure TPackedFolder.Read(var AReader: TByteReader);
const
  MostCoders = 32;
begin
  Self := Default(TPackedFolder);
  var CoderCount := AReader.Count;
  if (CoderCount = 0) or (CoderCount > MostCoders) then
    Damaged;
  SetLength(Coders, CoderCount);
  var InputCount := 0;
  var OutputCount := 0;
  for var I := 0 to CoderCount - 1 do
  begin
    var Flags := AReader.Next;
    if Flags and $C0 <> 0 then
      Damaged;
    Coders[I].Id := AReader.Take(Flags and $F);
    Coders[I].InputCount := 1;
    Coders[I].OutputCount := 1;
    if Flags and $10 <> 0 then
    begin
      Coders[I].InputCount := AReader.Count;
      Coders[I].OutputCount := AReader.Count;
    end;
    Coders[I].HasProperties := Flags and $20 <> 0;
    if Coders[I].HasProperties then
      Coders[I].Properties := AReader.Take(AReader.Count);
    if not InRange(Coders[I].InputCount, 1, MostCoders) or not InRange(Coders[I].OutputCount, 1, MostCoders) then
      Damaged;
    Inc(InputCount, Coders[I].InputCount);
    Inc(OutputCount, Coders[I].OutputCount);
  end;
  if (OutputCount = 0) or (InputCount < OutputCount) then
    Damaged;

  SetLength(Binds, OutputCount - 1);
  for var I := 0 to High(Binds) do
  begin
    Binds[I].Input := AReader.Count;
    Binds[I].Output := AReader.Count;
    if (Binds[I].Input >= InputCount) or (Binds[I].Output >= OutputCount) then
      Damaged;
  end;
  SetLength(Inputs, InputCount - Length(Binds));
  if Length(Inputs) > 1 then
  begin
    for var I := 0 to High(Inputs) do
    begin
      Inputs[I] := AReader.Count;
      if Inputs[I] >= InputCount then
        Damaged;
    end;
    Exit;
  end;
  { the one that is bound to nothing }
  for var I := 0 to InputCount - 1 do
  begin
    var Bound := False;
    for var Bind in Binds do
      Bound := Bound or (Bind.Input = I);
    if not Bound then
      Inputs[0] := I;
  end;
end;

procedure TPackedFolder.Write(AHeader: THeaderStream);

  procedure AddBytes(const AData: TBytes);
  begin
    if AData <> nil then
      AHeader.WriteBuffer(AData[0], Length(AData));
  end;

begin
  AHeader.AddNumber(Length(Coders));
  for var Coder in Coders do
  begin
    var Simple := (Coder.InputCount = 1) and (Coder.OutputCount = 1);
    AHeader.AddByte(Length(Coder.Id) or (if Simple then 0 else $10) or (if Coder.HasProperties then $20 else 0));
    AddBytes(Coder.Id);
    if not Simple then
    begin
      AHeader.AddNumber(Coder.InputCount);
      AHeader.AddNumber(Coder.OutputCount);
    end;
    if Coder.HasProperties then
    begin
      AHeader.AddNumber(Length(Coder.Properties));
      AddBytes(Coder.Properties);
    end;
  end;
  for var Bind in Binds do
  begin
    AHeader.AddNumber(Bind.Input);
    AHeader.AddNumber(Bind.Output);
  end;
  if Length(Inputs) > 1 then
    for var Input in Inputs do
      AHeader.AddNumber(Input);
end;

function TPackedFolder.IndexOf(const AId: array of Byte): Integer;
begin
  for var I := 0 to High(Coders) do
    if (Length(Coders[I].Id) = Length(AId)) and CompareMem(@Coders[I].Id[0], @AId[0], Length(AId)) then
      Exit(I);
  Result := -1;
end;

function TPackedFolder.Size: Int64;
begin
  Result := 0;
  for var I := 0 to High(Sizes) do
  begin
    var Bound := False;
    for var Bind in Binds do
      Bound := Bound or (Bind.Output = I);
    if not Bound then
      Result := Sizes[I];
  end;
end;

end.
