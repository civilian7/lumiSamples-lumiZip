unit LumiZip.Ignore;

{ .gitignore as Git reads it (gitignore(5), and wildmatch.c for the patterns), without case as Git does on Windows. }

interface

type
  { the file of one folder, with those of the folders above it }
  TIgnoreFile = class
  private type
    TRule = record
      Pattern: string;
      Negated: Boolean;
      FolderOnly: Boolean;
      { of the path below the folder, not of a name at any depth }
      WholePath: Boolean;
    end;
  private
    FFolder: string;
    FAbove: TIgnoreFile;
    FRules: TArray<TRule>;
    procedure AddRule(const ALine: string);
  public
    { AFolder\.gitignore; AAbove is not freed with it }
    constructor Create(const AFolder: string; AAbove: TIgnoreFile);
    { APath: a full path below the folder. The folders between are not ignored themselves, else nobody would ask }
    function Ignores(const APath: string; AIsFolder: Boolean): Boolean;
  end;

const
  IgnoreFileName = '.gitignore';

implementation

{$REGION 'uses'}
uses
  System.SysUtils,
  System.StrUtils,
  System.IOUtils,
  System.SafePaths,
  LumiZip.Types;
{$ENDREGION}

type
  { the last two spare the search from trying what cannot match any more }
  TMatchResult = (mrMatch, mrNoMatch, mrAbortAll, mrAbortToStarStar);

