unit SecretsForm;

{ What was found in the files that are about to be compressed (LumiZip.Secrets). Nothing is changed here: one goes on
  or does not. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  Vcl.Forms,
  Vcl.Base.Controls,
  Vcl.Labels,
  Vcl.ListView,
  Vcl.Panel,
  Vcl.Buttons,
  LumiZip.Sources,
  LumiZip.Secrets,
  Vcl.Shell.ShellCtrls,
  LumiZip.FileViews,
  LumiZip.DialogForms;
{$ENDREGION}

type
  TSecretsWindow = class(TDialogForm)
  published
    SummaryLabel: TLabel;
    HintLabel: TLabel;
    List: TListView;
    ShowButton: TButton;
    GoButton: TButton;
    CancelButton: TButton;
    procedure WindowShow(Sender: TObject);
    procedure ListSelect(Sender: TObject);
    procedure ListDblClick(ASender: TObject; AIndex: Integer);
    procedure ShowClick(Sender: TObject);
  private
    { a row is the place in it }
    FFindings: TSecretFindings;
  end;

{ looks through what APaths and AFilter put into an archive. True: nothing was found, or it is to be compressed all the
  same }
function ConfirmSecrets(const APaths: TArray<string>; const AFilter: TSourceFilter): Boolean;
{ '줄 12' is not said: the number, or nothing for a name }
function FindingText(const AFinding: TSecretFinding): string;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  LumiZip.Types,
  LumiZip.Zip,
  LumiZip.Shell,
  ProgressForm;
{$ENDREGION}

{$R *.form}

function FindingText(const AFinding: TSecretFinding): string;
begin
  Result := Tr(AFinding.What);
  if AFinding.Count > 1 then
    Result := Result + Format(Tr(' (%s곳)'), [NumberText(AFinding.Count)]);
end;

function ConfirmSecrets(const APaths: TArray<string>; const AFilter: TSourceFilter): Boolean;
begin
  var Paths := APaths;
  var Filter := AFilter;
  var Findings: TSecretFindings := nil;
  var Outcome := RunJob(Tr('민감 정보 검사'),
    procedure(AState: TJobState)
    begin
      Findings := FindSecrets(CollectSources(Paths, '', Filter, True, True, AState), AState);
    end, Default(TJobOptions), var Problems);
  if Outcome = joCancelled then
    Exit(False);
  if Findings = nil then
    Exit(True);
  var Window := TSecretsWindow.Create(nil);
  try
    Window.FFindings := Findings;
    Result := Window.ShowModal = 1;
  finally
    Window.Free;
  end;
end;

procedure TSecretsWindow.WindowShow(Sender: TObject);
begin
  List.HeaderSort := False;
  SummaryLabel.Caption := Format(Tr('민감 정보로 보이는 것이 파일 %s개에 있습니다.'), [NumberText(SecretFileCount(FFindings))]);
  List.BeginUpdate;
  List.Items.BeginUpdate;
  try
    List.ClearItems;
    for var Finding in FFindings do
    begin
      var Item := List.AddItem(ExtractFileName(Finding.Path));
      Item.ImageIndex := FileIconIndex(Finding.Path, False);
      Item.SubItems.Add(if Finding.Line > 0 then IntToStr(Finding.Line) else '');
      Item.SubItems.Add(FindingText(Finding));
      Item.SubItems.Add(ExtractFileDir(Finding.Path));
    end;
  finally
    List.Items.EndUpdate;
    List.EndUpdate;
  end;
  ListSelect(nil);
end;

procedure TSecretsWindow.ListSelect(Sender: TObject);
begin
  ShowButton.Enabled := (List.SelectedIndex >= 0) and (List.SelectedIndex <= High(FFindings));
end;

procedure TSecretsWindow.ListDblClick(ASender: TObject; AIndex: Integer);
begin
  if (AIndex >= 0) and (AIndex <= High(FFindings)) then
    ShowInFolder(FFindings[AIndex].Path);
end;

procedure TSecretsWindow.ShowClick(Sender: TObject);
begin
  ListDblClick(nil, List.SelectedIndex);
end;

end.
