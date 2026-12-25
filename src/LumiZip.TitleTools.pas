unit LumiZip.TitleTools;

{ What the main window has in its title bar }

interface

{$REGION 'uses'}
uses
  System.Classes,
  System.UITypes,
  Vcl.Controls,
  Vcl.ExtCtrls,
  Vcl.Labels,
  Vcl.Direct2D;
{$ENDREGION}

const
  SponsorPage = 'https://github.com/sponsors/civilian7';

type
  { what the application has in its title bar, on a ground of its own: a long caption ends before it }
  TTitleTools = class(TCustomControl)
  protected
    function PaintedBgColor: TColor; override;
    procedure DoPaintD2D(ACanvas: TD2DCanvas); override;
  end;

  { to the sponsors' page: a heart and a word on a ground of its colour, as the chip of the program }
  TSponsorLink = class(TLinkLabel)
  private
    FHot: Boolean;
    procedure CMMouseEnter(var Message: TMessage); message CM_MOUSEENTER;
    procedure CMMouseLeave(var Message: TMessage); message CM_MOUSELEAVE;
  protected
    procedure DoPaintD2D(ACanvas: TD2DCanvas); override;
  public
    constructor Create(AOwner: TComponent); override;
    { in the language of now, and as wide as the text }
    procedure RenewText;
  end;

  { the name and version of this program: a click opens the menu. Its ground blinks while there is a new version }
  TProgramChip = class(TCustomControl)
  private
    FText: string;
    FNewVersion: string;
    FHot: Boolean;
    FPhase: Integer;
    FTimer: TTimer;
    procedure Blink(Sender: TObject);
    procedure SetNewVersion(const AValue: string);
    procedure CMMouseEnter(var Message: TMessage); message CM_MOUSEENTER;
    procedure CMMouseLeave(var Message: TMessage); message CM_MOUSELEAVE;
  protected
    procedure DoPaintD2D(ACanvas: TD2DCanvas); override;
  public
    constructor Create(AOwner: TComponent); override;
    { as wide as the text }
    procedure ShowText(const AText: string);
    { '' none }
    property NewVersion: string read FNewVersion write SetNewVersion;
    property OnClick;
  end;

  { the path of the archive after it, on a ground that hides the caption of the window. The window can be moved by it }
  TTitlePath = class(TTitleTools)
  private
    FText: string;
    procedure SetText(const AValue: string);
  protected
    procedure DoPaintD2D(ACanvas: TD2DCanvas); override;
  public
    property Text: string read FText write SetText;
  end;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.Types,
  Winapi.Windows,
  Vcl.Base.Forms,
  Vcl.Style,
  Vcl.Svg,
  Vcl.Themes,
  Vcl.AnimEngine,
  Vcl.ButtonRender,
  Vcl.Forms;
{$ENDREGION}

const
  ChipPadding = 11;
  HeartSize = 12;
  HeartGap = 5;
  { the arrow of a link that leaves the program }
  LinkArrow = '  ↗';
  { #DB61A2, that of GitHub Sponsors }
  SponsorColor = TColor($00A261DB);

function TTitleTools.PaintedBgColor: TColor;
begin
  Result := Theme('bg.secondary');
  if Parent is TTitleBar then
  begin
    { $RRGGBB }
    var Ground := TTitleBar(Parent).ComputedStyle.Background.Rgb;
    Result := TColor(RGB(Byte(Ground shr 16), Byte(Ground shr 8), Byte(Ground)));
  end;
end;

procedure TTitleTools.DoPaintD2D(ACanvas: TD2DCanvas);
begin
  D2D.Clear(PaintedBgColor);
end;

constructor TSponsorLink.Create(AOwner: TComponent);
begin
  inherited;
  AutoSize := False;
  Height := 24;
  { as the window's own buttons }
  TabStop := False;
  URL := SponsorPage;
  ShowHint := True;
  RenewText;
end;

procedure TSponsorLink.RenewText;
begin
  Caption := Tr('후원');
  Hint := Tr('lumiZip이 도움이 되었다면 후원으로 응원해 주세요. GitHub Sponsors를 엽니다');
  var Measured := MeasureBegin(CurrentPPI);
  try
    Measured.SetFont(Font.Name, 9, False);
    Width := Measured.TextWidth(Caption + LinkArrow) + Sc(2 * ChipPadding + HeartSize + HeartGap);
  finally
    MeasureEnd;
  end;
  Invalidate;
end;

procedure TSponsorLink.DoPaintD2D(ACanvas: TD2DCanvas);
begin
  D2D.Clear(ParentBgColor);
  var Area := ClientRect;
  D2D.FillRoundRect(Area, Area.Height div 2, BlendColor(ParentBgColor, SponsorColor, if FHot then 0.26 else 0.12));
  TSvgIconRegistry.Draw('heart', D2D, Sc(ChipPadding), (Area.Height - Sc(HeartSize)) div 2, Sc(HeartSize), SponsorColor);
  D2D.SetFont(Font.Name, 9, False);
  D2D.DrawTextRect(Rect(Sc(ChipPadding + HeartSize + HeartGap), 0, Area.Right, Area.Bottom), Caption + LinkArrow, taLeftJustify,
    if FHot then Theme('text') else BlendColor(SponsorColor, Theme('text'), 0.3), 1, 0, False);
end;

procedure TSponsorLink.CMMouseEnter(var Message: TMessage);
begin
  inherited;
  FHot := True;
  Invalidate;
end;

procedure TSponsorLink.CMMouseLeave(var Message: TMessage);
begin
  inherited;
  FHot := False;
  Invalidate;
end;

{ ---- TProgramChip ---- }

const
  BlinkTime = 1600;
  BlinkStep = 80;
  ChevronRoom = 16;

constructor TProgramChip.Create(AOwner: TComponent);
begin
  inherited;
  Height := 24;
  Cursor := crHandPoint;
  { as the window's own buttons }
  TabStop := False;
  ShowHint := True;
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := BlinkStep;
  FTimer.OnTimer := Blink;
end;

procedure TProgramChip.ShowText(const AText: string);
begin
  FText := AText;
  Caption := AText;
  var Measured := MeasureBegin(CurrentPPI);
  try
    Measured.SetFont(Font.Name, 9, False);
    Width := Measured.TextWidth(FText) + Sc(2 * ChipPadding + ChevronRoom);
  finally
    MeasureEnd;
  end;
  Invalidate;
end;

procedure TProgramChip.SetNewVersion(const AValue: string);
begin
  FNewVersion := AValue;
  FPhase := 0;
  { without animations in Windows it only has the other colour }
  FTimer.Enabled := (AValue <> '') and not TAnimEngine.ReducedMotion;
  Invalidate;
end;

procedure TProgramChip.Blink(Sender: TObject);
begin
  FPhase := (FPhase + BlinkStep) mod BlinkTime;
  if IsWindowVisible(Handle) then
    Invalidate;
end;

{ only the ground blinks: the text stays readable }
procedure TProgramChip.DoPaintD2D(ACanvas: TD2DCanvas);
begin
  D2D.Clear(ParentBgColor);
  var Area := ClientRect;
  var Ground := BlendColor(ParentBgColor, Theme('text'), if FHot then 0.15 else 0.08);
  if FNewVersion <> '' then
  begin
    var Wave := 0.5 + 0.5 * Cos(2 * Pi * FPhase / BlinkTime);
    Ground := BlendColor(Ground, Theme('status.success'), 0.1 + 0.4 * Wave);
  end;
  D2D.FillRoundRect(Area, Area.Height div 2, Ground);
  D2D.SetFont(Font.Name, 9, False);
  D2D.DrawTextRect(Rect(Sc(ChipPadding), 0, Area.Right, Area.Bottom), FText, taLeftJustify, Theme('text'), 1, 0, False);
  DrawDropChevronAt(D2D, Area.Right - Sc(ChipPadding + 3), Area.Height div 2, Theme('text.secondary'), CurrentPPI);
end;

procedure TProgramChip.CMMouseEnter(var Message: TMessage);
begin
  inherited;
  FHot := True;
  Invalidate;
end;

procedure TProgramChip.CMMouseLeave(var Message: TMessage);
begin
  inherited;
  FHot := False;
  Invalidate;
end;

{ ---- TTitlePath ---- }

procedure TTitlePath.SetText(const AValue: string);
begin
  FText := AValue;
  Invalidate;
end;

procedure TTitlePath.DoPaintD2D(ACanvas: TD2DCanvas);
begin
  inherited;
  D2D.SetFont(Font.Name, 9, False);
  D2D.DrawTextRect(Rect(Sc(12), 0, Width, Height), FText, taLeftJustify, Theme('text'), 1, 0, True);
end;

end.
