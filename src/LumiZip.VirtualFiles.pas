unit LumiZip.VirtualFiles;

{ What is dragged out of a ZIP to Explorer as virtual files (Vcl.Shell.VirtualFiles): each file is unpacked when Explorer
  asks for it, straight to where it was dropped. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  Winapi.ActiveX,
  Vcl.Shell.VirtualFiles,
  LumiZip.Types;
{$ENDREGION}

{ AFiles: for other targets, and for archives that do not give one file alone. AZone: the archive's mark of the web,
  -1: none. AWanted: is what is under the pointer a target of virtual files }
function VirtualFilesOf(const AFiles: IDataObject; AArchive: TArchive; const APaths: TArray<string>;
  const ABase: string; ACompose: Boolean; AZone: Integer; const AWanted: TFunc<Boolean>): TVirtualFilesData;

implementation

{$REGION 'uses'}
uses
  System.Classes,
  System.SyncObjs,
  System.Generics.Collections,
  LumiZip.Zip,
  LumiZip.Engine,
  LumiZip.Sinks;
{$ENDREGION}

type
  { the archive, opened anew when the first file is asked for: the program may close its own meanwhile }
  IDraggedArchive = interface
    procedure Write(const AFile: TVirtualFile; AStream: TStream);
  end;

  TDraggedArchive = class(TInterfacedObject, IDraggedArchive)
  private
    FName: string;
    FCodePage: Integer;
    FLock: TCriticalSection;
    FArchive: TArchive;
    function Item(const AFile: TVirtualFile): TArchiveItem;
  public
    constructor Create(AArchive: TArchive);
    destructor Destroy; override;
    procedure Write(const AFile: TVirtualFile; AStream: TStream);
  end;

  { one file into a stream of the caller's }
  TStreamSink = class(TExtractSink)
  private
    FStream: TStream;
    FComplete: Boolean;
  public
    function Open(AItem: TArchiveItem): TStream; override;
    procedure Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean); override;
  end;

{ TStreamSink }

function TStreamSink.Open(AItem: TArchiveItem): TStream;
begin
  Result := if AItem.Kind = ikFolder then nil else FStream;
end;

procedure TStreamSink.Close(AItem: TArchiveItem; AStream: TStream; AComplete: Boolean);
begin
  FComplete := AComplete;
end;

{ TDraggedArchive }

constructor TDraggedArchive.Create(AArchive: TArchive);
begin
  inherited Create;
  FName := AArchive.FileName;
  FCodePage := AArchive.CodePage;
  FLock := TCriticalSection.Create;
end;

destructor TDraggedArchive.Destroy;
begin
  FArchive.Free;
  FLock.Free;
  inherited;
end;

function TDraggedArchive.Item(const AFile: TVirtualFile): TArchiveItem;
begin
  FLock.Enter;
  try
    if FArchive = nil then
    begin
      var State := TJobState.Create;
      try
        FArchive := OpenArchive(FName, FCodePage, State, '');
      finally
        State.Free;
      end;
    end;
  finally
    FLock.Leave;
  end;
  { it may have been changed since }
  if (AFile.Index >= FArchive.Items.Count) or (FArchive.Items[AFile.Index].Size <> AFile.Size) then
    raise EArchiveProblem.Create(FName);
  Result := FArchive.Items[AFile.Index];
end;

procedure TDraggedArchive.Write(const AFile: TVirtualFile; AStream: TStream);
begin
  var Wanted := Item(AFile);
  var State := TJobState.Create;
  var Sink := TStreamSink.Create;
  try
    Sink.FStream := AStream;
    ExtractItems(FArchive, [Wanted], Sink, State);
    if not Sink.FComplete or (State.ProblemCount > 0) then
      raise EArchiveProblem.Create(AFile.Name);
  finally
    Sink.Free;
    State.Free;
  end;
end;

{ only a ZIP gives a file without the ones before it. Not with a password (nobody can be asked then), nor what the shell
  does not take (extracting renames one of two files of one name) }
function Offered(AArchive: TArchive; const APaths: TArray<string>; const ABase: string;
  ACompose: Boolean): TArray<TVirtualFile>;
begin
  Result := nil;
  if not (AArchive is TZipArchive) then
    Exit;
  var Base := if ABase = '' then '' else ABase + '/';
  var Places := TDictionary<TArchiveItem, Integer>.Create;
  var Files := TList<TVirtualFile>.Create;
  try
    for var I := 0 to AArchive.Items.Count - 1 do
      Places.AddOrSetValue(AArchive.Items[I], I);
    for var Item in ItemsUnder(AArchive, APaths) do
    begin
      var Below := PathBelow(Item, Base, ACompose);
      if Below = '' then
        Continue;
      if Item.Encrypted then
        Exit;
      Files.Add(TVirtualFile.Create(Below, Places[Item], Item.Size, Item.Modified, Item.Kind = ikFolder));
    end;
    if not TVirtualFilesData.WithFolders(Files.ToArray, Result) then
      Result := nil;
  finally
    Files.Free;
    Places.Free;
  end;
end;

function VirtualFilesOf(const AFiles: IDataObject; AArchive: TArchive; const APaths: TArray<string>;
  const ABase: string; ACompose: Boolean; AZone: Integer; const AWanted: TFunc<Boolean>): TVirtualFilesData;
begin
  var Dragged: IDraggedArchive := TDraggedArchive.Create(AArchive);
  Result := TVirtualFilesData.Create(Offered(AArchive, APaths, ABase, ACompose),
    procedure(const AFile: TVirtualFile; AStream: TStream)
    begin
      Dragged.Write(AFile, AStream);
    end, AFiles, AWanted);
  Result.Zone := AZone;
end;

end.
