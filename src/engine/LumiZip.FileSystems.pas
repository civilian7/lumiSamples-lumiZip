unit LumiZip.FileSystems;

{ What is in a partition: NTFS, FAT12/16/32, exFAT and HFS+ (HFSX), only read. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Generics.Collections,
  LumiZip.Types,
  LumiZip.Blocks,
  LumiZip.Decoders;
{$ENDREGION}

const
  { deeper than anybody's folders; a damaged one may contain itself }
  DepthMost = 200;

type
  TFileNode = class
  public
    Path: string;
    Kind: TItemKind;
    Size: Int64;
    Modified: TDateTime;
    Attributes: Cardinal;
    Method: string;
    { the file system's own number of it }
    Id: Int64;
    Extents: TExtents;
  end;

  TNodeProc = reference to procedure(ANode: TFileNode);

  TFileSystem = class abstract
  protected
    FBlocks: TBlockSource;
    function GetName: string; virtual; abstract;
    function GetLabel: string; virtual;
  public
    { ABlocks stays its owner's. It raises when the structure is damaged }
    constructor Create(ABlocks: TBlockSource); virtual;
    { every file and folder; the nodes are AProc's }
    procedure List(AState: TJobState; const AProc: TNodeProc); virtual; abstract;
    function OpenNode(ANode: TFileNode): TByteSource; virtual;
    property Name: string read GetName;
    property VolumeLabel: string read GetLabel;
    { nil: none that is known }
    class function Find(ABlocks: TBlockSource): TFileSystem; static;
  end;

  { file systems that say of each file in which folder it is }
  TName = record
    Parent: Int64;
    Name: string;
    Node: Int64;
  end;

function ReadExtents(ABlocks: TBlockSource; const AExtents: TExtents; ASize: Int64): TBytes;
procedure AddExtent(var AExtents: TExtents; APosition, ASize: Int64);
function SizeOfAll(const AExtents: TExtents): Int64;
{ one damaged place does not hide the others }
procedure Guarded(const APath: string; AState: TJobState; const AWork: TProc);
{ AFolders: where in ANames each folder is. What does not lead to ARoot is left out: it is the file system's own, or
  deleted }
procedure GivePaths(ANames: TList<TName>; AFolders: TDictionary<Int64, Integer>; ANodes: TDictionary<Int64, TFileNode>;
  ARoot: Int64; const AProc: TNodeProc);

implementation

{$REGION 'uses'}
uses
  System.Math,
  System.Classes,
  LumiZip.Fat,
  LumiZip.Ntfs,
  LumiZip.Hfs;
{$ENDREGION}

type
  TFileSystemClass = class of TFileSystem;

const
  FolderMost = 1 shl 28;

function ReadExtents(ABlocks: TBlockSource; const AExtents: TExtents; ASize: Int64): TBytes;
begin
  if (ASize < 0) or (ASize > FolderMost) then
    raise ImageDamaged;
  Result := nil;
  SetLength(Result, ASize);
  if Result = nil then
    Exit;
  var Source := TExtentSource.Create(ABlocks, AExtents, ASize);
  try
    Source.Read(@Result[0], ASize);
  finally
    Source.Free;
  end;
end;

procedure AddExtent(var AExtents: TExtents; APosition, ASize: Int64);
begin
  var Last := High(AExtents);
  if (Last >= 0) and (AExtents[Last].Position >= 0) and (APosition >= 0) and
    (AExtents[Last].Position + AExtents[Last].Size = APosition) then
  begin
    Inc(AExtents[Last].Size, ASize);
    Exit;
  end;
  var Extent: TExtent;
  Extent.Position := APosition;
  Extent.Size := ASize;
  AExtents := AExtents + [Extent];
end;
function SizeOfAll(const AExtents: TExtents): Int64;
begin
  Result := 0;
  for var Extent in AExtents do
    Inc(Result, Extent.Size);
end;
procedure Guarded(const APath: string; AState: TJobState; const AWork: TProc);
begin
  try
    AWork();
  except
    on EJobCancelled do
      raise;
    on Problem: Exception do
      AState.AddProblem((if APath <> '' then APath + ': ' else '') + Problem.Message);
  end;
end;
{ TFileSystem }

constructor TFileSystem.Create(ABlocks: TBlockSource);
begin
  inherited Create;
  FBlocks := ABlocks;
end;

function TFileSystem.GetLabel: string;
begin
  Result := '';
end;

function TFileSystem.OpenNode(ANode: TFileNode): TByteSource;
begin
  Result := TExtentSource.Create(FBlocks, ANode.Extents, ANode.Size);
end;

class function TFileSystem.Find(ABlocks: TBlockSource): TFileSystem;
begin
  var Kind: TFileSystemClass := nil;
  var Head := ABlocks.BytesOrZeros(0, 512);
  if HasMark(Head, 3, 'NTFS    ') then
    Kind := TNtfsSystem
  else if HasMark(Head, 3, 'EXFAT   ') then
    Kind := TExFatSystem
  else if (Le16(Head, 510) = $AA55) and (Head[0] in [$EB, $E9]) and (Le16(Head, 11) >= 512) and (Le16(Head, 11) <= 4096) and
    (Le16(Head, 11) and (Le16(Head, 11) - 1) = 0) and
    (Head[13] <> 0) and (Head[13] and (Head[13] - 1) = 0) and (Head[16] in [1, 2]) and (Le16(Head, 14) <> 0) then
    Kind := TFatSystem
  else
  begin
    Head := ABlocks.BytesOrZeros(1024, 512);
    if (HasMark(Head, 0, 'H+') or HasMark(Head, 0, 'HX')) and (Be16(Head, 2) in [4, 5]) then
      Kind := THfsSystem;
  end;
  if Kind = nil then
    Exit(nil);
  Result := Kind.Create(ABlocks);
end;
procedure GivePaths(ANames: TList<TName>; AFolders: TDictionary<Int64, Integer>; ANodes: TDictionary<Int64, TFileNode>;
  ARoot: Int64; const AProc: TNodeProc);
begin
  var Paths := TDictionary<Int64, string>.Create;
  try
    for var Name in ANames do
    begin
      var Path := '';
      var Way := Name.Parent;
      var Steps := 0;
      var Lost := False;
      while (Way <> ARoot) and not Lost do
      begin
        var Known: string;
        if Paths.TryGetValue(Way, Known) then
        begin
          Path := Known + Path;
          Break;
        end;
        var Index: Integer;
        Inc(Steps);
        { a damaged table may go in circles }
        Lost := (Steps > DepthMost) or not AFolders.TryGetValue(Way, Index);
        if not Lost then
        begin
          Path := ANames[Index].Name + '/' + Path;
          Way := ANames[Index].Parent;
        end;
      end;
      if Lost then
        Continue;
      if Name.Parent <> ARoot then
        Paths.AddOrSetValue(Name.Parent, Path);
      var From: TFileNode;
      if not ANodes.TryGetValue(Name.Node, From) then
        Continue;
      var Node := TFileNode.Create;
      Node.Path := Path + Name.Name;
      Node.Kind := From.Kind;
      Node.Size := From.Size;
      Node.Modified := From.Modified;
      Node.Attributes := From.Attributes;
      Node.Method := From.Method;
      Node.Id := From.Id;
      Node.Extents := From.Extents;
      AProc(Node);
    end;
  finally
    Paths.Free;
  end;
end;

end.
