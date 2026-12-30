# lumiZip

Lumi로 만든 압축 프로그램 샘플이다. 쓰는 방법은 [사용 설명서](manual.md)에 있고 이 문서는 개발용이다. 기능은 반디집을 기준으로 삼았고, 화면과 코드는 새로 만들었다.

## 빌드

```
lumi build .                                프로그램 (bin\LumiZip.exe)
lumi build tests                            엔진 시험 프로그램 (bin\EngineTest.exe)
pwsh native\build.ps1                       bin\lumiarc.dll (libarchive, PPMd, RAR, 복구 파일), bin\lumizipmenu.dll (탐색기 메뉴),
                                            lumi의 bin\lumicompress.dll 복사 (zlib-ng, zstd, LZMA2)
```

## 배포와 업데이트

켤 때마다, 켜 둔 동안에는 한 시간마다 GitHub 릴리스를 확인하고 새 버전이 있으면 제목 막대의 프로그램 이름이 깜빡인다. 그 메뉴 맨 위의 「새 버전 받기」에서 변경 내용을 보고 업데이트하거나 건너뛸 수 있다. 다시 시작하면 열어 둔 압축 파일도 다시 연다. 자동 확인은 환경 설정에서 끈다. `launcher`는 새 버전을 받아 교체하는 런처다. 공통 코드는 lumiStudio의 `tools\launcher`에 있다. 배포 파일은 `pwsh ..\lumi\tools\launcher\publish.ps1 .`으로 만든다. ZIP과 설치 파일이 `out\release`에 나온다. 설치 파일에는 Inno Setup 6이 필요하다. 탐색기 메뉴와 파일 연결은 설치 프로그램이 `LumiZip.exe --register=menu,files`로 등록하고 제거할 때 `--unregister`로 지운다(`launcher\installer.iss`). 자세한 내용은 `lumi\tools\launcher\docs\launcher.md`에 있다.

## Microsoft Store 패키지

스토어 페이지는 https://apps.microsoft.com/detail/9MV95C4VC73G 이다. 2026-12-24에 1.0.0을 심사에 보냈고 아직 공개 전이다. 공개되면 README와 설명서의 「심사 중」 안내를 지운다.

```
pwsh store\build.ps1              out\release\LumiZip-<버전>.msix
pwsh store\build.ps1 -Register    만든 다음 이 PC에 등록해서 시험한다 (Windows 개발자 모드 필요)
pwsh store\build.ps1 -Unregister  시험용 등록을 설정과 함께 지운다
pwsh tests\shell\package.ps1      등록한 패키지의 탐색기 메뉴 시험
```

Windows SDK가 필요하다. 패키지에는 서명이 없다. 스토어가 서명하므로 그대로 제출하고, 파일을 두 번 눌러 설치할 수는 없다. 제출하기 전에 `store\identity.json`의 이름 세 개를 파트너 센터의 제품 ID 화면에 나온 값으로 바꾸고 `fromPartnerCenter`를 `true`로 한다.

- 스토어는 0으로 시작하는 버전을 받지 않고 넷째 자리를 0으로 비워 두게 한다. 1.0.0은 1.0.0.0이 된다.
- 패키지의 설명과 파일 형식 이름은 `store\Strings`에 언어별로 있다.
- 스토어에 적는 설명과 심사 메모는 `store\listing.md`에, 개인정보처리방침은 `docs\privacy.md`에 있다. 네트워크를 쓰거나 저장하는 것이 바뀌면 방침도 고친다.
- 패키지 안에서 쓴 레지스트리는 탐색기가 보지 못한다. 탐색기 메뉴와 파일 연결은 `store\AppxManifest.xml`이 등록한다. 메뉴는 `lumizipmenu.dll`의 `Command` 클래스가 만들고 Windows 11의 새 메뉴에 바로 나온다. 확장자 목록은 빌드할 때 `LumiZip.exe --package-info`로 받는다.
- 환경 설정에서 메뉴를 끄면 패키지의 레지스트리에 적어 두고 메뉴가 스스로 숨는다. 기본 프로그램은 Windows 설정에서만 고를 수 있어 그 화면을 연다.
- 런처를 넣지 않으므로 업데이트 확인은 나오지 않는다. 업데이트는 스토어가 한다.
- 명령줄에서는 `lumizip.exe`로 부른다.

## 화면

- 첫 화면은 카드(기본), 위치와 목록, 탐색기 세 가지다. 제목 막대의 단추로 고른다. 최근 파일은 `×`나 `Delete`로 목록에서 뺀다. 없어진 파일은 흐리게 나온다. 네트워크에 있는 파일은 창이 멈출 수 있어 미리 확인하지 않는다.
- 상태 표시줄 오른쪽에는 압축 파일 전체의 파일 수, 크기와 압축률, 코드페이지, 상태(암호, 분할, 읽기 전용), 형식이 나온다. 코드페이지는 눌러서 바꾼다.
- 메뉴 모음이 없다. 자주 쓰는 명령은 툴바에 두고 나머지는 제목 막대에 있는 프로그램 이름(`lumiZip v1.0.0`)의 메뉴에 모았다. 새 버전이 있으면 이 이름이 깜빡인다. 단축키는 그대로 쓴다. 제목 막대 오른쪽의 「후원」(`TSponsorLink`)은 GitHub Sponsors를 연다.
- **압축 풀기**는 묻지 않고 압축 파일 옆에 바로 푼다. 최상위 항목이 여러 개면 압축 파일 이름으로 폴더를 만든다. 파일을 선택하면 버튼이 **선택 항목 풀기**로 바뀐다. 다른 위치는 옆의 화살표나 `Ctrl+Shift+E`로 고른다.
- 검색창에 입력하면 압축 파일 전체에서 이름에 그 글자가 든 파일만 남는다. `Esc`를 누르면 보던 폴더로 돌아간다.
- 경로 줄에는 홈 버튼, 상위 폴더 버튼, 압축 파일의 이름, 지금 폴더의 경로가 차례로 나온다. 홈 버튼이나 이름을 누르면 맨 위로 간다. 폴더 트리에는 압축 파일 안의 폴더만 나온다. 폴더가 없는 압축 파일이면 트리를 띄우지 않는다.
- 압축 파일 여러 개는 진행 창 하나에서 차례로 푼다(`ExtractArchives`). 하나에 문제가 있어도 나머지를 풀고, 「모두 적용」한 답과 입력한 암호는 다음 압축 파일에도 쓴다. 폴더와 나눈 파일의 나머지 조각은 `ArchivesAmong`이 뺀다. 탐색기 메뉴는 다른 파일이 섞이면 압축 파일만 프로그램에 넘긴다.
- 탐색기 메뉴로 시작한 작업의 진행 창은 포커스를 가져가지 않는다(`ProgressInBackground`). 암호나 덮어쓰기를 묻는 창과 옵션을 고르는 창은 가져간다.
- 오른쪽 세부 정보 창(`F8`)에는 선택한 파일의 미리 보기와 정보, 설명이 나온다. 선택한 것이 없으면 압축 파일의 정보가 나온다. 폭은 끌어서 바꾼다.
- `Space`를 누르면 크게 보기 창이 열린다. `←` `→`로 앞뒤 파일을 넘기고 `Space`나 `Esc`로 닫는다.
- 단추와 선택의 강조색은 `src\app.css`의 `--accent`가 정한다(밝은 화면과 어두운 화면에 하나씩).
- 파일 아이콘은 Windows에서 가져온다(`LumiZip.FileViews`). 색은 테마를 따르므로 다크 모드에서도 그대로 쓴다.

