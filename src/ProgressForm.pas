unit ProgressForm;

{ A job on a thread of its own with this window in front of it. RunJob is all that the other units use. }

interface

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Classes,
  System.Diagnostics,
  Vcl.Forms,
  Vcl.Labels,
  Vcl.Memo,
  Vcl.Panel,
  Vcl.Buttons,
  Vcl.RangeControls,
  Vcl.Timers,
  LumiZip.Types,
  Vcl.TaskbarProgress,
  LumiZip.DialogForms;
{$ENDREGION}

type
  TJobOutcome = (joDone, joProblems, joCancelled);

  TJobOptions = record
    { stay after a job without problems until the user closes the window }
    KeepOpen: Boolean;
    { nobody is there to answer: no questions, no window that waits }
    Silent: Boolean;
    { tried before the user is asked; '': those the user keeps are }
    Password: string;
  end;

  TProgressWindow = class(TDialogForm)
  published
    TitleLabel: TLabel;
    CurrentLabel: TLabel;
    Bar: TProgressBar;
    SizeLabel: TLabel;
    TimeLabel: TLabel;
    ProblemMemo: TMemo;
    PauseButton: TButton;
    StopButton: TButton;
    Ticker: TTimer;
    procedure WindowShow(Sender: TObject);
    procedure WindowCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure PauseClick(Sender: TObject);
    procedure StopClick(Sender: TObject);
    procedure TickerTick(Sender: TObject);
  private
    FState: TJobState;
    FWorker: TThread;
    FWatch: TStopwatch;
    FOptions: TJobOptions;
    FEnded: Boolean;
    FCancelled: Boolean;
    { when ShowState ran last, by FWatch }
    FShown: Int64;
    { the stage of the job that is shown, and when it began }
    FStage: Integer;
    FStageStart: Int64;
    { nil: nobody looks }
    FTaskbar: TTaskbarProgress;
    procedure ShowState;
    procedure ShowOnTaskbar;
    procedure JobEnded;
    function AskConflict(const AQuestion: TConflictQuestion; out AForAll: Boolean): TConflictAction;
    function AskError(const APath, AReason: string; out AForAll: Boolean): TErrorAction;
    function AskSpace(const AQuestion: TSpaceQuestion): TSpaceAction;
    function AskPassword(const AArchive: string; ARetry: Boolean; var APassword: string): Boolean;
  public
    destructor Destroy; override;
  end;

var
  { a job that Explorer's menu or a script started: its window does not take the keyboard from what the user does.
    Questions do, they want an answer }
  ProgressInBackground: Boolean = False;
  { told the problems of every job that had some: a script has no window to read them in }
  OnJobProblems: TProc<TArray<string>> = nil;

{ runs AWork and waits for it. A short job shows no window; a job with problems leaves it open to show them }
function RunJob(const ATitle: string; const AWork: TProc<TJobState>): TJobOutcome; overload;
function RunJob(const ATitle: string; const AWork: TProc<TJobState>; const AOptions: TJobOptions;
  out AProblems: TArray<string>): TJobOutcome; overload;

implementation

{$REGION 'uses'}
uses
  LumiZip.Lang,
  System.Math,
  System.SyncObjs,
  Winapi.Windows,
  LumiZip.Preview,
  LumiZip.Settings,
  ConflictForm,
  ErrorForm,
  ReclaimForm,
  PasswordForm;
{$ENDREGION}

{$R *.form}

