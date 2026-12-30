unit LumiZip.Alzip;

{ The two formats of ALZip, for reading: ALZ and EGG. After the specifications in https://github.com/alkegi/docs (CC0).
  Both are a list of headers, each followed by its data; an item of an EGG may have several blocks, and a solid EGG packs
  all items as one stream, whose blocks do not end where the items do. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  LumiZip.Types,
  LumiZip.Volumes,
  LumiZip.Crypto,
  LumiZip.Decoders;
{$ENDREGION}

type
  TPackMethod = (pmStore, pmDeflate, pmBZip2, pmAlzBZip2, pmLzma, pmAzo, pmUnknown);
  TPackCipher = (pcNone, pcZipCrypto, pcAes, pcLea);

  TPackBlock = record
    Method: TPackMethod;
    Position: Int64;
    PackedSize: Int64;
    Size: Int64;
    Crc: Cardinal;
  end;

  TPackItem = class(TArchiveItem)
  public
    Blocks: TArray<TPackBlock>;
    RawName: TBytes;
    { the code page the archive gives for the name, 0: it does not }
    NamePage: Integer;
    Number: Cardinal;
    Parent: Cardinal;
    HasParent: Boolean;
    Cipher: TPackCipher;
    Strength: Integer;
    { ZipCrypto: the 12 bytes in front of the data; else the salt }
    Salt: TBytes;
    { ZipCrypto: the last of the 12 bytes; else the 2 bytes that tell a wrong password }
    Check: Word;
    { the last 10 bytes of the data's HMAC; nil: not stored }
    Code: TBytes;
  end;

  TPackArchive = class abstract(TArchive)
  private
    FStream: TVolumeReader;
    FSolid: Boolean;
    function MakeCipher(AItem: TPackItem; const APassword: string): TItemCipher;
    procedure ExtractFrom(AStream: TStream; AItem: TPackItem; ASink: TExtractSink; AState: TJobState);
    procedure ExtractSolid(const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState);
    procedure NameItems;
    procedure Finish;
    procedure ReadExactly(var ABuffer; ACount: Integer);
    function ReadBytes(ACount: Int64): TBytes;
    function ReadNumber(ASize: Integer): UInt64;
    procedure Skip(ACount: Int64);
    function NewItem: TPackItem;
  protected
    { fills FItems; an exception on the way leaves those before it }
    procedure ReadItems; virtual; abstract;
    procedure SetCodePage(AValue: Integer); override;
  public
    constructor Create(const AFileName: string; ACodePage: Integer; AState: TJobState);
    destructor Destroy; override;
    procedure Extract(const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState); override;
    function PasswordFits(const APassword: string): Boolean; override;
    function PasswordIsSure: Boolean; override;
  end;

  TAlzArchive = class(TPackArchive)
  private
    procedure ReadComments;
  protected
    function GetFormatName: string; override;
    procedure ReadItems; override;
  end;

  TEggArchive = class(TPackArchive)
  private
    function FieldSize(out AFlags: Byte): Int64;
    procedure ReadHeader;
    procedure ReadItem;
    procedure ReadName(AItem: TPackItem);
    procedure ReadCipher(AItem: TPackItem);
    function ReadComment: string;
  protected
    function GetFormatName: string; override;
    procedure ReadItems; override;
  end;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.DateUtils,
  System.Generics.Collections,
  System.Compress.Codec,
  LumiZip.Workers,
  LumiZip.Zip;
{$ENDREGION}

const
  KoreanPage = 949;
  Utf8Page = 65001;
  MethodNames: array[TPackMethod] of string = ('Store', 'Deflate', 'BZip2', 'BZip2', 'LZMA', 'AZO', '?');
  CodeSize = 10;

  AttributeHidden = 7;    { read-only, hidden, system: DOS' own numbers }
  AttributeFolder = $10;

  AlzItem = $015A4C42;
  AlzDirectory = $015A4C43;
  AlzEnd = $025A4C43;
  AlzComments = $015A4C45;

  EggSplit = $24F5A262;
  EggSolid = $24E5A060;
  EggEncrypted = $08D144A8;
  EggItem = $0A8590E3;
  EggName = $0A8591AC;
  EggComment = $04C63672;
  EggWindowsInfo = $2C86950B;
  EggPosixInfo = $1EE922E5;
  EggCipher = $08D1470F;
  EggBlock = $02B50C13;
  EggEnd = $08E28222;

type
  TCipherMaker = reference to function(AItem: TPackItem): TItemCipher;

  { the packed data of blocks, one after the other and decrypted }
  TBlockSource = class(TByteSource)
  private
    FStream: TStream;
    FItems: TArray<TPackItem>;
    FMaker: TCipherMaker;
    FItem: Integer;
    FBlock: Integer;
    FPlace: Int64;
    FCipher: TItemCipher;
    procedure FinishItem;
  public
    constructor Create(AStream: TStream; const AItems: TArray<TPackItem>; const AMaker: TCipherMaker);
    destructor Destroy; override;
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
  end;

  { one block of it }
  TPartSource = class(TByteSource)
  private
    FSource: TByteSource;
    FLeft: Int64;
  public
    constructor Create(ASource: TByteSource; ASize: Int64);
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
  end;

type
  TTrialSink = class(TExtractSink)
  public
    function Open(AItem: TArchiveItem): TStream; override;
    procedure Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean); override;
  end;

function TTrialSink.Open(AItem: TArchiveItem): TStream;
begin
  Result := TNullStream.Create;
end;

procedure TTrialSink.Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean);
begin
  AStream.Free;
end;

type
  { what the decoder of a solid archive gives, checked block by block. A read ends at the end of a block }
  TCheckedSource = class(TByteSource)
  private
    FSource: TByteSource;
    FBlocks: TArray<TPackBlock>;
    FBlock: Integer;
    FPlace: Int64;
    FCrc: Cardinal;
  public
    constructor Create(ASource: TByteSource; const ABlocks: TArray<TPackBlock>);
    function Read(ABuffer: PByte; ACount: Integer): Integer; override;
    function InBlock: Boolean;
  end;

constructor TCheckedSource.Create(ASource: TByteSource; const ABlocks: TArray<TPackBlock>);
begin
  inherited Create;
  FSource := ASource;
  FBlocks := ABlocks;
end;

function TCheckedSource.InBlock: Boolean;
begin
  Result := FPlace > 0;
end;

function TCheckedSource.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  if FBlock = Length(FBlocks) then
    Exit(0);
  Result := FSource.Read(ABuffer, Min(FBlocks[FBlock].Size - FPlace, ACount));
  FCrc := UpdateCrc(FCrc, ABuffer, Result);
  Inc(FPlace, Result);
  if FPlace < FBlocks[FBlock].Size then
    Exit;
  if FCrc <> FBlocks[FBlock].Crc then
    raise EArchiveProblem.Create(Tr('CRC 가 다릅니다. 앞에서 푼 파일도 손상되었을 수 있습니다.'));
  Inc(FBlock);
  FPlace := 0;
  FCrc := 0;
end;

procedure Drain(ASource: TByteSource);
begin
  var Rest: TBytes;
  SetLength(Rest, 4096);
  while ASource.Read(@Rest[0], Length(Rest)) > 0 do;
end;

constructor TBlockSource.Create(AStream: TStream; const AItems: TArray<TPackItem>; const AMaker: TCipherMaker);
begin
  inherited Create;
  FStream := AStream;
  FItems := AItems;
  FMaker := AMaker;
end;

destructor TBlockSource.Destroy;
begin
  FCipher.Free;
  inherited;
end;

procedure TBlockSource.FinishItem;
begin
  var Code := FItems[FItem].Code;
  if (FCipher is TZipAes) and (Code <> nil) then
  begin
    var Found := TZipAes(FCipher).Code;
    if not CompareMem(@Found[0], @Code[0], CodeSize) then
      raise EArchiveProblem.Create(Tr('인증 코드가 다릅니다. 파일이 손상되었습니다.'));
  end;
  FreeAndNil(FCipher);
  Inc(FItem);
  FBlock := 0;
end;

function TBlockSource.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  while FItem < Length(FItems) do
  begin
    var Item := FItems[FItem];
    if FBlock = Length(Item.Blocks) then
    begin
      FinishItem;
      Continue;
    end;
    if (FBlock = 0) and (FPlace = 0) and (FCipher = nil) then
      FCipher := FMaker(Item);
    var Left := Item.Blocks[FBlock].PackedSize - FPlace;
    if Left = 0 then
    begin
      Inc(FBlock);
      FPlace := 0;
      Continue;
    end;
    FStream.Position := Item.Blocks[FBlock].Position + FPlace;
    Result := FStream.Read(ABuffer^, Min(Left, ACount));
    if Result <= 0 then
      raise EArchiveProblem.Create(Tr('파일이 잘렸습니다.'));
    Inc(FPlace, Result);
    if FCipher <> nil then
      FCipher.Decrypt(ABuffer, Result);
    Exit;
  end;
  Result := 0;
end;

constructor TPartSource.Create(ASource: TByteSource; ASize: Int64);
begin
  inherited Create;
  FSource := ASource;
  FLeft := ASize;
end;

function TPartSource.Read(ABuffer: PByte; ACount: Integer): Integer;
begin
  Result := if FLeft = 0 then 0 else FSource.Read(ABuffer, Min(FLeft, ACount));
  Dec(FLeft, Result);
end;

{ nil: the data is stored as it is }
function MakeDecoder(AMethod: TPackMethod; AInput: TByteSource; ASize: Int64): TDecoder;
begin
  case AMethod of
    pmStore: Result := nil;
    pmDeflate: Result := TInflateDecoder.Create(AInput);
    pmBZip2: Result := TBZip2Decoder.Create(AInput);
    pmAlzBZip2: Result := TAlzBZip2Decoder.Create(AInput);
    pmLzma: Result := TLzmaDecoder.CreateSized(AInput, ASize);
    pmAzo: Result := TAzoDecoder.Create(AInput);
  else
    raise EArchiveProblem.Create(Tr('지원하지 않는 압축 방식입니다.'));
  end;
end;

{ takes a block's data out of the decoder and checks it }
procedure CopyBlock(ASource: TByteSource; const ABlock: TPackBlock; ATarget: TStream; AState: TJobState;
  var ABuffer: TBytes);
begin
  if ABuffer = nil then
    SetLength(ABuffer, 1 shl 17);
  var Left := ABlock.Size;
  var Crc: Cardinal := 0;
  while Left > 0 do
  begin
    var Count := ASource.Read(@ABuffer[0], Min(Left, Length(ABuffer)));
    if Count <= 0 then
      raise EArchiveProblem.Create(Tr('데이터가 손상되었습니다.'));
    Crc := UpdateCrc(Crc, @ABuffer[0], Count);
    ATarget.WriteBuffer(ABuffer[0], Count);
    AState.Advance(Count);
    Dec(Left, Count);
  end;
  if Crc <> ABlock.Crc then
    raise EArchiveProblem.Create(Tr('CRC 가 다릅니다. 파일이 손상되었습니다.'));
end;

{ TPackArchive }

constructor TPackArchive.Create(const AFileName: string; ACodePage: Integer; AState: TJobState);
begin
  inherited Create(AFileName);
  FCodePage := ACodePage;
  FStream := TVolumeReader.Create(AFileName);
  try
    ReadItems;
  except
    on Problem: EArchiveProblem do
    begin
      if FItems.Count = 0 then
        raise;
      { what was read so far is shown }
      AState.AddProblem(Tr('파일이 손상되어 목록의 일부만 읽었습니다: ') + Problem.Message);
    end;
  end;
  Finish;
  NameItems;
end;

destructor TPackArchive.Destroy;
begin
  FStream.Free;
  inherited;
end;

procedure TPackArchive.ReadExactly(var ABuffer; ACount: Integer);
begin
  if FStream.Read(ABuffer, ACount) <> ACount then
    raise EArchiveProblem.Create(Tr('파일이 잘렸습니다.'));
end;

function TPackArchive.ReadBytes(ACount: Int64): TBytes;
begin
  if (ACount < 0) or (ACount > FStream.Size - FStream.Position) then
    raise EArchiveProblem.Create(Tr('파일이 잘렸습니다.'));
  SetLength(Result, ACount);
  if ACount > 0 then
    ReadExactly(Result[0], ACount);
end;

function TPackArchive.ReadNumber(ASize: Integer): UInt64;
begin
  Result := 0;
  ReadExactly(Result, ASize);
end;

procedure TPackArchive.Skip(ACount: Int64);
begin
  if (ACount < 0) or (ACount > FStream.Size - FStream.Position) then
    raise EArchiveProblem.Create(Tr('파일이 잘렸습니다.'));
  FStream.Seek(ACount, soCurrent);
end;

function TPackArchive.NewItem: TPackItem;
begin
  Result := TPackItem.Create;
  Result.Position := FItems.Count;
  FItems.Add(Result);
end;

{ what follows from the blocks }
procedure TPackArchive.Finish;
begin
  var SolidMethod := '';
  for var Item in FItems do
    if FSolid and (SolidMethod = '') and (TPackItem(Item).Blocks <> nil) then
      SolidMethod := MethodNames[TPackItem(Item).Blocks[0].Method];
  for var Item in FItems do
  begin
    var PackItem := TPackItem(Item);
    Item.PackedSize := 0;
    for var Block in PackItem.Blocks do
      Inc(Item.PackedSize, Block.PackedSize);
    { of a solid archive only the whole is known }
    if FSolid then
    begin
      Item.PackedSize := if Item.Kind = ikFile then -1 else 0;
      Item.Method := if Item.Size > 0 then SolidMethod else '';
    end
    else if Length(PackItem.Blocks) = 1 then
    begin
      Item.Crc := PackItem.Blocks[0].Crc;
      Item.HasCrc := True;
    end;
    if not FSolid and (Item.Kind = ikFile) and (PackItem.Blocks <> nil) then
      Item.Method := MethodNames[PackItem.Blocks[0].Method];
    Item.Encrypted := PackItem.Cipher <> pcNone;
    FHasEncrypted := FHasEncrypted or Item.Encrypted;
    case PackItem.Cipher of
      pcZipCrypto: Item.Encryption := 'ZipCrypto';
      pcAes: Item.Encryption := 'AES-' + IntToStr(64 + 64 * PackItem.Strength);
      pcLea: Item.Encryption := 'LEA-' + IntToStr(64 + 64 * PackItem.Strength);
    end;
  end;
end;

procedure TPackArchive.NameItems;
begin
  var Numbers := TDictionary<Cardinal, TPackItem>.Create;
  try
    for var Item in FItems do
    begin
      var PackItem := TPackItem(Item);
      var Page := PackItem.NamePage;
      if FCodePage <> 0 then
        Page := if Page = Utf8Page then Page else FCodePage
      else if Page = 0 then
        Page := if DecodeStrictly(PackItem.RawName, Utf8Page) <> '' then Utf8Page else KoreanPage;
      Item.Path := NormalizeItemPath(DecodeLoosely(PackItem.RawName, Page));
      Numbers.AddOrSetValue(PackItem.Number, PackItem);
    end;

    { a name may be only the last part, behind that of another item }
    var Whole: TArray<string>;
    SetLength(Whole, FItems.Count);
    for var Item in FItems do
    begin
      var Path := Item.Path;
      var Above := TPackItem(Item);
      var Steps := 0;
      while Above.HasParent and Numbers.TryGetValue(Above.Parent, Above) and (Steps < 100) do
      begin
        Path := Above.Path + '/' + Path;
        Inc(Steps);
      end;
      Whole[Item.Position] := Path;
    end;
    for var Item in FItems do
      Item.SetPath(if Whole[Item.Position] <> '' then Whole[Item.Position] else IntToStr(Item.Position + 1));
  finally
    Numbers.Free;
  end;
end;

procedure TPackArchive.SetCodePage(AValue: Integer);
begin
  inherited;
  NameItems;
end;

{ a password is in the Korean page for ALZ and in UTF-8 for EGG; the other one is tried too }
function TPackArchive.MakeCipher(AItem: TPackItem; const APassword: string): TItemCipher;
begin
  Result := nil;
  if AItem.Cipher = pcNone then
    Exit;
  if APassword = '' then
    raise EPasswordProblem.Create(Tr('암호가 필요합니다.'));
  var Forms: TArray<TBytes> := [TEncoding.UTF8.GetBytes(APassword), TEncoding.GetEncoding(KoreanPage).GetBytes(APassword)];
  if Self is TAlzArchive then
    Forms := [Forms[1], Forms[0]];
  for var Password in Forms do
  begin
    if AItem.Cipher = pcZipCrypto then
    begin
      Result := TZipCrypto.Create(Password);
      var Header := Copy(AItem.Salt);
      Result.Decrypt(@Header[0], Length(Header));
      if Header[High(Header)] = AItem.Check then
        Exit;
    end
    else
    begin
      Result := if AItem.Cipher = pcLea then TItemCipher(TEggLea.Create(Password, AItem.Salt, AItem.Strength))
        else TItemCipher(TZipAes.Create(Password, AItem.Salt, AItem.Strength));
      if TZipAes(Result).Verifier = AItem.Check then
        Exit;
    end;
    FreeAndNil(Result);
  end;
  raise EPasswordProblem.Create(Tr('암호가 틀렸습니다.'));
end;

{ the smallest encrypted file is taken out, as for ZIP }
function TPackArchive.PasswordFits(const APassword: string): Boolean;
begin
  Result := True;
  var Smallest: TPackItem := nil;
  for var Item in FItems do
    if Item.Encrypted and (Item.Size > 0) and ((Smallest = nil) or (Item.Size < Smallest.Size)) then
      Smallest := TPackItem(Item);
  if Smallest = nil then
    Exit;

  var Trial := TJobState.Create;
  var Before := FPassword;
  try
    try
      if FSolid then
        MakeCipher(Smallest, APassword).Free
      else
      begin
        var Sink := TTrialSink.Create;
        try
          FPassword := APassword;
          ExtractFrom(FStream, Smallest, Sink, Trial);
        finally
          Sink.Free;
        end;
      end;
    except
      on EPasswordProblem do
        Result := False;
      { damaged data, or an old-style password that passed its one check byte by chance }
      on EArchiveProblem do
        Result := Smallest.Cipher <> pcZipCrypto;
    end;
  finally
    FPassword := Before;
    Trial.Free;
  end;
end;

{ a solid one is not unpacked for it, and the one check byte of the old encryption lets 1 of 256 pass }
function TPackArchive.PasswordIsSure: Boolean;
begin
  if FSolid then
    for var Item in FItems do
      if TPackItem(Item).Cipher = pcZipCrypto then
        Exit(False);
  Result := True;
end;

{ False: nothing to take out }
function Starts(AItem: TPackItem; ASink: TExtractSink; AState: TJobState; out ATarget: TStream): Boolean;
begin
  AState.Check;
  AState.Current := AItem.Path;
  ATarget := nil;
  if AItem.Kind = ikLink then
    AState.AddProblem(AItem.Path + Tr(': 링크는 풀지 않습니다.'))
  else
    ATarget := ASink.Open(AItem);
  Result := ATarget <> nil;
  { skipped, or a folder: its size counts as done }
  if not Result then
    AState.Advance(AItem.Size);
end;

procedure TPackArchive.ExtractFrom(AStream: TStream; AItem: TPackItem; ASink: TExtractSink; AState: TJobState);
var
  Target: TStream;
begin
  if not Starts(AItem, ASink, AState, Target) then
    Exit;
  var Complete := False;
  var Source: TBlockSource := nil;
  var Buffer: TBytes := nil;
  try
    Source := TBlockSource.Create(AStream, [AItem],
      function(ANext: TPackItem): TItemCipher
      begin
        Result := MakeCipher(ANext, FPassword);
      end);
    for var Block in AItem.Blocks do
    begin
      var Part := TPartSource.Create(Source, Block.PackedSize);
      var Decoder: TDecoder := nil;
      try
        Decoder := MakeDecoder(Block.Method, Part, Block.Size);
        CopyBlock(if Decoder <> nil then TByteSource(Decoder) else Part, Block, Target, AState, Buffer);
        Drain(Part);
      finally
        Decoder.Free;
        Part.Free;
      end;
    end;
    { and the authentication code }
    Drain(Source);
    Complete := True;
  finally
    Source.Free;
    ASink.Close(AItem, Target, Complete);
  end;
end;

{ one stream through all items: those before a wanted one are unpacked too. After an error nothing more can be read }
procedure TPackArchive.ExtractSolid(const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState);
begin
  var Wanted: TArray<Boolean>;
  SetLength(Wanted, FItems.Count);
  var Left := 0;
  for var Item in AItems do
  begin
    Wanted[Item.Position] := True;
    Inc(Left);
  end;
  var Packs: TArray<TPackItem> := nil;
  var Blocks: TArray<TPackBlock> := nil;
  var Total: Int64 := 0;
  for var Item in FItems do
    if TPackItem(Item).Blocks <> nil then
    begin
      Packs := Packs + [TPackItem(Item)];
      Blocks := Blocks + TPackItem(Item).Blocks;
    end;
  for var Block in Blocks do
  begin
    if Block.Method <> Blocks[0].Method then
      raise EArchiveProblem.Create(Tr('데이터가 손상되었습니다.'));
    Inc(Total, Block.Size);
  end;

  var Buffer: TBytes;
  SetLength(Buffer, 1 shl 17);
  var Decoder: TDecoder := nil;
  var Checked: TCheckedSource := nil;
  var Source := TBlockSource.Create(FStream, Packs,
    function(AItem: TPackItem): TItemCipher
    begin
      Result := MakeCipher(AItem, FPassword);
    end);
  try
    for var Each in FItems do
    begin
      if Left = 0 then
        Break;
      var Target: TStream := nil;
      if Wanted[Each.Position] then
      begin
        Dec(Left);
        Starts(TPackItem(Each), ASink, AState, Target);
      end;
      var Complete := False;
      try
        try
          if (Checked = nil) and (Each.Size > 0) then
          begin
            if Blocks <> nil then
              Decoder := MakeDecoder(Blocks[0].Method, Source, Total);
            Checked := TCheckedSource.Create(if Decoder <> nil then TByteSource(Decoder) else Source, Blocks);
          end;
          var Rest := Each.Size;
          while Rest > 0 do
          begin
            AState.Check;
            var Count := Checked.Read(@Buffer[0], Min(Rest, Length(Buffer)));
            if Count <= 0 then
              raise EArchiveProblem.Create(Tr('데이터가 손상되었습니다.'));
            if Target <> nil then
            begin
              Target.WriteBuffer(Buffer[0], Count);
              AState.Advance(Count);
            end;
            Dec(Rest, Count);
          end;
          { what was taken is only known to be right at the end of its block }
          while (Left = 0) and (Checked <> nil) and Checked.InBlock do
          begin
            AState.Check;
            if Checked.Read(@Buffer[0], Length(Buffer)) <= 0 then
              raise EArchiveProblem.Create(Tr('데이터가 손상되었습니다.'));
          end;
          Complete := True;
        finally
          if Target <> nil then
            ASink.Close(Each, Target, Complete);
          if Wanted[Each.Position] then
            AState.ItemDone;
        end;
      except
        on EJobCancelled do
          raise;
        on Problem: Exception do
        begin
          AState.AddProblem(Each.Path + ': ' + Problem.Message);
          if Left > 0 then
            AState.AddProblem(Format(Tr('솔리드 압축이라 뒤의 %s개 항목도 풀 수 없습니다.'), [NumberText(Left)]));
          Break;
        end;
      end;
    end;
  finally
    Checked.Free;
    Decoder.Free;
    Source.Free;
  end;
end;

procedure TPackArchive.Extract(const AItems: TArchiveItems; ASink: TExtractSink; AState: TJobState);
begin
  var Wanted := if AItems = nil then FItems.ToArray else AItems;
  { a solid archive needs the password for what is before the wanted items too }
  NeedPassword(AState, if FSolid then nil else Wanted);
  var Total: Int64 := 0;
  for var Item in Wanted do
    Inc(Total, Item.Size);
  AState.Start(Total, Length(Wanted));
  if FSolid then
    ExtractSolid(Wanted, ASink, AState)
  else
    ForEachItem(FFileName, Wanted, 8, AState,
      procedure(ASource: TVolumeReader; AItem: TArchiveItem)
      begin
        ExtractFrom(ASource, TPackItem(AItem), ASink, AState);
      end);
end;

{ TAlzArchive }

function TAlzArchive.GetFormatName: string;
begin
  Result := 'ALZ';
end;

procedure TAlzArchive.ReadItems;
const
  FlagEncrypted = 1;
  FlagDescriptor = 8;
begin
  Skip(8);
  while FStream.Position < FStream.Size do
  begin
    var Signature := Cardinal(ReadNumber(4));
    if (Signature = AlzDirectory) or (Signature = AlzEnd) then
      Exit;
    if Signature = AlzComments then
    begin
      ReadComments;
      Exit;
    end;
    if Signature <> AlzItem then
      raise EArchiveProblem.Create(Tr('알 수 없는 데이터가 있습니다.'));

    var NameSize := Integer(ReadNumber(2));
    var Attributes := Cardinal(ReadNumber(1));
    var DosTime := Cardinal(ReadNumber(4));
    var Flags := Integer(ReadNumber(1));
    Skip(1);
    var NumberSize := Flags shr 4;
    if not (NumberSize in [0, 1, 2, 4, 8]) then
      raise EArchiveProblem.Create(Tr('알 수 없는 데이터가 있습니다.'));
    var Block := Default(TPackBlock);
    if NumberSize > 0 then
    begin
      case Integer(ReadNumber(1)) of
        0: Block.Method := pmStore;
        1: Block.Method := pmAlzBZip2;
        2: Block.Method := pmDeflate;
      else
        Block.Method := pmUnknown;
      end;
      Skip(1);
      Block.Crc := ReadNumber(4);
      Block.PackedSize := ReadNumber(NumberSize);
      Block.Size := ReadNumber(NumberSize);
    end;
    var RawName := ReadBytes(NameSize);
    var Salt: TBytes := nil;
    if Flags and FlagEncrypted <> 0 then
      Salt := ReadBytes(12);
    Block.Position := FStream.Position;
    if (Block.Size < 0) or (Block.PackedSize < 0) then
      raise EArchiveProblem.Create(Tr('알 수 없는 데이터가 있습니다.'));

    var Item := NewItem;
    Item.RawName := RawName;
    Item.Number := Item.Position;
    Item.Attributes := Attributes;
    Item.Kind := if Attributes and AttributeFolder <> 0 then ikFolder else ikFile;
    Item.Modified := DosToTime(DosTime);
    Item.Size := Block.Size;
    if Block.Size > 0 then
      Item.Blocks := [Block];
    if (Salt <> nil) and (Block.Size > 0) then
    begin
      Item.Cipher := pcZipCrypto;
      Item.Salt := Salt;
      Item.Check := if Flags and FlagDescriptor <> 0 then Byte(DosTime shr 8) else Byte(Block.Crc shr 24);
    end;
    Skip(Block.PackedSize);
  end;
end;

{ the last thing before the 16 bytes at the end, which have its size }
procedure TAlzArchive.ReadComments;
const
  WholeArchive = $FFFFFFFF;
begin
  var Start := FStream.Position;
  FStream.Position := FStream.Size - 12;
  var Left := Int64(ReadNumber(4)) - 4;
  FStream.Position := Start;
  while Left >= 6 do
  begin
    var Index := Cardinal(ReadNumber(4));
    var Size := Integer(ReadNumber(2));
    var Text := DecodeFreeText(ReadBytes(Size));
    Dec(Left, 6 + Size);
    if Index = WholeArchive then
      FComment := Text
    else if Index < Cardinal(FItems.Count) then
      FItems[Index].Comment := Text;
  end;
end;

{ TEggArchive }

function TEggArchive.GetFormatName: string;
begin
  Result := if FSolid then Tr('EGG (솔리드)') else 'EGG';
end;

function TEggArchive.FieldSize(out AFlags: Byte): Int64;
begin
  AFlags := ReadNumber(1);
  Result := ReadNumber(if Odd(AFlags) then 4 else 2);
end;

procedure TEggArchive.ReadHeader;
var
  Flags: Byte;
begin
  Skip(14);
  while True do
  begin
    var Signature := Cardinal(ReadNumber(4));
    if Signature = EggEnd then
      Exit;
    if Signature = EggEncrypted then
      raise EArchiveProblem.Create(Tr('목록까지 암호화한 EGG 파일은 지원하지 않습니다.'));
    if Signature = EggSolid then
      FSolid := True;
    Skip(FieldSize(Flags));
  end;
end;

procedure TEggArchive.ReadItems;
var
  Flags: Byte;
begin
  ReadHeader;
  while FStream.Position + 4 <= FStream.Size do
  begin
    var Signature := Cardinal(ReadNumber(4));
    { also between the parts of a split archive }
    if Signature = EggEnd then
      Continue;
    if Signature = EggItem then
      ReadItem
    else if Signature = EggComment then
      FComment := ReadComment
    else
      Skip(FieldSize(Flags));
  end;
end;

procedure TEggArchive.ReadItem;
const
  EggLink = 8;
  EggFolder = $80;
  PosixKind = $F000;
  PosixFolder = $4000;
  PosixLink = $A000;
  UnixEpoch = 116444736000000000;
var
  Flags: Byte;
begin
  var Item := TPackItem.Create;
  try
    Item.Number := ReadNumber(4);
    Item.Size := ReadNumber(8);
    if Item.Size < 0 then
      raise EArchiveProblem.Create(Tr('알 수 없는 데이터가 있습니다.'));
    while True do
    begin
      var Signature := Cardinal(ReadNumber(4));
      case Signature of
        EggEnd: Break;
        EggName: ReadName(Item);
        EggComment: Item.Comment := ReadComment;
        EggCipher: ReadCipher(Item);
        EggWindowsInfo, EggPosixInfo:
          begin
            var Size := FieldSize(Flags);
            var After := FStream.Position + Size;
            if (Signature = EggWindowsInfo) and (Size >= 9) then
            begin
              var FileTime := Int64(ReadNumber(8));
              if FileTime > 0 then
                Item.Modified := UnixToDateTime((FileTime - UnixEpoch) div 10000000, False);
              var Attributes := Integer(ReadNumber(1));
              Item.Attributes := Attributes and AttributeHidden;
              if Attributes and EggFolder <> 0 then
                Item.Kind := ikFolder
              else if Attributes and EggLink <> 0 then
                Item.Kind := ikLink;
            end
            else if (Signature = EggPosixInfo) and (Size >= 20) then
            begin
              var Mode := Cardinal(ReadNumber(4));
              Skip(8);
              var Seconds := Int64(ReadNumber(8));
              if Item.Modified = 0 then
                Item.Modified := UnixToDateTime(Seconds, False);
              if Mode and PosixKind = PosixFolder then
                Item.Kind := ikFolder
              else if Mode and PosixKind = PosixLink then
                Item.Kind := ikLink;
            end;
            FStream.Position := After;
          end;
      else
        Skip(FieldSize(Flags));
      end;
    end;

    var Sum: Int64 := 0;
    while FStream.Position + 4 <= FStream.Size do
    begin
      if Cardinal(ReadNumber(4)) <> EggBlock then
      begin
        FStream.Seek(-4, soCurrent);
        Break;
      end;
      var Block := Default(TPackBlock);
      case Integer(ReadNumber(1)) of
        0: Block.Method := pmStore;
        1: Block.Method := pmDeflate;
        2: Block.Method := pmBZip2;
        3: Block.Method := pmAzo;
        4: Block.Method := pmLzma;
      else
        Block.Method := pmUnknown;
      end;
      Skip(1);
      Block.Size := ReadNumber(4);
      Block.PackedSize := ReadNumber(4);
      Block.Crc := ReadNumber(4);
      if Cardinal(ReadNumber(4)) <> EggEnd then
        raise EArchiveProblem.Create(Tr('알 수 없는 데이터가 있습니다.'));
      Block.Position := FStream.Position;
      Skip(Block.PackedSize);
      Inc(Sum, Block.Size);
      if Block.Size > 0 then
        Item.Blocks := Item.Blocks + [Block];
    end;
    if Item.Kind = ikFolder then
      Item.Size := 0
    else if not FSolid and (Sum <> Item.Size) then
      raise EArchiveProblem.Create(Tr('알 수 없는 데이터가 있습니다.'));
    if (Item.Size = 0) and (Item.Blocks = nil) then
      Item.Cipher := pcNone;
  except
    Item.Free;
    raise;
  end;
  Item.Position := FItems.Count;
  FItems.Add(Item);
end;

function IsOneOf(AValue: Cardinal; const AValues: array of Cardinal): Boolean;
begin
  Result := False;
  for var Value in AValues do
    Result := Result or (Value = AValue);
end;

procedure TEggArchive.ReadName(AItem: TPackItem);
const
  FlagPage = 8;
  FlagParent = 16;
  Known: array[0..5] of Cardinal = (EggEnd, EggName, EggComment, EggCipher, EggWindowsInfo, EggPosixInfo);
var
  Flags: Byte;
begin
  var Size := FieldSize(Flags);

  { some programs leave the page and the parent out of the size: then no header follows behind it }
  var Start := FStream.Position;
  var Extra := (if Flags and FlagPage <> 0 then 2 else 0) + (if Flags and FlagParent <> 0 then 4 else 0);
  if (Extra > 0) and (Start + Size + Extra + 4 <= FStream.Size) then
  begin
    FStream.Position := Start + Size + Extra;
    var Later := Cardinal(ReadNumber(4));
    FStream.Position := Start + Size;
    var Sooner := Cardinal(ReadNumber(4));
    if IsOneOf(Later, Known) and not IsOneOf(Sooner, Known) then
      Inc(Size, Extra);
    FStream.Position := Start;
  end;

  AItem.NamePage := Utf8Page;
  if Flags and FlagPage <> 0 then
  begin
    AItem.NamePage := ReadNumber(2);
    Dec(Size, 2);
  end;
  AItem.HasParent := Flags and FlagParent <> 0;
  if AItem.HasParent then
  begin
    AItem.Parent := ReadNumber(4);
    Dec(Size, 4);
  end;
  AItem.RawName := ReadBytes(Size);
end;

function TEggArchive.ReadComment: string;
var
  Flags: Byte;
begin
  var Size := FieldSize(Flags);
  Result := DecodeFreeText(ReadBytes(Size));
end;

procedure TEggArchive.ReadCipher(AItem: TPackItem);
var
  Flags: Byte;
begin
  var Declared := FieldSize(Flags) - 1;
  var Method := Integer(ReadNumber(1));
  var SaltSize := 0;
  case Method of
    0: AItem.Cipher := pcZipCrypto;
    1, 2: AItem.Cipher := pcAes;
    5, 6: AItem.Cipher := pcLea;
  else
    raise EArchiveProblem.Create(Tr('지원하지 않는 암호 알고리즘입니다.'));
  end;
  if AItem.Cipher <> pcZipCrypto then
  begin
    AItem.Strength := if Method in [1, 5] then 1 else 3;
    SaltSize := TZipAes.SaltSize(AItem.Strength);
  end;

  { some programs give a size that is too large: the one behind which the header goes on is right }
  var Start := FStream.Position;
  var Sizes: TArray<Int64> := if AItem.Cipher = pcZipCrypto then [Int64(16)]
    else [Declared, Int64(SaltSize + 2 + CodeSize), Int64(SaltSize + 2)];
  var Size := Declared;
  for var Candidate in Sizes do
  begin
    if Start + Candidate + 4 > FStream.Size then
      Continue;
    FStream.Position := Start + Candidate;
    if Cardinal(ReadNumber(4)) = EggEnd then
    begin
      Size := Candidate;
      Break;
    end;
  end;
  FStream.Position := Start;
  var Data := ReadBytes(Size);
  if AItem.Cipher = pcZipCrypto then
  begin
    if Size < 16 then
      raise EArchiveProblem.Create(Tr('알 수 없는 데이터가 있습니다.'));
    AItem.Salt := Copy(Data, 0, 12);
    AItem.Check := Data[15];
    Exit;
  end;
  if Size < SaltSize + 2 then
    raise EArchiveProblem.Create(Tr('알 수 없는 데이터가 있습니다.'));
  AItem.Salt := Copy(Data, 0, SaltSize);
  AItem.Check := PWord(@Data[SaltSize])^;
  if Size >= SaltSize + 2 + CodeSize then
    AItem.Code := Copy(Data, SaltSize + 2, CodeSize);
end;

end.
