unit LumiZip.Codec;

{ Deflate, inflate and CRC-32 from the fastest place there is: zlib-ng in lumiarc.dll, which uses the processor's vector
  instructions, or without the DLL (a self-extracting program that travels alone) the platform's own System.ZLib.
  Both take the same z_stream. Zstandard and LZMA2 are in the DLL only. The streams are raw: ZIP has no zlib header. }

interface

{$REGION 'uses'}
uses
  System.ZLib;
{$ENDREGION}

function StartInflate(out AStream: z_stream): Integer;
function StepInflate(var AStream: z_stream; AFlush: Integer): Integer; inline;
procedure ResetInflate(var AStream: z_stream);
procedure EndInflate(var AStream: z_stream);

function StartDeflate(out AStream: z_stream; ALevel: Integer): Integer;
function ResetDeflate(var AStream: z_stream): Integer;
procedure SetDeflateDictionary(var AStream: z_stream; ADictionary: PByte; ASize: Cardinal);
function DeflateLimit(var AStream: z_stream; ASize: Cardinal): Int64;
function StepDeflate(var AStream: z_stream; AFlush: Integer): Integer; inline;
procedure EndDeflate(var AStream: z_stream);

function HasZstd: Boolean;
{ a context for each thread; closed with the same AWriting }
function OpenZstd(AWriting: Boolean): Pointer;
procedure CloseZstd(AContext: Pointer; AWriting: Boolean);
function ZstdLimit(ASize: Int64): Int64;
{ one whole frame; the size of the result, -1: failed }
function CompressZstd(AContext, AOutput: Pointer; AOutputSize: Int64; AInput: Pointer; AInputSize: Int64;
  ALevel: Integer): Int64;
function DecompressZstd(AContext, AOutput: Pointer; AOutputSize: Int64; AInput: Pointer; AInputSize: Int64): Int64;
{ a piece of a stream: 0 at the end of a frame, 1 goes on, -1 failed }
function StepZstd(AContext, AOutput: Pointer; AOutputSize: Int64; out AWritten: Int64; AInput: Pointer;
  AInputSize: Int64; out ARead: Int64): Integer;

{ False with a DLL from before it had this }
function HasLzma2: Boolean;
{ a context for each thread }
function OpenLzma2: Pointer;
procedure CloseLzma2(AContext: Pointer);
{ bytes a context takes while it packs }
function Lzma2Memory(ALevel: Integer; ADictionary: Cardinal): Int64;
{ a new stream; ABefore: what the reader has unpacked just before it. 0, -1: failed, -2: out of memory }
function StartLzma2(AContext: Pointer; ALevel: Integer; ADictionary: Cardinal; ABefore: Pointer;
  ABeforeSize: Int64): Integer;
{ ALast: nothing comes behind this input. 0 at the end of the stream, 1 goes on, -1 failed }
function StepLzma2(AContext, AOutput: Pointer; AOutputSize: Int64; out AWritten: Int64; AInput: Pointer;
  AInputSize: Int64; out ARead: Int64; ALast: Boolean): Integer;

function UpdateCrc(ACrc: Cardinal; AData: PByte; ASize: Cardinal): Cardinal;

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

type
  TStreamCall = function(var AStream: z_stream): Integer; stdcall;
  TNumberCall = function(var AStream: z_stream; AValue: Integer): Integer; stdcall;

var
  LibraryHandle: HMODULE;
  LaInflateInit, LaInflateReset, LaInflateEnd, LaDeflateReset, LaDeflateEnd: TStreamCall;
  LaInflate, LaDeflateInit, LaDeflate: TNumberCall;
  LaDeflateDictionary: function(var AStream: z_stream; ADictionary: PByte; ASize: Cardinal): Integer; stdcall;
  LaDeflateBound: function(var AStream: z_stream; ASize: Cardinal): Int64; stdcall;
  LaZstdOpen: function(AWriting: Integer): Pointer; stdcall;
  LaZstdClose: procedure(AContext: Pointer; AWriting: Integer); stdcall;
  LaZstdBound: function(ASize: Int64): Int64; stdcall;
  LaZstdCompress: function(AContext, AOutput: Pointer; AOutputSize: Int64; AInput: Pointer; AInputSize: Int64;
    ALevel: Integer): Int64; stdcall;
  LaZstdDecompress: function(AContext, AOutput: Pointer; AOutputSize: Int64; AInput: Pointer;
    AInputSize: Int64): Int64; stdcall;
  LaZstdStep: function(AContext, AOutput: Pointer; AOutputSize: Int64; out AWritten: Int64; AInput: Pointer;
    AInputSize: Int64; out ARead: Int64): Integer; stdcall;
  LaLzma2Open: function: Pointer; stdcall;
  LaLzma2Close: procedure(AContext: Pointer); stdcall;
  LaLzma2Memory: function(ALevel: Integer; ADictionary: Cardinal): Int64; stdcall;
  LaLzma2Start: function(AContext: Pointer; ALevel: Integer; ADictionary: Cardinal; ABefore: Pointer;
    ABeforeSize: Int64): Integer; stdcall;
  LaLzma2Step: function(AContext, AOutput: Pointer; AOutputSize: Int64; out AWritten: Int64; AInput: Pointer;
    AInputSize: Int64; out ARead: Int64; ALast: Integer): Integer; stdcall;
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
  LaCrc32: function(ACrc: Cardinal; AData: PByte; ASize: Cardinal): Cardinal; stdcall;

