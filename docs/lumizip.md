# lumiZip

Lumi로 만든 압축 프로그램 샘플이다. 쓰는 방법은 [사용 설명서](manual.md)에 있고 이 문서는 개발용이다. 기능은 반디집을 기준으로 삼았고, 화면과 코드는 새로 만들었다.

## 빌드

```
lumi build .                                프로그램 (bin\LumiZip.exe)
lumi build tests                            엔진 시험 프로그램 (bin\EngineTest.exe)
pwsh native\build.ps1                       bin\lumiarc.dll (libarchive, xz, zstd, zlib-ng), bin\lumizipmenu.dll (탐색기 메뉴)
```

## 배포와 업데이트

켤 때마다, 켜 둔 동안에는 한 시간마다 GitHub 릴리스를 확인하고 새 버전이 있으면 제목 막대에 버전 칩을 띄운다. 칩을 누르면 변경 내용을 보고 업데이트하거나 건너뛸 수 있다. 다시 시작하면 열어 둔 압축 파일도 다시 연다. 자동 확인은 환경 설정에서 끈다. `launcher`는 새 버전을 받아 교체하는 런처다. 공통 코드는 lumiStudio의 `tools\launcher`에 있다. 배포 파일은 `pwsh ..\..\lumi\tools\launcher\publish.ps1 .`으로 만든다. ZIP과 설치 파일이 `out\release`에 나온다. 설치 파일에는 Inno Setup 6이 필요하다. 탐색기 메뉴와 파일 연결은 설치 프로그램이 `LumiZip.exe --register=menu,files`로 등록하고 제거할 때 `--unregister`로 지운다(`launcher\installer.iss`). 자세한 내용은 `lumi\tools\launcher\docs\launcher.md`에 있다.

## 화면

- 첫 화면은 카드(기본), 위치와 목록, 탐색기 세 가지다. 제목 막대의 단추로 고른다. 최근 파일은 `×`나 `Delete`로 목록에서 뺀다. 없어진 파일은 흐리게 나온다. 네트워크에 있는 파일은 창이 멈출 수 있어 미리 확인하지 않는다.
- 상태 표시줄 오른쪽에는 압축 파일 전체의 파일 수, 크기와 압축률, 코드페이지, 상태(암호, 분할, 읽기 전용), 형식이 나온다. 코드페이지는 눌러서 바꾼다.
- 메뉴 모음이 없다. 자주 쓰는 명령은 툴바에 두고 나머지는 제목 막대의 `⋯` 메뉴에 모았다. 단축키는 그대로 쓴다.
- **압축 풀기**는 묻지 않고 압축 파일 옆에 바로 푼다. 최상위 항목이 여러 개면 압축 파일 이름으로 폴더를 만든다. 파일을 선택하면 버튼이 **선택 항목 풀기**로 바뀐다. 다른 위치는 옆의 화살표나 `Ctrl+Shift+E`로 고른다.
- 검색창에 입력하면 압축 파일 전체에서 이름에 그 글자가 든 파일만 남는다. `Esc`를 누르면 보던 폴더로 돌아간다.
- 오른쪽 세부 정보 창(`F8`)에는 선택한 파일의 미리 보기와 정보, 설명이 나온다. 선택한 것이 없으면 압축 파일의 정보가 나온다. 폭은 끌어서 바꾼다.
- `Space`를 누르면 크게 보기 창이 열린다. `←` `→`로 앞뒤 파일을 넘기고 `Space`나 `Esc`로 닫는다.
- 파일 아이콘은 Windows에서 가져온다(`LumiZip.FileViews`). 색은 테마를 따르므로 다크 모드에서도 그대로 쓴다.

## 미리 보기

| 파일 | 보여 주는 것 |
|---|---|
| 그림 | 그림 |
| 텍스트, 소스 코드 | 인코딩을 알아내어 언어별로 색을 입힌 글 |
| CSV, TSV, XLSX | 표(첫 시트, 2000행까지) |
| 압축 파일 | 안에 든 파일 목록 |
| PDF, Word, PowerPoint 등 문서 | Windows에 설치된 미리 보기 처리기의 화면. 크게 보기에서만 나온다 |
| 그 밖의 파일 | 16진수 |

글과 16진수는 화면에 보여 줄 앞부분까지만 압축을 푼다. 그림, XLSX, 압축 파일은 64MB까지 본다. 읽기는 `LumiZip.Preview`가 별도 스레드에서 한다. 문서 처리기는 압축 파일 속 문서를 다른 프로그램에 넘기는 일이라, 파일을 선택하는 것만으로는 실행하지 않는다.

구문 색은 `bin\Highlighters`의 정의 파일을 쓴다. Lumi의 `source\vcl\TextEditor\Highlighters`를 복사해 둔 것이다. 이 폴더가 없으면 색 없이 나온다.

