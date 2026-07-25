import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final directClient = File(
    'lib/services/direct_openai_client.dart',
  ).readAsStringSync();
  final credentialStore = File(
    'lib/services/openai_credential_store.dart',
  ).readAsStringSync();

  group('직접 OpenAI AI 안전 계약', () {
    test('근거 없는 브랜드와 Free 사이즈를 만들지 않는다', () {
      expect(
        directClient,
        contains('status=unknown, value=null, confidence=0'),
      );
      expect(directClient, contains('근거가 없으면'));
      expect(directClient, contains('Free/F/프리 표기가 실제로 읽히지 않으면'));
      expect(directClient, contains("'raw_text'"));
    });

    test('비저장 Responses 요청에 사진을 data URL로 전달한다', () {
      expect(directClient, contains(r'data:$contentType;base64'));
      expect(directClient, contains("'store': false"));
      expect(directClient, contains('https://api.openai.com/v1/responses'));
    });

    test('시세 검색 도메인과 검증된 출처를 앱에서 고정한다', () {
      for (final domain in <String>[
        'bunjang.co.kr',
        'fruitsfamily.com',
        'kream.co.kr',
        'daangn.com',
      ]) {
        expect(directClient, contains("'$domain'"));
      }
      expect(directClient, contains('allowed_domains'));
      expect(directClient, contains('_verifiedMarketSources'));
      expect(directClient, contains('sources.contains(normalized)'));
    });
  });

  test('OpenAI 키는 실제 값 없이 Windows 사용자 저장소에서만 읽는다', () {
    final sources = <File>[];
    for (final root in <String>['lib', 'tool']) {
      sources.addAll(
        Directory(root)
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart')),
      );
    }

    final forbidden = <RegExp>[
      RegExp('sk-(?:proj-|svcacct-)?[A-Za-z0-9_-]{32,}'),
    ];
    final violations = <String>[];
    for (final source in sources) {
      final contents = source.readAsStringSync();
      for (final pattern in forbidden) {
        if (pattern.hasMatch(contents)) {
          violations.add('${source.path}: ${pattern.pattern}');
        }
      }
    }
    expect(violations, isEmpty, reason: violations.join('\n'));
    expect(directClient, contains('fromCredentialStore'));
    expect(directClient, isNot(contains('NINETY_NINE_OPENAI_KEY')));
    expect(credentialStore, contains('ProtectedData]::Protect'));
    expect(credentialStore, contains('DataProtectionScope]::CurrentUser'));
  });

  test('저장된 OpenAI 키는 화면에서 조회할 수 없고 교체만 가능하다', () {
    final panel = File(
      'lib/screens/admin/widgets/openai_credential_panel.part.dart',
    ).readAsStringSync();
    final admin = File('lib/screens/admin_screen.dart').readAsStringSync();
    expect(panel, contains('obscureText: true'));
    expect(panel, isNot(contains('Icons.visibility')));
    expect(panel, isNot(contains('maskedLabel')));
    expect(panel, isNot(contains('저장된 키')));
    expect(credentialStore, isNot(contains('lastFour')));
    expect(admin, isNot(contains('_openAiKeyController.text =')));
    expect(admin, contains('OpenAiCredentialWriter _credentialStore'));
    expect(admin, isNot(contains('_credentialStore.read()')));
    expect(
      admin,
      contains('_credentialStore.write(_openAiKeyController.text)'),
    );
    expect(admin, contains('redactSensitiveText(error)'));
  });

  test('예전 고정 가격표 엔진은 소스에서 제거되어 있다', () {
    expect(File('lib/services/price_engine.dart').existsSync(), isFalse);
    expect(File('lib/services/pricing_service.dart').existsSync(), isFalse);
    expect(
      File('lib/services/market_research_service.dart').existsSync(),
      isFalse,
    );
    final productionSources = Directory('lib')
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'));
    for (final source in productionSources) {
      final contents = source.readAsStringSync();
      expect(
        contents,
        isNot(contains('PriceEngine.getPrice')),
        reason: '${source.path} must not restore the fixed-price fallback.',
      );
    }
  });

  test('매장 모드와 관계없이 직접 분석 진입점 하나만 사용한다', () {
    expect(File('lib/services/product_ai_service.dart').existsSync(), isFalse);
    expect(
      File('lib/services/bunjang_product_ai_service.dart').existsSync(),
      isFalse,
    );
    final coordinator = File(
      'lib/services/shop_analysis_coordinator.dart',
    ).readAsStringSync();
    expect(coordinator, contains('GatewayProductAnalysisService'));
    expect(coordinator, isNot(contains('legacyService')));
    expect(coordinator, isNot(contains('bunjangService')));
  });
}
