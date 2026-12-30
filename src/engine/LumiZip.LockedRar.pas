unit LumiZip.LockedRar;

{ RAR archives with a password: those of RAR 1.5 to 4, and of RAR 5 (LumiZip.Locked) }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.Generics.Collections,
  LumiZip.Crypto,
  LumiZip.Volumes,
  LumiZip.LockedParts,
  LumiZip.Locked;
{$ENDREGION}

type
  { a header and the data behind it }
  TRarBlock = record
    Header: TBytes;
    { for the list: solid archives are unpacked from their start even to pass over a file, which needs the password }
    Listed: TBytes;
    Run: TLockedRun;
    Place: Int64;
    Size: Int64;
    { RAR 5: where in Header the size of packed data is that ends with padding; 0: it is right already }
    SizePlace: Integer;
    { of a solid RAR 4: what comes out of the packed file SolidIndex, instead of the stretch }
    Solid: TSolidFiles;
    SolidIndex: Integer;
  end;

  TLockedRar = class abstract(TLockedArchive)
  private
    FBlocks: TList<TRarBlock>;
    { of a file that goes on in the next volume }
    FOpenRun: TLockedRun;
    procedure Keep(const AHeader, AListed: TBytes; ARun: TLockedRun; APlace, ASize: Int64; ASizePlace: Integer = 0);
    { the next data of a file: into the run that goes on, or into ANew. Gives its place in it }
    function Continues(ABefore, AAfter: Boolean; ANew: TLockedRun; APlace, ASize: Int64;
      out ARun: TLockedRun): Int64;
    { data that is not packed is as long as the file: without the padding of the last block }
    class function ClearSize(ARun: TLockedRun; AAfter, AStored: Boolean; ASize, AUnpacked: Int64): Int64; static;
  protected
    { False: the password is wrong }
    function ReadVolume(AFile: TVolumeReader; APlace, ALimit: Int64; const APassword: string): Boolean;
      virtual; abstract;
    { takes the padding off the size of the block, in its header too }
    procedure Trim(AFile: TVolumeReader; const APassword: string; var ABlock: TRarBlock); virtual;
    function ReadHeaders(AFile: TVolumeReader; const APassword: string): Boolean; override;
    function Parts(AFile: TVolumeReader; const APassword: string; AListing: Boolean): TArray<TViewPart>; override;
  public
    constructor Create;
    destructor Destroy; override;
  end;

  { up to RAR 4 }
  TLockedRar4 = class(TLockedRar)
  private
    { the library unpacks each file by itself only. Of a solid archive it is shown one volume with files that are not
      packed }
    FIsSolid: Boolean;
    FSolid: TSolidFiles;
    { the file that goes on in the next volume, or nil: its header, and its data so far }
    FSolidHeader: TBytes;
    FSolidPieces: TArray<TViewPart>;
    procedure ReadFile(const AHeader: TBytes; APlace, ASize: Int64);
    procedure AddSolid(const AHeader: TBytes; ARun: TLockedRun; APlace, ASize: Int64);
    procedure EndSolid(ASum: Cardinal);
  protected
    function MakeKeys(const APassword: string; const ASalt: TBytes; APower: Integer): TPasswordKeys; override;
    function ReadVolume(AFile: TVolumeReader; APlace, ALimit: Int64; const APassword: string): Boolean; override;
    function ReadHeaders(AFile: TVolumeReader; const APassword: string): Boolean; override;
  public
    constructor Create;
    destructor Destroy; override;
    function SumFits(AEntry: Integer; const APassword: string; ACrc: Cardinal): Boolean; override;
  end;

  TLockedRar5 = class(TLockedRar)
  private
    procedure ReadFile(const AHeader: TBytes; AStart: Integer; APlace: Int64);
  protected
    procedure Trim(AFile: TVolumeReader; const APassword: string; var ABlock: TRarBlock); override;
    function MakeKeys(const APassword: string; const ASalt: TBytes; APower: Integer): TPasswordKeys; override;
    function ReadVolume(AFile: TVolumeReader; APlace, ALimit: Int64; const APassword: string): Boolean; override;
  end;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.Compress.Codec,
  LumiZip.Codec,
  LumiZip.Decoders,
  LumiZip.SevenZipHeader;
{$ENDREGION}