function IsInClass(AChar: Char; const AClass: string): Boolean;
begin
  case AClass of
    'alnum': Result := CharInSet(AChar, ['a'..'z', 'A'..'Z', '0'..'9']);
    { everything is in lower case here }
    'alpha', 'lower', 'upper': Result := CharInSet(AChar, ['a'..'z', 'A'..'Z']);
    'blank': Result := CharInSet(AChar, [' ', #9]);
    'cntrl': Result := (AChar < ' ') or (AChar = #127);
    'digit': Result := CharInSet(AChar, ['0'..'9']);
    'graph': Result := (AChar > ' ') and (AChar < #127);
    'print': Result := (AChar >= ' ') and (AChar < #127);
    'punct': Result := (AChar > ' ') and (AChar < #127) and not CharInSet(AChar, ['a'..'z', 'A'..'Z', '0'..'9']);
    'space': Result := CharInSet(AChar, [' ', #9..#13]);
    'xdigit': Result := CharInSet(AChar, ['0'..'9', 'a'..'f', 'A'..'F']);
  else
    Result := False;
  end;
end;

{ '[...]' with APattern at the '['; it is left at the ']'. Both strings end in #0 }
function MatchSet(var APattern: PChar; AChar: Char): TMatchResult;
begin
  Inc(APattern);
  var Negated := (APattern^ = '!') or (APattern^ = '^');
  if Negated then
    Inc(APattern);
  var Matched := False;
  var Before: Char := #0;
  repeat
    var Current := APattern^;
    if Current = #0 then
      Exit(mrAbortAll);
    if Current = '\' then
    begin
      Inc(APattern);
      Current := APattern^;
      if Current = #0 then
        Exit(mrAbortAll);
      Matched := Matched or (AChar = Current);
    end
    else if (Current = '-') and (Before <> #0) and (APattern[1] <> #0) and (APattern[1] <> ']') then
    begin
      Inc(APattern);
      Current := APattern^;
      if Current = '\' then
      begin
        Inc(APattern);
        Current := APattern^;
        if Current = #0 then
          Exit(mrAbortAll);
      end;
      Matched := Matched or ((AChar >= Before) and (AChar <= Current));
      Current := #0;
    end
    else if (Current = '[') and (APattern[1] = ':') then
    begin
      var Name := '';
      var Place := APattern + 2;
      while (Place^ <> #0) and (Place^ <> ']') do
      begin
        Name := Name + Place^;
        Inc(Place);
      end;
      if Place^ = #0 then
        Exit(mrAbortAll);
      if EndsStr(':', Name) then
      begin
        APattern := Place;
        Matched := Matched or IsInClass(AChar, Copy(Name, 1, Length(Name) - 1));
        Current := #0;
      end
      else
        Matched := Matched or (AChar = '[');
    end
    else
      Matched := Matched or (AChar = Current);
    Before := Current;
    Inc(APattern);
  until APattern^ = ']';
  Result := if (Matched = Negated) or (AChar = '/') then mrNoMatch else mrMatch;
end;

function FitsPattern(AStart, APattern, AText: PChar): TMatchResult;
begin
  while APattern^ <> #0 do
  begin
    if (AText^ = #0) and (APattern^ <> '*') then
      Exit(mrAbortAll);
    case APattern^ of
      '?':
        if AText^ = '/' then
          Exit(mrNoMatch);
      '[':
        begin
          Result := MatchSet(APattern, AText^);
          if Result <> mrMatch then
            Exit;
        end;
      '*':
        begin
          var First := APattern;
          repeat
            Inc(APattern);
          until APattern^ <> '*';
          { '**' between slashes goes through folders, anywhere else it is a '*' }
          var Deep := (APattern - First > 1) and ((First = AStart) or (First[-1] = '/')) and
            ((APattern^ = #0) or (APattern^ = '/') or ((APattern^ = '\') and (APattern[1] = '/')));
          { and through none }
          if Deep and (APattern^ = '/') and (FitsPattern(AStart, APattern + 1, AText) = mrMatch) then
            Exit(mrMatch);
          if APattern^ = #0 then
            Exit(if Deep or (StrScan(AText, '/') = nil) then mrMatch else mrAbortToStarStar);
          if not Deep and (APattern^ = '/') then
          begin
            AText := StrScan(AText, '/');
            if AText = nil then
              Exit(mrAbortAll);
          end
          else
          begin
            while AText^ <> #0 do
            begin
              Result := FitsPattern(AStart, APattern, AText);
              if Result <> mrNoMatch then
              begin
                if not Deep or (Result <> mrAbortToStarStar) then
                  Exit;
              end
              else if not Deep and (AText^ = '/') then
                Exit(mrAbortToStarStar);
              Inc(AText);
            end;
            Exit(mrAbortAll);
          end;
        end;
    else
      if APattern^ = '\' then
        Inc(APattern);
      if APattern^ <> AText^ then
        Exit(mrNoMatch);
      { a '\' at the very end }
      if APattern^ = #0 then
        Exit;
    end;
    Inc(APattern);
    Inc(AText);
  end;
  Result := if AText^ = #0 then mrMatch else mrNoMatch;
end;

constructor TIgnoreFile.Create(const AFolder: string; AAbove: TIgnoreFile);
begin
  inherited Create;
  FFolder := AFolder;
  FAbove := AAbove;
  var Name := LongPath(AFolder + '\' + IgnoreFileName);
  if not FileExists(Name) then
    Exit;
  for var Line in TEncoding.UTF8.GetString(TFile.ReadAllBytes(Name)).TrimLeft([#$FEFF]).Split([#10]) do
    AddRule(if EndsStr(#13, Line) then Copy(Line, 1, Length(Line) - 1) else Line);
end;

procedure TIgnoreFile.AddRule(const ALine: string);
begin
  var Text := ALine;
  if StartsStr('#', Text) then
    Exit;
  { spaces at the end do not count, but for one behind a '\' }
  var Kept := 0;
  var I := 1;
  while I <= Length(Text) do
  begin
    if Text[I] = '\' then
    begin
      Inc(I);
      Kept := I;
    end
    else if Text[I] <> ' ' then
      Kept := I;
    Inc(I);
  end;
  Text := Copy(Text, 1, Kept);

  var Rule := Default(TRule);
  Rule.Negated := StartsStr('!', Text);
  if Rule.Negated then
    Delete(Text, 1, 1);
  Rule.FolderOnly := EndsStr('/', Text);
  if Rule.FolderOnly then
    SetLength(Text, Length(Text) - 1);
  Rule.WholePath := Pos('/', Text) > 0;
  if StartsStr('/', Text) then
    Delete(Text, 1, 1);
  if Text = '' then
    Exit;
  Rule.Pattern := LowerCase(Text);
  FRules := FRules + [Rule];
end;

function TIgnoreFile.Ignores(const APath: string; AIsFolder: Boolean): Boolean;
begin
  var Whole := LowerCase(APath).Replace('\', '/');
  var Name := Copy(Whole, Whole.LastIndexOf('/') + 2);
  var Level := Self;
  while Level <> nil do
  begin
    var Below := Copy(Whole, Length(Level.FFolder) + 2);
    { the last word counts, and the nearest file }
    for var I := High(Level.FRules) downto 0 do
    begin
      var Rule := Level.FRules[I];
      if Rule.FolderOnly and not AIsFolder then
        Continue;
      if FitsPattern(PChar(Rule.Pattern), PChar(Rule.Pattern), PChar(if Rule.WholePath then Below else Name)) = mrMatch then
        Exit(not Rule.Negated);
    end;
    Level := Level.FAbove;
  end;
  Result := False;
end;

end.
