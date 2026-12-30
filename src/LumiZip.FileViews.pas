unit LumiZip.FileViews;

{ The list and the tree with Windows' own file icons: ImageIndex is an index in the system's image list
  (Vcl.Shell.ShellCtrls.FileIconIndex).
  The classes keep the names of those they extend, so the form files and the designer know them as ordinary ones; a unit
  that wants them names this one after Vcl.ListView and Vcl.TreeView. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  Vcl.Direct2D,
  Vcl.ListView,
  Vcl.TreeView,
  Vcl.Shell.ShellCtrls;
{$ENDREGION}

type
  TListView = class(Vcl.ListView.TListView)
  private
    FIcons: TShellIconCache;
    FDevice: Cardinal;
  protected
    function ItemIconBitmap(AIndex: Integer): ID2D1Bitmap; override;
  public
    destructor Destroy; override;
  end;

  TTreeView = class(Vcl.TreeView.TTreeView)
  private
    FIcons: TShellIconCache;
    FDevice: Cardinal;
  protected
    function NodeIconBitmap(ANode: TTreeNode): ID2D1Bitmap; override;
  public
    destructor Destroy; override;
  end;

{ of text for labels and menus, where & marks the access key }
function MenuText(const AText: string): string;
{ the order of Explorer: 'a2' is before 'a10' }
function CompareNames(const ALeft, ARight: string): Integer;

implementation

{$REGION 'uses'}
uses
  Winapi.Windows;
{$ENDREGION}

function StrCmpLogicalW(ALeft, ARight: PWideChar): Integer; stdcall; external 'shlwapi.dll';

function CompareNames(const ALeft, ARight: string): Integer;
begin
  Result := StrCmpLogicalW(PWideChar(ALeft), PWideChar(ARight));
end;

const
  SmallIcon = 16;
  LargeIcon = 32;

function MenuText(const AText: string): string;
begin
  Result := AText.Replace('&', '&&');
end;

{ TListView }

destructor TListView.Destroy;
begin
  FIcons.Free;
  inherited;
end;

function TListView.ItemIconBitmap(AIndex: Integer): ID2D1Bitmap;
begin
  var Icon := Items[AIndex].ImageIndex;
  if Icon < 0 then
    Exit(nil);
  if FIcons = nil then
    FIcons := TShellIconCache.Create;
  { bitmaps of a lost device do not draw on the next }
  if FDevice <> D2D.DeviceGeneration then
  begin
    FDevice := D2D.DeviceGeneration;
    FIcons.Invalidate;
  end;
  Result := FIcons.IconBitmap(Icon, MulDiv(if ViewStyle = lvsLargeIcon then LargeIcon else SmallIcon, CurrentPPI, 96),
    D2D);
end;

{ TTreeView }

destructor TTreeView.Destroy;
begin
  FIcons.Free;
  inherited;
end;

function TTreeView.NodeIconBitmap(ANode: TTreeNode): ID2D1Bitmap;
begin
  if ANode.ImageIndex < 0 then
    Exit(nil);
  if FIcons = nil then
    FIcons := TShellIconCache.Create;
  { bitmaps of a lost device do not draw on the next }
  if FDevice <> D2D.DeviceGeneration then
  begin
    FDevice := D2D.DeviceGeneration;
    FIcons.Invalidate;
  end;
  Result := FIcons.IconBitmap(ANode.ImageIndex, MulDiv(SmallIcon, CurrentPPI, 96), D2D);
end;


end.
