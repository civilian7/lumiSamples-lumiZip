unit RecoveryForm;

{ Makes the recovery file of an archive that is there already. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  Vcl.Forms,
  Vcl.Labels,
  Vcl.Edit,
  Vcl.ComboBox,
  Vcl.Panel,
  Vcl.Buttons,
  LumiZip.DialogForms;
{$ENDREGION}

const
  StandardRecovery = 10;

type
  TRecoveryWindow = class(TDialogForm)
  published
    ArchiveLabel: TLabel;
    ArchiveEdit: TEdit;
    ArchiveButton: TButton;
    PercentLabel: TLabel;
    PercentCombo: TComboBox;
    PercentNote: TLabel;
    ResultLabel: TLabel;
    StartButton: TButton;
    CloseButton: TButton;
    procedure WindowDropFiles(Sender: TObject; const AFiles: TArray<string>; X, Y: Single);
    procedure ArchiveClick(Sender: TObject);
    procedure ArchiveChange(Sender: TObject);
    procedure StartClick(Sender: TObject);
  end;

procedure MakeRecoveryWithDialog(const AFileName: string);

{ how much may be damaged; ANone: with one for no recovery file, which is chosen then }
procedure FillRecoveryChoices(ACombo: TComboBox; ANone: Boolean);
procedure ShowRecoveryChoice(ACombo: TComboBox; APercent: Integer);
function RecoveryChoice(ACombo: TComboBox): Integer;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.IOUtils,
  Vcl.Dialogs,
  LumiZip.Types,
  LumiZip.Volumes,
  LumiZip.Recovery,
  LumiZip.Operations,
  ProgressForm;
{$ENDREGION}

{$R *.form}

const
  Percents: array[0..6] of Integer = (3, 5, 10, 20, 30, 50, 100);

procedure FillRecoveryChoices(ACombo: TComboBox; ANone: Boolean);
begin
  if ANone then
    ACombo.Items.Add(Tr('만들지 않음'));
  for var Percent in Percents do
    ACombo.Items.Add(IntToStr(Percent) + '%');
  ACombo.ItemIndex := 0;
end;

procedure ShowRecoveryChoice(ACombo: TComboBox; APercent: Integer);
begin
  { a profile may have been written with another number: the next larger one }
  var First := ACombo.Items.Count - Length(Percents);
  ACombo.ItemIndex := if APercent <= 0 then 0 else ACombo.Items.Count - 1;
  if APercent > 0 then
    for var I := High(Percents) downto 0 do
      if Percents[I] >= APercent then
        ACombo.ItemIndex := First + I;
end;

function RecoveryChoice(ACombo: TComboBox): Integer;
begin
  var Index := ACombo.ItemIndex - (ACombo.Items.Count - Length(Percents));
  Result := if Index < 0 then 0 else Percents[Index];
end;

procedure MakeRecoveryWithDialog(const AFileName: string);
begin
  var Window := TRecoveryWindow.Create(nil);
  try
    FillRecoveryChoices(Window.PercentCombo, False);
    ShowRecoveryChoice(Window.PercentCombo, StandardRecovery);
    Window.ArchiveEdit.Text := AFileName;
    Window.ArchiveChange(nil);
    Window.ShowModal;
  finally
    Window.Free;
  end;
end;

procedure TRecoveryWindow.WindowDropFiles(Sender: TObject; const AFiles: TArray<string>; X, Y: Single);
begin
  ArchiveEdit.Text := AFiles[0];
  ArchiveChange(nil);
end;

procedure TRecoveryWindow.ArchiveClick(Sender: TObject);
begin
  var Dialog := TOpenDialog.Create(nil);
  try
    Dialog.Filter := Tr('모든 파일|*.*');
    if Dialog.Execute then
    begin
      ArchiveEdit.Text := Dialog.FileName;
      ArchiveChange(nil);
    end;
  finally
    Dialog.Free;
  end;
end;

procedure TRecoveryWindow.ArchiveChange(Sender: TObject);
begin
  var Name := ArchiveEdit.Text.Trim;
  StartButton.Enabled := (Name <> '') and FileExists(Name);
  PercentNote.Caption := '';
  ResultLabel.Caption := '';
  if not StartButton.Enabled then
    Exit;
  var Total: Int64 := 0;
  for var Part in TVolumes.PartsOf(ExpandFileName(Name)) do
    Inc(Total, TFile.GetSize(Part));
  PercentNote.Caption := Tr('복구 파일 크기: 약 %s', [SizeText(Total * RecoveryChoice(PercentCombo) div 100)]);
  ResultLabel.Caption := (if FileExists(RecoveryNameOf(Name)) then Tr('이미 있는 복구 파일을 바꿉니다: ')
    else Tr('만들 파일: ')) + ExtractFileName(RecoveryNameOf(Name));
end;

procedure TRecoveryWindow.StartClick(Sender: TObject);
begin
  if MakeRecovery([ArchiveEdit.Text.Trim], RecoveryChoice(PercentCombo), Default(TJobOptions)) = joDone then
    ModalResult := 1;
end;

end.
