unit ConflictForm;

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
  TConflictWindow = class(TDialogForm)
  published
    Message: TLabel;
    ExistingTitle: TLabel;
    ExistingPath: TLabel;
    ExistingInfo: TLabel;
    NewTitle: TLabel;
    NewPath: TLabel;
    NewInfo: TLabel;
    ForAllCheck: TCheckBox;
    SkipButton: TButton;
    OverwriteButton: TButton;
    RenameButton: TButton;
    StopButton: TButton;
  end;

{ caAsk: the user wants to stop the whole job }
function AskConflict(const AQuestion: TConflictQuestion; out AForAll: Boolean): TConflictAction;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang;
{$ENDREGION}

{$R *.form}

const
  { the buttons' ModalResult in the form file }
  ResultSkip = 101;
  ResultOverwrite = 102;
  ResultRename = 103;

function InfoText(ASize: Int64; AModified: TDateTime): string;
begin
  Result := if ASize >= 0 then Format(Tr('%s (%.0n 바이트)'), [SizeText(ASize), ASize * 1.0]) else '';
  if AModified > 0 then
    Result := Result + '    ' + FormatDateTime('yyyy-mm-dd hh:nn:ss', AModified);
end;

function AskConflict(const AQuestion: TConflictQuestion; out AForAll: Boolean): TConflictAction;
begin
  var Window := TConflictWindow.Create(nil);
  try
    Window.ExistingPath.Caption := AQuestion.ExistingPath;
    Window.ExistingInfo.Caption := InfoText(AQuestion.ExistingSize, AQuestion.ExistingModified);
    if AQuestion.Adding then
      Window.NewTitle.Caption := Tr('추가할 파일');
    Window.NewPath.Caption := AQuestion.ItemPath;
    Window.NewInfo.Caption := InfoText(AQuestion.ItemSize, AQuestion.ItemModified);
    Window.RenameButton.Hint := ExtractFileName(AQuestion.RenamedTo);
    case Window.ShowModal of
      ResultSkip: Result := caSkip;
      ResultOverwrite: Result := caOverwrite;
      ResultRename: Result := caRename;
    else
      Result := caAsk;
    end;
    AForAll := Window.ForAllCheck.Checked;
  finally
    Window.Free;
  end;
end;

end.
