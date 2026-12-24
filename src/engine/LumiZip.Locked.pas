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
  LumiZip.Volumes,
  LumiZip.LockedParts;
{$ENDREGION}

type
  { pcRight, pcWrong: the archive says so itself; pcUnknown: only its data can tell }
  TPasswordCheck = (pcUnknown, pcRight, pcWrong);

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

  TLockedArchive = class abstract
  private
    FLock: TCriticalSection;
    { of the passwords tried so far, by password, salt and power: making them takes a while }
    FKeys: TDictionary<string, TPasswordKeys>;
  protected
    { where it begins: a self-extracting archive has a program in front }
    FBase: Int64;
    FRuns: TObjectList<TLockedRun>;
    FEntries: TList<TLockedEntry>;
    FHeadersLocked: Boolean;
    { the password the headers were opened with }
    FPassword: string;
    FOpened: Boolean;
    { something in it is unpacked here, for the library }
    FTranslated: Boolean;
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
    { nil: no such archive, nothing in it is encrypted or packed in a way the library does not know, or it is encrypted
      in a way that is not known here. AAlways: also when nothing in it is }
    class function Find(const AFileName: string; AAlways: Boolean = False): TLockedArchive; static;
    { for an archive whose headers are encrypted: before anything else can be asked }
    function Open(const AFileName, APassword: string): Boolean;
    { AEntry -1: does it fit any of them }
    function Check(const APassword: string; AEntry: Integer = -1): TPasswordCheck;
    { takes the file over. AListing: only the headers will be read, and no password is needed }
    function View(AFile: TVolumeReader; const APassword: string; AListing: Boolean): TStream;
    { something in it needs a password; it may be here only for the way it is packed }
    function HasLocked: Boolean;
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
  LumiZip.Locked7z,
  LumiZip.LockedRar;
{$ENDREGION}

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

function TLockedArchive.HasLocked: Boolean;
begin
  Result := FHeadersLocked;
  for var Entry in FEntries do
    Result := Result or (Entry.Run <> nil);
end;

function TLockedArchive.ListIsWhole: Boolean;
begin
  Result := False;
end;

function TLockedArchive.View(AFile: TVolumeReader; const APassword: string; AListing: Boolean): TStream;
begin
  var Password := APassword;
  var KeysOfRun: TKeysOfRun := nil;
  if not AListing and (APassword <> '') then
    KeysOfRun := function(ARun: TLockedRun): TPasswordKeys
      begin
        Result := KeysOf(Password, ARun.Salt, ARun.Power);
      end;
  Result := OpenView(AFile, Parts(AFile, APassword, AListing), KeysOfRun);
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

{ ---- finding out which it is ---- }

{ a self-extracting archive has a program in front }
function FindMark(const AData: TBytes; const AMark: array of Byte): Integer;
begin
  for var I := 0 to Length(AData) - Length(AMark) do
    if (AData[I] = AMark[0]) and CompareMem(@AData[I], @AMark[0], Length(AMark)) then
      Exit(I);
  Result := -1;
end;

class function TLockedArchive.Find(const AFileName: string; AAlways: Boolean): TLockedArchive;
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
        0: Result := TLockedSevenZip.Create;
        1: Result := TLockedRar5.Create;
      else
        Result := TLockedRar4.Create;
      end;
      Result.FBase := Base;
      try
        Result.FOpened := Result.ReadHeaders(Source, '');
        if not Result.FOpened then
          Exit;
        if Result.FTranslated or AAlways then
          Exit;
        for var Entry in Result.FEntries do
          if Entry.Run <> nil then
            Exit;
      except
        { the library may make more of it }
        on EArchiveProblem do ;
        on Exception do
        begin
          FreeAndNil(Result);
          raise;
        end;
      end;
      FreeAndNil(Result);
    end;
  finally
    Source.Free;
  end;
end;

end.
