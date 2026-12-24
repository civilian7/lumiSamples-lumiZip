unit LumiZip.FormTexts;

{ The texts of the form files in the language of the program (LumiZip.Lang). }

interface

{$REGION 'uses'}
uses
  System.Classes,
  System.Generics.Collections;
{$ENDREGION}

type
  TFormText = record
    { as in the form file }
    Korean: string;
    { as it was put there }
    Shown: string;
  end;

  { of a form that stays open while the language changes. What the program itself wrote in the meantime is left alone }
  TFormTexts = class
  private
    FForm: TComponent;
    { by the object, its property and the line }
    FTexts: TDictionary<string, TFormText>;
    FRead: Boolean;
    function TextFor(AObject: TObject; const AName, AText: string): string;
  public
    { AForm was just read }
    constructor Create(AForm: TComponent);
    destructor Destroy; override;
    { the first time, and after each change of the language }
    procedure Translate;
  end;

{ of a form that was just read, and all in it }
procedure TranslateForm(AForm: TComponent);

implementation

{$REGION 'uses'}
uses
  System.SysUtils,
  System.TypInfo,
  LumiZip.Lang;
{$ENDREGION}

{ ATexts nil: only this once }
procedure TranslateObject(AObject: TObject; ATexts: TFormTexts);

  function TextFor(const AName, AText: string): string;
  begin
    Result := if ATexts = nil then Tr(AText) else ATexts.TextFor(AObject, AName, AText);
  end;

begin
  if AObject is TStrings then
  begin
    var Lines := TStrings(AObject);
    for var I := 0 to Lines.Count - 1 do
    begin
      var Text := TextFor(IntToStr(I), Lines[I]);
      if Text <> Lines[I] then
        Lines[I] := Text;
    end;
    Exit;
  end;
  if AObject is TCollection then
    for var Item in TCollection(AObject) do
      TranslateObject(Item, ATexts);

  var List: PPropList;
  var Count := GetPropList(AObject.ClassInfo, List);
  if Count = 0 then
    Exit;
  try
    for var I := 0 to Count - 1 do
    begin
      var Info := List^[I];
      if Info^.GetProc = nil then
        Continue;
      case Info^.PropType^.Kind of
        tkUString, tkLString, tkWString, tkString, tkAString:
          if Info^.SetProc <> nil then
          begin
            var Text := GetStrProp(AObject, Info);
            var Wanted := TextFor(string(Info^.Name), Text);
            if Wanted <> Text then
              SetStrProp(AObject, Info, Wanted);
          end;
        tkClass:
          begin
            var Value := GetObjectProp(AObject, Info);
            { a component is reached as one of the form }
            if (Value is TStrings) or (Value is TCollection) then
              TranslateObject(Value, ATexts);
          end;
      end;
    end;
  finally
    FreeMem(List);
  end;
end;

procedure TranslateAll(AForm: TComponent; ATexts: TFormTexts);
begin
  TranslateObject(AForm, ATexts);
  for var I := 0 to AForm.ComponentCount - 1 do
    TranslateObject(AForm.Components[I], ATexts);
end;

procedure TranslateForm(AForm: TComponent);
begin
  TranslateAll(AForm, nil);
end;

{ TFormTexts }

constructor TFormTexts.Create(AForm: TComponent);
begin
  inherited Create;
  FForm := AForm;
  FTexts := TDictionary<string, TFormText>.Create;
end;

destructor TFormTexts.Destroy;
begin
  FTexts.Free;
  inherited;
end;

procedure TFormTexts.Translate;
begin
  TranslateAll(FForm, Self);
  FRead := True;
end;

function TFormTexts.TextFor(AObject: TObject; const AName, AText: string): string;

  function IsKorean: Boolean;
  begin
    for var Letter in AText do
      if Ord(Letter) >= $1100 then
        Exit(True);
    Result := False;
  end;

begin
  Result := AText;
  if AText = '' then
    Exit;
  var Key := IntToHex(NativeUInt(AObject)) + '.' + AName;
  var Known: TFormText;
  if FRead then
  begin
    if not FTexts.TryGetValue(Key, Known) or (Known.Shown <> AText) then
      Exit;
  end
  else if IsKorean then
    Known.Korean := AText
  else
    Exit;
  Known.Shown := Tr(Known.Korean);
  FTexts.AddOrSetValue(Key, Known);
  Result := Known.Shown;
end;

end.
