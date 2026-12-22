; lumiZip's part of the installer (lumiStudio's tools\launcher\installer.iss): Explorer's menu and the file types. The
; program writes them itself, the same as from its options; no path in them changes with an update.

[Tasks]
Name: "menu"; Description: "탐색기 메뉴에 lumiZip 추가"; GroupDescription: "탐색기:"
Name: "files"; Description: "압축 파일을 lumiZip으로 열기"; GroupDescription: "탐색기:"; Flags: unchecked

#ifndef Trial
[Run]
Filename: "{app}\app\LumiZip.exe"; Parameters: "--register=menu"; Flags: runasoriginaluser; Tasks: menu
Filename: "{app}\app\LumiZip.exe"; Parameters: "--register=files"; Flags: runasoriginaluser; Tasks: files

[UninstallRun]
Filename: "{app}\app\LumiZip.exe"; Parameters: "--unregister"; RunOnceId: "unregister"
#endif