## 구조

| 위치 | 내용 |
|---|---|
| `src\MainForm` | 본 창: 트리, 파일 목록, 세부 정보 |
| `src\LumiZip.StartView`, `LumiZip.StylePopup` | 첫 화면 세 가지와 고르는 팝업 |
| `src\*Form` | 압축, 풀기, 진행, 덮어쓰기, 암호, 환경 설정 등 대화상자 |
| `src\LumiZip.Preview` | 미리 보기 |
| `src\ViewerForm` | 크게 보기 창 |
| `src\LumiZip.FileViews` | Windows 파일 아이콘이 나오는 목록과 트리 |
| `src\engine\LumiZip.Update` | ZIP에 변경분만 덧붙이기, 끊긴 업데이트 되돌리기 |
| `src\LumiZip.Operations` | 창과 명령줄이 함께 쓰는 작업 |
| `src\LumiZip.Commands` | 명령줄 |
| `src\LumiZip.Shell` | 탐색기 메뉴, 파일 연결, 클립보드, 악성코드 검사(AMSI) |
| `src\LumiZip.DialogForms` | 대화상자의 공통 폼. 고정 크기이고 버튼 줄이 바닥에 붙는다 |
| `src\engine` | 압축 엔진. 화면에 의존하지 않는다 |
| `native` | `lumiarc.dll`, `lumizipmenu.dll` |

ZIP은 읽기, 쓰기, 수정, 복구를 모두 파스칼로 구현했다(`LumiZip.Zip`). ALZ와 EGG 풀기도 파스칼이다(`LumiZip.Alzip`, `LumiZip.Decoders`). 나머지 형식은 `lumiarc.dll`이 처리한다. 이 DLL이 없어도 ZIP은 열리므로, 실행 압축 파일은 DLL 없이 혼자 동작한다.

## 형식

| | 형식 |
|---|---|
| 압축 | ZIP, ZIP(Zstandard), EXE, 7Z, TAR, TGZ, TXZ, TZST, ISO, GZ, XZ, ZST |
| 풀기 | 위 형식과 ALZ, EGG, RAR, BZ2, TBZ, CAB, LZH, CPIO, DEB, RPM, AR, WARC, LZMA, Z |
| 수정 | 분할되지 않은 ZIP |
| 암호 | ZIP과 EXE: AES-256으로 쓰고, AES와 ZipCrypto를 읽는다. ALZ와 EGG: ZipCrypto, AES, LEA를 읽는다 |

Zstandard ZIP은 압축과 풀기가 빠르지만 Windows 탐색기와 오래된 프로그램에서는 열리지 않는다. 그래서 기본값은 Deflate다.