procedure LoadLibraryCodec;
begin
  LibraryHandle := LoadLibrary(PChar(ExtractFilePath(ParamStr(0)) + 'lumiarc.dll'));
  if LibraryHandle = 0 then
    Exit;
  @LaInflateInit := GetProcAddress(LibraryHandle, 'LaInflateInit');
  @LaInflate := GetProcAddress(LibraryHandle, 'LaInflate');
  @LaInflateReset := GetProcAddress(LibraryHandle, 'LaInflateReset');
  @LaInflateEnd := GetProcAddress(LibraryHandle, 'LaInflateEnd');
  @LaDeflateInit := GetProcAddress(LibraryHandle, 'LaDeflateInit');
  @LaDeflateReset := GetProcAddress(LibraryHandle, 'LaDeflateReset');
  @LaDeflateDictionary := GetProcAddress(LibraryHandle, 'LaDeflateDictionary');
  @LaDeflateBound := GetProcAddress(LibraryHandle, 'LaDeflateBound');
  @LaDeflate := GetProcAddress(LibraryHandle, 'LaDeflate');
  @LaDeflateEnd := GetProcAddress(LibraryHandle, 'LaDeflateEnd');
  @LaCrc32 := GetProcAddress(LibraryHandle, 'LaCrc32');
  @LaZstdOpen := GetProcAddress(LibraryHandle, 'LaZstdOpen');
  @LaZstdClose := GetProcAddress(LibraryHandle, 'LaZstdClose');
  @LaZstdBound := GetProcAddress(LibraryHandle, 'LaZstdBound');
  @LaZstdCompress := GetProcAddress(LibraryHandle, 'LaZstdCompress');
  @LaZstdDecompress := GetProcAddress(LibraryHandle, 'LaZstdDecompress');
  @LaZstdStep := GetProcAddress(LibraryHandle, 'LaZstdStep');
  @LaLzma2Open := GetProcAddress(LibraryHandle, 'LaLzma2Open');
  @LaLzma2Close := GetProcAddress(LibraryHandle, 'LaLzma2Close');
  @LaLzma2Memory := GetProcAddress(LibraryHandle, 'LaLzma2Memory');
  @LaLzma2Start := GetProcAddress(LibraryHandle, 'LaLzma2Start');
  @LaLzma2Step := GetProcAddress(LibraryHandle, 'LaLzma2Step');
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
  { an older DLL without the last one that cannot be missed }
  if not Assigned(LaZstdStep) then
  begin
    FreeLibrary(LibraryHandle);
    LibraryHandle := 0;
  end;
end;

function StartInflate(out AStream: z_stream): Integer;
begin
  FillChar(AStream, SizeOf(AStream), 0);
  Result := if LibraryHandle <> 0 then LaInflateInit(AStream) else inflateInit2(AStream, -15);
end;

function StepInflate(var AStream: z_stream; AFlush: Integer): Integer;
begin
  Result := if LibraryHandle <> 0 then LaInflate(AStream, AFlush) else inflate(AStream, AFlush);
end;

procedure ResetInflate(var AStream: z_stream);
begin
  if LibraryHandle <> 0 then
    LaInflateReset(AStream)
  else
    inflateReset(AStream);
end;

procedure EndInflate(var AStream: z_stream);
begin
  if LibraryHandle <> 0 then
    LaInflateEnd(AStream)
  else
    inflateEnd(AStream);
end;