## 언어

한국어와 영어가 있다. 기본은 Windows의 표시 언어를 따르고(한국어가 아니면 영어), 제목 막대의 「가A」 단추나 환경 설정의 일반에서 고른다. 주 창은 열린 채로 바뀐다(`TMainWindow.ApplyLanguage`). 폼 파일의 문구는 `TFormTexts`가 원문을 기억했다가 다시 쓰고, 코드가 한 번만 쓰는 문구는 `ApplyLanguage`나 `TStartPage.RenewTexts`에 더해야 한다. 같이 떠 있던 다른 lumiZip 창은 다음에 시작할 때 바뀐다. 대화상자의 단추처럼 플랫폼이 내는 문구는 `System.Lang`이 바꾼다. 탐색기 메뉴의 문구는 `native\lumizipmenu.cpp`에 있고, `HKCU\Software\lumiZip`의 `Language`를 보며 없으면 Windows에 묻는다. 같은 키의 `MenuHidden`(빼는 항목, `ShellVerbs`의 `Code`)과 `MenuCascade`(하나로 묶기)도 메뉴를 열 때마다 읽는다. 셋 다 설정 파일의 값을 `SetMenuOptions`가 옮겨 적은 것이다.

`en.txt`만 고치면 빌드가 알아채지 못한다. `LumiZip.Lang.pas`도 다시 저장해야 한다. 빠진 번역과 오래된 언어표는 `tests\cli.py language_texts`가 찾는다.

## 미리 보기

| 파일 | 보여 주는 것 |
|---|---|
| 그림 | 그림 |
| 텍스트, 소스 코드 | 인코딩을 알아내어 언어별로 색을 입힌 글 |
| CSV, TSV, XLSX | 표(첫 시트, 2000행까지) |
| 압축 파일 | 안에 든 파일 목록 |
| PDF, Word, PowerPoint 등 문서 | Windows에 설치된 미리 보기 처리기의 화면. 크게 보기에서만 나온다 |
| 그 밖의 파일 | 16진수 |

글과 16진수는 화면에 보여 줄 앞부분까지만 압축을 푼다. 그림, XLSX, 압축 파일은 64MB까지 본다. 읽기는 `LumiZip.Preview`가 별도 스레드에서 한다. 큰 XLSX는 여는 데 몇 초가 걸리고 그동안 멈출 수 없으므로, 다른 파일을 고르면 끝나기를 기다리지 않고 결과만 버린다. 문서 처리기는 압축 파일 속 문서를 다른 프로그램에 넘기는 일이라, 파일을 선택하는 것만으로는 실행하지 않는다.

구문 색은 `bin\Highlighters`의 정의 파일을 쓴다. Lumi의 `source\vcl\TextEditor\Highlighters`를 복사해 둔 것이다. 이 폴더가 없으면 색 없이 나온다.

## 구조

