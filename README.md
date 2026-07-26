# NinetyNineSeller

Windows용 사진 자동 분류 및 설정 Flutter 프로그램입니다.

현재 기능:

- 기본 메인 화면과 좌측 메인·설정 탭
- 폴더 바로 아래의 JPG, JPEG, PNG, WEBP 사진 읽기
- 파일명 촬영 순서와 기본 90초 간격을 이용한 로컬 상품 그룹 후보 생성
- 그룹 분할·병합과 사진의 인접 그룹 이동
- 원본을 변경하지 않는 비동기 축소 썸네일
- 영구 저장되는 모노톤 라이트·다크 모드
- Windows DPAPI(CurrentUser)를 사용한 OpenAI API 키 저장·교체·삭제
- 키 값이나 업무 데이터를 전송하지 않는 최소 API 연결 확인
- 현재 버전 및 호환 경로 표시
- 서명된 업데이트 매니페스트 확인
- 설치 파일 크기와 SHA-256 검증 후 자동 설치 및 재실행

이 저장소의 `reference_data/`는 향후 기능을 새로 구현할 때 사용할
확정 원본입니다. Flutter asset으로 등록되지 않으며 실행 중 로딩하지 않습니다.

## 개발 검증

```powershell
dart format .
flutter analyze
flutter test
flutter build windows --release
.\tool\verify_source_secrets.ps1
```

업데이트 배포 계약과 운영 절차는 `UPDATE_DISTRIBUTION.md`를 참고합니다.