const
  { a job this short is over before a window could be read }
  QuietTime = 250;
  { nobody waits for the window of a script's job }
  SilentQuietTime = 1000;
  { the ticker is faster: it has to see at once that the job has ended }
  ShowInterval = 100;
  ProblemsHeight = 392;

function RunJob(const ATitle: string; const AWork: TProc<TJobState>): TJobOutcome;
begin
  Result := RunJob(ATitle, AWork, Default(TJobOptions), var Problems);
end;

function RunJob(const ATitle: string; const AWork: TProc<TJobState>; const AOptions: TJobOptions;
  out AProblems: TArray<string>): TJobOutcome;
begin
  { an archive is read by one at a time }
  StopPreview;
  var State := TJobState.Create;
  var Options := AOptions;
  var Worker: TThread := nil;
  { made only when it is to be shown: that takes longer than many a job }
  var Window: TProgressWindow := nil;
  { a question needs the window at once }
  var Asking := TEvent.Create(nil, True, False, '');
  var WindowMade := TEvent.Create(nil, True, False, '');
  var WindowToAsk: TFunc<TProgressWindow> := function: TProgressWindow
    begin
      Asking.SetEvent;
      WindowMade.WaitFor(INFINITE);
      if Window = nil then
        raise EJobCancelled.Create('');
      Result := Window;
    end;
  try
    State.Title := ATitle;
    var Watch := TStopwatch.StartNew;
    State.OnConflict := function(const AQuestion: TConflictQuestion; out AForAll: Boolean): TConflictAction
      begin
        AForAll := True;
        Result := if Options.Silent then caSkip else WindowToAsk().AskConflict(AQuestion, AForAll);
      end;
    State.OnError := function(const APath, AReason: string; out AForAll: Boolean): TErrorAction
      begin
        AForAll := True;
        Result := if Options.Silent then eaSkip else WindowToAsk().AskError(APath, AReason, AForAll);
      end;
    if not Options.Silent then
      State.OnSpace := function(const AQuestion: TSpaceQuestion): TSpaceAction
        begin
          Result := WindowToAsk().AskSpace(AQuestion);
        end;
    State.OnPassword := function(const AArchive: string; ARetry: Boolean; var APassword: string): Boolean
      begin
        if (Options.Password <> '') and not ARetry then
        begin
          APassword := Options.Password;
          Exit(True);
        end;
        Result := not Options.Silent and WindowToAsk().AskPassword(AArchive, ARetry, APassword);
      end;

    { a password that was given is meant: no other is tried in its place }
    if Options.Password = '' then
      State.KnownPasswords := Settings.KnownPasswords;

    var WasCancelled := False;
    Worker := TThread.CreateAnonymousThread(
      procedure
      begin
        try
          AWork(State);
        except
          on Problem: EJobCancelled do
            { nobody was there to give the password: that is a problem, not a user who stopped it }
            if Options.Silent and not State.Cancelled then
              State.AddProblem(Problem.Message)
            else
              WasCancelled := True;
          on Problem: Exception do
            State.AddProblem(Problem.Message);
        end;
      end);
    Worker.FreeOnTerminate := False;
    Worker.Start;
    var Signals: array[0..1] of THandle := [Worker.Handle, Asking.Handle];
    var Outcome := WaitForMultipleObjects(2, @Signals[0], False, if Options.Silent then SilentQuietTime else QuietTime);
    var StaysOpen: TFunc<Boolean> := function: Boolean
      begin
        Result := Options.KeepOpen or not Options.Silent and ((State.ProblemCount > 0) or (State.Notes <> nil));
      end;
    if (Outcome <> WAIT_OBJECT_0) or StaysOpen() then
    begin
      Window := TProgressWindow.Create(nil);
      Window.ShowActivated := not ProgressInBackground;
      Window.FState := State;
      Window.FOptions := Options;
      Window.FWatch := Watch;
      Window.FWorker := Worker;
      WindowMade.SetEvent;
      { it may have ended in the meantime }
      if (WaitForSingleObject(Worker.Handle, 0) <> WAIT_OBJECT_0) or StaysOpen() then
        Window.ShowModal;
    end;
    Worker.WaitFor;

    AProblems := State.Problems;
    if (AProblems <> nil) and Assigned(OnJobProblems) then
      OnJobProblems(AProblems);
    Result := if WasCancelled then joCancelled else if AProblems <> nil then joProblems else joDone;
  finally
    WindowMade.SetEvent;
    Worker.Free;
    Window.Free;
    Asking.Free;
    WindowMade.Free;
    State.Free;
  end;
end;

destructor TProgressWindow.Destroy;
begin
  FTaskbar.Free;
  inherited;
end;

procedure TProgressWindow.ShowOnTaskbar;
begin
  if FTaskbar = nil then
    Exit;
  var Failed := FEnded and not FCancelled and (FState.ProblemCount > 0);
  { a window that stays open after its job has nothing to say but problems }
  if FEnded and not Failed then
    FTaskbar.Show(tpNone, 0)
  else if Failed then
    FTaskbar.Show(tpError, 100)
  else if FState.Paused then
    FTaskbar.Show(tpPaused, FState.Percent)
  else if FState.Measured then
    FTaskbar.Show(tpNormal, FState.Percent)
  else
    FTaskbar.Show(tpBusy, 0);
end;

procedure TProgressWindow.WindowShow(Sender: TObject);
begin
  if not FOptions.Silent then
    FTaskbar := TTaskbarProgress.Create(Handle);
  ShowState;
end;

procedure TProgressWindow.ShowState;
begin
  FShown := FWatch.ElapsedMilliseconds;
  if FState.Stage <> FStage then
  begin
    { the first one began with the job }
    if FStage > 0 then
      FStageStart := FShown;
    FStage := FState.Stage;
  end;
  var Percent := if FEnded and not FCancelled then 100 else FState.Percent;
  TitleLabel.Caption := FState.Title;
  CurrentLabel.Caption := FState.Current;
  Bar.Indeterminate := not FState.Measured and not FEnded;
  Bar.Position := Percent;
  ShowOnTaskbar;

  var Seconds := FShown / 1000;
  var Done := FState.Done;
  var Amounts: TArray<string> := nil;
  if FState.Items > 1 then
    Amounts := [FormatFloat('#,##0', Min(FState.ItemsDone, FState.Items)) + ' / ' + FormatFloat('#,##0', FState.Items) + Tr('개')];
  if FState.Total > 0 then
    Amounts := Amounts + [Format('%s / %s', [SizeText(Done), SizeText(FState.Total)])];
  SizeLabel.Caption := string.Join('    ', Amounts);
  var Text := Format(Tr('경과 시간: %s'), [FormatDateTime('nn:ss', Seconds / SecsPerDay)]);
  var StageSeconds := (FShown - FStageStart) / 1000;
  if StageSeconds > 1 then
  begin
    if Done > 0 then
      Text := Text + Format(Tr('    속도: %s/초'), [SizeText(Round(Done / StageSeconds))]);
    var Fraction := FState.Fraction;
    if not FEnded and (Fraction > 0) and (Fraction < 1) then
      Text := Text + Format(Tr('    남은 시간: %s'), [FormatDateTime('nn:ss', StageSeconds * (1 - Fraction) / Fraction / SecsPerDay)]);
  end;
  TimeLabel.Caption := Text;
end;

procedure TProgressWindow.TickerTick(Sender: TObject);
begin
  if FEnded or (FWorker = nil) then
    Exit;
  if WaitForSingleObject(FWorker.Handle, 0) = WAIT_OBJECT_0 then
    JobEnded
  else if not FState.Paused and (FWatch.ElapsedMilliseconds - FShown >= ShowInterval) then
    ShowState;
end;

procedure TProgressWindow.JobEnded;
begin
  FEnded := True;
  FCancelled := FState.Cancelled;
  FWatch.Stop;
  ShowState;
  var HasProblems := (FState.ProblemCount > 0) and not FCancelled;
  var Lines := FState.Problems + FState.Notes;
  if FOptions.Silent or FCancelled or ((Lines = nil) and not FOptions.KeepOpen) then
  begin
    ModalResult := 1;
    Exit;
  end;

  CurrentLabel.Caption := if HasProblems then Format(Tr('문제가 %s개 있습니다.'), [NumberText(FState.ProblemCount)])
    else Tr('작업을 마쳤습니다.');
  PauseButton.Visible := False;
  StopButton.Caption := Tr('닫기');
  if Lines <> nil then
  begin
    ProblemMemo.Text := string.Join(sLineBreak, Lines);
    ProblemMemo.Visible := True;
    ClientHeight := ProblemsHeight;
  end;
end;

procedure TProgressWindow.PauseClick(Sender: TObject);
begin
  FState.Paused := not FState.Paused;
  PauseButton.Caption := if FState.Paused then Tr('계속') else Tr('일시 정지');
  if FState.Paused then
    FWatch.Stop
  else
    FWatch.Start;
  ShowOnTaskbar;
end;

procedure TProgressWindow.StopClick(Sender: TObject);
begin
  if FEnded then
    ModalResult := 1
  else
    FState.Cancel;
end;

procedure TProgressWindow.WindowCloseQuery(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := FEnded;
  if not FEnded then
    FState.Cancel;
end;

function TProgressWindow.AskConflict(const AQuestion: TConflictQuestion; out AForAll: Boolean): TConflictAction;
type
  TAnswer = record
    Action: TConflictAction;
    ForAll: Boolean;
  end;
begin
  var Question := AQuestion;
  var Fallback: TAnswer;
  Fallback.Action := caSkip;
  Fallback.ForAll := True;
  var Answer := RunOnUiAndWait<TAnswer>(
    function: TAnswer
    begin
      Result.Action := ConflictForm.AskConflict(Question, Result.ForAll);
      if Result.Action = caAsk then
        FState.Cancel;
    end, Fallback);
  AForAll := Answer.ForAll;
  Result := Answer.Action;
end;

function TProgressWindow.AskError(const APath, AReason: string; out AForAll: Boolean): TErrorAction;
type
  TAnswer = record
    Action: TErrorAction;
    ForAll: Boolean;
  end;
begin
  var Path := APath;
  var Reason := AReason;
  var Fallback: TAnswer;
  Fallback.Action := eaSkip;
  Fallback.ForAll := True;
  var Answer := RunOnUiAndWait<TAnswer>(
    function: TAnswer
    begin
      Result.Action := ErrorForm.AskError(Path, Reason, Result.ForAll);
    end, Fallback);
  AForAll := Answer.ForAll;
  Result := Answer.Action;
end;

function TProgressWindow.AskSpace(const AQuestion: TSpaceQuestion): TSpaceAction;
begin
  var Question := AQuestion;
  Result := RunOnUiAndWait<TSpaceAction>(
    function: TSpaceAction
    begin
      Result := ReclaimForm.AskSpace(Question);
      if (Result = saReclaim) and Assigned(Question.Release) then
        Question.Release();
    end, saStop);
end;

function TProgressWindow.AskPassword(const AArchive: string; ARetry: Boolean; var APassword: string): Boolean;
begin
  var Answer := RunOnUiAndWait<TArray<string>>(
    function: TArray<string>
    begin
      Result := if PasswordForm.AskPassword(ExtractFileName(AArchive), ARetry, var Password) then [Password] else nil;
    end, nil);
  Result := Answer <> nil;
  if Result then
    APassword := Answer[0];
end;

end.