constructor TLockedRar.Create;
begin
  inherited Create;
  FBlocks := TList<TRarBlock>.Create;
end;

destructor TLockedRar.Destroy;
begin
  FBlocks.Free;
  inherited;
end;

procedure TLockedRar.Keep(const AHeader, AListed: TBytes; ARun: TLockedRun; APlace, ASize: Int64;
  ASizePlace: Integer);
begin
  var Block := Default(TRarBlock);
  Block.Header := AHeader;
  Block.Listed := AListed;
  Block.Run := ARun;
  Block.Place := APlace;
  Block.Size := ASize;
  Block.SizePlace := ASizePlace;
  FBlocks.Add(Block);
end;

function TLockedRar.Continues(ABefore, AAfter: Boolean; ANew: TLockedRun; APlace, ASize: Int64;
  out ARun: TLockedRun): Int64;
begin
  ARun := if ABefore and (FOpenRun <> nil) then FOpenRun else ANew;
  Result := ARun.Size;
  ARun.Add(APlace, ASize);
  FOpenRun := if AAfter then ARun else nil;
end;

class function TLockedRar.ClearSize(ARun: TLockedRun; AAfter, AStored: Boolean; ASize, AUnpacked: Int64): Int64;
begin
  Result := ASize;
  var Padding := ARun.Size - AUnpacked;
  if AStored and not AAfter and (Padding > 0) and (Padding < BlockSize) then
    Dec(Result, Min(Padding, ASize));
end;

procedure TLockedRar.Trim(AFile: TVolumeReader; const APassword: string; var ABlock: TRarBlock);
begin
end;

function TLockedRar.ReadHeaders(AFile: TVolumeReader; const APassword: string): Boolean;
begin
  FBlocks.Clear;
  FOpenRun := nil;
  Result := True;
  for var I := 0 to AFile.PartCount - 1 do
  begin
    var Limit := if I < AFile.PartCount - 1 then AFile.PartStart(I + 1) else AFile.Size;
    Result := ReadVolume(AFile, if I = 0 then FBase else AFile.PartStart(I), Limit, APassword);
    if not Result then
      Exit;
  end;
end;

function TLockedRar.Parts(AFile: TVolumeReader; const APassword: string;
  AListing: Boolean): TArray<TViewPart>;
begin
  SetLength(Result, FBlocks.Count * 2);
  var Count := 0;
  for var Given in FBlocks do
  begin
    var Block := Given;
    if (Block.SizePlace > 0) and not AListing and (APassword <> '') then
      Trim(AFile, APassword, Block);
    Result[Count] := DataPart(if AListing then Block.Listed else Block.Header);
    Inc(Count);
    if Block.Size = 0 then
      Continue;
    Result[Count] := StretchPart(Block.Run, Block.Place, Block.Size);
    Result[Count].Solid := Block.Solid;
    Result[Count].SolidIndex := Block.SolidIndex;
    Inc(Count);
  end;
  SetLength(Result, Count);
end;

{ ---- RAR 1.5 to 4 ---- }

const
  Rar4Archive = $73;
  Rar4File = $74;
  Rar4Service = $7A;
  Rar4End = $7B;
  { the smallest header; its checksum and flags are in it }
  Rar4HeaderSize = 7;
  Rar4FileSize = 32;

function Rar4Sum(const AHeader: TBytes): Word;
begin
  Result := Word(UpdateCrc(0, @AHeader[2], Length(AHeader) - 2));
end;

function TLockedRar4.MakeKeys(const APassword: string; const ASalt: TBytes; APower: Integer): TPasswordKeys;
begin
  Result := RarKeys(APassword, ASalt);
end;

const
  FlagBefore = 1;
  FlagAfter = 2;
  FlagPassword = 4;
  FlagSolid = $10;
  FlagsFolder = $E0;
  FlagLarge = $100;
  FlagSalt = $400;
  SaltSize = 8;
  { from here on AES, and the packing of today }
  FirstVersion = 29;
  MethodStore = $30;