function StartDeflate(out AStream: z_stream; ALevel: Integer): Integer;
begin
  FillChar(AStream, SizeOf(AStream), 0);
  Result := if LibraryHandle <> 0 then LaDeflateInit(AStream, ALevel)
    else deflateInit2(AStream, ALevel, Z_DEFLATED, -15, 9, Z_DEFAULT_STRATEGY);
end;

function ResetDeflate(var AStream: z_stream): Integer;
begin
  Result := if LibraryHandle <> 0 then LaDeflateReset(AStream) else deflateReset(AStream);
end;

procedure SetDeflateDictionary(var AStream: z_stream; ADictionary: PByte; ASize: Cardinal);
begin
  if LibraryHandle <> 0 then
    LaDeflateDictionary(AStream, ADictionary, ASize)
  else
    deflateSetDictionary(AStream, ADictionary, ASize);
end;

function DeflateLimit(var AStream: z_stream; ASize: Cardinal): Int64;
begin
  Result := if LibraryHandle <> 0 then LaDeflateBound(AStream, ASize) else Int64(deflateBound(AStream, ASize));
end;

function StepDeflate(var AStream: z_stream; AFlush: Integer): Integer;
begin
  Result := if LibraryHandle <> 0 then LaDeflate(AStream, AFlush) else deflate(AStream, AFlush);
end;

procedure EndDeflate(var AStream: z_stream);
begin
  if LibraryHandle <> 0 then
    LaDeflateEnd(AStream)
  else
    deflateEnd(AStream);
end;

function HasZstd: Boolean;
begin
  Result := LibraryHandle <> 0;
end;

function OpenZstd(AWriting: Boolean): Pointer;
begin
  Result := if HasZstd then LaZstdOpen(Ord(AWriting)) else nil;
end;

procedure CloseZstd(AContext: Pointer; AWriting: Boolean);
begin
  if AContext <> nil then
    LaZstdClose(AContext, Ord(AWriting));
end;

function ZstdLimit(ASize: Int64): Int64;
begin
  Result := LaZstdBound(ASize);
end;

function CompressZstd(AContext, AOutput: Pointer; AOutputSize: Int64; AInput: Pointer; AInputSize: Int64;
  ALevel: Integer): Int64;
begin
  Result := LaZstdCompress(AContext, AOutput, AOutputSize, AInput, AInputSize, ALevel);
end;

function DecompressZstd(AContext, AOutput: Pointer; AOutputSize: Int64; AInput: Pointer; AInputSize: Int64): Int64;
begin
  Result := LaZstdDecompress(AContext, AOutput, AOutputSize, AInput, AInputSize);
end;

function StepZstd(AContext, AOutput: Pointer; AOutputSize: Int64; out AWritten: Int64; AInput: Pointer;
  AInputSize: Int64; out ARead: Int64): Integer;
begin
  Result := LaZstdStep(AContext, AOutput, AOutputSize, AWritten, AInput, AInputSize, ARead);
end;

function HasLzma2: Boolean;
begin
  Result := (LibraryHandle <> 0) and Assigned(LaLzma2Step);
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

function OpenLzma2: Pointer;
begin
  Result := if HasLzma2 then LaLzma2Open() else nil;
end;

procedure CloseLzma2(AContext: Pointer);
begin
  if AContext <> nil then
    LaLzma2Close(AContext);
end;

function Lzma2Memory(ALevel: Integer; ADictionary: Cardinal): Int64;
begin
  Result := LaLzma2Memory(ALevel, ADictionary);
end;

function StartLzma2(AContext: Pointer; ALevel: Integer; ADictionary: Cardinal; ABefore: Pointer;
  ABeforeSize: Int64): Integer;
begin
  Result := LaLzma2Start(AContext, ALevel, ADictionary, ABefore, ABeforeSize);
end;

function StepLzma2(AContext, AOutput: Pointer; AOutputSize: Int64; out AWritten: Int64; AInput: Pointer;
  AInputSize: Int64; out ARead: Int64; ALast: Boolean): Integer;
begin
  Result := LaLzma2Step(AContext, AOutput, AOutputSize, AWritten, AInput, AInputSize, ARead, Ord(ALast));
end;

function UpdateCrc(ACrc: Cardinal; AData: PByte; ASize: Cardinal): Cardinal;
begin
  Result := if LibraryHandle <> 0 then LaCrc32(ACrc, AData, ASize) else crc32(ACrc, AData, ASize);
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
