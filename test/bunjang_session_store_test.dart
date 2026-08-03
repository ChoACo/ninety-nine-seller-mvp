import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ninety_nine_seller_mvp/services/bunjang_rpa/bunjang_session_store.dart';

void main() {
  test(
    'DPAPI session store round-trips and deletes Playwright storage state',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'bunjang-session-store-',
      );
      try {
        final store = WindowsDpapiBunjangSessionStore(
          sessionPath: '${directory.path}\\session.dpapi',
        );
        final state = <String, Object?>{
          'cookies': <Object?>[
            <String, Object?>{
              'name': 'session',
              'value': 'secret-value',
              'domain': '.bunjang.co.kr',
              'path': '/',
            },
          ],
          'origins': <Object?>[],
        };

        await store.write(state);
        expect(await store.isConfigured(), isTrue);
        final encrypted = await File(store.sessionPath).readAsString();
        expect(encrypted, isNot(contains('secret-value')));
        expect(await store.read(), state);

        await store.delete();
        expect(await store.isConfigured(), isFalse);
      } finally {
        await directory.delete(recursive: true);
      }
    },
    skip: !Platform.isWindows,
  );

  test(
    'DPAPI session store does not deadlock on a large browser state',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'bunjang-large-session-store-',
      );
      try {
        final store = WindowsDpapiBunjangSessionStore(
          sessionPath: '${directory.path}\\session.dpapi',
        );
        final largeValue = List<String>.filled(256 * 1024, 'x').join();
        final state = <String, Object?>{
          'cookies': <Object?>[
            <String, Object?>{
              'name': 'bun_session',
              'value': largeValue,
              'domain': '.bunjang.co.kr',
              'path': '/',
            },
          ],
          'origins': <Object?>[],
          'profileBacked': true,
        };

        await store.write(state).timeout(const Duration(seconds: 15));
        final restored = await store.read().timeout(
          const Duration(seconds: 15),
        );
        expect(restored, <String, Object?>{
          'profileBacked': true,
          'sessionMarkerVersion': 1,
        });
        final encryptedLength = await File(store.sessionPath).length();
        expect(encryptedLength, lessThan(4096));
      } finally {
        await directory.delete(recursive: true);
      }
    },
    skip: !Platform.isWindows,
  );
}
