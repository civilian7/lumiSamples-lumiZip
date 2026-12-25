unit ViewerForm;

{ A file of the archive in a window of its own; the arrow keys go through the files of the list. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  Vcl.Forms,
  Vcl.Bar,
  Vcl.ActionList,
  LumiZip.Types,
  LumiZip.Preview;
{$ENDREGION}

type
  TViewerWindow = class(TForm)
  published
    Bar: TToolBar;
    Actions: TActionList;
    ActPrevious: TAction;
    ActNext: TAction;
    ActClose: TAction;
    ActCloseToo: TAction;
    procedure WindowShow(Sender: TObject);
    procedure WindowClose(Sender: TObject; var Action: TCloseAction);
    procedure PreviousExecute(Sender: TObject);
    procedure NextExecute(Sender: TObject);
    procedure CloseExecute(Sender: TObject);
    procedure OpenClick(Sender: TObject);
  protected
    procedure DoCreate; override;
  private
    FArchive: TArchive;
    FItems: TArray<TArchiveItem>;
    FIndex: Integer;
    FOpen: Boolean;
    FPreview: TFilePreview;
    procedure ShowCurrent;
    procedure PreviewLoaded(Sender: TObject);
  end;

{ AIndex: the file it begins with, and then the one it ended with. True: the user wants that one opened }
function ViewFiles(AArchive: TArchive; const AItems: TArray<TArchiveItem>; var AIndex: Integer): Boolean;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  LumiZip.FormTexts,
  Vcl.Controls,
  LumiZip.Operations;
{$ENDREGION}

{$R *.form}

function ViewFiles(AArchive: TArchive; const AItems: TArray<TArchiveItem>; var AIndex: Integer): Boolean;
begin
  var Window := TViewerWindow.Create(nil);
  try
    Window.FArchive := AArchive;
    Window.FItems := AItems;
    Window.FIndex := AIndex;
    Window.ShowModal;
    AIndex := Window.FIndex;
    Result := Window.FOpen;
  finally
    Window.Free;
  end;
end;

procedure TViewerWindow.DoCreate;
begin
  { before OnCreate }
  TranslateForm(Self);
  inherited;
end;

procedure TViewerWindow.WindowShow(Sender: TObject);
begin
  Bar.Padding.Left := 4;
  Bar.Padding.Top := 6;
  Bar.Padding.Right := 4;
  Bar.Padding.Bottom := 6;
  FPreview := TFilePreview.Create(Self);
  FPreview.Large := True;
  FPreview.OnLoaded := PreviewLoaded;
  FPreview.Parent := Self;
  FPreview.Align := alClient;
  ShowCurrent;
end;

procedure TViewerWindow.WindowClose(Sender: TObject; var Action: TCloseAction);
begin
  { while its window is there: a document is shown in it }
  FreeAndNil(FPreview);
end;

procedure TViewerWindow.ShowCurrent;
begin
  var Item := FItems[FIndex];
  Caption := Item.Name + ' - lumiZip';
  Bar.FindByName('name').Caption := Item.Name;
  Bar.FindByName('previous').Enabled := FIndex > 0;
  Bar.FindByName('next').Enabled := FIndex < High(FItems);
  Bar.FindByName('state').Caption := '';
  if IsDocument(Item.Name) and ExtractForUse(FArchive, [Item.Path], Item.Folder, var Files) and (Files <> nil) and
    FPreview.ShowDocument(Files[0]) then
    PreviewLoaded(nil)
  else
    FPreview.ShowItem(FArchive, Item);
end;

procedure TViewerWindow.PreviewLoaded(Sender: TObject);
begin
  var Text := Format('%d / %d', [FIndex + 1, Length(FItems)]);
  if FItems[FIndex].Size >= 0 then
    Text := SizeText(FItems[FIndex].Size) + '    ' + Text;
  if FPreview.Partial then
    Text := Tr('앞부분만 표시    ') + Text;
  if FPreview.Problem <> '' then
    Text := FPreview.Problem;
  Bar.FindByName('state').Caption := Text;
end;

procedure TViewerWindow.PreviousExecute(Sender: TObject);
begin
  if FIndex = 0 then
    Exit;
  Dec(FIndex);
  ShowCurrent;
end;

procedure TViewerWindow.NextExecute(Sender: TObject);
begin
  if FIndex = High(FItems) then
    Exit;
  Inc(FIndex);
  ShowCurrent;
end;

procedure TViewerWindow.CloseExecute(Sender: TObject);
begin
  Close;
end;

procedure TViewerWindow.OpenClick(Sender: TObject);
begin
  FOpen := True;
  Close;
end;

end.
