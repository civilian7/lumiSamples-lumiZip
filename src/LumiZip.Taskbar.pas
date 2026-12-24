unit LumiZip.Taskbar;

{ How far a job is, on the program's button in the taskbar }

interface

{$REGION 'uses'}
uses
  Win32.Core.Shell,
  Winapi.Windows;
{$ENDREGION}

type
  TTaskbarState = (tsNone, tsBusy, tsNormal, tsPaused, tsError);

  TTaskbarProgress = class
  private
    FList: ITaskbarList3;
    FWindow: HWND;
    FState: TTaskbarState;
    FPercent: Integer;
  public
    { AWindow: any of the program; the button may be that of the window it belongs to }
    constructor Create(AWindow: HWND);
    { the button is as it was }
    destructor Destroy; override;
    procedure Show(AState: TTaskbarState; APercent: Integer);
  end;

implementation

{$REGION 'uses'}
uses
  System.SysUtils,
  Winapi.ActiveX,
  Win32.UI.Shell;
{$ENDREGION}

constructor TTaskbarProgress.Create(AWindow: HWND);
const
  TaskbarListClass: TGUID = '{56FDF344-FD6D-11D0-958A-006097C9A090}';
begin
  inherited Create;
  FWindow := GetAncestor(AWindow, GA_ROOTOWNER);
  if (FWindow = 0) or not IsWindowVisible(FWindow) then
    FWindow := AWindow;
  { without a taskbar (another shell) there is just nothing to show }
  if Failed(CoCreateInstance(TaskbarListClass, nil, CLSCTX_INPROC_SERVER, ITaskbarList3, FList)) or
    (FList <> nil) and Failed(FList.HrInit) then
    FList := nil;
end;

destructor TTaskbarProgress.Destroy;
begin
  Show(tsNone, 0);
  inherited;
end;

procedure TTaskbarProgress.Show(AState: TTaskbarState; APercent: Integer);
begin
  if (FList = nil) or (AState = FState) and (APercent = FPercent) then
    Exit;
  var Flag := TBPF_NOPROGRESS;
  case AState of
    tsBusy: Flag := TBPF_INDETERMINATE;
    tsNormal: Flag := TBPF_NORMAL;
    tsPaused: Flag := TBPF_PAUSED;
    tsError: Flag := TBPF_ERROR;
    tsNone: ;
  end;
  if AState <> FState then
    FList.SetProgressState(FWindow, Flag);
  { a value ends the state "busy" }
  if AState in [tsNormal, tsPaused, tsError] then
    FList.SetProgressValue(FWindow, APercent, 100);
  FState := AState;
  FPercent := APercent;
end;

end.
