unit DropForm;

{ What to do with files that were dropped on the window. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  Vcl.Forms,
  Vcl.Labels,
  Vcl.Panel,
  Vcl.Buttons,
  LumiZip.DialogForms;
{$ENDREGION}

type
  TDropAction = (daNone, daOpen, daCreate, daAdd);

  TDropWindow = class(TDialogForm)
  published
    NameLabel: TLabel;
    OpenButton: TButton;
    CreateButton: TButton;
    AddButton: TButton;
    CancelButton: TButton;
  end;

function AskDrop(const AFiles: TArray<string>; ACanOpen, ACanAdd: Boolean): TDropAction;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  LumiZip.Types;
{$ENDREGION}

{$R *.form}

const
  { the buttons' ModalResult in the form file }
  ResultOpen = 101;
  ResultCreate = 102;
  ResultAdd = 103;

function AskDrop(const AFiles: TArray<string>; ACanOpen, ACanAdd: Boolean): TDropAction;
begin
  var Window := TDropWindow.Create(nil);
  try
    Window.NameLabel.Caption := ExtractFileName(AFiles[0]) +
      (if Length(AFiles) > 1 then Format(Tr(' 외 %s개'), [NumberText(Length(AFiles) - 1)]) else '');
    Window.OpenButton.Enabled := ACanOpen;
    Window.AddButton.Enabled := ACanAdd;
    case Window.ShowModal of
      ResultOpen: Result := daOpen;
      ResultCreate: Result := daCreate;
      ResultAdd: Result := daAdd;
    else
      Result := daNone;
    end;
  finally
    Window.Free;
  end;
end;

end.
