# Microsoft Store에 적는 내용

파트너 센터에 그대로 붙여 넣는다. 범주는 유틸리티 및 도구, 가격은 무료, 개인정보처리방침은 https://github.com/civilian7/lumiStudio-samples/blob/main/lumiZip/docs/privacy.md

## 한국어

### 설명

lumiZip은 압축 파일을 열고 만드는 무료 프로그램입니다. 광고가 없고 회원 가입도 필요 없습니다.

ZIP, 7Z, RAR는 물론 알집의 ALZ와 EGG도 풉니다. 풀지 않고 안에 든 사진이나 문서를 먼저 볼 수 있습니다. 탐색기에서 압축 파일을 여러 개 골라 한 번에 풀 수도 있습니다. 한글 파일 이름이 깨지지 않습니다.

압축할 때는 암호를 걸거나 큰 파일을 여러 개로 나눌 수 있습니다. 자주 쓰는 설정은 프로필로 저장해 두세요. 오래 보관할 파일이라면 깨져도 되살릴 수 있는 복구 파일을 함께 만들면 됩니다.

이미 만든 ZIP과 7Z는 풀지 않고 파일을 넣거나 빼고 암호를 바꿀 수 있습니다. ALZ, EGG, RAR를 ZIP이나 7Z로 변환하고 폴더에서 똑같은 파일을 찾아 정리하는 기능도 있습니다.

압축: ZIP, 7Z, TAR, TGZ, TXZ, TZST, ISO, GZ, XZ, ZST, 스스로 풀리는 EXE
풀기: 위 형식과 ALZ, EGG, RAR, BZ2, TBZ, CAB, DEB, RPM, WIM, ESD, SWM, VHD, VHDX, IMG, DMG, MSI

### 제품 기능

- ZIP, 7Z, RAR, ALZ, EGG를 비롯한 28가지 형식 풀기
- 풀지 않고 그림과 문서 미리 보기
- 탐색기의 오른쪽 단추 메뉴에서 바로 풀고 압축하기
- 압축 파일 여러 개를 한 번에 풀기
- ZIP과 7Z에 암호 걸기, 바꾸기, 없애기
- 큰 압축 파일을 여러 개로 나누기
- 깨진 압축 파일을 되살리는 복구 파일
- ALZ, EGG, RAR를 ZIP이나 7Z로 변환
- 어두운 화면, 한국어와 영어

### 검색어

압축, 압축풀기, zip, 7z, rar, alz, egg

### 화면 설명

1. ko-viewer: 풀지 않고 사진을 미리 봅니다
2. ko-main: 압축 파일에 든 파일과 폴더
3. ko-start: 파일을 끌어다 놓으면 시작합니다
4. ko-dark: 어두운 화면

## English

### Description

lumiZip opens and makes archives. It is free, has no advertising and needs no account.

It extracts ZIP, 7Z and RAR, and also ALZ and EGG, the formats of Korea's ALZip. Look at the pictures and documents in an archive before you extract it, or select several archives in File Explorer and extract them all at once. Korean file names come out right.

When you compress, you can set a password or split a large archive into parts, and save the settings you use often as a profile. For files you want to keep for years, add recovery files that can repair a damaged archive.

You can add and remove files in a ZIP or 7Z and change its password without extracting it first. lumiZip also converts ALZ, EGG and RAR to ZIP or 7Z, and finds identical files in a folder.

Compress: ZIP, 7Z, TAR, TGZ, TXZ, TZST, ISO, GZ, XZ, ZST, self-extracting EXE
Extract: all of these and ALZ, EGG, RAR, BZ2, TBZ, CAB, DEB, RPM, WIM, ESD, SWM, VHD, VHDX, IMG, DMG, MSI

### Product features

- Extracts 28 formats, among them ZIP, 7Z, RAR, ALZ and EGG
- Preview pictures and documents without extracting
- Extract and compress from File Explorer's context menu
- Extract several archives at once
- Set, change or remove the password of a ZIP or 7Z
- Split large archives into parts
- Recovery files that repair damaged archives
- Convert ALZ, EGG and RAR to ZIP or 7Z
- Dark mode; Korean and English

### Search terms

zip, 7z, rar, unzip, archive, alz, egg

### Captions

1. en-viewer: Preview pictures without extracting
2. en-main: The files and folders in an archive
3. en-start: Drop files here to start
4. en-dark: Dark mode

## runFullTrust를 쓰는 까닭 (제출 옵션)

lumiZip is a classic Win32 desktop application (x64), packaged as MSIX. It needs runFullTrust because its executable runs as a full trust process: it reads and writes archives and extracted files in any folder the user chooses, starts from the command line, and adds commands to File Explorer's context menu through a COM server (lumizipmenu.dll) that starts the program for the selected files. It installs no service or driver, and does not ask for administrator rights in normal use.

## 심사 메모

No account or special setup is needed. To test: select some files in File Explorer, right-click, choose lumiZip and compress them; right-click the ZIP and choose lumiZip to extract it. The program follows the language of Windows (Korean or English); the button in the title bar changes it. The Store package has no updater of its own and makes no network connections by itself.
