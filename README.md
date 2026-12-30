# lumiZip

**빠르고 광고 없는 무료 압축 프로그램입니다.** 12코어 PC에서 1GB 파일 하나를 0.83초에 압축했습니다. [같은 PC에서 잰 반디집](#반디집과의-속도-비교)보다 3.9배 빨랐습니다.

ZIP, 7Z, RAR는 물론 알집의 ALZ와 EGG까지 풉니다. Windows 10과 11(64비트)에서 씁니다.

**[내려받기](https://github.com/civilian7/lumiSamples-lumiZip/releases/latest)** · [사용 설명서](docs/manual.md) · [개발 문서](docs/lumizip.md)

![lumiZip 첫 화면](docs/images/start.png)

## 이런 점이 좋습니다

### 큰 파일도 금방 끝납니다

모든 코어를 나눠 씁니다. 1.06GB 파일 하나를 ZIP으로 묶고 푼 시간입니다.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/speed-large-dark.svg">
  <img src="docs/images/speed-large-light.svg" alt="1.06GB 파일의 압축과 풀기 시간. 압축은 lumiZip 0.83초, 반디집 3.24초">
</picture>

파일이 작고 많으면 푸는 시간은 둘이 비슷합니다. [전체 결과와 잰 방법](#반디집과의-속도-비교)도 있습니다.

### 광고가 없고 소스를 공개합니다

무료이고 광고가 나오지 않습니다. 소스는 이 저장소에 [MIT 라이선스](LICENSE)로 공개되어 있습니다.

### 받은 파일은 거의 다 풉니다

ZIP, 7Z, RAR, ISO, 알집의 ALZ와 EGG 등 [28가지 형식](#지원-형식)을 풉니다. 풀지 않고 안에 든 그림이나 문서를 볼 수도 있습니다.

### Mac에서 온 한글 이름이 깨지지 않습니다

Mac에서 만든 압축 파일을 Windows에서 풀면 한글 이름의 자모가 흩어질 때가 있습니다. lumiZip은 풀면서 이름을 합칩니다. 처음부터 켜져 있어 따로 할 일이 없습니다.

| 압축 파일에 든 이름 | lumiZip으로 푼 이름 |
|---|---|
| `ㅎㅚㅇㅢㄹㅗㄱ.docx` | `회의록.docx` |

### 개발 폴더를 그대로 골라도 됩니다

- **`.gitignore`를 읽습니다.** 옵션을 켜면 `node_modules`나 빌드 결과처럼 Git이 무시하는 파일을 빼고 묶습니다.
- **Git 기록을 뺍니다.** 옵션을 켜면 `.git`을 빼고 소스만 묶습니다.
- **링크를 따라가지 않습니다.** 정션이나 심볼릭 링크로 이어 둔 큰 데이터가 딸려 들어가지 않습니다.
- **필요 없는 파일을 뺍니다.** `.DS_Store`와 `Thumbs.db`는 처음부터 빠집니다. `.git` 같은 Git 항목은 버튼 한 번으로 더하고 `*.tmp`처럼 직접 적을 수도 있습니다.

![폴더를 압축할 때 뺄 파일을 정하는 화면](docs/images/opt-exclude.png)

### 내 파일을 함부로 지우지 않습니다

- 압축한 뒤 원본을 지우도록 켜도 압축 파일에 제대로 들어간 파일만 지웁니다. 압축하는 사이에 바뀐 파일과 링크 너머의 파일은 남깁니다.
- 압축 파일은 안에 든 것이 모두 풀렸을 때만 지웁니다.
- 되돌리기 어려운 옵션을 켜면 저장하기 전에 무엇이 위험한지 알리고 다시 묻습니다.

## 설치

가장 쉬운 방법은 **[Microsoft Store에서 설치](https://apps.microsoft.com/detail/9MV95C4VC73G)**하는 것입니다. **지금은 심사 중이라 아직 받을 수 없습니다.** 공개되면 경고 창이 나오지 않고 업데이트도 스토어가 합니다.

그때까지는 [내려받기 페이지](https://github.com/civilian7/lumiSamples-lumiZip/releases/latest)에서 파일 하나를 고릅니다.

| 파일 | 이럴 때 |
|---|---|
| `LumiZip-setup-버전.exe` | 설치해서 쓸 때. 잘 모르겠으면 이것을 받으세요 |
| `LumiZip-버전.zip` | 설치하지 않고 쓸 때. 원하는 폴더에 풀고 `LumiZip.exe`를 실행합니다 |

내려받은 파일은 아직 코드 서명을 하지 않아 처음 실행할 때 Windows가 경고할 수 있습니다. 그럴 때는 [설명서의 설치하기](docs/manual.md#설치하기)를 보세요.

## 이런 일도 합니다

![압축 파일을 연 화면](docs/images/main.png)

- **풀지 않고 보기**: 그림, 소스 코드, CSV와 엑셀 표, 압축 파일 속 압축 파일을 바로 봅니다.
- **탐색기 메뉴**: 파일을 오른쪽 단추로 눌러 바로 풀거나 압축합니다. 압축 파일 여러 개도 한 번에 풉니다.
- **암호와 분할**: AES-256으로 암호를 걸고, 큰 파일은 여러 개로 나눕니다.
- **같은 이름의 파일**: 덮어쓸지 물어봅니다. 내용까지 같으면 건너뜁니다.
- **폴더 보관**: 폴더를 ZIP 하나로 모읍니다. 다시 보관할 때는 바뀐 파일만 넣습니다.
- **압축 파일 고치기**: ZIP과 7Z는 풀지 않고 파일을 넣거나 뺍니다. 암호도 바꿉니다.
- **형식 변환**: ALZ, EGG, RAR를 ZIP이나 7Z로 바꿉니다.
- **민감 정보 검사**: 압축하기 전에 암호, 인증 키, 주민등록번호가 든 파일을 찾아 알립니다.
- **비교와 정리**: 압축 파일과 폴더가 같은지 비교하고 폴더에서 똑같은 파일을 찾습니다.
- **복구**: 복구 파일을 만들어 두면 깨진 압축 파일을 되살립니다. 없어도 ZIP은 온전한 파일만 모아 새로 만듭니다.
- **한국어와 영어**: Windows의 언어를 따르고 제목 막대에서 바꿀 수 있습니다.
- **내 로고**: 첫 화면의 배경에 회사 로고나 좋아하는 그림을 넣습니다.
- **명령줄**: 창에서 하는 압축과 풀기를 [명령으로도](docs/manual.md#명령줄) 실행합니다.

새 버전이 나오면 왼쪽 위의 **lumiZip** 버튼이 깜빡입니다. 메뉴에서 바뀐 내용을 보고 업데이트할 수 있습니다. 스토어에서 받은 lumiZip은 스토어가 업데이트합니다.

## 지원 형식

| | 형식 |
|---|---|
| 압축 | ZIP, ZIP(Zstandard), EXE, 7Z, TAR, TGZ, TXZ, TZST, ISO, GZ, XZ, ZST |
| 풀기 | 위 형식과 ALZ, EGG, RAR, BZ2, TBZ, CAB, DEB, RPM |
| 이미지와 설치 파일 풀기 | WIM, ESD, SWM, VHD, VHDX, IMG, DMG, MSI |

암호가 걸린 7Z, RAR, ALZ, EGG도 풉니다. 풀지 못하는 경우는 [설명서의 지원 형식](docs/manual.md#지원-형식)에 있습니다.

## 반디집과의 속도 비교

ZIP(Deflate, 기본 압축 수준)으로 압축하고 푸는 데 걸린 시간입니다. 막대가 짧을수록 빠릅니다.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/speed-all-dark.svg">
  <img src="docs/images/speed-all-light.svg" alt="세 가지 자료로 잰 lumiZip과 반디집의 압축과 풀기 시간. 숫자는 아래 표에 있습니다">
</picture>

큰 파일은 여러 코어로 나눠 처리해서 차이가 큽니다. 작은 파일이 많은 자료를 풀 때는 대부분 파일을 만드는 시간이라 두 프로그램이 비슷합니다. 압축한 크기는 세 자료 모두 0.3% 안에서 같습니다. 코어 수와 디스크에 따라 결과가 달라집니다.

<details>
<summary>숫자와 잰 방법 보기</summary>

| 자료 | 작업 | lumiZip 0.7.0(초) | 반디집 8.02 베타(초) |
|---|---|---:|---:|
| 큰 파일 1개, 1.06GB | 압축 | 0.83 | 3.24 |
|  | 자기가 만든 ZIP 풀기 | 0.48 | 2.79 |
|  | 상대가 만든 ZIP 풀기 | 1.54 | 2.71 |
| 여러 종류의 파일 12개, 212MB | 압축 | 0.27 | 0.69 |
|  | 자기가 만든 ZIP 풀기 | 0.21 | 0.24 |
|  | 상대가 만든 ZIP 풀기 | 0.16 | 0.23 |
| 소스 파일 4,138개, 98MB | 압축 | 0.42 | 0.96 |
|  | 자기가 만든 ZIP 풀기 | 2.71 | 2.94 |
|  | 상대가 만든 ZIP 풀기 | 2.58 | 2.91 |

- **시간:** 명령줄로 실행해 끝날 때까지 쟀습니다. 프로그램이 뜨는 시간도 들어 있습니다. lumiZip은 약 0.08초, 반디집의 콘솔 도구 `bz.exe`는 약 0.02초입니다.
- **방법:** 두 프로그램을 번갈아 실행하고 5번 잰 값의 중앙값을 적었습니다. 푼 파일이 원본과 같은지도 확인했습니다.
- **자료:** 12개짜리는 [Silesia 말뭉치](https://sun.aei.polsl.pl/~sdeor/index.php?page=silesia)이고 큰 파일은 이것을 이어 5번 반복한 것입니다. 소스 파일은 [MoonCompiler](https://github.com/civilian7/MoonCompiler)의 `rtl`, `compiler`, `runtime` 폴더입니다.
- **환경:** Ryzen Threadripper PRO 5945WX(12코어), 메모리 128GB, SATA SSD(Samsung 870 EVO), Windows 11, Windows Defender 켬. 2026년 12월 23일에 쟀습니다.

</details>

## 빌드

[lumiStudio](https://github.com/civilian7/lumiStudio)로 만든 프로그램입니다. 직접 빌드하려면 lumiStudio를 `lumi`라는 이름으로 이 저장소와 같은 폴더에 받아 빌드합니다. 그다음 두 저장소가 있는 폴더에서 실행합니다.

```
lumi\bin\lumi.exe build lumiSamples-lumiZip
```

ZIP 이외의 형식을 쓰려면 `native\build.ps1`로 `lumiarc.dll`도 빌드해야 합니다. 이때 lumiStudio의 `lumicompress.dll`도 `bin`으로 복사합니다. 탐색기 메뉴에 쓰는 `lumizipmenu.dll`도 함께 만들어집니다. Visual Studio의 C++ 도구가 필요합니다.

## 후원

lumiZip은 무료이고 소스를 공개합니다. 도움이 되었다면 후원으로 응원해 주세요. 시험하고 고치고 새 형식과 기능을 넣는 시간에 쓰입니다.

[♥ GitHub Sponsors에서 후원하기](https://github.com/sponsors/civilian7) · [후원자 목록](SPONSORS.md)

## 라이선스

[MIT](LICENSE)