constructor TLockedRar4.Create;
begin
  inherited Create;
  FSolid := TSolidFiles.Create;
end;

destructor TLockedRar4.Destroy;
begin
  FSolid.Free;
  inherited;
end;

function TLockedRar4.ReadHeaders(AFile: TVolumeReader; const APassword: string): Boolean;
begin
  FIsSolid := False;
  FSolid.Clear;
  FSolidHeader := nil;
  FSolidPieces := nil;
  Result := inherited ReadHeaders(AFile, APassword);
  { a volume is missing: what there is of the file }
  if Result and (FSolidHeader <> nil) then
    EndSolid(0);
end;

{ AHeader: without what it says about a password }
procedure TLockedRar4.AddSolid(const AHeader: TBytes; ARun: TLockedRun; APlace, ASize: Int64);
begin
  var Flags: Word := PWord(@AHeader[3])^;
  if Flags and FlagBefore = 0 then
  begin
    if FSolidHeader <> nil then
      EndSolid(0);
    FSolidHeader := Copy(AHeader);
  end
  else if FSolidHeader = nil then
    Damaged;
  FSolidPieces := FSolidPieces + [StretchPart(ARun, APlace, ASize)];
  if Flags and FlagAfter = 0 then
    EndSolid(PCardinal(@AHeader[16])^);
end;

{ ASum: the last part has the checksum of the whole }
procedure TLockedRar4.EndSolid(ASum: Cardinal);
begin
  var Header := FSolidHeader;
  var Pieces := FSolidPieces;
  FSolidHeader := nil;
  FSolidPieces := nil;
  var Flags: Word := PWord(@Header[3])^;
  var Large := Flags and FlagLarge <> 0;
  var Size: Int64 := 0;
  for var Piece in Pieces do
    Inc(Size, Piece.Size);
  var IsPacked := (Header[25] <> MethodStore) and (Flags and FlagsFolder <> FlagsFolder) and (Size > 0);
  var Solid: TSolidFile;
  if IsPacked then
  begin
    if (Header[24] < FirstVersion) or not HasRar then
      Unsupported;
    Solid.Pieces := Pieces;
    Solid.GoesOn := (Flags and FlagSolid <> 0) and (FSolid.Count > 0);
    Solid.Size := PCardinal(@Header[11])^;
    if Large then
      Solid.Size := Solid.Size or (Int64(PCardinal(@Header[36])^) shl 32);
    if Solid.Size < 0 then
      Damaged;
    Size := Solid.Size;
    FTranslated := True;
  end;
  PWord(@Header[3])^ := Flags and not (FlagBefore or FlagAfter or FlagSolid);
  PCardinal(@Header[7])^ := Cardinal(Size);
  if Large then
    PCardinal(@Header[32])^ := Cardinal(Size shr 32);
  PCardinal(@Header[16])^ := ASum;
  if IsPacked then
    Header[25] := MethodStore;
  PWord(@Header[0])^ := Rar4Sum(Header);
  if not IsPacked then
  begin
    Keep(Header, Header, nil, 0, 0);
    for var Piece in Pieces do
      Keep(nil, nil, Piece.Run, Piece.Place, Piece.Size);
    Exit;
  end;
  var Block := Default(TRarBlock);
  Block.Header := Header;
  Block.Listed := Header;
  Block.Run := Pieces[0].Run;
  Block.Size := Size;
  Block.Solid := FSolid;
  Block.SolidIndex := FSolid.Count;
  FBlocks.Add(Block);
  FSolid.Add(Solid);
end;

