# 작업 인계

작성일: 2026-07-25

## 프로그램 상태

Ninety Nine Seller는 개인용 Windows 상품 분석 프로그램으로 정리됐다. 현재 기본 흐름은 다음과 같다.

```text
사진 선택·상품별 묶음
  -> OpenAI 상품 판독
  -> 허용 마켓 시세 검색과 근거 등급
  -> 등록 가능/분석 필요/재분석 검수
  -> 번개장터 xlsx·사진·검증 파일 패키지
```

화면은 **사진 작업**, **상품 검수**, **엑셀 내보내기**, **설정** 네 개다. 계절 API, 가격 캐시 관리자, 오프라인 대기열, 숨겨진 관리자 진입, 별도 검수·작업큐 화면은 제거했다. 기존 SQLite 데이터 호환에 필요한 스키마는 유지한다.

## API 키

- OpenAI 키는 빌드·설치 파일·Git·SQLite·로그에 포함하지 않는다.
- 각 Windows 사용자가 설정 화면에서 자신의 키를 등록한다.
- 저장 위치는 `%LOCALAPPDATA%\NinetyNineSeller\config\openai_key.dpapi`다.
- 설정 화면은 쓰기 전용 인터페이스를 사용하므로 기존 키를 조회하거나 표시할 수 없다.
- 화면에는 등록 여부만 표시하며 새 키 교체와 삭제만 제공한다.
- 평문 복호화는 OpenAI 요청 서비스에만 허용한다.

## 배포

- 소스 저장소: `https://github.com/ChoACo/ninety-nine-seller-mvp`
- 기본 브랜치: `main`
- 앱 버전: `0.2.0`
- `main`의 새 커밋은 GitHub Actions Windows 빌드를 실행한다.
- 워크플로는 비밀 검사, 정적 분석, 전체 테스트, Windows release, Inno Setup을 거친다.
- Dropbox `latest.json`은 설치 파일 업로드와 Ed25519 서명 검증이 끝난 뒤 마지막에 교체한다.
- 설치된 앱은 시작 시와 6시간마다 업데이트를 확인한다.

GitHub Actions secrets의 실제 값과 로컬 `tool/release_config.local.json`은 출력하거나 커밋하지 않는다.

## 확인한 품질 게이트

- `flutter analyze`
- 전체 `flutter test`
- `tool/verify_source_secrets.ps1`
- `flutter build windows --release`
- Inno Setup 설치 파일 생성과 SHA-256 기록
- 현재 사용자 무인 설치
- 설치된 `0.2.0+4` 앱 실제 실행
- 네 화면 표시와 저장된 API 키 비노출·교체 전용 UI 확인

## 후속 작업 기준

- 카테고리 ID와 이름은 확인된 번개장터 카탈로그만 사용하고 추측하지 않는다.
- 사진 품질 문제는 경고로 표시하되 상품 판독 충돌과 근거 부족 가격은 검수로 보낸다.
- 기능 추가 전 네 화면 중 어느 사용자 흐름에 필요한지 먼저 확인한다.
- 데이터 스키마 삭제는 기존 사용자 DB 마이그레이션 계획 없이 진행하지 않는다.
- 새 배포는 버전 또는 더 높은 build 번호로만 게시한다.
