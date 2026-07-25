# 서명된 Windows 설치와 Dropbox 자동 업데이트

## 구성

```text
운영자 PC
  release.ps1
    -> Flutter 분석·테스트
    -> OpenAI 키를 빌드 중에만 임시 define으로 주입
    -> EXE/DLL/설치 파일 Authenticode 서명·검증
    -> schema 2 매니페스트 Ed25519 서명
    -> Dropbox에 설치 파일과 latest.json 게시

내부 PC
  시작 시·6시간마다 latest.json 확인
    -> Ed25519 매니페스트·SHA-256·Authenticode 검증
    -> 모두 일치할 때만 사용자 폴더에 업데이트 설치
```

Cloudflare Worker, D1, R2, 장치 등록, 별도 오류 보고 Dropbox 앱은 사용하지 않는다. AI 분석과 시세 검색은 내부 설치 파일에서 OpenAI Responses API로 직접 실행하며, 진행 상태·검수·내보내기·복구 데이터는 로컬 SQLite에 남는다.

## 1. 운영자 PC 초기화

Windows 10/11 SDK의 `signtool.exe`, Inno Setup 6, Flutter를 설치한 뒤 실행한다.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tool\initialize_release_security.ps1
```

이 명령은 내부 Root CA, 코드 서명 인증서, Ed25519 업데이트 키, Git 제외 로컬 설정, 릴리스 바로가기를 만든다. `*.private.pfx`와 Ed25519 개인 키는 운영자 PC 밖으로 내보내거나 Git·Dropbox·메신저에 올리지 않는다.

## 2. Dropbox 업데이트 최초 연결

Dropbox App Console에서 다음과 같이 만든다.

- API: Scoped access
- 접근 범위: App folder
- 권한: `files.metadata.read`, `files.content.read`, `files.content.write`, `sharing.read`, `sharing.write`
- OAuth redirect URI: `http://localhost:53682/oauth/callback/`

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tool\setup_dropbox_release.ps1
```

PKCE localhost 콜백을 사용하므로 Dropbox App secret이나 승인 코드를 복사하지 않는다. Refresh token은 현재 Windows 계정의 DPAPI 암호문으로만 저장된다.

## 3. OpenAI 키 등록

채팅·Git·문서에 키를 적지 말고 운영자 PC에서 아래 명령을 실행해 키를 입력한다. 기본값은 인식·재확인·시세에 같은 모델을 쓰며, `-RecognitionReviewModel`로 재확인 전용 모델을 지정할 수 있다.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tool\set_openai_release_key.ps1
```

키는 `release_config.local.json`의 현재 사용자 DPAPI 암호문으로 저장된다. 릴리스 스크립트는 빌드 중에만 시스템 임시 폴더의 JSON define 파일로 복호화해 전달하고, 빌드 후 해당 파일과 폴더를 삭제한다.

내부 전용 설치 파일에 키를 넣는 구조이므로 키 추출을 완전히 막을 수는 없다. 키를 교체할 때는 OpenAI에서 새 키를 만들고 위 명령으로 새 키를 등록한 다음, 필수 업데이트를 게시하고 이전 키를 폐기한다.

## 4. 한 번 클릭 배포

바탕 화면의 `Ninety Nine Seller - Update Release` 바로가기를 실행하거나 다음 명령을 사용한다.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\release.ps1
```

스크립트는 소스 비밀 검사, `flutter analyze`, 전체 테스트, Windows 릴리스 빌드, Authenticode 서명·타임스탬프·검증, 설치 파일 SHA-256, Ed25519 매니페스트 서명과 Dropbox 업로드를 차례로 수행한다. 업로드와 정리가 모두 성공한 뒤에만 `latest.json`을 마지막으로 교체한다.

Dropbox에 올리지 않는 로컬 리허설은 다음처럼 실행한다.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\release.ps1 `
  -Version 0.1.2 -Build 3 -ReleaseNotes "서명 예행연습" `
  -SkipTests -SkipUpload
```

## 5. 내부 PC 최초 설치

직원 PC에는 Root·게시자 공개 인증서, `release_trust_bundle.json`, `install_internal_release_trust.ps1`만 전달한다. 그 뒤 서명된 최초 `NinetyNineSellerSetup.exe`를 설치한다. 공개 인증서 SHA-256은 파일 전달과 다른 경로로 대조한다.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File .\install_internal_release_trust.ps1 `
  -BundleDirectory . `
  -ExpectedRootSha256 <ROOT_SHA256> `
  -ExpectedPublisherSha256 <PUBLISHER_SHA256>
```

사설 내부 인증서는 Windows의 게시자 신뢰와 앱 자체 업데이트 검증을 제공하지만 Microsoft SmartScreen의 공용 평판을 만들지는 않는다. 모든 PC에서 브라우저 SmartScreen 경고까지 없애려면 공개 CA의 유료 코드 서명 인증서가 필요하다.

## 6. 게시 결과 확인

```powershell
dart run tool/verify_published_update.dart `
  --manifest "<manifestPublicUrl>" `
  --current-version 0.1.0 `
  --current-build 1 `
  --expect updateAvailable `
  --key-id "<updateSigning.keyId>" `
  --public-key "<updateSigning.publicKey>"
```

잘못된 릴리스는 이전 소스를 현재보다 높은 build 번호로 다시 게시한다. 앱은 잘못된 서명, 해시, 크기, 게시자 또는 인증서 지문을 가진 파일을 실행하지 않는다.