procedure TLockedRar4.ReadFile(const AHeader: TBytes; APlace, ASize: Int64);
begin
  var Flags: Word := PWord(@AHeader[3])^;
  var Header := Copy(AHeader);
  var Run: TLockedRun := nil;
  var Place := APlace;
  var Size := ASize;
  if Flags and FlagPassword <> 0 then
  begin
    if AHeader[24] < FirstVersion then
      Unsupported;
    var Large := Flags and FlagLarge <> 0;
    var Unpacked: Int64 := PCardinal(@AHeader[11])^;
    if Large then
      Unpacked := Unpacked or (Int64(PCardinal(@AHeader[36])^) shl 32);
    var Given := TLockedRun.Create;
    FRuns.Add(Given);
    if Flags and FlagSalt <> 0 then
    begin
      var SaltPlace := Rar4FileSize + (if Large then 8 else 0) + PWord(@AHeader[26])^;
      if SaltPlace + SaltSize > Length(AHeader) then
        Damaged;
      Given.Salt := Copy(AHeader, SaltPlace, SaltSize);
      Delete(Header, SaltPlace, SaltSize);
    end;
    var After := Flags and FlagAfter <> 0;
    Place := Continues(Flags and FlagBefore <> 0, After, Given, APlace, ASize, Run);
    Size := ClearSize(Run, After, AHeader[25] = MethodStore, ASize, Unpacked);
    PWord(@Header[3])^ := Flags and not (FlagPassword or FlagSalt);
    PWord(@Header[5])^ := Length(Header);
    PCardinal(@Header[7])^ := Cardinal(Size);
    if Large then
      PCardinal(@Header[32])^ := Cardinal(Size shr 32);
    PWord(@Header[0])^ := Rar4Sum(Header);
  end;
  if FIsSolid then
    AddSolid(Header, Run, Place, Size)
  else
    Keep(Header, Header, Run, Place, Size);
  if Flags and FlagBefore = 0 then
  begin
    var Entry := Default(TLockedEntry);
    Entry.Run := Run;
    { those of a solid archive are packed as one }
    Entry.Group := if FIsSolid then 0 else FEntries.Count;
    { the library does not look at it when the data is not packed }
    Entry.HasSum := (Run <> nil) or FIsSolid and (Flags and FlagsFolder <> FlagsFolder);
    FEntries.Add(Entry);
  end;
  if FEntries.Count = 0 then
    Exit;
  { the checksum of the whole file is with its last part }
  var Last := FEntries.Last;
  Last.Sum := PCardinal(@AHeader[16])^;
  FEntries[FEntries.Count - 1] := Last;
end;

function TLockedRar4.SumFits(AEntry: Integer; const APassword: string; ACrc: Cardinal): Boolean;
begin
  Result := not FEntries[AEntry].HasSum or (FEntries[AEntry].Sum = ACrc);
end;

function TLockedRar4.ReadVolume(AFile: TVolumeReader; APlace, ALimit: Int64; const APassword: string): Boolean;
const
  FlagData = $8000;
  FlagLockedHeaders = $80;
  { of the archive }
  FlagVolume = 1;
  FlagSolidArchive = 8;
  FlagNewNames = $10;
  FlagFirst = $100;