| 위치 | 내용 |
|---|---|
| `src\MainForm` | 본 창: 트리, 파일 목록, 세부 정보 |
| `src\LumiZip.ItemRows` | 파일 목록의 줄: 폴더에 든 항목, 열에 나오는 글, 정렬 순서 |
| `src\LumiZip.TitleTools` | 본 창 제목 표시줄의 부품 |
| `src\LumiZip.StartView`, `LumiZip.StylePopup` | 첫 화면 세 가지와 고르는 팝업 |
| `src\*Form` | 압축, 풀기, 진행, 덮어쓰기, 암호, 환경 설정 등 대화상자 |
| `src\LumiZip.Preview` | 미리 보기 |
| `src\ViewerForm` | 크게 보기 창 |
| `src\engine\LumiZip.Lang`, `src\lang\en.txt` | 화면 언어. 코드의 한국어 문구가 그대로 키이고 `Tr`이 언어표에서 찾는다. 새 문구는 `Tr('...')`로 쓰고 표에 한 줄(`한국어<탭>영어`)을 더한다 |
| `src\LumiZip.FormTexts` | 폼 파일의 문구를 `OnCreate` 전에 번역한다 |
| `src\LumiZip.FileViews` | Windows 파일 아이콘이 나오는 목록과 트리 |
| `src\engine\LumiZip.Update` | ZIP에 변경분만 덧붙이기, 끊긴 업데이트 되돌리기 |
| `src\LumiZip.Operations` | 창과 명령줄이 함께 쓰는 작업 |
| `src\LumiZip.Commands` | 명령줄 |
| `src\LumiZip.Shell` | 탐색기 메뉴, 파일 연결, 클립보드, 악성코드 검사(AMSI) |
| `src\LumiZip.DragOut`, `LumiZip.VirtualFiles` | 탐색기로 끌기. 받은 파일 표시가 없고 암호가 없는 ZIP은 놓은 폴더에 바로 풀고, 나머지는 놓는 순간에 임시 폴더에 푼다. 다른 드라이브의 탐색기 창에 놓으면 임시 폴더를 그 드라이브에 만들어 옮기기만 하게 한다 |
| `src\LumiZip.DialogForms` | 대화상자의 공통 폼. 고정 크기이고 버튼 줄이 바닥에 붙는다 |
| `src\engine\LumiZip.Recovery`, `native\par2.c` | 복구 파일(PAR2) |
| `src\engine\LumiZip.SevenZip`, `LumiZip.SevenZipEdit`, `LumiZip.SevenZipHeader` | 7Z 쓰기, 수정, 헤더의 구조 |
| `native\rar3.c` | 솔리드 RAR 4 풀기 |
| `src\engine\LumiZip.Duplicates` | 중복 파일 찾기 |
| `src\engine\LumiZip.Secrets`, `src\SecretsForm` | 압축할 파일에서 민감 정보 찾기와 그 결과 창 |
| `src\engine` | 압축 엔진. 화면에 의존하지 않는다 |
| `src\engine\LumiZip.Engine` | 엔진의 입구: 열기, 풀기, 만들기, 테스트 |
| `src\engine\LumiZip.Sources` | 디스크에서 압축할 파일 고르기(제외 항목, 링크, `.gitignore`) |
| `src\engine\LumiZip.Sinks` | 푼 내용이 가는 곳: 디스크, 메모리, 테스트 |
| `src\engine\LumiZip.Files` | 파일 통째로 다루기: 복사, 삭제, 체크섬, 비어 있는 이름 찾기 |
| `src\engine\LumiZip.Locked`, `LumiZip.LockedParts` | 암호가 걸린 7Z와 RAR을 암호가 없는 것처럼 `lumiarc.dll`에 보여 준다. 형식별 코드는 `LumiZip.Locked7z`와 `LumiZip.LockedRar`에 있다 |
| `src\engine\LumiZip.FileSystems` | 디스크 이미지 속 파일 시스템의 공통 부분. 형식별 코드는 `LumiZip.Fat`, `LumiZip.Ntfs`, `LumiZip.Hfs`에 있다 |
| `native` | `lumiarc.dll`, `lumizipmenu.dll` |
| lumi의 `System.Compress.*` | 여러 코어로 압축하는 공통 부분: 코덱(`Codec`), 블록(`Blocks`), LZMA2(`Lzma2`), 스트림(`StreamPacker`), 미리 읽기(`ReadAhead`). `lumicompress.dll`을 쓴다 |
| `store` | Microsoft Store 패키지 |

ZIP은 읽기, 쓰기, 수정, 복구를 모두 파스칼로 구현했다(`LumiZip.Zip`). ALZ와 EGG 풀기(`LumiZip.Alzip`, `LumiZip.Decoders`)와 UDF 읽기(`LumiZip.Udf`)도 파스칼이다. 7Z는 `LumiZip.SevenZip`이 쓰고 `LumiZip.SevenZipEdit`이 수정하며, 읽기는 `lumiarc.dll`에 맡긴다. 나머지 형식은 `lumiarc.dll`이 처리한다. 이 DLL이 없어도 ZIP은 열리므로, 실행 압축 파일은 DLL 없이 혼자 동작한다.

## 형식

| | 형식 |
|---|---|
| 압축 | ZIP, ZIP(Zstandard), EXE, 7Z, TAR, TGZ, TXZ, TZST, ISO, GZ, XZ, ZST |
| 풀기 | 위 형식과 ALZ, EGG, RAR, BZ2, TBZ, CAB, DEB, RPM, WIM, ESD, SWM, VHD, VHDX, IMG, DMG, MSI |
| 수정 | 분할되지 않은 ZIP |
| 암호 | ZIP과 EXE: AES-256으로 쓰고, AES와 ZipCrypto를 읽는다. 7Z: AES-256으로 쓰고 읽는다. ALZ와 EGG: ZipCrypto, AES, LEA를 읽는다. RAR(4, 5): AES를 읽는다 |

Zstandard ZIP은 압축과 풀기가 빠르지만 Windows 탐색기와 오래된 프로그램에서는 열리지 않는다. 그래서 기본값은 Deflate다.

