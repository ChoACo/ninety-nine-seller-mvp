# 새 세션 인계 메모

작성일: 2026-07-22

## 현재 완료된 사항

- Cloudflare Worker/D1/R2, 장치 인증, 외부 오류 보고를 제거하고 설치 파일의 OpenAI Responses API 직접 연결로 전환했다.
- OpenAI 키는 `tool/release_config.local.json`의 Windows DPAPI 보호 값으로만 보관한다. 원문은 소스, SQLite, 로그, Git에 두지 않는다.
- Dropbox는 서명된 설치 파일 및 업데이트 매니페스트 배포 용도로만 남겼다. 아직 이번 변경본은 Dropbox에 업로드하지 않았다.
- 내부 코드서명 인증서로 생성한 기존 설치 파일은 Authenticode `Valid` 및 타임스탬프를 확인했다. SmartScreen 완전 제거는 목표가 아니다.
- 전체 Flutter 테스트 210개, `flutter analyze`, `tool/verify_source_secrets.ps1`를 통과했다.
- 실제 사진 `C:\Users\rlaal\Downloads\앨범 1\20260619_153403.jpg`로 라이브 OpenAI 점검을 했다.
  - 인식 흐름 통과: 첫 판독은 작은 라벨을 보수적으로 `unknown` 처리했고, 전체 흐름 재실행에서는 `Marcelo Burlon County of Milan`, 그래픽 반팔 티셔츠로 판독했다.
  - 허용 마켓(번개장터·후르츠패밀리·KREAM·당근)만 대상으로 한 시세 검색이 통과했고, 검증된 관측 4건이 반환됐다.

## 이번에 수정한 오류

OpenAI Responses의 strict JSON schema가 `uniqueItems`를 허용하지 않아 실제 인식 요청이 `invalid_json_schema`로 거절됐다.

- `lib/services/direct_openai_client.dart`에서 근거 사진 ID 배열의 `uniqueItems` 제약을 제거했다.
- 동일 파일에 원문 응답·사진·키를 남기지 않는 짧은 로컬 진단 문자열을 추가했다.
- `tool/live_direct_openai_smoke_test.dart`와 `tool/run_live_direct_openai_smoke_test.ps1`를 추가해, 실제 사진으로 인식만 또는 인식+시세를 다시 검증할 수 있다.

## 중단된 작업

- `0.1.2+4` 로컬 설치본 재생성은 Windows 런타임 파일 서명/검증 단계에서 오래 걸려 중단했다.
- 해당 프로세스는 종료했으며 Dropbox 업로드는 시작되지 않았다.
- `dist/installer/NinetyNineSellerSetup.exe`는 이전 성공 설치본이 남아 있을 수 있으므로, 이번 코드가 반영된 배포본으로 사용하면 안 된다. 새 빌드를 성공적으로 끝낸 뒤에만 사용한다.

## 새 세션의 권장 순서

1. `flutter test`, `flutter analyze`, `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tool\verify_source_secrets.ps1`을 실행한다.
2. 필요하면 실제 사진 재검수:
   ```powershell
   powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tool\run_live_direct_openai_smoke_test.ps1 -ImagePath 'C:\Users\rlaal\Downloads\앨범 1\20260619_153403.jpg'
   ```
3. 배포 전에는 새 빌드 번호를 사용해 완전한 로컬 서명 빌드를 만든다. 중단된 build 4와 구분하도록 build 5 이상을 권장한다.
   ```powershell
   powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\release.ps1 -Version 0.1.2 -Build 5 -ReleaseNotes '직접 OpenAI 실사진 인식 및 시세 검수, Responses JSON 스키마 호환 수정' -SkipTests -SkipUpload
   ```
4. 설치 파일의 Authenticode가 `Valid`인지 확인한 뒤, 두 매장 PC 중 한 대에서 설치·사진 검수·업데이트 확인을 먼저 수행한다.
5. 그 다음에만 Dropbox 배포를 실행한다. Dropbox 업로드는 외부 상태를 변경하므로 새 세션에서 사용자에게 최종 확인을 받는다.

## 보안 및 정리 상태

- 라이브 점검의 임시 이미지와 키 정의 JSON은 모두 삭제했다.
- OpenAI 일회용 RSA 수신 개인키도 삭제했다.
- `tool/release_config.local.json`은 `.gitignore` 대상이며 원문 키를 출력하거나 공유하지 않는다.
- 현재 저장소에는 초기 커밋이 없어 전체 프로젝트가 Git 기준 미추적 상태일 수 있다. 파일은 디스크에 저장돼 있지만, 배포 전 별도 Git 초기화/커밋 여부는 사용자 결정이 필요하다.
