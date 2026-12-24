unit LumiZip.StylePopup;

{ What the title bar's button shows: a small drawing of each start page, to choose one. }

interface

{$REGION 'uses'}
uses
  System.Classes,
  Vcl.Controls,
  LumiZip.StartView;
{$ENDREGION}

{ under AButton. True: another style was chosen }
function ChooseStartStyle(AButton: TControl; var AStyle: TStartStyle): Boolean;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.SysUtils,
  System.Types,
  System.UITypes,
  Winapi.Windows,
  Vcl.WinControls,
  Vcl.Direct2D,
  Vcl.Canvas,
  Vcl.Themes,
  Vcl.PopupControl;
{$ENDREGION}

const
  { for 96 dots per inch }
  BoxWidth = 116;
  BoxHeight = 104;
  PictureHeight = 66;
  Edge = 8;

type
  TStyleBox = class(TStartItem)
  private
    FStyle: TStartStyle;
    FChosen: Boolean;
    procedure DrawPicture(const AArea: TRect);
  protected
    procedure DoPaintD2D(ACanvas: TD2DCanvas); override;
    procedure Click; override;
  public
    function AutomationName: string; override;
  end;

  TStyleBoxes = class(TCustomControl)
  private
    FBoxes: array[TStartStyle] of TStyleBox;
    FChosen: TStartStyle;
    FPopup: TPopupControl;
    FPressed: Boolean;
    procedure BoxPress(Sender: TObject);
    procedure BoxKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
  protected
    procedure DoPaintD2D(ACanvas: TD2DCanvas); override;
    function PaintedBgColor: TColor; override;
    { the popup gives the focus to all of it }
    procedure DoEnter; override;
  public
    constructor CreateFor(AStyle: TStartStyle);
  end;

{ ---- TStyleBox ---- }

function TStyleBox.AutomationName: string;
begin
  Result := Tr(StartStyleNames[FStyle]);
end;

procedure TStyleBox.Click;
begin
  inherited;
  Press;
end;

{ the page as a few bars, where its parts are }
procedure TStyleBox.DrawPicture(const AArea: TRect);

  procedure Bar(ALeft, ATop, AWidth, AHeight: Integer; AColor: TColor);
  begin
    var Left := AArea.Left + Sc(ALeft);
    var Top := AArea.Top + Sc(ATop);
    D2D.FillRoundRect(Rect(Left, Top, Left + Sc(AWidth), Top + Sc(AHeight)), Sc(1), AColor);
  end;

begin
  var Accent := Theme('accent');
  var Line := Theme('text.disabled');
  var Pale := Theme('border');
  D2D.FillRoundRect(AArea, Sc(4), Theme('bg'));
  case FStyle of
    ssPlaces:
      begin
        Bar(1, 1, 27, 64, Theme('bg.secondary'));
        Bar(5, 6, 19, 7, Accent);
        for var I := 0 to 3 do
          Bar(5, 20 + I * 8, 19, 3, Line);
        for var I := 0 to 3 do
        begin
          Bar(35, 8 + I * 14, 8, 8, Accent);
          Bar(47, 10 + I * 14, 45, 4, Line);
        end;
      end;
    ssCards:
      begin
        var Drop := Rect(AArea.Left + Sc(7), AArea.Top + Sc(7), AArea.Right - Sc(7), AArea.Top + Sc(38));
        D2D.FillRoundRect(Drop, Sc(3), Theme('bg.secondary'));
        D2D.DrawRoundRectOutlineEx(Drop, Sc(3), Accent, DashStroke([3, 2]), 1, 1);
        Bar(38, 19, 24, 7, Accent);
        for var I := 0 to 2 do
          Bar(7 + I * 30, 44, 26, 15, Line);
      end;
    ssFolders:
      begin
        Bar(5, 5, 20, 6, Accent);
        Bar(28, 5, 12, 6, Line);
        Bar(1, 15, 98, 1, Pale);
        for var I := 0 to 4 do
          Bar(if (I = 0) or (I = 4) then 5 else 10, 21 + I * 8, 16, 3, Line);
        Bar(31, 16, 1, 49, Pale);
        for var I := 0 to 4 do
          Bar(36, 21 + I * 8, 28, 3, Line);
        Bar(69, 16, 1, 49, Pale);
        Bar(74, 21, 12, 12, Accent);
        Bar(74, 38, 21, 3, Line);
        Bar(74, 45, 15, 3, Line);
      end;
  end;
  D2D.DrawRoundRectOutline(AArea, Sc(4), Line);
end;

procedure TStyleBox.DoPaintD2D(ACanvas: TD2DCanvas);
begin
  D2D.Clear(ParentBgColor);
  var Area := ClientRect;
  Area.Inflate(-1, -1);
  if Hot then
    D2D.FillRoundRect(Area, Sc(6), Theme('bg.secondary'));
  if FChosen then
    D2D.DrawRoundRectOutline(Area, Sc(6), Theme('accent'), 1, 2)
  else if Focused then
    D2D.DrawRoundRectOutline(Area, Sc(6), Theme('border.emphasis'));
  DrawPicture(Rect(Sc(Edge), Sc(Edge), ClientWidth - Sc(Edge), Sc(Edge + PictureHeight)));
  D2D.SetFont(Font.Name, 9, FChosen);
  D2D.DrawTextRect(Rect(0, Sc(Edge + PictureHeight), ClientWidth, ClientHeight - Sc(2)), Tr(StartStyleNames[FStyle]),
    taCenter, Theme('text'), 1, 0);
end;

{ ---- TStyleBoxes ---- }

constructor TStyleBoxes.CreateFor(AStyle: TStartStyle);
begin
  inherited Create(nil);
  { else the popup leaves the focus where it was }
  TabStop := True;
  FChosen := AStyle;
  var Left := Edge;
  for var Style := Low(TStartStyle) to High(TStartStyle) do
  begin
    var Box := TStyleBox.Create(Self);
    Box.FStyle := Style;
    Box.FChosen := Style = AStyle;
    Box.OnPress := BoxPress;
    Box.OnKeyDown := BoxKeyDown;
    Box.SetBounds(Left, Edge, BoxWidth, BoxHeight);
    Box.Parent := Self;
    FBoxes[Style] := Box;
    Left := Left + BoxWidth + 4;
  end;
  SetBounds(0, 0, Left - 4 + Edge, BoxHeight + 2 * Edge);
end;

function TStyleBoxes.PaintedBgColor: TColor;
begin
  Result := Theme('bg');
end;

procedure TStyleBoxes.DoPaintD2D(ACanvas: TD2DCanvas);
begin
  D2D.Clear(PaintedBgColor);
  D2D.DrawRoundRectOutline(ClientRect, 0, Theme('border'));
end;

procedure TStyleBoxes.DoEnter;
begin
  inherited;
  FBoxes[FChosen].SetFocus;
end;

procedure TStyleBoxes.BoxPress(Sender: TObject);
begin
  FChosen := (Sender as TStyleBox).FStyle;
  FPressed := True;
  FPopup.ClosePopup;
end;

procedure TStyleBoxes.BoxKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if Key = VK_ESCAPE then
  begin
    Key := 0;
    FPopup.ClosePopup;
    Exit;
  end;
  var Next := Ord((Sender as TStyleBox).FStyle);
  if Key = VK_LEFT then
    Dec(Next)
  else if Key = VK_RIGHT then
    Inc(Next)
  else
    Exit;
  Key := 0;
  if (Next >= Ord(Low(TStartStyle))) and (Next <= Ord(High(TStartStyle))) then
    FBoxes[TStartStyle(Next)].SetFocus;
end;

function ChooseStartStyle(AButton: TControl; var AStyle: TStartStyle): Boolean;
begin
  var Boxes := TStyleBoxes.CreateFor(AStyle);
  var Popup := TPopupControl.CreatePopup(Boxes);
  try
    Boxes.FPopup := Popup;
    Popup.Opener := AButton;
    var Place := AButton.ClientToScreen(Point(0, Round(AButton.Height) + 2));
    Popup.ShowAt(Place.X, Place.Y);
    Result := Boxes.FPressed and (Boxes.FChosen <> AStyle);
    if Result then
      AStyle := Boxes.FChosen;
  finally
    Popup.Free;
  end;
end;

end.
