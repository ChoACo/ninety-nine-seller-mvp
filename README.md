# Ninety Nine Seller 내부 운영판

나인티 나인 빈티지와 다미네 옷가게에서 사용하는 Windows용 중고의류 검수·번개장터 일괄등록 보조 프로그램입니다. 판매자 화면의 최종 업로드는 사람이 수행합니다.

## 포함 기능

- 사진 선택, 로컬 품질 검사, 촬영 시각 기반 정렬
- 촬영 시각 기준 정렬과 3~8장 상품 묶음 자동 추정
- 상품 수 직접 지정 및 묶음 경계 이동/분할/합치기
- 서명된 설치 파일에만 주입되는 OpenAI Responses API 기반 실제 사진 분석
- 근거 사진·신뢰도·후보를 보존하고 애매한 브랜드·품번·품목·사이즈를 1회 재판독
- 검증된 4개 마켓 출처와 결정론적 가격 엔진 기반 가격 추천
- 근거 사진·신뢰도·후보를 함께 보여 주는 3열 검수 화면
- SQLite 즉시 저장, 재부팅 복구, 일시정지·재개, 수동 수정 이력
- 템플릿에서 추출한 버전 카탈로그로 category/size 사전검증
- `.xlsx`, 사진, `manifest.json`, 검증 보고서의 원자적 패키지 생성
- 내보내기 이력·동일 snapshot 재생성·폴더 열기
- 휴지통·실행 취소·복원
- Authenticode와 Ed25519를 함께 검증하는 Dropbox 자동 업데이트

선택한 JPG/JPEG/PNG 사진은 앱 관리 미디어 폴더로 해시 검증 복사됩니다. 내보내기는 사용자가 지정한 폴더 아래에 기존 데이터와 원본 사진을 변경하지 않는 새 패키지로 생성됩니다.

```text
선택한 내보내기 폴더\Bunjang_YYYYMMDD_HHMMSS\
  bunjang_upload.xlsx
  manifest.json
  validation-report.txt
  배치ID_상품순번_사진순번_해시8.jpg
```

## 실행

Flutter SDK가 설치된 환경에서:

```bash
flutter pub get
flutter run
```

## Windows 설치와 자동 업데이트

직원 PC에는 최초 한 번 내부 Root CA와 게시자 공개 인증서를 신뢰 설치한 뒤, 서명된 `NinetyNineSellerSetup.exe`를 전달합니다. 앱은 관리자 권한 없이 현재 사용자 폴더에 설치됩니다.

```text
%LOCALAPPDATA%\Programs\NinetyNineSeller
```

Dropbox 연결이 들어간 최초 버전만 직원 PC에 직접 설치하면 됩니다. 이후 앱은 시작할 때와 6시간마다 `latest.json`을 확인합니다. 새 버전이 있으면 Ed25519 매니페스트 서명, 파일 크기와 SHA-256, Authenticode 게시자와 인증서 SHA-256을 모두 검증한 뒤 앱을 종료·설치·재실행합니다.

기존 문서 폴더 복사 방식과 한글 코드페이지에 의존한 `.bat` 실행 파일은 제거했습니다. 전체 인증서/키 준비 절차는 [UPDATE_DISTRIBUTION.md](UPDATE_DISTRIBUTION.md)를 따릅니다.

## Dropbox 원클릭 배포

업데이트 배포용 Dropbox 앱은 최초 한 번만 다음 순서로 연결합니다.

1. Dropbox App Console에서 `Scoped access` 앱을 만들고 `App folder`를 선택합니다.
2. 권한에서 `files.metadata.read`, `files.content.read`, `files.content.write`, `sharing.read`, `sharing.write`를 켭니다. `files.metadata.read`는 최근 릴리스 3개만 남기기 위한 목록 조회에 사용합니다.
3. Dropbox 앱의 OAuth redirect URI에 `http://localhost:53682/oauth/callback/`를 추가합니다.
4. `tool\initialize_release_security.ps1`로 내부 인증서, Ed25519 키, 로컬 설정과 바로가기를 생성합니다.
5. `tool\setup_dropbox_release.ps1`을 실행해 App key를 입력하고 브라우저에서 접근을 승인합니다. PKCE 방식이라 App secret이나 승인 코드를 복사하지 않습니다.
6. `tool\set_openai_release_key.ps1`를 실행해 현재 PC에서 OpenAI API 키를 안전하게 입력합니다. 키는 Git에 들어가지 않습니다.
7. 생성된 최초 Dropbox 연동 설치 파일을 직원 PC에 직접 한 번 설치합니다.