begin
  Result := True;
  var Mark := ReadAt(AFile, APlace, SizeOf(RarMark));
  if (Length(Mark) < SizeOf(RarMark)) or not CompareMem(@Mark[0], @RarMark[0], SizeOf(RarMark)) then
    Exit;
  if not FIsSolid then
    Keep(Mark, Mark, nil, 0, 0);
  var Place := APlace + SizeOf(RarMark);
  var Locked := False;
  var First := True;
  while Place < ALimit do
  begin
    var Header: TBytes;
    var HeaderSize := 0;
    if Locked then
    begin
      var Salt := ReadAt(AFile, Place, SaltSize);
      Inc(Place, SaltSize);
      var Keys := KeysOf(APassword, Salt, 0);
      var Key := TCbcKey.Create(Keys.Key);
      try
        Header := ReadAt(AFile, Place, BlockSize);
        if Length(Header) < BlockSize then
          Exit;
        Key.Decrypt(Keys.Vector, @Header[0], BlockSize);
        HeaderSize := PWord(@Header[5])^;
        Header := ReadAt(AFile, Place, PaddedSize(HeaderSize));
        if Length(Header) = PaddedSize(HeaderSize) then
          Key.Decrypt(Keys.Vector, PByte(Header), Length(Header));
      finally
        Key.Free;
      end;
    end
    else
    begin
      Header := ReadAt(AFile, Place, Rar4HeaderSize);
      if Length(Header) < Rar4HeaderSize then
        Exit;
      HeaderSize := PWord(@Header[5])^;
      Header := ReadAt(AFile, Place, HeaderSize);
    end;
    var Whole := (HeaderSize >= Rar4HeaderSize) and (Length(Header) >= HeaderSize);
    var DataPlace := Place + Length(Header);
    SetLength(Header, HeaderSize);
    if not Whole or (Rar4Sum(Header) <> PWord(@Header[0])^) then
      { with a wrong password the first one makes no sense already }
      Exit(not (Locked and First));

    var Kind := Header[2];
    var Flags := PWord(@Header[3])^;
    var HasFile := (Kind = Rar4File) or (Kind = Rar4Service);
    var DataSize: Int64 := 0;
    if HasFile and (HeaderSize < Rar4FileSize + (if Flags and FlagLarge <> 0 then 8 else 0)) then
      Exit;
    if (HasFile or (Flags and FlagData <> 0)) and (HeaderSize >= Rar4HeaderSize + 4) then
      DataSize := PCardinal(@Header[7])^;
    if HasFile and (Flags and FlagLarge <> 0) then
      DataSize := DataSize or (Int64(PCardinal(@Header[32])^) shl 32);
    if DataSize < 0 then
      Exit;
    First := First and not Locked;
    case Kind of
      Rar4Archive:
      begin
        if Flags and FlagLockedHeaders <> 0 then
        begin
          FHeadersLocked := True;
          if APassword = '' then
            Exit(False);
          Locked := True;
          PWord(@Header[3])^ := Flags and not FlagLockedHeaders;
          PWord(@Header[0])^ := Rar4Sum(Header);
        end;
        if FIsSolid then
          { the next volume of what is shown as one }
        else
        begin
          FIsSolid := (Flags and FlagSolidArchive <> 0) and (FBlocks.Count = 1);
          if FIsSolid then
          begin
            PWord(@Header[3])^ := PWord(@Header[3])^ and
              not (FlagVolume or FlagSolidArchive or FlagNewNames or FlagFirst);
            PWord(@Header[0])^ := Rar4Sum(Header);
          end;
          Keep(Header, Header, nil, 0, 0);
        end;
      end;
      Rar4File: ReadFile(Header, DataPlace, DataSize);
      Rar4End:
      begin
        if not FIsSolid then
          Keep(Header, Header, nil, 0, 0);
        Exit;
      end;
    end;
    Place := DataPlace + DataSize;
  end;
end;

{ ---- RAR 5 ---- }

const
  Rar5Archive = 1;
  Rar5File = 2;
  Rar5Service = 3;
  Rar5Encryption = 4;
  Rar5End = 5;
  Rar5FlagExtra = 1;
  Rar5FlagData = 2;
  Rar5SaltSize = 16;
  Rar5CheckSize = 8;

function VariableBytes(AValue: Int64): TBytes;
begin
  Result := nil;
  var Left := UInt64(AValue);
  repeat
    var Value := Byte(Left and $7F);
    Left := Left shr 7;
    Result := Result + [if Left <> 0 then Byte(Value or $80) else Value];
  until Left = 0;
end;

function CardinalBytes(AValue: Cardinal): TBytes;
begin
  SetLength(Result, SizeOf(AValue));
  Move(AValue, Result[0], SizeOf(AValue));
end;

{ ABody: from the type on }
function Rar5Header(const ABody: TBytes): TBytes;
begin
  var Sized := VariableBytes(Length(ABody)) + ABody;
  Result := CardinalBytes(UpdateCrc(0, @Sized[0], Length(Sized))) + Sized;
end;

{ checksum, size and body together, by the first bytes of a header; 0: that is none }
function Rar5HeaderSize(const AStart: TBytes): Integer;
const
  Highest = 1 shl 21;
