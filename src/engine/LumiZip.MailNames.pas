unit LumiZip.MailNames;

{ Names that mail services let through: they refuse an archive with programs in it and go by the extension.
  program.exe becomes program.ex_, and back again when it is extracted. }

interface

{$REGION 'uses'}
uses
  LumiZip.Zip;
{$ENDREGION}

{ the files that Windows would run get other names in the archive; nothing changes on the disk }
procedure GiveMailNames(var ASources: TSourceEntries);
{ the name it had; APath itself when it is not one of these }
function WithoutMailName(const APath: string): string;

implementation

{$REGION 'uses'}
uses
  System.SysUtils,
  System.StrUtils,
  System.Generics.Collections;
{$ENDREGION}

const
  { the last letter becomes '_' }
  Shortened: array[0..18] of string = ('.exe', '.dll', '.com', '.scr', '.bat', '.cmd', '.msi', '.vbs', '.ps1', '.jar',
    '.cpl', '.sys', '.ocx', '.hta', '.wsf', '.lnk', '.reg', '.pif', '.apk');
  { '_' comes behind: without the last letter they would be one of the others, or say nothing }
  Lengthened: array[0..12] of string = ('.js', '.jse', '.vbe', '.msc', '.msp', '.mst', '.msix', '.appx', '.sct',
    '.wsc', '.wsh', '.chm', '.drv');

function WithoutMailName(const APath: string): string;
begin
  Result := APath;
  if not EndsStr('_', APath) then
    Exit;
  var Extension := ExtractFileExt(APath);
  var Stem := Copy(APath, 1, Length(APath) - Length(Extension));
  Delete(Extension, Length(Extension), 1);
  { a shortened one may have the longer name too, when the short one was taken }
  if MatchText(Extension, Shortened) or MatchText(Extension, Lengthened) then
    Exit(Stem + Extension);
  if Length(Extension) < 3 then
    Exit;
  for var Known in Shortened do
    if SameText(Copy(Known, 1, Length(Known) - 1), Extension) then
    begin
      var Last := Known[Length(Known)];
      { SETUP.EX_ was SETUP.EXE }
      Exit(Stem + Extension + (if Extension = Extension.ToUpper then UpCase(Last) else Last));
    end;
end;

procedure GiveMailNames(var ASources: TSourceEntries);
begin
  var Taken := TDictionary<string, Boolean>.Create;
  try
    for var Source in ASources do
      Taken.AddOrSetValue(Source.ItemPath.ToUpper, True);
    for var I := 0 to High(ASources) do
    begin
      var Path := ASources[I].ItemPath;
      var Extension := ExtractFileExt(Path);
      var Short := MatchText(Extension, Shortened);
      if ASources[I].Folder or not (Short or MatchText(Extension, Lengthened)) then
        Continue;
      var Name := if Short then Copy(Path, 1, Length(Path) - 1) + '_' else Path + '_';
      if Taken.ContainsKey(Name.ToUpper) then
        Name := Path + '_';
      var Number := 1;
      while Taken.ContainsKey(Name.ToUpper) do
      begin
        Inc(Number);
        Name := Copy(Path, 1, Length(Path) - Length(Extension)) + Format(' (%d)', [Number]) + Extension + '_';
      end;
      Taken.Add(Name.ToUpper, True);
      ASources[I].ItemPath := Name;
    end;
  finally
    Taken.Free;
  end;
end;

end.
