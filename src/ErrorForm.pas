unit ErrorForm;

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  Vcl.Forms,
  Vcl.Labels,
  Vcl.CheckControls,
  Vcl.Panel,
  Vcl.Buttons,
  LumiZip.Types,
  LumiZip.DialogForms;
{$ENDREGION}

type
  TErrorWindow = class(TDialogForm)
  published
    Message: TLabel;
    PathLabel: TLabel;
    ReasonLabel: TLabel;
    ForAllCheck: TCheckBox;
    RetryButton: TButton;
    SkipButton: TButton;
    StopButton: TButton;
  end;

{ AForAll: later errors are skipped without a question }
function AskError(const APath, AReason: string; out AForAll: Boolean): TErrorAction;

implementation

{$R *.form}

const
  { the buttons' ModalResult in the form file }
  ResultRetry = 101;
  ResultSkip = 102;

function AskError(const APath, AReason: string; out AForAll: Boolean): TErrorAction;
begin
  var Window := TErrorWindow.Create(nil);
  try
    Window.PathLabel.Caption := APath;
    Window.ReasonLabel.Caption := AReason.Trim;
    case Window.ShowModal of
      ResultRetry: Result := eaRetry;
      ResultSkip: Result := eaSkip;
    else
      Result := eaStop;
    end;
    AForAll := (Result = eaSkip) and Window.ForAllCheck.Checked;
  finally
    Window.Free;
  end;
end;

end.