begin
  Result := 0;
  var Size := 0;
  for var I := 0 to 2 do
  begin
    if 4 + I >= Length(AStart) then
      Exit;
    Size := Size or (Integer(AStart[4 + I] and $7F) shl (7 * I));
    if AStart[4 + I] and $80 = 0 then
      Exit(if (Size = 0) or (Size > Highest) then 0 else 5 + I + Size);
  end;
end;

{ the same header with some bits of one of its bytes cleared }
function WithoutBits(const AHeader: TBytes; APlace: Integer; ABits: Byte): TBytes;
begin
  Result := Copy(AHeader);
  Result[APlace] := Result[APlace] and not ABits;
  PCardinal(@Result[0])^ := UpdateCrc(0, @Result[4], Length(Result) - 4);
end;

function TLockedRar5.MakeKeys(const APassword: string; const ASalt: TBytes; APower: Integer): TPasswordKeys;
begin
  Result := Rar5Keys(APassword, ASalt, APower);
end;

{ AStart: where the type is }
procedure TLockedRar5.ReadFile(const AHeader: TBytes; AStart: Integer; APlace: Int64);
const
  FlagBefore = 8;
  FlagAfter = $10;
  FileHasTime = 2;
  FileHasSum = 4;
  Solid = $40;
  ExtraEncryption = 1;
  ExtraHash = 2;
  LockedHasCheck = 1;
  LockedSums = 2;
begin
  var Reader: TByteReader;
  Reader.Start(AHeader);
  Reader.Skip(AStart);
  Reader.Variable;
  var Flags := Reader.Variable;
  var ExtraSize := if Flags and Rar5FlagExtra <> 0 then Reader.Variable else 0;
  var DataSize := if Flags and Rar5FlagData <> 0 then Reader.Variable else 0;
  var FileFlags := Reader.Variable;
  var Unpacked := Reader.Variable;
  var First := Reader.Place;
  { attributes }
  Reader.Variable;
  if FileFlags and FileHasTime <> 0 then
    Reader.Skip(4);
  var BeforeSum := Copy(AHeader, First, Reader.Place - First);
  var Sum: TBytes := nil;
  if FileFlags and FileHasSum <> 0 then
    Sum := Reader.Take(4);
  var PackingPlace := Reader.Place;
  var Packing := Reader.Variable;
  { the system }
  Reader.Variable;
  Reader.Skip(Reader.Variable);
  var BehindSum := Copy(AHeader, PackingPlace, Reader.Place - PackingPlace);
  if (ExtraSize < 0) or (ExtraSize > Length(AHeader) - Reader.Place) or (DataSize < 0) then
    Damaged;

  var Given: TLockedRun := nil;
  var LockedFlags: Int64 := 0;
  var Extra: TBytes := nil;
  var Hash: TBytes := nil;
  Reader.Place := Length(AHeader) - ExtraSize;
  while not Reader.Ended do
  begin
    var RecordPlace := Reader.Place;
    var RecordSize := Reader.Variable;
    var Content: TByteReader;
    Content.Start(Reader.Take(RecordSize));
    var Whole := Copy(AHeader, RecordPlace, Reader.Place - RecordPlace);
    var Kind := Content.Variable;
    if Kind = ExtraHash then
      Hash := Whole
    else if Kind <> ExtraEncryption then
      Extra := Extra + Whole
    else
    begin
      if Content.Variable <> 0 then
        Unsupported;
      Given := TLockedRun.Create;
      FRuns.Add(Given);
      LockedFlags := Content.Variable;
      Given.Power := Content.Next;
      Given.Salt := Content.Take(Rar5SaltSize);
      Given.Vector := Content.Take(BlockSize);
      if LockedFlags and LockedHasCheck <> 0 then
        Given.Check := Content.Take(Rar5CheckSize);
    end;
  end;

  var Entry := Default(TLockedEntry);
  Entry.Group := FEntries.Count;
  var Header := AHeader;
  var Place := APlace;
  var Size := DataSize;
  var NewPacking := PackingPlace;
  var TrimPlace := 0;
  if Given <> nil then
  begin
    var After := Flags and FlagAfter <> 0;
    Place := Continues(Flags and FlagBefore <> 0, After, Given, APlace, DataSize, Entry.Run);
    Size := ClearSize(Entry.Run, After, (Packing shr 7) and 7 = 0, DataSize, Unpacked);
    if LockedFlags and LockedSums <> 0 then
    begin
      Entry.HasSum := Sum <> nil;
      if Entry.HasSum then
        Entry.Sum := PCardinal(@Sum[0])^;
      Entry.Unchecked := (Sum = nil) and (Hash <> nil);
      FileFlags := FileFlags and not Int64(FileHasSum);
      Sum := nil;
      Hash := nil;
    end;
    Extra := Hash + Extra;
    var Front := VariableBytes(Rar5File) + VariableBytes(if Extra = nil then Flags and not Int64(Rar5FlagExtra) else Flags);
    if Extra <> nil then
      Front := Front + VariableBytes(Length(Extra));
    var SizePlace := Length(Front);
    if Flags and Rar5FlagData <> 0 then
      Front := Front + VariableBytes(Size);
    Front := Front + VariableBytes(FileFlags) + VariableBytes(Unpacked) + BeforeSum + Sum;
    Header := Rar5Header(Front + BehindSum + Extra);
    NewPacking := Length(Header) - Length(Extra) - Length(BehindSum);
    if not After and (Size > 0) and ((Packing shr 7) and 7 <> 0) then
      TrimPlace := Length(Header) - Length(Front) - Length(BehindSum) - Length(Extra) + SizePlace;
  end;
  Keep(Header, WithoutBits(Header, NewPacking, Solid), Entry.Run, Place, Size, TrimPlace);

  if Flags and FlagBefore = 0 then
    FEntries.Add(Entry)
  else if FEntries.Count > 0 then
  begin
    { the checksum of the whole file is with its last part }
    var Whole := FEntries.Last;
    Whole.HasSum := Entry.HasSum;
    Whole.Sum := Entry.Sum;
    Whole.Unchecked := Entry.Unchecked;
    FEntries[FEntries.Count - 1] := Whole;
  end;
