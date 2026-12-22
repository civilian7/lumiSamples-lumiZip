# lumiZip

Lumi로 만든 압축 프로그램 샘플이다. 기능은 반디집을 기준으로 삼았고, 화면과 코드는 새로 만들었다.

## 빌드

```
lumi build .                                프로그램 (bin\LumiZip.exe)
lumi build tests                            엔진 시험 프로그램 (bin\EngineTest.exe)
pwsh native\build.ps1                       bin\lumiarc.dll (libarchive, xz, zstd, zlib-ng)
```

## 배포와 업데이트

`launcher`는 앱을 시작하고 GitHub 릴리스로 업데이트하는 런처다. 공통 코드는 lumiStudio의 `tools\launcher`에 있다. 배포 파일은 `pwsh ..\..\lumi\tools\launcher\publish.ps1 .`으로 만든다. 자세한 내용은 `lumi\tools\launcher\docs\launcher.md`에 있다.

## 화면

- 첫 화면에는 열기와 새로 압축, 도구, 최근 파일이 나온다. 최근 파일은 두 번 클릭하거나 `Enter`로 열고 `Delete`로 목록에서 뺀다. 없어진 파일은 흐리게 나온다.
- 메뉴 모음이 없다. 자주 쓰는 명령은 툴바에 두고 나머지는 `⋯` 메뉴에 모았다. 단축키는 그대로 쓴다.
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
| `src\MainForm` | 본 창: 시작 화면, 트리, 파일 목록, 세부 정보 |
| `src\*Form` | 압축, 풀기, 진행, 덮어쓰기, 암호, 환경 설정 등 대화상자 |
| `src\LumiZip.Preview` | 미리 보기 |
| `src\ViewerForm` | 크게 보기 창 |
| `src\LumiZip.FileViews` | Windows 파일 아이콘이 나오는 목록과 트리 |
| `src\LumiZip.Operations` | 창과 명령줄이 함께 쓰는 작업 |
| `src\LumiZip.Commands` | 명령줄 |
| `src\LumiZip.Shell` | 탐색기 메뉴, 파일 연결, 클립보드, 악성코드 검사(AMSI) |
| `src\LumiZip.DialogForms` | 대화상자의 공통 폼. 고정 크기이고 버튼 줄이 바닥에 붙는다 |
| `src\engine` | 압축 엔진. 화면에 의존하지 않는다 |
| `native` | `lumiarc.dll` |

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

- 압축: 파일을 1MB(Zstandard는 4MB) 블록으로 나눠 여러 코어가 함께 압축한다.
- 풀기: 파일마다 스레드를 나눈다. 8MB가 넘는 파일은 4MB마다 앞 내용을 참조하지 않는 구간을 두고, 구간의 위치를 ZIP 중앙 디렉터리의 확장 필드(`0x4C5A`)에 적는다. 덕분에 큰 파일 하나도 여러 코어로 푼다. 이 필드를 모르는 프로그램은 건너뛰므로 보통 ZIP으로 읽힌다.
- 다른 프로그램이 만든 ZIP에는 이 표가 없다. 큰 파일은 압축 해제와 CRC 계산·쓰기를 두 스레드로 나눈다.

## 명령줄

```
LumiZip <압축 파일>                          창에서 연다
LumiZip x  <압축 파일> [항목 ...]            푼다
LumiZip bx <압축 파일> ...                   여러 개를 푼다
LumiZip c  <압축 파일> <파일 ...>            압축한다
LumiZip bc <파일 ...>                        각각 압축한다
LumiZip a | d | rn <압축 파일> ...           추가, 삭제, 이름 바꾸기
LumiZip t | l <압축 파일>                    테스트, 목록
LumiZip cd [파일 ...]                        압축 창을 연다
```

| 스위치 | 뜻 |
|---|---|
| `-o:폴더` | 풀 곳 |
| `-target:auto\|name\|here\|dlg` | 알아서, 압축 파일명 폴더에, 여기에, 창에서 묻기 |
| `-aoa` `-aos` `-aou` | 덮어쓰기, 건너뛰기, 이름 바꾸기 |
| `-p:암호` `-l:0-9` `-v:크기` `-t:스레드` `-fmt:형식` | `-fmt:zstdzip`은 Zstandard ZIP |
| `-ex:마스크;마스크` `-r-` `-root:폴더` `-storeroot:no` | 담을 것과 담을 자리 |
| `-cmt:설명` `-cmtfile:파일` `-date` `-cp:코드페이지` | |
| `-y` | 묻지 않는다. 문제가 있으면 종료 코드로만 알린다 |

종료 코드는 성공 0, 문제 1, 취소 2다.

## 반디집에 있지만 뺀 것

- 암호가 걸린 7Z·RAR 풀기
- LZH, ZPAQ, ZIPX로 압축하기
- 암호 복구, 이미지 썸네일 목록
- Windows 11 탐색기의 첫 번째 메뉴. "추가 옵션 표시" 안의 메뉴에만 나온다.

## 시험

```
python -I tests\run.py       엔진: Python, 7-Zip, 반디집이 있으면 함께 대조한다
python -I tests\cli.py       LumiZip.exe의 명령줄
```
