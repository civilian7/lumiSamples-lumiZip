unit LumiZip.Codec;

{ What lumiZip's own lumiarc.dll has beside libarchive (LumiZip.Native): PPMd, RAR and the arithmetic of recovery files.
  Deflate, Zstandard and LZMA2 are the platform's (System.Compress.Codec, lumicompress.dll). }

interface

type
  { the packed bytes: 0 at the end, below 0 when it failed }
  TPackedRead = function(AContext, ABuffer: Pointer; ASize: Int64): Int64; stdcall;

{ PPMd as 7z has it }
function HasPpmd: Boolean;
{ nil: nonsense, or not enough memory }
function OpenPpmd(ARead: TPackedRead; AContext: Pointer; AOrder: Integer; AMemory: Cardinal): Pointer;
{ the bytes unpacked; below 0: damaged }
function StepPpmd(APpmd, AOutput: Pointer; ACount: Integer): Integer;
procedure ClosePpmd(APpmd: Pointer);

{ RAR 2.9 to 4, also when the files are packed as one (native\rar3.c) }
function HasRar: Boolean;
{ nil: not enough memory }
function OpenRar(ARead: TPackedRead; AContext: Pointer): Pointer;
{ a file of ASize bytes begins. AGoesOn: it needs the one before, which was read to its end }
procedure StartRar(ARar: Pointer; ASize: Int64; AGoesOn: Boolean);
{ the bytes unpacked, 0: the end, which must be seen before the next file; -1: damaged, -2: a filter nobody knows }
function StepRar(ARar, AOutput: Pointer; ACount: Integer): Integer;
procedure CloseRar(ARar: Pointer);

type
  TMd5 = record
    State: array[0..87] of Byte;
  end;

{ for recovery files; without the library they cannot be made or used }
function HasRecovery: Boolean;
{ ATarget += AFactor * ASource in GF(2^16); ASize is even }
procedure AddProduct(ATarget, ASource: PByte; ASize: Int64; AFactor: Word);
procedure StartMd5(out AContext: TMd5);
procedure AddMd5(var AContext: TMd5; AData: Pointer; ASize: Int64);
procedure EndMd5(var AContext: TMd5; ADigest: PByte);
{ looks for places from which AWindow bytes have one of the CRCs }
function OpenSearch(AWindow: Int64; const ACrcs: TArray<Cardinal>): Pointer;
{ -1: none; -2: none before ALimit }
function StepSearch(ASearch: Pointer; AData: PByte; ASize, AFrom, ALimit: Int64; out ACrc: Cardinal): Int64;
procedure CloseSearch(ASearch: Pointer);

implementation

{$REGION 'uses'}
uses
  System.SysUtils,
  Winapi.Windows;
{$ENDREGION}

var
  LibraryHandle: HMODULE;
  LaPpmdOpen: function(ARead: TPackedRead; AContext: Pointer; AOrder: Integer; AMemory: Cardinal): Pointer; stdcall;
  LaPpmdRead: function(APpmd, AOutput: Pointer; ACount: Integer): Integer; stdcall;
  LaPpmdClose: procedure(APpmd: Pointer); stdcall;
  LaRarOpen: function(ARead: TPackedRead; AContext: Pointer): Pointer; stdcall;
  LaRarStart: procedure(ARar: Pointer; ASize: Int64; AGoesOn: Integer); stdcall;
  LaRarRead: function(ARar, AOutput: Pointer; ACount: Integer): Integer; stdcall;
  LaRarClose: procedure(ARar: Pointer); stdcall;
  LaParAdd: procedure(ATarget, ASource: PByte; ASize: Int64; AFactor: Cardinal); stdcall;
  LaMd5Start: procedure(out AContext: TMd5); stdcall;
  LaMd5Add: procedure(var AContext: TMd5; AData: Pointer; ASize: Int64); stdcall;
  LaMd5End: procedure(var AContext: TMd5; ADigest: PByte); stdcall;
  LaParSearchOpen: function(AWindow: Int64; ACrcs: PCardinal; ACount: Integer): Pointer; stdcall;
  LaParSearchNext: function(ASearch: Pointer; AData: PByte; ASize, AFrom, ALimit: Int64; out ACrc: Cardinal): Int64; stdcall;
  LaParSearchClose: procedure(ASearch: Pointer); stdcall;

procedure LoadLibraryCodec;
begin
  LibraryHandle := LoadLibrary(PChar(ExtractFilePath(ParamStr(0)) + 'lumiarc.dll'));
  if LibraryHandle = 0 then
    Exit;
  @LaPpmdOpen := GetProcAddress(LibraryHandle, 'LaPpmdOpen');
  @LaPpmdRead := GetProcAddress(LibraryHandle, 'LaPpmdRead');
  @LaPpmdClose := GetProcAddress(LibraryHandle, 'LaPpmdClose');
  @LaRarOpen := GetProcAddress(LibraryHandle, 'LaRarOpen');
  @LaRarStart := GetProcAddress(LibraryHandle, 'LaRarStart');
  @LaRarRead := GetProcAddress(LibraryHandle, 'LaRarRead');
  @LaRarClose := GetProcAddress(LibraryHandle, 'LaRarClose');
  @LaParAdd := GetProcAddress(LibraryHandle, 'LaParAdd');
  @LaMd5Start := GetProcAddress(LibraryHandle, 'LaMd5Start');
  @LaMd5Add := GetProcAddress(LibraryHandle, 'LaMd5Add');
  @LaMd5End := GetProcAddress(LibraryHandle, 'LaMd5End');
  @LaParSearchOpen := GetProcAddress(LibraryHandle, 'LaParSearchOpen');
  @LaParSearchNext := GetProcAddress(LibraryHandle, 'LaParSearchNext');
  @LaParSearchClose := GetProcAddress(LibraryHandle, 'LaParSearchClose');
end;

function HasPpmd: Boolean;
begin
  Result := (LibraryHandle <> 0) and Assigned(LaPpmdClose);
end;

function OpenPpmd(ARead: TPackedRead; AContext: Pointer; AOrder: Integer; AMemory: Cardinal): Pointer;
begin
  Result := LaPpmdOpen(ARead, AContext, AOrder, AMemory);
end;

function StepPpmd(APpmd, AOutput: Pointer; ACount: Integer): Integer;
begin
  Result := LaPpmdRead(APpmd, AOutput, ACount);
end;

procedure ClosePpmd(APpmd: Pointer);
begin
  if APpmd <> nil then
    LaPpmdClose(APpmd);
end;

function HasRar: Boolean;
begin
  Result := (LibraryHandle <> 0) and Assigned(LaRarClose);
end;

function OpenRar(ARead: TPackedRead; AContext: Pointer): Pointer;
begin
  Result := LaRarOpen(ARead, AContext);
end;

procedure StartRar(ARar: Pointer; ASize: Int64; AGoesOn: Boolean);
begin
  LaRarStart(ARar, ASize, Ord(AGoesOn));
end;

function StepRar(ARar, AOutput: Pointer; ACount: Integer): Integer;
begin
  Result := LaRarRead(ARar, AOutput, ACount);
end;

procedure CloseRar(ARar: Pointer);
begin
  if ARar <> nil then
    LaRarClose(ARar);
end;

function HasRecovery: Boolean;
begin
  Result := (LibraryHandle <> 0) and Assigned(LaParSearchClose);
end;

procedure AddProduct(ATarget, ASource: PByte; ASize: Int64; AFactor: Word);
begin
  LaParAdd(ATarget, ASource, ASize, AFactor);
end;

procedure StartMd5(out AContext: TMd5);
begin
  LaMd5Start(AContext);
end;

procedure AddMd5(var AContext: TMd5; AData: Pointer; ASize: Int64);
begin
  if ASize > 0 then
    LaMd5Add(AContext, AData, ASize);
end;

procedure EndMd5(var AContext: TMd5; ADigest: PByte);
begin
  LaMd5End(AContext, ADigest);
end;

function OpenSearch(AWindow: Int64; const ACrcs: TArray<Cardinal>): Pointer;
begin
  Result := LaParSearchOpen(AWindow, PCardinal(ACrcs), Length(ACrcs));
end;

function StepSearch(ASearch: Pointer; AData: PByte; ASize, AFrom, ALimit: Int64; out ACrc: Cardinal): Int64;
begin
  Result := LaParSearchNext(ASearch, AData, ASize, AFrom, ALimit, ACrc);
end;

procedure CloseSearch(ASearch: Pointer);
begin
  LaParSearchClose(ASearch);
end;

initialization
  LoadLibraryCodec;

end.