end;

{ Packed data is a chain of blocks that tell their sizes, the last one marked as such. The library does not stop there:
  it takes the padding for another block. }
procedure TLockedRar5.Trim(AFile: TVolumeReader; const APassword: string; var ABlock: TRarBlock);
const
  SumStart = $5A;
  FlagLast = $40;
  { flags, checksum and up to 3 bytes of the size }
  FrontSize = 5;
var
  Front: array[0..FrontSize - 1] of Byte;
begin
  var Run := ABlock.Run;
  if (Run.Check <> nil) and not CompareMem(@KeysOf(APassword, Run.Salt, Run.Power).Check[0], @Run.Check[0],
    Rar5CheckSize) then
    Exit;
  var Total := Run.Size;
  var Place: Int64 := 0;
  var Reader := TRunReader.Create(AFile, Run, KeysOf(APassword, Run.Salt, Run.Power));
  try
    while True do
    begin
      FillChar(Front, SizeOf(Front), 0);
      if Reader.Read(Place, @Front[0], FrontSize) < 3 then
        Exit;
      var SizeBytes := (Front[0] shr 3) and 3 + 1;
      if SizeBytes > 3 then
        Exit;
      var Sum := SumStart xor Front[0];
      var Size := 0;
      for var I := 0 to SizeBytes - 1 do
      begin
        Sum := Sum xor Front[2 + I];
        Size := Size or (Front[2 + I] shl (8 * I));
      end;
      { damaged: the library will tell }
      if Sum <> Front[1] then
        Exit;
      Inc(Place, 2 + SizeBytes + Size);
      if Front[0] and FlagLast <> 0 then
        Break;
    end;
  finally
    Reader.Free;
  end;
  var Padding := Total - Place;
  if (Padding <= 0) or (Padding >= BlockSize) or (Padding > ABlock.Size) then
    Exit;

  { the number keeps its length }
  Dec(ABlock.Size, Padding);
  ABlock.Header := Copy(ABlock.Header);
  var Left := ABlock.Size;
  var Target := ABlock.SizePlace;
  while True do
  begin
    var Goes := ABlock.Header[Target] and $80;
    ABlock.Header[Target] := Byte(Left and $7F) or Goes;
    Left := Left shr 7;
    Inc(Target);
    if Goes = 0 then
      Break;
  end;
  PCardinal(@ABlock.Header[0])^ := UpdateCrc(0, @ABlock.Header[4], Length(ABlock.Header) - 4);
