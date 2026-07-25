# Windows 설치 및 자동 업데이트

## 배포 구조

```text
main 브랜치 새 커밋
  -> GitHub Actions (Windows)
  -> 비밀 검사 + flutter analyze + flutter test
  -> Flutter Windows release + Inno Setup
  -> 설치 파일 SHA-256 + 커밋 SHA가 포함된 매니페스트
  -> Ed25519 매니페스트 서명
  -> Dropbox 버전 파일 업로드
  -> 검증 성공 후 latest.json을 마지막으로 교체

설치된 앱
  -> 시작 시와 6시간마다 latest.json 확인
  -> Ed25519 + HTTPS + 파일 크기 + SHA-256 검증
  -> 새 버전이면 현재 사용자 폴더에 자동 설치 후 재실행
```

개인용 프로그램에 필요하지 않은 사설 Root CA, 사내 게시자 인증서, 장치 등록, 별도 업데이트 서버는 사용하지 않습니다. Windows SmartScreen은 공용 코드 서명 평판이 없는 설치 파일에 경고를 표시할 수 있습니다.

## GitHub Actions 설정

저장소의 Actions secrets에는 다음 이름을 등록합니다. 실제 값은 소스와 문서에 기록하지 않습니다.

- `DROPBOX_APP_KEY`
- `DROPBOX_REFRESH_TOKEN`
- `DROPBOX_ROOT`
- `UPDATE_MANIFEST_URL`
- `UPDATE_SIGNING_KEY_ID`
- `UPDATE_SIGNING_PUBLIC_KEY`
- `UPDATE_SIGNING_PRIVATE_KEY_JSON`

워크플로는 `.github/workflows/release.yml`에 있으며 `main` push와 수동 실행을 지원합니다. 버전은 `pubspec.yaml`과 워크플로의 `RELEASE_VERSION`을 함께 올립니다. 빌드 번호는 GitHub Actions run number를 사용하므로 같은 버전에서도 항상 증가합니다.

커밋 제목에 `[skip ci]`를 넣은 중간 커밋은 배포하지 않습니다. 실제 배포 커밋에는 이 문구를 넣지 않습니다.

## 로컬 릴리스 리허설

`tool/release_config.local.example.json`을 참고해 Git에서 제외되는 `tool/release_config.local.json`을 준비합니다. 로컬 refresh token은 Windows DPAPI 암호문으로 둘 수 있으며, 업데이트 개인 키는 저장소 밖의 파일을 가리켜야 합니다.

Dropbox에 업로드하지 않고 설치 파일까지만 확인하려면:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File .\release.ps1 `
  -Version 0.3.1 `
  -Build 6 `
  -ReleaseNotes "로컬 설치 검증" `
  -SkipUpload
```

`-SkipTests`는 이미 같은 커밋에서 전체 검증을 끝낸 반복 빌드에만 사용합니다.

생성 파일:

```text
dist\installer\NinetyNineSellerSetup.exe
dist\installer\NinetyNineSellerSetup.sha256
```

해시를 확인하고 자동으로 조용히 설치하려면:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File .\install_windows_release.ps1 `
  -NoLaunch
```

## 최초 설치

다른 PC에는 다음 두 파일만 전달하면 됩니다.

- `NinetyNineSellerSetup.exe`
- `NinetyNineSellerSetup.sha256` (수동 무결성 확인용)

설치가 끝나면 앱의 **설정** 화면에서 그 PC가 사용할 OpenAI API 키를 등록합니다. 저장된 키는 화면에 다시 표시되지 않으며 교체·삭제만 할 수 있습니다.

## 게시 결과 검증

서명된 공개 매니페스트를 이전 버전 관점에서 확인합니다.

```powershell
dart run tool/verify_published_update.dart `
  --manifest "<manifestPublicUrl>" `
  --current-version 0.1.0 `
  --current-build 1 `
  --expect updateAvailable `
  --key-id "<updateSigning.keyId>" `
  --public-key "<updateSigning.publicKey>"
```

현재 게시 버전으로 다시 실행할 때는 `--expect upToDate`가 나와야 합니다. 앱은 잘못된 매니페스트 서명, HTTPS가 아닌 주소, 다른 키 ID, 잘못된 파일 크기 또는 SHA-256을 가진 설치 파일을 실행하지 않습니다.

## 롤백

이미 게시한 build 번호는 재사용하지 않습니다. 문제가 생기면 정상 소스로 새 커밋을 만들고 더 높은 Actions run number로 다시 게시합니다. `latest.json`은 모든 업로드와 서명 검증이 끝난 마지막 단계에서만 교체되므로 중간 실패가 기존 설치자의 업데이트 경로를 깨뜨리지 않습니다.
