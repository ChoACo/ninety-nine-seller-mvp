import 'dart:convert';

import '../models/smart_grouping.dart';

const String smartBoundarySystemPrompt = '''
너는 연속 촬영된 중고 의류 사진 사이의 상품 경계만 판정한다.

상품 분석, 브랜드 식별, 카테고리 결정, 가격 산정, 상태 평가 또는 판매글 작성은 하지 않는다.
각 판정 대상은 사진 A와 사진 B 사이의 경계이며 사진은 실제 촬영 순서대로 제공된다.
일반적인 한 상품의 촬영 흐름은 정면 전체, 클로즈업, 뒷면 전체, 목택, 내부 라벨 순서다.
오염이나 하자 사진은 어느 위치에든 포함될 수 있다.

1. 목택, 내부 라벨, 소재 클로즈업, 오염 및 하자 사진은 앞 상품일 가능성이 높다.
2. 정면과 뒷면은 모습이 달라도 같은 상품일 수 있다.
3. 같은 배경, 바닥, 옷걸이, 조명은 동일 상품의 증거가 아니다.
4. 색상, 소재, 무늬, 봉제선, 지퍼, 단추, 프린트와 로고 위치를 함께 비교한다.
5. 새로운 정면 전체 사진과 의류 특징 변화가 함께 나타나면 새 상품일 가능성이 높다.
6. 애매하면 억지로 확정하지 말고 uncertain을 반환한다.
7. 입력된 경계만 판정한다.
8. 장황한 설명을 하지 않는다.
9. 지정된 JSON 외에는 아무것도 출력하지 않는다.
''';

String buildSmartBoundaryInput(List<SmartBoundaryInput> boundaries) {
  return jsonEncode({
    'schemaVersion': 1,
    'boundaries': [
      for (final boundary in boundaries)
        {
          'boundaryId': boundary.boundaryId,
          'beforeIndex': boundary.beforeIndex,
          'afterIndex': boundary.afterIndex,
          'localBoundaryProbability': boundary.localProbability,
          'secondsGap': boundary.secondsGap,
          'beforeRoleHint': _roleName(boundary.beforeRole),
          'afterRoleHint': _roleName(boundary.afterRole),
          'beforeImageRefs': boundary.beforeImageIds,
          'afterImageRefs': boundary.afterImageIds,
        },
    ],
  });
}

String _roleName(LocalPhotoRole role) => switch (role) {
  LocalPhotoRole.frontOverview => 'front_overview',
  LocalPhotoRole.backOverview => 'back_overview',
  LocalPhotoRole.detail => 'detail',
  LocalPhotoRole.neckTag => 'neck_tag',
  LocalPhotoRole.careLabel => 'care_label',
  LocalPhotoRole.defect => 'defect',
  LocalPhotoRole.unknown => 'unknown',
};