ALZ와 EGG는 알집의 압축 방식(Deflate, BZip2, LZMA, AZO)과 분할, 솔리드를 모두 푼다. 파스칼로만 작성해 DLL이 필요 없다. 목록까지 암호화한 EGG는 열지 못한다. 구현에는 [alkegi/docs](https://github.com/alkegi/docs)의 형식 문서(CC0)를 참고했다.

## 속도

- 압축: 파일을 1MB(Zstandard는 4MB) 블록으로 나눠 여러 코어가 함께 압축한다. 2블록이 넘는 큰 파일은 압축하는 스레드가 자기 블록을 직접 읽는다.
- 풀기: 파일마다 스레드를 나눈다. 8MB가 넘는 파일은 4MB마다 앞 내용을 참조하지 않는 구간을 두고, 구간의 위치를 ZIP 중앙 디렉터리의 확장 필드(`0x4C5A`)에 적는다. 덕분에 큰 파일 하나도 여러 코어로 푼다. 이 필드를 모르는 프로그램은 건너뛰므로 보통 ZIP으로 읽힌다.
- 작은 파일은 16개 스레드로 미리 읽는다. 백신은 처음 여는 파일을 하나씩 검사하므로 차례로 열면 압축보다 기다리는 시간이 길다. 새 파일 2,500개를 압축하는 데 20초에서 2초로 줄었다.
- 폴더 보관은 폴더를 여러 스레드로 훑고 시각을 UTC 초로 비교한다. 바뀐 것이 없는 3만 개를 비교하는 데 0.2초가 안 걸린다(같은 PC의 공유 폴더에서 측정).
- 진행 창은 작업이 0.25초(`-y`면 1초)를 넘기거나 물어볼 것이 있을 때만 만든다. 창을 만드는 데 약 0.3초가 걸린다.
- 풀 때 버퍼는 파일 크기에 맞춘다. 작은 파일이 많으면 푸는 시간의 대부분은 파일을 만드는 시간이다. 스레드 수를 바꿔도 달라지지 않는다.
- 다른 프로그램이 만든 ZIP에는 이 표가 없다. 큰 파일은 압축 해제와 CRC 계산·쓰기를 두 스레드로 나눈다.

## 폴더 보관

파일 수만 개를 NAS로 하나씩 복사하면 파일을 열고 닫는 데 시간을 다 쓴다. 탐색기에서 폴더(또는 폴더 안 빈 곳)를 오른쪽 단추로 누르고 `lumiZip 폴더 보관`을 고르면 ZIP 하나로 모은다. 같은 폴더를 다시 보관하면 변경분만 넣는다.

- 위치는 보관할 폴더 옆이다. 환경 설정의 `탐색기 메뉴 > 폴더 보관 위치`에 NAS 폴더를 적으면 그곳에 만든다. 이름이 같은 폴더가 둘이면 두 번째는 `이름 (2).zip`이 된다.
- 크기와 수정 시각이 그대로면 열어 보지 않는다. 시각만 다르면 내용을 CRC로 비교해서 같으면 ZIP의 시각만 고친다. 크기와 시각이 그대로인데 내용만 바뀐 파일은 찾지 못한다.
- 바뀐 파일은 ZIP 끝에 덧붙이고 목록을 새로 쓴다. 기존 데이터는 다시 쓰지 않는다. 결과는 다른 프로그램도 읽는 보통 ZIP이다.
- 바뀌기 전 내용은 보이지 않을 뿐 파일 안에 남는다. 남은 양이 16MB와 전체의 30%를 모두 넘으면 ZIP을 새로 써서 없앤다.
- 디스크에서 지운 파일은 ZIP에 그대로 둔다. 함께 지우려면 명령줄에서 `-sync`를 쓴다.
- 쓰는 동안 옆에 `.lumizip.undo` 파일을 둔다. 도중에 끊기면 lumiZip이 그 ZIP을 다시 열 때 보관 전 상태로 되돌린다.

## 명령줄

```
LumiZip <압축 파일>                          창에서 연다
LumiZip x  <압축 파일> [항목 ...]            푼다
LumiZip bx <압축 파일> ...                   여러 개를 푼다
LumiZip c  <압축 파일> <파일 ...>            압축한다
LumiZip bc <파일 ...>                        각각 압축한다
LumiZip s  <폴더 ...>                        폴더 보관. 폴더마다 ZIP 하나, 있으면 변경분만 넣는다
LumiZip u  <압축 파일> <파일 ...>            ZIP에 새 파일과 바뀐 파일만 넣는다
LumiZip a | d | rn <압축 파일> ...           추가, 삭제, 이름 바꾸기
LumiZip t | l <압축 파일>                    테스트, 목록
LumiZip cd [파일 ...]                        압축 창을 연다
```

| 스위치 | 뜻 |
|---|---|
| `-o:폴더` | 풀 곳, `s`에서는 보관할 곳 |
| `-target:auto\|name\|here\|dlg` | 알아서, 압축 파일명 폴더에, 여기에, 창에서 묻기 |
| `-aoa` `-aos` `-aou` | 덮어쓰기, 건너뛰기, 이름 바꾸기 |
| `-p:암호` `-l:0-9` `-v:크기` `-t:스레드` `-fmt:형식` | `-fmt:zstdzip`은 Zstandard ZIP |
| `-ex:마스크;마스크` `-r-` `-root:폴더` `-storeroot:no` | 담을 것과 담을 자리. 마스크 끝에 `/`를 붙이면 폴더만 뺀다. `s`와 탐색기 메뉴는 `-ex`가 없으면 환경 설정의 제외 항목을 쓴다 |
| `-links:skip\|follow` `-gitignore` | 링크(심볼릭 링크, 정션, 연결된 디스크)를 빼거나 따라간다. 없으면 폴더 링크는 빈 폴더로, 파일 링크는 내용을 담는다. `s`와 탐색기 메뉴는 환경 설정을 따른다. `-gitignore`는 `.gitignore`에 적힌 파일을 뺀다 |
| `-sync` | `s`와 `u`에서 디스크에 없는 파일을 ZIP에서도 뺀다 |
| `-cmt:설명` `-cmtfile:파일` `-date` `-cp:코드페이지` | |
| `-y` | 묻지 않는다. 문제가 있으면 종료 코드로만 알린다 |

종료 코드는 성공 0, 문제 1, 취소 2다.

## 시험

```
python -I tests\run.py       엔진: Python, 7-Zip, 반디집이 있으면 함께 대조한다
python -I tests\cli.py       LumiZip.exe의 명령줄
pwsh tests\shell\menu.ps1    탐색기 메뉴 DLL이 고른 파일마다 내놓는 항목
lumi build tests\shell       레지스트리 등록. out\test\shell\ShellTest.exe <새 파일>로 실행한다. 실제 레지스트리는 바꾸지 않는다
```