연결 후 새 버전 배포는 바탕 화면의 `Ninety Nine Seller - Update Release` 바로가기 하나만 실행합니다. 터미널에서는 `release.ps1`이 같은 단일 진입점입니다.

배포 스크립트가 자동으로 수행하는 작업:

- 새 버전 및 변경 내용 입력
- Git 커밋 후보 전체에서 API 키·토큰·개인키·로컬 배포 설정 검사
- `flutter analyze`와 전체 테스트
- Windows 릴리스와 Inno Setup 설치 파일 생성
- 앱 EXE/DLL과 Inno Setup 설치/제거 파일 Authenticode 서명 및 검증
- 설치 파일 SHA-256 계산과 schema 2 매니페스트 Ed25519 서명
- Dropbox에 버전별 설치 파일과 서명된 매니페스트 업로드
- 새 릴리스를 포함해 최신 설치 파일과 버전별 매니페스트 3세트만 보존
- 마지막 단계에서만 `latest.json` 교체

Dropbox refresh token은 `tool/release_config.local.json`에 Windows DPAPI 암호문으로 저장되며 Git에서 제외됩니다. App secret은 사용하거나 저장하지 않고, 직원용 앱에도 Dropbox 업로드 토큰이 포함되지 않습니다.

내부 Root CA는 직원 PC의 게시자 신뢰와 앱 자체 검증을 제공하지만 Microsoft SmartScreen의 공용 평판을 만들지는 않습니다. 최초 설치는 공개 인증서를 먼저 신뢰 설치하고 서명/지문을 검증하는 PowerShell 경로를 사용합니다. 공용 SmartScreen 평판까지 필요하면 공개 CA의 유료 코드 서명 인증서가 필요합니다.

OpenAI 키는 소스·Git·SQLite·로그에 저장하지 않습니다. 운영자가 `tool\set_openai_release_key.ps1`에서 입력한 키는 현재 Windows 계정 DPAPI로만 보호한 뒤, 릴리스 빌드 중 임시 Dart define 파일로 주입되고 즉시 삭제됩니다. 설치 파일에 포함되는 키는 내부 소수 PC용이라는 전제의 선택이며, 설치 파일을 받은 사람은 추출할 수 있습니다. 키 교체가 필요하면 OpenAI에서 새 키를 만들고 이 스크립트로 새 키를 등록해 필수 업데이트를 배포한 뒤 이전 키를 폐기합니다.

## AI 연결 진단

앱은 OpenAI Responses API에 직접 연결합니다. 별도의 Cloudflare Worker, D1, 장치 등록, 외부 오류 보고 Dropbox 저장소는 사용하지 않습니다. 저장·검수·내보내기·재시작 복구는 계속 로컬 SQLite에서 동작합니다.

로컬 자동 테스트는 직접 API 요청이 `store:false`를 사용하고, 사진을 Data URL로 전송하며, 시세 출처를 번개장터·후르츠패밀리·KREAM·당근의 인용된 URL로 제한하는지 검사합니다.

```bash
flutter test test/gateway_ai_boundary_contract_test.dart test/direct_openai_client_test.dart test/seller_analysis_workflow_service_test.dart
```

Windows에서 상품 DB 읽기와 쓰기를 별도로 검사합니다.

```bash
dart run tool/verify_sqlite.dart
```

이 폴더가 완전한 플랫폼 프로젝트가 아니라면 한 번만 아래처럼 플랫폼 파일을 생성하세요.

```bash
flutter create .
flutter pub get
flutter run
```

## 운영 전 품질 게이트

실사진 평가 전에는 `tool\set_openai_release_key.ps1 -RecognitionModel <모델> -RecognitionReviewModel <모델> -MarketModel <모델>`로 선택할 모델을 명시합니다. 재확인 모델을 비우면 인식 모델을 한 번 더 사용합니다. 50상품 shadow 평가와 100상품 정확도 평가에서 인식·카테고리·가격 근거의 정확도를 기록하고, 기준 미달 항목은 자동 등록하지 않고 검수 화면으로 보냅니다.

실사진 평가 결과는 사진과 분리된 로컬 JSON으로 보관합니다. 각 사례에는 사람이 확인한 `expected` 필드와 앱이 저장한 AI `result`를 넣고 아래 도구로 오답 목록을 만듭니다. 정답을 적지 않은 필드는 정확도에서 제외하므로, 추정 정답으로 수치를 부풀리지 않습니다.

```bash
dart run tool/evaluate_recognition.dart --input evaluation-cases.json --output evaluation-report.json
```
