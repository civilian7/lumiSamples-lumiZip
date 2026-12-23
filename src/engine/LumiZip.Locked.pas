unit LumiZip.Locked;

{ 7z and RAR archives with a password. The library reads both formats but decrypts neither, so it is given a view of the
  file: the same archive as it would be without the password. The headers are written anew without what they say about the
  encryption, and the data between them is decrypted as it is read. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.SyncObjs,
  System.Generics.Collections,
  LumiZip.Crypto,
  LumiZip.Volumes;
{$ENDREGION}

type
  { pcRight, pcWrong: the archive says so itself; pcUnknown: only its data can tell }
  TPasswordCheck = (pcUnknown, pcRight, pcWrong);

  { data that was encrypted in one go. RAR's goes on in the next volume }
  TLockedRun = class
  public
    type
      TPiece = record
        Place, Size: Int64;
      end;
  public
    Salt: TBytes;
    { RAR 3 and 4 get it from the password }
    Vector: TBytes;
    Power: Integer;
    { what the password must give; nil: not told }
    Check: TBytes;
    Pieces: TArray<TPiece>;
    procedure Add(APlace, ASize: Int64);
    function Size: Int64;
  end;

  { a file or folder of the archive, in the library's order }
  TLockedEntry = record
    { nil: not encrypted }
    Run: TLockedRun;
    { files that are packed as one have the same }
    Group: Integer;
    { wrong data is found out at its start, not only by the checksum at the end }
    ToldEarly: Boolean;
    { it is compared here: the library cannot or does not }
    HasSum: Boolean;
    Sum: Cardinal;
    { there is only a checksum of a kind that is not known here }
    Unchecked: Boolean;
  end;

  { a stretch of the view: Data, or Size bytes of a run from Place, or (no run) of the file from Place }
  TViewPart = record
    Data: TBytes;
    Run: TLockedRun;
    Place: Int64;
    Size: Int64;
  end;

  TLockedArchive = class abstract
  private
    FLock: TCriticalSection;
    { of the passwords tried so far, by password, salt and power: making them takes a while }
    FKeys: TDictionary<string, TPasswordKeys>;
  protected
    FRuns: TObjectList<TLockedRun>;
    FEntries: TList<TLockedEntry>;
    FHeadersLocked: Boolean;
    { the password the headers were opened with }
    FPassword: string;
    FOpened: Boolean;
    function KeysOf(const APassword: string; const ASalt: TBytes; APower: Integer): TPasswordKeys;
    function MakeKeys(const APassword: string; const ASalt: TBytes; APower: Integer): TPasswordKeys; virtual; abstract;
    { reads the headers; False: the password is wrong }
    function ReadHeaders(AFile: TVolumeReader; const APassword: string): Boolean; virtual; abstract;
    { APassword: '' for a list }
    function Parts(AFile: TVolumeReader; const APassword: string; AListing: Boolean): TArray<TViewPart>;
      virtual; abstract;
  public
    constructor Create;
    destructor Destroy; override;
    { nil: no such archive, nothing in it is encrypted, or it is encrypted in a way that is not known here }
    class function Find(const AFileName: string): TLockedArchive; static;
    { for an archive whose headers are encrypted: before anything else can be asked }
    function Open(const AFileName, APassword: string): Boolean;
    { AEntry -1: does it fit any of them }
    function Check(const APassword: string; AEntry: Integer = -1): TPasswordCheck;
    { takes the file over. AListing: only the headers will be read, and no password is needed }
    function View(AFile: TVolumeReader; const APassword: string; AListing: Boolean): TStream;
    { the list is in one place: when it cannot be read to its end, that is for want of the password }
    function ListIsWhole: Boolean; virtual;
    { is it the checksum the archive has; ACrc: of the unpacked file }
    function SumFits(AEntry: Integer; const APassword: string; ACrc: Cardinal): Boolean; virtual;
    { the names cannot be read without the password }
    property HeadersLocked: Boolean read FHeadersLocked;
    property Opened: Boolean read FOpened;
    property Entries: TList<TLockedEntry> read FEntries;
  end;

implementation

{$REGION 'uses'}
uses
  System.Math,
  LumiZip.Types,
  LumiZip.Codec,
  LumiZip.Decoders,
  LumiZip.SevenZip;
{$ENDREGION}

const
  BlockSize = 16;
  SevenZipMark: array[0..5] of Byte = ($37, $7A, $BC, $AF, $27, $1C);
  RarMark: array[0..6] of Byte = ($52, $61, $72, $21, $1A, $07, $00);
  Rar5Mark: array[0..7] of Byte = ($52, $61, $72, $21, $1A, $07, $01, $00);

procedure Damaged;
begin
  raise EArchiveProblem.Create('파일이 손상되었습니다.');
end;

procedure Unsupported;
begin
  raise EArchiveProblem.Create('지원하지 않는 암호 알고리즘입니다.');
end;

function PaddedSize(ASize: Int64): Int64;
begin
  Result := (ASize + BlockSize - 1) and not Int64(BlockSize - 1);
end;

{ fewer at the end of the file }
function ReadAt(AFile: TStream; APlace: Int64; ACount: Integer): TBytes;
begin
  SetLength(Result, ACount);
  AFile.Position := APlace;
  if ACount > 0 then
    SetLength(Result, Max(AFile.Read(Result[0], ACount), 0));
end;

function DataPart(const AData: TBytes): TViewPart;
begin
  Result := Default(TViewPart);
  Result.Data := AData;
  Result.Size := Length(AData);
end;

{ ARun nil: of the file }
function StretchPart(ARun: TLockedRun; APlace, ASize: Int64): TViewPart;
begin
  Result := Default(TViewPart);
  Result.Run := ARun;
  Result.Place := APlace;
  Result.Size := ASize;
end;

{ TLockedRun }

procedure TLockedRun.Add(APlace, ASize: Int64);
begin
  var Piece: TPiece;
  Piece.Place := APlace;
  Piece.Size := ASize;
  Pieces := Pieces + [Piece];
end;

function TLockedRun.Size: Int64;
begin
  Result := 0;
  for var Piece in Pieces do
    Inc(Result, Piece.Size);
end;

{ TRunReader }

type
  { decrypts any stretch of a run }
  TRunReader = class
  private
    FFile: TStream;
    FRun: TLockedRun;
    FKey: TCbcKey;
    FVector: TBytes;
    FBuffer: TBytes;
    function ReadRaw(APlace: Int64; ABuffer: PByte; ACount: Integer): Integer;
  public
    constructor Create(AFile: TStream; ARun: TLockedRun; const AKeys: TPasswordKeys);
    destructor Destroy; override;
    function Read(APlace: Int64; ABuffer: PByte; ACount: Integer): Integer;
  end;

constructor TRunReader.Create(AFile: TStream; ARun: TLockedRun; const AKeys: TPasswordKeys);
begin
  inherited Create;
  FFile := AFile;
  FRun := ARun;
  FVector := if AKeys.Vector <> nil then AKeys.Vector else ARun.Vector;
  FKey := TCbcKey.Create(AKeys.Key);
end;

destructor TRunReader.Destroy;
begin
  FKey.Free;
  inherited;
end;

function TRunReader.ReadRaw(APlace: Int64; ABuffer: PByte; ACount: Integer): Integer;
begin
  Result := 0;
  var Start: Int64 := 0;
  for var Piece in FRun.Pieces do
  begin
    if (Result < ACount) and (APlace + Result < Start + Piece.Size) then
    begin
      var Within := APlace + Result - Start;
      var Count := Min(Int64(ACount - Result), Piece.Size - Within);
      FFile.Position := Piece.Place + Within;
      var Taken := FFile.Read(ABuffer[Result], Count);
      Inc(Result, Max(Taken, 0));
      if Taken < Count then
        Exit;
    end;
    Inc(Start, Piece.Size);
  end;
end;

function TRunReader.Read(APlace: Int64; ABuffer: PByte; ACount: Integer): Integer;
begin
  { from the block before the first one, whose bytes are needed to decrypt that }
  var First := APlace and not Int64(BlockSize - 1);
  var Before := if First = 0 then 0 else BlockSize;
  var Wanted := Integer(PaddedSize(APlace + ACount) - First) + Before;
  if Length(FBuffer) < Wanted then
    SetLength(FBuffer, Wanted);
  var Count := ReadRaw(First - Before, @FBuffer[0], Wanted) - Before;
  Count := Count and not (BlockSize - 1);
  var Skipped := Integer(APlace - First);
  Result := EnsureRange(Count - Skipped, 0, ACount);
  if Result = 0 then
    Exit;
  FKey.Decrypt(if Before = 0 then FVector else Copy(FBuffer, 0, BlockSize), @FBuffer[Before], Count);
  Move(FBuffer[Before + Skipped], ABuffer^, Result);
end;

{ TLockedView }

type
  TLockedView = class(TStream)
  private
    FFile: TVolumeReader;
    FParts: TArray<TViewPart>;
    { where each part begins, and the end }
    FStarts: TArray<Int64>;
    FReaders: TObjectDictionary<TLockedRun, TRunReader>;
    FPosition: Int64;
  protected
    function GetSize: Int64; override;
  public
    constructor Create(AFile: TVolumeReader; const AParts: TArray<TViewPart>);
    destructor Destroy; override;
    function Read(var ABuffer; ACount: Longint): Longint; override;
    function Write(const ABuffer; ACount: Longint): Longint; override;
    function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
  end;

constructor TLockedView.Create(AFile: TVolumeReader; const AParts: TArray<TViewPart>);
begin
  inherited Create;
  FReaders := TObjectDictionary<TLockedRun, TRunReader>.Create([doOwnsValues]);
  FParts := AParts;
  SetLength(FStarts, Length(FParts) + 1);
  for var I := 0 to High(FParts) do
    FStarts[I + 1] := FStarts[I] + FParts[I].Size;
  { from here on it is the view's }
  FFile := AFile;
end;

destructor TLockedView.Destroy;
begin
  FReaders.Free;
  FFile.Free;
  inherited;
end;

function TLockedView.GetSize: Int64;
begin
  Result := FStarts[High(FStarts)];
end;

function TLockedView.Read(var ABuffer; ACount: Longint): Longint;
begin
  Result := 0;
  if FPosition >= Size then
    Exit;
  var Low := 0;
  var High := Length(FParts) - 1;
  while Low < High do
  begin
    var Middle := (Low + High + 1) div 2;
    if FStarts[Middle] <= FPosition then
      Low := Middle
    else
      High := Middle - 1;
  end;

  while (Result < ACount) and (Low < Length(FParts)) do
  begin
    var Part := FParts[Low];
    var Within := FPosition - FStarts[Low];
    var Count := Integer(Min(Int64(ACount - Result), Part.Size - Within));
    var Target := PByte(@ABuffer) + Result;
    var Taken := Count;
    if Count > 0 then
      if Part.Data <> nil then
        Move(Part.Data[Within], Target^, Count)
      else
      begin
        var Reader: TRunReader;
        if (Part.Run <> nil) and FReaders.TryGetValue(Part.Run, Reader) then
          Taken := Reader.Read(Part.Place + Within, Target, Count)
        else
        begin
          { of a run without a key: as it is, to be passed over }
          FFile.Position := Part.Place + Within;
          Taken := Max(FFile.Read(Target^, Count), 0);
        end;
      end;
    Inc(Result, Taken);
    Inc(FPosition, Taken);
    if Taken < Count then
      Exit;
    Inc(Low);
  end;
end;

function TLockedView.Write(const ABuffer; ACount: Longint): Longint;
begin
  raise EStreamError.Create('TLockedView is read-only');
end;

function TLockedView.Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64;
begin
  case AOrigin of
    soBeginning: FPosition := AOffset;
    soCurrent: Inc(FPosition, AOffset);
    soEnd: FPosition := Size + AOffset;
  end;
  FPosition := Max(FPosition, 0);
  Result := FPosition;
end;

{ TByteReader }

type
  { the fields of a header; past its end is an error }
  TByteReader = record
    Data: TBytes;
    Place: Integer;
    procedure Start(const AData: TBytes);
    procedure Skip(ACount: Int64);
    function Take(ACount: Int64): TBytes;
    function Next: Byte;
    { 7z: the high bits of the first byte tell how many follow }
    function Number: Int64;
    { a number of things that are there one by one }
    function Count: Integer;
    { RAR 5: 7 bits in each byte, the lowest first }
    function Variable: Int64;
    function Bits(ACount: Integer): TArray<Boolean>;
    { 7z: one for all when they are all set }
    function OptionalBits(ACount: Integer): TArray<Boolean>;
    function Ended: Boolean;
  end;

procedure TByteReader.Start(const AData: TBytes);
begin
  Data := AData;
  Place := 0;
end;

procedure TByteReader.Skip(ACount: Int64);
begin
  if (ACount < 0) or (ACount > Length(Data) - Place) then
    Damaged;
  Inc(Place, ACount);
end;

function TByteReader.Take(ACount: Int64): TBytes;
begin
  var First := Place;
  Skip(ACount);
  Result := Copy(Data, First, ACount);
end;

function TByteReader.Next: Byte;
begin
  Skip(1);
  Result := Data[Place - 1];
end;

function TByteReader.Number: Int64;
begin
  var First := Next;
  var Mask := $80;
  Result := 0;
  for var I := 0 to 7 do
  begin
    if First and Mask = 0 then
      Exit(Result or (Int64(First and (Mask - 1)) shl (8 * I)));
    Result := Result or (Int64(Next) shl (8 * I));
    Mask := Mask shr 1;
  end;
end;

function TByteReader.Count: Integer;
const
  { more than any archive has; keeps nonsense from taking all the memory }
  Most = 1 shl 26;
begin
  var Value := Number;
  if (Value < 0) or (Value > Most) then
    Damaged;
  Result := Value;
end;

function TByteReader.Variable: Int64;
begin
  Result := 0;
  for var I := 0 to 9 do
  begin
    var Value := Next;
    Result := Result or (Int64(Value and $7F) shl (7 * I));
    if Value and $80 = 0 then
      Exit;
  end;
  Damaged;
end;

function TByteReader.Bits(ACount: Integer): TArray<Boolean>;
begin
  var Source := Take((Int64(ACount) + 7) div 8);
  SetLength(Result, ACount);
  for var I := 0 to ACount - 1 do
    Result[I] := Source[I div 8] and ($80 shr (I mod 8)) <> 0;
end;

function TByteReader.OptionalBits(ACount: Integer): TArray<Boolean>;
begin
  if Next = 0 then
    Exit(Bits(ACount));
  SetLength(Result, ACount);
  for var I := 0 to ACount - 1 do
    Result[I] := True;
end;

function TByteReader.Ended: Boolean;
begin
  Result := Place >= Length(Data);
end;

{ TLockedArchive }

constructor TLockedArchive.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FKeys := TDictionary<string, TPasswordKeys>.Create;
  FRuns := TObjectList<TLockedRun>.Create(True);
  FEntries := TList<TLockedEntry>.Create;
end;

destructor TLockedArchive.Destroy;
begin
  FEntries.Free;
  FRuns.Free;
  FKeys.Free;
  FLock.Free;
  inherited;
end;

function TLockedArchive.KeysOf(const APassword: string; const ASalt: TBytes; APower: Integer): TPasswordKeys;
begin
  var Name := IntToStr(APower) + ' ';
  for var Value in ASalt do
    Name := Name + IntToHex(Value, 2);
  Name := Name + ' ' + APassword;
  FLock.Enter;
  try
    if not FKeys.TryGetValue(Name, Result) then
    begin
      Result := MakeKeys(APassword, ASalt, APower);
      FKeys.Add(Name, Result);
    end;
  finally
    FLock.Leave;
  end;
end;

function TLockedArchive.Open(const AFileName, APassword: string): Boolean;
begin
  if FOpened then
    Exit(APassword = FPassword);
  var Source := TVolumeReader.Create(AFileName);
  try
    FEntries.Clear;
    FRuns.Clear;
    Result := ReadHeaders(Source, APassword);
  finally
    Source.Free;
  end;
  FOpened := Result;
  FPassword := APassword;
end;

function TLockedArchive.Check(const APassword: string; AEntry: Integer): TPasswordCheck;
begin
  if FHeadersLocked then
    Exit(if FOpened and (APassword = FPassword) then pcRight else pcWrong);
  Result := pcUnknown;
  var Tried := TDictionary<TLockedRun, Boolean>.Create;
  try
    for var I := Max(AEntry, 0) to (if AEntry >= 0 then AEntry else FEntries.Count - 1) do
    begin
      var Run := FEntries[I].Run;
      if (Run = nil) or (Run.Check = nil) or not Tried.TryAdd(Run, True) then
        Continue;
      var Given := KeysOf(APassword, Run.Salt, Run.Power).Check;
      if CompareMem(@Given[0], @Run.Check[0], Length(Given)) then
        Exit(pcRight);
      Result := pcWrong;
    end;
  finally
    Tried.Free;
  end;
end;

function TLockedArchive.ListIsWhole: Boolean;
begin
  Result := False;
end;

function TLockedArchive.View(AFile: TVolumeReader; const APassword: string; AListing: Boolean): TStream;
begin
  var Opened := TLockedView.Create(AFile, Parts(AFile, APassword, AListing));
  Result := Opened;
  if AListing or (APassword = '') then
    Exit;
  try
    for var Part in Opened.FParts do
      if (Part.Run <> nil) and not Opened.FReaders.ContainsKey(Part.Run) then
        Opened.FReaders.Add(Part.Run, TRunReader.Create(AFile, Part.Run, KeysOf(APassword, Part.Run.Salt,
          Part.Run.Power)));
  except
    { the caller has the file still }
    Opened.FFile := nil;
    Opened.Free;
    raise;
  end;
end;

{ RAR 5 keeps a code made of the checksum and the password }
function TLockedArchive.SumFits(AEntry: Integer; const APassword: string; ACrc: Cardinal): Boolean;
begin
  var Entry := FEntries[AEntry];
  if not Entry.HasSum then
    Exit(True);
  var Sum: TBytes;
  SetLength(Sum, SizeOf(ACrc));
  Move(ACrc, Sum[0], SizeOf(ACrc));
  var Code := HmacSha256(KeysOf(APassword, Entry.Run.Salt, Entry.Run.Power).HashKey, Sum);
  var Folded: Cardinal := 0;
  for var I := 0 to High(Code) do
    Folded := Folded xor (Cardinal(Code[I]) shl (8 * (I and 3)));
  Result := Folded = Entry.Sum;
end;

{ ---- 7z ---- }

type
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
    { nil: not encrypted }
    Run: TLockedRun;
    procedure Read(var AReader: TByteReader);
    procedure Write(AHeader: THeaderStream);
    function IndexOf(const AId: array of Byte): Integer;
    { the size of what comes out in the end }
    function Size: Int64;
  end;

  TLockedSevenZip = class(TLockedArchive)
  private
    type
      TStreams = record
        PackPlace: Int64;
        PackSizes: TArray<Int64>;
        { the packed streams without their encryption }
        Data: TArray<TViewPart>;
        Folders: TArray<TPackedFolder>;
        { the checksums of the folders, as they are in the header }
        Sums: TBytes;
        FirstSum: Cardinal;
      end;
  private
    { where the archive begins in the file: behind the program of a self-extracting one }
    FBase: Int64;
    FVersion: TBytes;
    FStreams: TStreams;
    { the header behind the part that is written anew }
    FRest: TBytes;
    procedure ReadStreams(var AReader: TByteReader; out AStreams: TStreams);
    function Unlock(var AFolder: TPackedFolder; const ASizes: TArray<Int64>; APlace: Int64): TArray<TViewPart>;
    procedure UnlockAll(var AStreams: TStreams);
    function Unpack(AFile: TVolumeReader; const AStreams: TStreams; const APassword: string): TBytes;
    procedure ReadFiles(var AReader: TByteReader);
  protected
    function MakeKeys(const APassword: string; const ASalt: TBytes; APower: Integer): TPasswordKeys; override;
    function ReadHeaders(AFile: TVolumeReader; const APassword: string): Boolean; override;
    function Parts(AFile: TVolumeReader; const APassword: string; AListing: Boolean): TArray<TViewPart>; override;
  public
    function ListIsWhole: Boolean; override;
  end;

  TBytesSource = class(TByteSource)
  private
    FData: TBytes;
    FPlace: Integer;
  public
    constructor Create(const AData: TBytes);
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
  end;

const
  StartSize = 32;
  HighestHeader = 1 shl 29;
  CoderAes: array[0..3] of Byte = ($06, $F1, $07, $01);
  CoderLzma: array[0..2] of Byte = ($03, $01, $01);
  CoderLzma2: array[0..0] of Byte = ($21);

constructor TBytesSource.Create(const AData: TBytes);
begin
  inherited Create;
  FData := AData;
end;

function TBytesSource.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  Result := Min(ACount, Length(FData) - FPlace);
  if Result > 0 then
    Move(FData[FPlace], ABuffer^, Result);
  Inc(FPlace, Result);
end;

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
    if (Coders[I].InputCount > MostCoders) or (Coders[I].OutputCount > MostCoders) then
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
  end;
  SetLength(Inputs, InputCount - Length(Binds));
  if Length(Inputs) > 1 then
  begin
    for var I := 0 to High(Inputs) do
      Inputs[I] := AReader.Count;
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

{ from behind its name to its end mark }
procedure TLockedSevenZip.ReadStreams(var AReader: TByteReader; out AStreams: TStreams);
begin
  AStreams := Default(TStreams);
  var Id := AReader.Next;
  if Id = IdPackInfo then
  begin
    AStreams.PackPlace := AReader.Number;
    SetLength(AStreams.PackSizes, AReader.Count);
    Id := AReader.Next;
    if Id = IdSize then
    begin
      for var I := 0 to High(AStreams.PackSizes) do
      begin
        AStreams.PackSizes[I] := AReader.Number;
        if AStreams.PackSizes[I] < 0 then
          Damaged;
      end;
      Id := AReader.Next;
    end;
    if Id = IdCrc then
    begin
      for var Known in AReader.OptionalBits(Length(AStreams.PackSizes)) do
        if Known then
          AReader.Skip(4);
      Id := AReader.Next;
    end;
    if Id <> IdEnd then
      Damaged;
    Id := AReader.Next;
  end;
  if Id <> IdUnpackInfo then
    Damaged;

  if AReader.Next <> IdFolder then
    Damaged;
  SetLength(AStreams.Folders, AReader.Count);
  if AReader.Next <> 0 then
    Unsupported;
  for var I := 0 to High(AStreams.Folders) do
    AStreams.Folders[I].Read(AReader);
  if AReader.Next <> IdCodersUnpackSize then
    Damaged;
  for var I := 0 to High(AStreams.Folders) do
  begin
    SetLength(AStreams.Folders[I].Sizes, Length(AStreams.Folders[I].Binds) + 1);
    for var J := 0 to High(AStreams.Folders[I].Sizes) do
      AStreams.Folders[I].Sizes[J] := AReader.Number;
  end;
  Id := AReader.Next;
  if Id = IdCrc then
  begin
    var First := AReader.Place;
    var Known := AReader.OptionalBits(Length(AStreams.Folders));
    for var I := 0 to High(Known) do
    begin
      AStreams.Folders[I].HasCrc := Known[I];
      if Known[I] then
      begin
        var Sum := AReader.Take(4);
        if I = 0 then
          AStreams.FirstSum := PCardinal(@Sum[0])^;
      end;
    end;
    AStreams.Sums := Copy(AReader.Data, First, AReader.Place - First);
    Id := AReader.Next;
  end;
  if Id <> IdEnd then
    Damaged;
end;

{ takes the decrypting coders out of a folder and gives what is left for the others to read. ASizes: of its packed
  streams, the first of which is at APlace }
function TLockedSevenZip.Unlock(var AFolder: TPackedFolder; const ASizes: TArray<Int64>;
  APlace: Int64): TArray<TViewPart>;
begin
  SetLength(Result, Length(ASizes));
  var Place := APlace;
  for var I := 0 to High(ASizes) do
  begin
    Result[I] := StretchPart(nil, Place, ASizes[I]);
    Inc(Place, ASizes[I]);
  end;

  while True do
  begin
    var Index := AFolder.IndexOf(CoderAes);
    if Index < 0 then
      Exit;
    if (AFolder.Coders[Index].InputCount <> 1) or (AFolder.Coders[Index].OutputCount <> 1) then
      Unsupported;
    var Input := 0;
    var Output := 0;
    for var I := 0 to Index - 1 do
    begin
      Inc(Input, AFolder.Coders[I].InputCount);
      Inc(Output, AFolder.Coders[I].OutputCount);
    end;
    var Stream := TArray.IndexOf<Integer>(AFolder.Inputs, Input);
    if (Stream < 0) or (Result[Stream].Run <> nil) then
      Unsupported;

    var Run := TLockedRun.Create;
    FRuns.Add(Run);
    var Reader: TByteReader;
    Reader.Start(AFolder.Coders[Index].Properties);
    var Flags := Reader.Next;
    Run.Power := Flags and $3F;
    if Flags and $C0 <> 0 then
    begin
      var Lengths := Reader.Next;
      Run.Salt := Reader.Take(Flags shr 7 + Lengths shr 4);
      Run.Vector := Reader.Take((Flags shr 6) and 1 + Lengths and $F);
    end;
    SetLength(Run.Vector, BlockSize);
    Run.Add(Result[Stream].Place, Result[Stream].Size);
    { without the padding }
    var ClearSize := AFolder.Sizes[Output];
    if (ClearSize < 0) or (ClearSize > Run.Size) then
      Damaged;
    Result[Stream] := StretchPart(Run, 0, ClearSize);

    { what reads its output }
    var Reads := -1;
    for var I := 0 to High(AFolder.Binds) do
      if AFolder.Binds[I].Output = Output then
        Reads := I;
    if Reads < 0 then
    begin
      { nothing does: the data is encrypted, but not packed. A coder that copies takes its place }
      AFolder.Coders[Index].Id := [0];
      AFolder.Coders[Index].HasProperties := False;
      AFolder.Coders[Index].Properties := nil;
      Continue;
    end;
    AFolder.Inputs[Stream] := AFolder.Binds[Reads].Input;
    Delete(AFolder.Binds, Reads, 1);
    Delete(AFolder.Sizes, Output, 1);
    Delete(AFolder.Coders, Index, 1);
    for var I := 0 to High(AFolder.Inputs) do
      if AFolder.Inputs[I] > Input then
        Dec(AFolder.Inputs[I]);
    for var I := 0 to High(AFolder.Binds) do
    begin
      if AFolder.Binds[I].Input > Input then
        Dec(AFolder.Binds[I].Input);
      if AFolder.Binds[I].Output > Output then
        Dec(AFolder.Binds[I].Output);
    end;
  end;
end;

procedure TLockedSevenZip.UnlockAll(var AStreams: TStreams);
begin
  var Stream := 0;
  var Place := FBase + StartSize + AStreams.PackPlace;
  for var I := 0 to High(AStreams.Folders) do
  begin
    var Count := Length(AStreams.Folders[I].Inputs);
    if Stream + Count > Length(AStreams.PackSizes) then
      Damaged;
    var Data := Unlock(AStreams.Folders[I], Copy(AStreams.PackSizes, Stream, Count), Place);
    for var J := 0 to Count - 1 do
    begin
      if AStreams.Folders[I].Run = nil then
        AStreams.Folders[I].Run := Data[J].Run;
      Inc(Place, AStreams.PackSizes[Stream + J]);
    end;
    AStreams.Data := AStreams.Data + Data;
    Inc(Stream, Count);
  end;
end;

{ a header that is packed itself }
function TLockedSevenZip.Unpack(AFile: TVolumeReader; const AStreams: TStreams; const APassword: string): TBytes;
begin
  if (Length(AStreams.Folders) <> 1) or (Length(AStreams.Data) <> 1) or
    (Length(AStreams.Folders[0].Coders) <> 1) then
    Unsupported;
  var Folder := AStreams.Folders[0];
  var Source := AStreams.Data[0];
  if (Source.Size > HighestHeader) or (Folder.Size < 0) or (Folder.Size > HighestHeader) then
    Damaged;
  if Source.Run = nil then
    Result := ReadAt(AFile, Source.Place, Source.Size)
  else
  begin
    var Reader := TRunReader.Create(AFile, Source.Run, KeysOf(APassword, Source.Run.Salt, Source.Run.Power));
    try
      SetLength(Result, Source.Size);
      SetLength(Result, Reader.Read(0, PByte(Result), Length(Result)));
    finally
      Reader.Free;
    end;
  end;

  if Folder.IndexOf(CoderLzma) = 0 then
  begin
    var Padding: TBytes := [0, 0, 0, 0];
    var Input := TBytesSource.Create(Padding + Folder.Coders[0].Properties + Result);
    var Decoder: TLzmaDecoder := nil;
    try
      Decoder := TLzmaDecoder.CreateSized(Input, Folder.Size);
      SetLength(Result, Folder.Size);
      SetLength(Result, Decoder.Read(PByte(Result), Length(Result)));
    finally
      Decoder.Free;
      Input.Free;
    end;
  end
  else if Folder.IndexOf([0]) < 0 then
    Unsupported;
  if (Length(Result) <> Folder.Size) or
    Folder.HasCrc and (UpdateCrc(0, PByte(Result), Length(Result)) <> AStreams.FirstSum) then
    Damaged;
end;

{ which folder each file is in; AReader: behind the folders }
procedure TLockedSevenZip.ReadFiles(var AReader: TByteReader);
begin
  var Counts: TArray<Integer> := nil;
  SetLength(Counts, Length(FStreams.Folders));
  for var I := 0 to High(Counts) do
    Counts[I] := 1;
  var Id := AReader.Next;
  if Id = IdSubStreamsInfo then
  begin
    Id := AReader.Next;
    if Id = IdUnpackStreamCount then
    begin
      for var I := 0 to High(Counts) do
        Counts[I] := AReader.Count;
      Id := AReader.Next;
    end;
    if Id = IdSize then
    begin
      for var Count in Counts do
        for var I := 1 to Count - 1 do
          AReader.Number;
      Id := AReader.Next;
    end;
    if Id = IdCrc then
    begin
      var Unknown := 0;
      for var I := 0 to High(Counts) do
        if (Counts[I] <> 1) or not FStreams.Folders[I].HasCrc then
          Inc(Unknown, Counts[I]);
      for var Known in AReader.OptionalBits(Unknown) do
        if Known then
          AReader.Skip(4);
      Id := AReader.Next;
    end;
    if Id <> IdEnd then
      Damaged;
    Id := AReader.Next;
  end;
  if Id <> IdEnd then
    Damaged;
  if AReader.Next <> IdFilesInfo then
    Exit;

  var Empty: TArray<Boolean> := nil;
  SetLength(Empty, AReader.Count);
  var FileCount := Length(Empty);
  while True do
  begin
    Id := AReader.Next;
    if Id = IdEnd then
      Break;
    var Content: TByteReader;
    Content.Start(AReader.Take(AReader.Number));
    if Id = IdEmptyStream then
      Empty := Content.Bits(FileCount);
  end;

  var Folder := 0;
  var Taken := 0;
  for var I := 0 to FileCount - 1 do
  begin
    var Entry := Default(TLockedEntry);
    Entry.Group := -1;
    if not Empty[I] then
    begin
      while (Folder < Length(Counts)) and (Taken = Counts[Folder]) do
      begin
        Inc(Folder);
        Taken := 0;
      end;
      if Folder = Length(Counts) then
        Damaged;
      Inc(Taken);
      Entry.Run := FStreams.Folders[Folder].Run;
      Entry.Group := Folder;
      Entry.ToldEarly := (FStreams.Folders[Folder].IndexOf(CoderLzma) >= 0) or
        (FStreams.Folders[Folder].IndexOf(CoderLzma2) >= 0);
    end;
    FEntries.Add(Entry);
  end;
end;

function TLockedSevenZip.ListIsWhole: Boolean;
begin
  Result := True;
end;

function TLockedSevenZip.MakeKeys(const APassword: string; const ASalt: TBytes; APower: Integer): TPasswordKeys;
begin
  Result := SevenZipKeys(APassword, ASalt, APower);
end;

function TLockedSevenZip.ReadHeaders(AFile: TVolumeReader; const APassword: string): Boolean;
begin
  var Start := ReadAt(AFile, FBase, StartSize);
  if (Length(Start) < StartSize) or (UpdateCrc(0, @Start[12], 20) <> PCardinal(@Start[8])^) then
    Damaged;
  FVersion := Copy(Start, 6, 2);
  var Place := PInt64(@Start[12])^;
  var Size := PInt64(@Start[20])^;
  if Size = 0 then
    Exit(True);
  if (Size < 0) or (Size > HighestHeader) or (Place < 0) or (Place > AFile.Size) then
    Damaged;
  var Header := ReadAt(AFile, FBase + StartSize + Place, Size);
  if (Length(Header) <> Size) or (UpdateCrc(0, @Header[0], Size) <> PCardinal(@Start[28])^) then
    Damaged;

  var Reader: TByteReader;
  Reader.Start(Header);
  var Id := Reader.Next;
  while Id = IdEncodedHeader do
  begin
    var Streams: TStreams;
    ReadStreams(Reader, Streams);
    UnlockAll(Streams);
    if (Streams.Folders <> nil) and (Streams.Folders[0].Run <> nil) then
    begin
      FHeadersLocked := True;
      if APassword = '' then
        Exit(False);
      try
        Header := Unpack(AFile, Streams, APassword);
      except
        { what comes out with a wrong password makes no sense }
        on EArchiveProblem do
          Exit(False);
      end;
    end
    else
      Header := Unpack(AFile, Streams, APassword);
    Reader.Start(Header);
    Id := Reader.Next;
  end;

  if Id <> IdHeader then
    Damaged;
  Id := Reader.Next;
  if Id = IdArchiveProperties then
  begin
    while Reader.Next <> IdEnd do
      Reader.Skip(Reader.Number);
    Id := Reader.Next;
  end;
  if Id <> IdMainStreamsInfo then
    Unsupported;
  ReadStreams(Reader, FStreams);
  UnlockAll(FStreams);
  FRest := Copy(Reader.Data, Reader.Place, Length(Reader.Data) - Reader.Place);
  ReadFiles(Reader);
  Result := True;
end;

function TLockedSevenZip.Parts(AFile: TVolumeReader; const APassword: string;
  AListing: Boolean): TArray<TViewPart>;
begin
  var Header := THeaderStream.Create;
  try
    Header.AddByte(IdHeader);
    Header.AddByte(IdMainStreamsInfo);
    Header.AddByte(IdPackInfo);
    Header.AddNumber(0);
    Header.AddNumber(Length(FStreams.Data));
    Header.AddByte(IdSize);
    var DataSize: Int64 := 0;
    for var Part in FStreams.Data do
    begin
      Header.AddNumber(Part.Size);
      Inc(DataSize, Part.Size);
    end;
    Header.AddByte(IdEnd);
    Header.AddByte(IdUnpackInfo);
    Header.AddByte(IdFolder);
    Header.AddNumber(Length(FStreams.Folders));
    Header.AddByte(0);
    for var Folder in FStreams.Folders do
      Folder.Write(Header);
    Header.AddByte(IdCodersUnpackSize);
    for var Folder in FStreams.Folders do
      for var Size in Folder.Sizes do
        Header.AddNumber(Size);
    if FStreams.Sums <> nil then
    begin
      Header.AddByte(IdCrc);
      Header.WriteBuffer(FStreams.Sums[0], Length(FStreams.Sums));
    end;
    Header.AddByte(IdEnd);
    Header.WriteBuffer(FRest[0], Length(FRest));

    var Data: TBytes := nil;
    SetLength(Data, Header.Size);
    Move(Header.Memory^, Data[0], Length(Data));
    var Start: TBytes := nil;
    SetLength(Start, StartSize);
    Move(SevenZipMark, Start[0], SizeOf(SevenZipMark));
    Move(FVersion[0], Start[6], 2);
    PInt64(@Start[12])^ := DataSize;
    PInt64(@Start[20])^ := Length(Data);
    PCardinal(@Start[28])^ := UpdateCrc(0, @Data[0], Length(Data));
    PCardinal(@Start[8])^ := UpdateCrc(0, @Start[12], 20);
    Result := [DataPart(Start)] + FStreams.Data + [DataPart(Data)];
  finally
    Header.Free;
  end;
end;

{ ---- RAR ---- }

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
  end;

  TLockedRar = class abstract(TLockedArchive)
  private
    FBase: Int64;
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
    procedure ReadFile(const AHeader: TBytes; APlace, ASize: Int64);
  protected
    function MakeKeys(const APassword: string; const ASalt: TBytes; APower: Integer): TPasswordKeys; override;
    function ReadVolume(AFile: TVolumeReader; APlace, ALimit: Int64; const APassword: string): Boolean; override;
  public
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
  var Block: TRarBlock;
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

procedure TLockedRar4.ReadFile(const AHeader: TBytes; APlace, ASize: Int64);
const
  FlagBefore = 1;
  FlagAfter = 2;
  FlagPassword = 4;
  FlagLarge = $100;
  FlagSalt = $400;
  SaltSize = 8;
  { from here on AES }
  FirstVersion = 29;
  MethodStore = $30;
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
  Keep(Header, Header, Run, Place, Size);
  if Flags and FlagBefore = 0 then
  begin
    var Entry := Default(TLockedEntry);
    Entry.Run := Run;
    Entry.Group := FEntries.Count;
    { the library does not look at it when the data is not packed }
    Entry.HasSum := Run <> nil;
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
  FlagLarge = $100;
  FlagLockedHeaders = $80;
  SaltSize = 8;
begin
  Result := True;
  var Mark := ReadAt(AFile, APlace, SizeOf(RarMark));
  if (Length(Mark) < SizeOf(RarMark)) or not CompareMem(@Mark[0], @RarMark[0], SizeOf(RarMark)) then
    Exit;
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
        Keep(Header, Header, nil, 0, 0);
      end;
      Rar4File: ReadFile(Header, DataPlace, DataSize);
      Rar4End:
      begin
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

{ ---- finding out which it is ---- }

{ a self-extracting archive has a program in front }
function FindMark(const AData: TBytes; const AMark: array of Byte): Integer;
begin
  for var I := 0 to Length(AData) - Length(AMark) do
    if (AData[I] = AMark[0]) and CompareMem(@AData[I], @AMark[0], Length(AMark)) then
      Exit(I);
  Result := -1;
end;

class function TLockedArchive.Find(const AFileName: string): TLockedArchive;
const
  { the programs of 7-Zip and WinRAR are smaller }
  LongestProgram = 1 shl 20;
begin
  Result := nil;
  var Source := TVolumeReader.Create(AFileName);
  try
    var Start := ReadAt(Source, 0, SizeOf(Rar5Mark));
    if Length(Start) < SizeOf(Rar5Mark) then
      Exit;
    if (Start[0] = Ord('M')) and (Start[1] = Ord('Z')) then
      Start := ReadAt(Source, 0, LongestProgram);
    var Seven := FindMark(Start, SevenZipMark);
    var Rar := FindMark(Start, RarMark);
    var Rar5 := FindMark(Start, Rar5Mark);
    { a program may have these bytes for its own use: only the first archive that makes sense counts }
    for var Attempt := 0 to 2 do
    begin
      var Base := if Attempt = 0 then Seven else if Attempt = 1 then Rar5 else Rar;
      if (Base < 0) or (Base > 0) and (Start[0] <> Ord('M')) then
        Continue;
      case Attempt of
        0:
        begin
          Result := TLockedSevenZip.Create;
          TLockedSevenZip(Result).FBase := Base;
        end;
        1:
        begin
          Result := TLockedRar5.Create;
          TLockedRar5(Result).FBase := Base;
        end;
      else
        Result := TLockedRar4.Create;
        TLockedRar4(Result).FBase := Base;
      end;
      try
        Result.FOpened := Result.ReadHeaders(Source, '');
        if not Result.FOpened then
          Exit;
        for var Entry in Result.FEntries do
          if Entry.Run <> nil then
            Exit;
      except
        { the library may make more of it }
        on EArchiveProblem do ;
      end;
      FreeAndNil(Result);
    end;
  finally
    Source.Free;
  end;
end;

end.
