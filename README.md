# Ninety Nine Seller

개인용 Windows 상품 분석·시세 조사·번개장터 엑셀 생성 프로그램입니다.

사진을 상품별로 묶고 OpenAI로 상품 정보를 판독한 뒤, 허용된 중고 거래 사이트의 시세 근거를 확인합니다. 사용자가 결과를 검수하면 번개장터 등록용 `.xlsx`와 원본 사진 사본을 하나의 완성 패키지로 만듭니다.

## 사용 흐름

앱은 네 화면만 사용합니다.

1. **사진 작업**: JPG/JPEG/PNG 선택, 촬영 시각 정렬, 상품별 3~8장 자동 묶음, 경계 수정, 분석 실행
2. **상품 검수**: 등록 가능·분석 필요·재분석 상품 확인, 인식값과 가격 수정
3. **엑셀 내보내기**: 검수가 끝난 상품의 번개장터 등록 패키지 생성 및 이력 확인
4. **설정**: 이 PC의 OpenAI API 키 교체·삭제, 상품 DB 백업·복구, 휴지통

사진 품질 문제는 분석을 막지 않고 경고로 남깁니다. 브랜드·카테고리·사이즈 충돌, 확인되지 않은 카테고리 ID, 근거가 부족한 가격은 자동 확정하지 않고 상품 검수로 보냅니다.

## 주요 원칙

- 선택한 원본 사진은 바꾸지 않고 앱 관리 폴더로 해시 검증 복사합니다.
- 같은 사진을 다시 분석하면 저장된 결과를 재사용해 불필요한 AI 호출을 줄입니다.
- 시세 검색은 번개장터, 후르츠패밀리, KREAM, 당근 출처만 허용합니다.
- 가격 결과에는 근거 등급(A/B/C/부족)과 출처를 함께 저장합니다.
- 번개장터 카테고리는 확인된 카탈로그 ID만 사용하며 모르는 ID의 이름을 추측하지 않습니다.
- SQLite 저장, 재시작 복구, 수동 수정 이력, 휴지통, 최근 3일 DB 백업을 유지합니다.
- 내보내기는 템플릿·사진·`manifest.json`·검증 보고서를 임시 폴더에서 완성한 뒤 한 번에 공개합니다.

```text
선택한 폴더\Bunjang_YYYYMMDD_HHMMSS\
  bunjang_upload.xlsx
  manifest.json
  validation-report.txt
  배치ID_상품순번_사진순번_해시8.jpg
```

## OpenAI API 키

설정 화면은 저장된 키의 값을 조회하거나 표시할 수 없습니다. 현재 등록 여부만 보이며, 새 키 입력을 통한 교체와 삭제만 가능합니다.

키는 설치 파일·Git·SQLite·로그에 들어가지 않습니다. 각 Windows 사용자가 자신의 PC에서 한 번 등록하며 `%LOCALAPPDATA%\NinetyNineSeller\config\openai_key.dpapi`에 Windows DPAPI `CurrentUser` 암호문으로 저장됩니다. 평문 복호화는 OpenAI 요청을 보내는 순간의 요청 서비스에만 허용됩니다.

따라서 다른 PC에 설치한 뒤에는 그 PC의 설정 화면에서 API 키를 별도로 등록해야 합니다.

## 개발 실행과 검증

필수 도구는 Flutter 3.44.5 이상, Windows 빌드 도구, Inno Setup 6입니다.

```powershell
flutter pub get
flutter analyze
flutter test
flutter run -d windows
```

소스에 API 키·토큰·개인 키가 섞이지 않았는지 별도로 검사합니다.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File .\tool\verify_source_secrets.ps1
```

## Windows 설치와 자동 업데이트

최초 설치 파일은 `NinetyNineSellerSetup.exe` 하나입니다. 관리자 권한 없이 현재 사용자 폴더에 설치됩니다.

```text
%LOCALAPPDATA%\Programs\NinetyNineSeller
```

앱은 시작할 때와 6시간마다 업데이트를 확인합니다. 새 버전은 HTTPS로 내려받고, Ed25519로 서명된 매니페스트의 버전·커밋 SHA·파일 크기·SHA-256이 모두 맞을 때만 앱 종료 후 자동 설치하고 다시 실행합니다.

`main` 브랜치에 새 커밋을 푸시하면 GitHub Actions가 분석·전체 테스트·Windows 빌드·Inno Setup 패키징을 수행하고 Dropbox의 설치 파일과 `latest.json`을 게시합니다. 자세한 절차는 [UPDATE_DISTRIBUTION.md](UPDATE_DISTRIBUTION.md)를 참고합니다.

## 직접 OpenAI 연결 점검

앱은 별도 서버 없이 OpenAI Responses API에 직접 연결하고 `store: false`를 사용합니다. 실제 사진 점검은 현재 Windows 사용자의 DPAPI 키를 사용합니다.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File .\tool\run_live_direct_openai_smoke_test.ps1 `
  -ImagePath "C:\path\to\product.jpg"
```

평가용 정답 JSON이 있으면 다음 도구로 필드별 정확도와 오답을 계산합니다.

```powershell
dart run tool/evaluate_recognition.dart `
  --input evaluation-cases.json `
  --output evaluation-report.json
```