end;

function TLockedRar5.ReadVolume(AFile: TVolumeReader; APlace, ALimit: Int64; const APassword: string): Boolean;
const
  { enough to tell the size of a header }
  FrontSize = 7;
  Solid = 4;
begin
  Result := True;
  var Mark := ReadAt(AFile, APlace, SizeOf(Rar5Mark));
  if (Length(Mark) < SizeOf(Rar5Mark)) or not CompareMem(@Mark[0], @Rar5Mark[0], SizeOf(Rar5Mark)) then
    Exit;
  Keep(Mark, Mark, nil, 0, 0);
  var Place := APlace + SizeOf(Rar5Mark);
  var First := True;
  var Key: TCbcKey := nil;
  try
    while Place < ALimit do
    begin
      var Header: TBytes;
      var HeaderSize: Integer;
      if Key <> nil then
      begin
        var Vector := ReadAt(AFile, Place, BlockSize);
        Inc(Place, BlockSize);
        Header := ReadAt(AFile, Place, BlockSize);
        if Length(Header) < BlockSize then
          Exit;
        Key.Decrypt(Vector, @Header[0], BlockSize);
        HeaderSize := Rar5HeaderSize(Header);
        Header := ReadAt(AFile, Place, PaddedSize(HeaderSize));
        if Length(Header) = PaddedSize(HeaderSize) then
          Key.Decrypt(Vector, PByte(Header), Length(Header));
      end
      else
      begin
        HeaderSize := Rar5HeaderSize(ReadAt(AFile, Place, FrontSize));
        Header := ReadAt(AFile, Place, HeaderSize);
      end;
      var DataPlace := Place + Length(Header);
      var Whole := (HeaderSize > 0) and (Length(Header) >= HeaderSize);
      SetLength(Header, HeaderSize);
      if not Whole or (UpdateCrc(0, @Header[4], HeaderSize - 4) <> PCardinal(@Header[0])^) then
        Exit((Key = nil) or not First);
      First := First and (Key = nil);

      var Reader: TByteReader;
      Reader.Start(Header);
      Reader.Skip(4);
      Reader.Variable;
      var TypePlace := Reader.Place;
      var Kind := Reader.Variable;
      var Flags := Reader.Variable;
      if Flags and Rar5FlagExtra <> 0 then
        Reader.Variable;
      var DataSize := if Flags and Rar5FlagData <> 0 then Reader.Variable else 0;
      if DataSize < 0 then
        Exit;
      case Kind of
        Rar5Archive: Keep(Header, WithoutBits(Header, Reader.Place, Solid), nil, 0, 0);
        Rar5File: ReadFile(Header, TypePlace, DataPlace);
        { comments and the like: nothing that is shown }
        Rar5Service: ;
        Rar5Encryption:
        begin
          FHeadersLocked := True;
          if APassword = '' then
            Exit(False);
          if Reader.Variable <> 0 then
            Unsupported;
          var HasCheck := Reader.Variable and 1 <> 0;
          var Power := Reader.Next;
          var Keys := KeysOf(APassword, Reader.Take(Rar5SaltSize), Power);
          if HasCheck and not CompareMem(@Keys.Check[0], @Reader.Take(Rar5CheckSize)[0], Rar5CheckSize) then
            Exit(False);
          FreeAndNil(Key);
          Key := TCbcKey.Create(Keys.Key);
        end;
        Rar5End:
        begin
          Keep(Header, Header, nil, 0, 0);
          Exit;
        end;
      else
        Keep(Header, Header, nil, DataPlace, DataSize);
      end;
      Place := DataPlace + DataSize;
    end;
  finally
    Key.Free;
  end;
end;

end.