ALZ와 EGG는 알집의 압축 방식(Deflate, BZip2, LZMA, AZO)과 분할, 솔리드를 모두 푼다. 파스칼로만 작성해 DLL이 필요 없다. 목록까지 암호화한 EGG는 열지 못한다. 구현에는 [alkegi/docs](https://github.com/alkegi/docs)의 형식 문서(CC0)를 참고했다.

7Z에 암호를 걸면 파일 목록도 늘 암호화한다. 방식은 7-Zip과 같다(AES-256 CBC, SHA-256 2^19번, 솔트 없음, 묶음마다 새 IV). 압축한 블록을 파일에 쓸 때 차례로 암호화한다(`TRunLocker`).

암호 관리자에 저장한 암호는 묻기 전에 차례로 넣어 본다(`TArchive.NeedPassword`). `-p`로 암호를 주면 그것만 쓰고, `-y`여도 저장한 암호는 넣어 본다. 맞는지 확실히 알 수 없으면(ZipCrypto를 쓴 솔리드 EGG, 심볼릭 링크 때문에 목록부터 암호가 필요한 7Z) 넣어 보지 않고 묻는다(`PasswordIsSure`).

7Z와 RAR의 암호는 `LumiZip.Locked`가 푼다. `lumiarc.dll`은 암호를 풀지 못하므로 그 앞에서 암호 정보를 뺀 헤더와 읽을 때마다 복호화한 데이터를 넘겨, DLL에는 암호 없는 파일처럼 보이게 한다. 임시 파일은 만들지 않는다. 솔리드 RAR 4는 암호가 없어도 DLL이 풀지 못한다. 그래서 `rar3.c`가 앞 파일부터 이어서 풀고(LZ, PPMd와 RAR이 쓰는 필터 여섯 가지), DLL에는 압축하지 않은 파일로 보이게 한다. 앞쪽 파일을 다시 읽으면 묶음의 처음부터 푼다. 다른 필터 프로그램이 들었거나 RAR 2.x로 만든 솔리드 파일은 풀지 못한다. 항목 일부에만 속성이 있는 7Z는 libarchive가 헤더를 잘못 읽으므로 나머지에 0을 채워 넘긴다. BZip2나 Deflate64로 압축한 7Z와 필터(BCJ, ARM64, Delta) 뒤에 PPMd를 쓴 7Z도 DLL이 풀지 못해, 같은 자리에서 `LumiZip.Coders`가 풀어 압축하지 않고 저장한 폴더로 보이게 한다. ZIP의 BZip2와 Deflate64, 암호가 걸린 LZMA는 `LumiZip.Zip`이 직접 푼다. RAR 4의 28자 넘는 암호와 RAR 2.9 이전의 암호, LZMA2로 압축한 뒤 암호화한 7Z 헤더도 읽지 않는다. RAR 5 파일에 검사값이 BLAKE2만 있으면 푼 뒤에 확인하지 못했다고 알린다. 시험 파일은 `tests\data\locked`와 `tests\data\solid`에 있다.

7Z 수정(`LumiZip.SevenZipEdit`)은 헤더를 모두 읽어 새 파일을 옆에 쓴 뒤 바꿔 넣는다. 파일이 빠지지 않는 묶음은 압축과 암호화를 그대로 두고 복사한다. 파일이 빠지는 묶음은 남는 파일만 풀어서 다시 압축하고, 검사값이 하나라도 맞지 않으면 원본을 그대로 둔다. 추가한 파일은 뒤에 새 묶음으로 넣는다. 암호가 걸린 7Z면 새 묶음에도 같은 암호를 걸고, 파일 이름은 원래 암호화되어 있던 때만 암호화한다. 나눈 7Z와 실행 압축 파일은 바꾸지 않는다. 시각(만든, 연, 고친)과 속성은 유지한다.

암호 바꾸기는 ZIP이면 압축된 데이터를 그대로 두고 암호화만 바꾼다. 7Z는 모두 풀어서 다시 압축한다. 어느 쪽이든 임시 파일에 풀지 않고, 새 파일을 끝까지 테스트한 뒤 원본과 바꾼다. 풀리지 않는 파일이 하나라도 있으면 원본을 그대로 둔다. 암호를 없애는 ZIP에 검사값이 없으면(AE-2) 먼저 풀어서 계산한다.

ISO에 UDF가 있으면 `LumiZip.Udf`가 읽고, 없으면 `lumiarc.dll`이 ISO 9660과 Joliet을 읽는다. UDF는 1.02부터 2.60까지의 구조를 읽는다. 시험은 Windows(IMAPI)로 만든 1.02, 2.01, 2.50 이미지와 손으로 만든 이미지(`tests\udf_images.py`)로 한다. UDF를 읽지 못했는데 ISO 9660 목록이 있으면 그 목록을 보여 주면서 이유를 알린다. 가상 파티션(VAT)과 스페어링 파티션은 읽지 않고, UDF로 쓰는 기능도 없다. ISO를 만들 때는 Joliet을 쓴다.

오래되어 거의 쓰지 않는 LZH, Z, LZ, LZMA, CPIO, AR, WARC는 0.8.0 다음 버전부터 지원하지 않는다. `lumiarc.dll`은 libarchive가 아는 형식을 모두 켜지 않고 쓰는 것만 켠다. RPM은 안이 CPIO이고 DEB는 AR이라 두 형식을 읽는 코드는 남아 있다. 전에 연결해 둔 확장자는 `ReleaseDropped`가 시작할 때 푼다.

디스크 이미지와 설치 파일은 파스칼로 읽는다. 바탕은 `LumiZip.Blocks`(파일의 일부를 디스크처럼 읽는 `TBlockSource`)와 `LumiZip.Images`다.

| 단위 | 읽는 것 |
|---|---|
| `LumiZip.Wim` | WIM, ESD, SWM. XPRESS와 LZMS는 Windows의 압축 API로, LZX는 직접 푼다. SHA-1을 확인한다. 이미지가 여러 개면 폴더로 나눈다 |
| `LumiZip.DiskImages` | VHD, VHDX, DMG와 그대로 뜬 이미지. GPT, MBR, Apple 파티션 표. 읽지 못하는 파티션은 `.img` 하나로 보인다 |
| `LumiZip.FileSystems`와 `LumiZip.Ntfs`, `LumiZip.Fat`, `LumiZip.Hfs` | NTFS(LZNT1, WOF, 희소 파일), FAT12/16/32, exFAT, HFS+(압축된 파일 포함) |
| `LumiZip.AppleCodecs` | LZFSE, LZVN |
| `LumiZip.Msi` | MSI. 표는 `msi.dll`로 읽고 설치될 폴더와 이름으로 보여 준다 |
| `LumiZip.Cab` | CAB. Windows의 FDI로 푼다. 이어지는 CAB도 읽는다 |

`.vhd`, `.vhdx`, `.img`, `.msi`는 Windows가 쓰는 확장자라 파일 연결에 넣지 않는다. 차등 VHD(X), 로그가 남은 VHDX, 나눈 DMG와 SWM의 둘째 조각부터는 읽지 않는다.

## 복구 파일

압축 파일 옆에 PAR 2.0 파일(`이름.zip.par2`)을 만든다. 압축 파일 안에 넣지 않는 것은 모든 형식과 분할, 이미 있는 파일에 쓸 수 있고 다른 PAR2 프로그램도 알아보기 때문이다. 끝에 덧붙인 데이터를 경고하는 프로그램도 있다.

- 약 2,000조각(4KB의 배수)으로 나누고, 비율만큼 복구 조각을 만든다. 곱셈은 `par2.c`가 AVX2로 하고 코어마다 나눠 맡는다. 1GB에 10%를 만드는 데 5초, 80MB가 지워진 1GB를 되살리는 데 7초가 걸렸다(24스레드 PC).
- 되살릴 때는 제자리의 조각을 먼저 보고, 없으면 CRC-32로 밀려난 조각을 찾는다. 몇 바이트가 끼거나 빠져도 된다.
- 되살린 파일의 MD5가 원래와 같을 때만 이름을 준다.
- 복구 조각이 모자라면 ZIP은 온전한 항목만 모으는 이전 방식(`RepairZip`)으로 넘어간다.
- ZIP을 고치거나 같은 이름으로 다시 압축하면 `RenewRecovery`가 같은 비율로 새로 만든다. 다른 프로그램이 만든 `.par2`는 건드리지 않고 알리기만 한다.

## 중복 파일 찾기

크기가 같은 파일만 읽는다. 앞뒤 32KB의 SHA-256을 비교하고, 그래도 같으면 전체를 읽는다. 하드 링크, 링크 너머, 클라우드에만 있는 파일, 시스템 폴더는 뺀다. 지우기 직전에 지울 파일과 남길 파일의 크기와 시각을 다시 본다. 명령줄의 `dup`은 목록만 내고 지우지 않는다.

## 민감 정보 검사

압축 창에서 **압축 전에 민감 정보 검사**를 켜면 `ConfirmSecrets`가 압축할 파일을 먼저 훑는다. 찾은 것이 있으면 목록을 보여 주고, 그대로 압축할지 그만둘지 묻는다. 압축 파일은 그 뒤에 만든다. 명령줄의 `scan`은 목록만 낸다.

- 파일은 `CollectSources`가 고른 것이다. 제외 항목, 링크, `.gitignore`, Git 기록 제외가 그대로 적용된다.
- 이름으로 아는 것(`SecretName`): `.env`와 `.env.*`(`.example`, `.sample`, `.template`, `.dist`, `.defaults`는 빼고), `id_rsa` 등 SSH 키, `.ppk`, `.pfx`, `.p12`, `.jks`, `.keystore`, `.kdbx`, `.netrc`, `.git-credentials`, `.pgpass`, 공동인증서의 `signPri.key`와 `kmPri.key`.
- 내용으로 아는 것(`SecretsInText`): 개인 키의 머리줄, 접두어가 정해진 토큰(`TokenRules`: AWS, GitHub, GitLab, Slack, Google, Anthropic, OpenAI, Stripe, npm), 따옴표 안에 적힌 암호, 주민등록번호, 카드 번호.
- 암호는 `password`, `secret`, `api_key`, `token` 같은 이름 뒤에 `=`이나 `:`가 오고 따옴표 안에 8자 이상이 있을 때만 잡는다. 글자만 있는 값, 빈칸이 든 값, `changeme`나 `${...}`처럼 자리만 잡아 둔 값은 넘어간다.
- 주민등록번호는 날짜와 검증 숫자를 본다. 2020년 10월부터 발급한 번호는 검증 숫자가 없어 찾지 못한다. 카드 번호는 4자리씩 나눈 16자리에 Luhn 합이 맞을 때만 잡는다. 붙여 쓴 16자리는 뜻 없는 숫자가 너무 많아 보지 않는다.
- 파일마다 앞 4MB만 읽는다. 처음 8KB에 0이 있으면 글이 아닌 것으로 보고 넘어간다. BOM이 있는 UTF-16은 읽는다. Word, Excel, PDF처럼 안이 압축된 문서는 읽지 않는다.
- 여덟 스레드가 나눠 읽는다. 읽지 못한 파일은 말없이 넘어간다. 압축할 때 알리기 때문이다.
- 한 파일에서 같은 종류는 첫 줄과 횟수만 남긴다.

`scan`은 한 줄에 줄 번호(이름으로 안 것은 0), 찾은 것, 경로를 탭으로 나눠 적는다. 찾은 것이 있으면 종료 코드 1이다.

## 폴더와 비교

`LumiZip.Compare`는 압축 파일과 폴더에서 이름이 같은 파일을 짝짓고, 크기가 같으면 메모리에 풀면서 디스크의 파일과 바이트 단위로 비교한다. 비교한 뒤 폴더를 지울 수 있으므로 시각이나 CRC만 믿지 않는다. 최상위 폴더 하나에 모두 든 압축 파일이면 고른 폴더가 그 폴더인지 상위 폴더인지는 짝이 많은 쪽으로 정한다. 메일용으로 바꾼 확장자는 원래 이름과 짝짓는다. 손상된 항목, 읽을 수 없는 파일, 링크는 「비교하지 못한 파일」이다. 빈 폴더는 비교하지 않고, 환경 설정의 제외 항목도 빼지 않는다.

`df`는 다른 파일만 한 줄에 하나씩 적는다. `*`는 내용이 다르고, `-`는 압축 파일에만, `+`는 폴더에만 있으며, `?`는 비교하지 못했다.

## 속도

- 압축: 파일을 1MB(Zstandard는 4MB) 블록으로 나눠 여러 코어가 함께 압축한다. 2블록이 넘는 큰 파일은 압축하는 스레드가 자기 블록을 직접 읽는다.
- 7Z, TXZ, XZ: LZMA2 블록을 여러 코어가 함께 압축한다(lumi의 `System.Compress.Lzma2`, `System.Compress.StreamPacker`). LZMA2 압축은 `lumicompress.dll`의 liblzma가 하고, 블록을 나누고 잇는 일과 7Z·XZ의 틀은 파스칼로 쓴다.
  - 블록은 앞 블록의 끝부분(사전 크기까지, 최대 8MB)을 미리 읽고 시작하므로 나눠도 크기가 1~3%만 늘어난다. 사전 크기의 4배마다 사전을 비워서, 7-Zip처럼 여러 코어로 푸는 프로그램은 그 구간을 나눠 푼다. 다 이으면 보통 LZMA2 스트림이다.
  - 블록 크기는 압축할 양과 스레드 수로 정한다. 가장 작은 블록은 사전의 절반(1MB~8MB)이다. 실행 파일 53MB를 보통 수준으로 압축하는 데 13초에서 2.3초로 줄었다(24스레드 PC).
  - 메모리는 남은 양의 절반까지만 쓰고, 모자라면 스레드를 줄인다. 가장 높은 수준에서는 스레드 하나가 700MB를 넘게 쓴다.
  - 7Z는 사전 크기의 128배(128MB~4GB)마다 솔리드 묶음을 끊는다. 뒤쪽 파일 하나를 풀 때 앞을 모두 풀지 않게 하려는 것이다.
  - `lumicompress.dll`이 없으면 `lumiarc.dll`의 libarchive로 한 코어에서 압축한다.
- 풀기: 파일마다 스레드를 나눈다. 8MB가 넘는 파일은 4MB마다 앞 내용을 참조하지 않는 구간을 두고, 구간의 위치를 ZIP 중앙 디렉터리의 확장 필드(`0x4C5A`)에 적는다. 덕분에 큰 파일 하나도 여러 코어로 푼다. 이 필드를 모르는 프로그램은 건너뛰므로 보통 ZIP으로 읽힌다.
- 작은 파일은 형식과 상관없이 32개 스레드로 미리 읽는다. 백신은 처음 여는 파일을 하나씩 검사하므로 차례로 열면 압축보다 기다리는 시간이 길다. 새 파일 2,500개를 압축하는 데 20초에서 2초로 줄었다.
- 폴더 보관은 폴더를 여러 스레드로 훑고 시각을 UTC 초로 비교한다. 바뀐 것이 없는 3만 개를 비교하는 데 0.2초가 안 걸린다(같은 PC의 공유 폴더에서 측정).
- 진행 창은 작업이 0.25초(`-y`면 1초)를 넘기거나 물어볼 것이 있을 때만 만든다. 창을 만드는 데 약 0.3초가 걸린다. 진행률은 작업 표시줄 단추에도 나온다(lumi의 `Vcl.TaskbarProgress`, `-y`면 빼고). 일시 정지는 노란색, 문제가 있으면 빨간색이다.
- 풀 때 버퍼는 파일 크기에 맞춘다. 작은 파일이 많으면 푸는 시간의 대부분은 파일을 만드는 시간이다. 스레드 수를 바꿔도 달라지지 않는다.
- TGZ, TZST, GZ, ZST도 같은 블록으로 나눠 여러 코어가 압축한다(`System.Compress.StreamPacker`). GZ는 보통의 스트림 하나가 되고 ZST는 프레임 여러 개가 이어진다. 압축을 `lumiarc.dll`에 맡기면 코어를 하나만 쓴다. 실행 파일을 묶은 TGZ가 0.6초에서 0.11초로 줄었다.
- 암호를 걸면 파일마다 키를 만드는 데 약 2ms가 걸린다. 압축하는 스레드가 이 일도 나눠 맡는다. 작은 파일 5,000개에 12.8초가 걸리던 것이 2.1초가 됐다(24스레드 PC).
- 원본을 완전히 삭제할 때는 파일을 16개 스레드로 지우고, 그다음 빈 폴더를 지운다. 제외한 파일이 있는 1만 개에서 22초가 걸리던 것이 1초 안에 끝난다. 휴지통으로 보낼 때는 Windows에 맡기므로 예전과 같다.
- 진행률은 파일 하나를 64KB로 쳐서 크기와 함께 센다. 크기로만 세면 큰 파일 뒤에 작은 파일이 많을 때 99%에서 오래 머문다. ISO는 모은 내용을 끝에 한 번 더 쓰므로 그 양도 더한다.
- 다른 프로그램이 만든 ZIP에는 이 표가 없다. 큰 파일은 압축 해제와 CRC 계산·쓰기를 두 스레드로 나눈다.
- 압축된 TAR(TGZ, TXZ, TZST, TBZ2)와 GZ·XZ·ZST 파일 하나는 전체를 풀 때 목록을 먼저 읽지 않는다(`OpenToExtractAll`, `TNativeArchive.TakeAll`). 이런 파일은 목록을 읽으려면 끝까지 압축을 풀어야 해서, 먼저 읽으면 두 번 푼다. 451MB 파일을 담은 TGZ가 1.54초에서 0.80초, TXZ가 7.6초에서 3.9초로 줄었다.
  - 일부만 풀 때, 풀 폴더를 내용을 보고 정할 때(`-target:auto`), 풀기 전에 검사할 때는 목록이 먼저 필요하므로 이전처럼 읽는다.
  - 풀린 크기를 미리 알 수 없으므로, 남은 공간이 압축 파일 크기의 16배보다 적으면 목록을 먼저 읽어 공간을 확인한다.
  - 코드 페이지를 주지 않으면 UTF-8이 아닌 이름은 이 PC의 코드 페이지로 읽는다. 목록을 먼저 읽을 때는 그런 이름이 하나라도 있으면 모든 이름을 그 코드 페이지로 다시 읽는다.
- 작은 파일이 많은 압축 파일을 풀 때는 Windows의 `tar.exe`보다 느리다. 소스 파일 5,041개(176MB)를 담은 TGZ가 4.2초 대 3.0초, ZIP이 3.7초 대 2.7초다(24스레드 PC, 1.1.0).
  - 코드가 아니라 서명 때문이다. 서명 없는 프로그램이 만드는 파일은 Windows Defender가 더 오래 검사한다. 푸는 동안 Defender(MsMpEng)가 쓴 CPU가 tar는 12초, lumiZip은 64초였다. Microsoft 서명이 있는 `tar.exe`는 다른 폴더로 복사해도 12~18초이고, 서명 없는 7-Zip 사본은 lumiZip과 같았다.
  - 구간별로 재면 `TDiskSink.Open`의 `CreateFile`이 푸는 시간의 55~65%다. 서명된 프로그램이 같은 플래그로 만들면 이 구간만 절반이다.
  - 스레드를 늘려도 줄지 않는다. ZIP은 16개 스레드로 풀지만 `CreateFile`이 건당 6ms로 늘어난다. 스레드는 작업마다 새로 만들고(풀은 없다), 16개를 만드는 데 3ms가 안 걸린다.
  - 코드 서명을 하기 전에는 고칠 수 없다. 새로 빌드한 실행 파일은 한동안 더 느리게 나오므로 속도를 잴 때 감안한다.

## 폴더 보관

파일 수만 개를 NAS로 하나씩 복사하면 파일을 열고 닫는 데 시간을 다 쓴다. 탐색기에서 폴더(또는 폴더 안 빈 곳)를 오른쪽 단추로 누르고 `lumiZip 폴더 보관`을 고르면 ZIP 하나로 모은다. 같은 폴더를 다시 보관하면 변경분만 넣는다.

- 위치는 보관할 폴더 옆이다. 환경 설정의 `탐색기 메뉴 > 폴더 보관 위치`에 NAS 폴더를 적으면 그곳에 만든다. 이름이 같은 폴더가 둘이면 두 번째는 `이름 (2).zip`이 된다.
- 크기와 수정 시각이 그대로면 열어 보지 않는다. 시각만 다르면 내용을 CRC로 비교해서 같으면 ZIP의 시각만 고친다. 크기와 시각이 그대로인데 내용만 바뀐 파일은 찾지 못한다.
- 바뀐 파일은 ZIP 끝에 덧붙이고 목록을 새로 쓴다. 기존 데이터는 다시 쓰지 않는다. 결과는 다른 프로그램도 읽는 보통 ZIP이다.
- 바뀌기 전 내용은 보이지 않을 뿐 파일 안에 남는다. 남은 양이 16MB와 전체의 30%를 모두 넘으면 ZIP을 새로 써서 없앤다.
- 디스크에서 지운 파일은 ZIP에 그대로 둔다. 함께 지우려면 명령줄에서 `-sync`를 쓴다.
- 쓰는 동안 옆에 `.lumizip.undo` 파일을 둔다. 도중에 끊기면 lumiZip이 그 ZIP을 다시 열 때 보관 전 상태로 되돌린다.

## 파일을 잃지 않게

- 풀기, 압축, 분할, 복구는 모두 임시 이름(`.lumizip.tmp`)으로 쓰고 끝난 뒤에 기존 파일과 바꾼다.
- 내용이 같은지는 크기가 같을 때만 본다. ZIP은 저장된 CRC-32와 디스크의 파일을 비교해서 풀지 않고 안다. 암호가 걸렸거나 CRC를 알 수 없는 형식은 임시 파일로 푼 뒤 바이트를 비교한다.
- 시각은 2초 넘게 차이 나야 더 새로운 파일로 본다. ZIP의 시각이 2초 단위이기 때문이다.
- 압축 파일 안에서 이름이 겹치면(대소문자만 다른 경우 포함) 설정과 상관없이 이름을 바꿔 모두 남긴다.
- 원본 삭제는 압축한 뒤 폴더를 다시 훑는다. 압축에 들어갔고 크기와 시각이 그대로인 파일만 지운다. 링크 너머는 지우지 않는다.
- 압축 파일 삭제는 모든 파일이 디스크에 있을 때만 한다.
- ZIP에 추가하다 읽지 못한 파일은 ZIP에 있던 것을 남긴다.
- 압축 파일에서 열어 고친 파일은 창을 닫을 때 다시 묻는다. 연 파일이 있으면 작업 폴더를 남기고, 하루가 지난 뒤 파일이 바뀌지 않았을 때만 다음 실행에서 지운다.
- 위험한 옵션(`TRisk`)을 새로 켜면 저장하기 전에 묻는다.
- 읽을 수 없는 파일은 압축 파일에 넣지 않고 알린다. 빈 파일로 담지 않으며, 이미 ZIP에 있던 항목도 그대로 둔다. 읽을 때는 `ReadPart`를 쓴다. `TStream.Read`는 오류와 파일 끝을 구분하지 못한다.
- `-sync`는 디스크에 정말 없는 항목만 뺀다. 메일용 이름(`.ex_`)과 macOS가 자모를 나눈 이름도 같은 파일로 본다(`TItemNames`). 보관할 폴더 자체가 사라졌으면 멈춘다.
- ZIP을 고칠 때 Unix 권한과 링크 표시는 그대로 둔다(`TZipItem.StoredAttributes`).
- 분할 파일을 바꿀 때는 이전 조각을 `.lumizip.old`로 비켜 놓고, 하나라도 실패하면 모두 되돌린다.
- 압축 파일에서 복사한 파일은 클립보드에 이름만 올라간다. 프로그램을 닫을 때 클립보드에 아직 있으면 작업 폴더를 하루 동안 남긴다.
- 설정은 `ChangeSettings`가 파일을 다시 읽고 이 프로그램이 바꾼 값만 덮어쓴다. 동시에 실행한 다른 lumiZip이 저장한 값이 지워지지 않는다.

## 명령줄

```
LumiZip <압축 파일>                          창에서 연다
LumiZip x  <압축 파일> [항목 ...]            푼다
LumiZip bx <압축 파일> ...                   여러 개를 푼다. -o가 없으면 각자 있는 폴더에
LumiZip c  <압축 파일> <파일 ...>            압축한다
LumiZip bc <파일 ...>                        각각 압축한다
LumiZip s  <폴더 ...>                        폴더 보관. 폴더마다 ZIP 하나, 있으면 변경분만 넣는다
LumiZip u  <압축 파일> <파일 ...>            ZIP에 새 파일과 바뀐 파일만 넣는다
LumiZip a | d | rn | md <압축 파일> ...      추가, 삭제, 이름 바꾸기, 새 폴더(ZIP과 7Z)
LumiZip cm <압축 파일> [항목 ...] -cmt:설명  설명을 쓴다. 항목이 없으면 압축 파일의 설명이다(ZIP)
LumiZip pw <압축 파일> -np:새암호 [-p:지금암호]  암호를 걸거나 바꾼다. `-np:`만 쓰면 없앤다(ZIP과 7Z)
LumiZip t | l <압축 파일>                    테스트, 목록
LumiZip cv <압축 파일> ...                   다른 형식으로 변환한다. -fmt가 없으면 창에서 묻는다
LumiZip rc <압축 파일> ...                   복구 파일(.par2)을 만든다. -rr이 없으면 10%
LumiZip rp <압축 파일> [새 파일]             복구한다. .par2가 있으면 그것으로 되살린다
LumiZip dup <폴더 ...>                       내용이 같은 파일을 묶어서 적는다
LumiZip scan <파일 또는 폴더 ...>            암호나 인증 키가 든 파일을 적는다. 있으면 종료 코드 1
LumiZip df <압축 파일> <폴더>                압축 파일과 폴더를 비교한다. 모두 같으면 종료 코드 0, 아니면 1
LumiZip cd [파일 ...]                        압축 창을 연다
```

| 스위치 | 뜻 |
|---|---|
| `-o:폴더` | 풀 곳, `s`에서는 보관할 곳 |
| `-target:auto\|name\|here\|dlg` | 알아서, 압축 파일명 폴더에, 여기에, 창에서 묻기 |
| `-aoa` `-aos` `-aou` `-aon` | 덮어쓰기, 건너뛰기, 이름 바꾸기, 더 새로운 파일만 덮어쓰기 |
| `-same:skip\|keep` | 내용이 같은 파일을 건너뛰거나 다른 파일처럼 다룬다. 없으면 환경 설정을 따른다(처음에는 건너뛴다) |
| `-free` | `x`에서 ZIP을 지우면서 푼다(`LumiZip.Reclaim`). 다 풀면 압축 파일이 없어진다. 늘 경고 창을 띄우고, `-y`를 함께 주면 묻지 않는다. 할 수 없는 파일이면 풀지 않고 종료 코드 1. 꺼낸 항목은 압축 파일의 보조 스트림 `:lumizip.taken`에 적는다 |
| `-p:암호` `-l:0-9` `-v:크기` `-t:스레드` `-fmt:형식` | `-fmt:zstdzip`은 Zstandard ZIP |
| `-ex:마스크;마스크` `-r-` `-root:폴더` `-storeroot:no` | 담을 것과 담을 자리. 마스크 끝에 `/`를 붙이면 폴더만 뺀다. `s`와 탐색기 메뉴는 `-ex`가 없으면 환경 설정의 제외 항목을 쓴다 |
| `-links:skip\|follow` `-gitignore` `-nogit` | 링크(심볼릭 링크, 정션, 연결된 디스크)를 빼거나 따라간다. 없으면 폴더 링크는 빈 폴더로, 파일 링크는 내용을 담는다. `s`와 탐색기 메뉴는 환경 설정을 따른다. `-gitignore`는 `.gitignore`에 적힌 파일을 뺀다. `-nogit`은 Git 기록(`.git`)을 뺀다 |
| `-mail` | 압축할 때 실행 파일의 확장자를 바꿔 담는다(`.exe`는 `.ex_`, `.dll`은 `.dl_`). `x`에서는 원래 확장자로 되돌린다. 규칙은 `LumiZip.MailNames`에 있다 |
| `-fmt:형식` `-o:폴더` `-np:새 암호` `-del` | `cv`에서 바꿀 형식, 저장할 곳, 새로 걸 암호. 암호가 걸린 파일은 `-np`가 없으면 같은 암호를 건다. `-del`은 문제없이 변환한 원본을 지운다 |
| `-profile:이름` `-test` | `c`와 `bc`에서 압축 창에 저장한 프로필을 쓴다. 함께 준 스위치와 압축 파일의 확장자가 먼저다. 프로필에 원본 삭제가 있어도 명령줄에서는 지우지 않는다. `-test`는 만든 뒤 테스트한다 |
| `-rr:비율` | `c`, `bc`, `rc`에서 복구 파일의 비율(1~100%) |
| `-min:크기` | `dup`에서 이보다 작은 파일을 뺀다(`-min:1m`) |
| `-sync` | `s`와 `u`에서 디스크에 없는 파일을 ZIP에서도 뺀다 |
| `-cmt:설명` `-cmtfile:파일` `-date` `-cp:코드페이지` | |
| `-y` | 묻지 않는다. 문제가 있으면 종료 코드로 알리고, 이유를 표준 오류에 한 줄씩 적는다 |
| `-json` | 결과를 JSON 객체 하나로 표준 출력에 적는다. 글로 된 목록과 표준 오류의 이유는 내지 않는다. 묻는 창까지 막으려면 `-y`와 함께 쓴다 |

종료 코드는 성공 0, 문제 1, 취소 2다.

### 프로그램이 읽는 결과(`-json`)

스크립트나 AI 에이전트가 결과를 읽도록 만든 것이다(`LumiZip.Commands`의 `AddJson`). 모든 명령에 쓸 수 있고, 출력은 UTF-8이다.

```
> LumiZip l 백업.zip -y -json
{"command":"l","exitCode":0,"problems":[],"archive":"D:\\백업.zip","format":"ZIP","encrypted":false,
 "canModify":true,"comment":"","items":[{"path":"문서/보고서.txt","kind":"file","size":3000,"packedSize":41,
 "modified":"2026-12-25T23:16:51","encrypted":false,"method":"Deflate","crc":"E1ADF3A1"}]}
```

| 이름 | 뜻 |
|---|---|
| `command` `exitCode` | 실행한 명령과 종료 코드 |
| `problems` | 잘못된 것을 적은 글의 배열. 창에 나오던 글과 같고 화면 언어를 따른다. `df`와 `scan`은 다른 파일이나 찾은 것이 있으면 `problems`가 비어도 종료 코드가 1이다 |
| `l` | `archive`, `format`, `encrypted`, `canModify`, `comment`, `items`. 항목의 `kind`는 `file`, `folder`, `link`. `modified`는 PC의 시각이다. 모르는 값은 `null`이다 |
| `x` | `folder`: 푼 곳 |
| `c` | `archive`: 만든 파일. `-date`나 확장자를 붙인 뒤의 이름이다 |
| `df` | `same`: 같은 파일 수. `differences`: `path`와 `difference`(`different`, `onlyInArchive`, `onlyInFolder`, `notCompared`) |
| `scan` | `findings`: `line`, `what`, `path` |
| `dup` | `groups`: 내용이 같은 파일끼리 묶은 배열. 파일마다 `size`, `path` |

그 밖의 명령은 앞의 세 이름만 낸다. `LumiZip.exe`는 창 프로그램이라 `cmd`는 끝나기를 기다리지 않는다. 결과를 받으려면 출력을 파이프나 파일로 돌리거나 `start /wait`로 부른다. PowerShell과 `subprocess`는 그대로 기다린다.

## 시험

```
python -I tests\run.py       엔진: Python, 7-Zip, 반디집이 있으면 함께 대조한다
python tests\cli.py          LumiZip.exe의 명령줄. 7-Zip, 반디집, Windows의 tar가 있으면 7Z와 XZ를 함께 대조한다
pwsh tests\shell\menu.ps1    탐색기 메뉴 DLL이 고른 파일마다 내놓는 항목
lumi build tests\shell       레지스트리 등록. out\test\shell\ShellTest.exe <새 파일> <빈 폴더>로 실행한다. 옆에 lumizipmenu.dll이 있어야 한다. 실제 레지스트리는 바꾸지 않는다
```
