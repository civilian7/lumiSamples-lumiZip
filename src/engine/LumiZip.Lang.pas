unit LumiZip.Lang;

{ The languages of the program. The texts in the source are Korean, and a text is its own key: src\lang\<code>.txt
  has a line for each, 'Korean<tab>translation', with \n for a line break. What is not in it stays Korean;
  tests\cli.py (language_texts) finds what is missing. The build does not notice a change of that file alone: this
  unit has to be saved again, which the test finds too. }

interface

{ the text in the language of the program }
function Tr(const AText: string): string; overload;
{ the same, with Format }
function Tr(const AText: string; const AArgs: array of const): string; overload;

{ 'ko' or 'en'. ACode '' is the language of Windows: Korean, or else English }
function LanguageOf(const ACode: string): string;
{ texts are asked for by several threads: a table that was read stays as it is }
procedure UseLanguage(const ACode: string);

implementation

{$REGION 'uses'}
uses
  System.SysUtils,
  System.Lang,
  System.Generics.Collections;
{$ENDREGION}

{$embedstr EnglishTexts '..\lang\en.txt'}

var
  { nil: Korean }
  GTexts: TDictionary<string, string>;
  { read when it is first used }
  GEnglish: TDictionary<string, string>;

function Tr(const AText: string): string;
begin
  var Texts := GTexts;
  if (Texts = nil) or not Texts.TryGetValue(AText, Result) then
    Result := AText;
end;

function Tr(const AText: string; const AArgs: array of const): string;
begin
  Result := Format(Tr(AText), AArgs);
end;

function LanguageOf(const ACode: string): string;
begin
  Result := ResolveLanguage(ACode);
  if Result <> 'ko' then
    Result := 'en';
end;

function ReadTexts(const AEmbedded: string): TDictionary<string, string>;
begin
  { a character of the constant is a byte of the file }
  var Bytes: TBytes;
  SetLength(Bytes, Length(AEmbedded));
  for var I := 0 to High(Bytes) do
    Bytes[I] := Byte(Ord(AEmbedded[I + 1]));
  Result := TDictionary<string, string>.Create;
  for var Line in TEncoding.UTF8.GetString(Bytes).Replace(#13, '').Split([#10]) do
  begin
    var Tab := Pos(#9, Line);
    if Tab > 1 then
      Result.AddOrSetValue(Copy(Line, 1, Tab - 1).Replace('\n', #13#10), Copy(Line, Tab + 1).Replace('\n', #13#10));
  end;
end;

procedure UseLanguage(const ACode: string);
begin
  var Code := LanguageOf(ACode);
  if (Code = 'ko') = (GTexts = nil) then
    Exit;
  if GEnglish = nil then
    GEnglish := ReadTexts(EnglishTexts);
  GTexts := if Code = 'ko' then nil else GEnglish;
  { the dialogs and menus of the platform }
  ChangeLanguage(Code);
end;

initialization

finalization
  GTexts := nil;
  FreeAndNil(GEnglish);

end.
