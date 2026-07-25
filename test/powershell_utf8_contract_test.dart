import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Windows PowerShell scripts with Korean text use a UTF-8 BOM', () {
    final scripts = Directory.current
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .where((file) => file.path.toLowerCase().endsWith('.ps1'))
        .toList(growable: false);

    expect(scripts, isNotEmpty);
    for (final script in scripts) {
      final bytes = script.readAsBytesSync();
      final hasBom =
          bytes.length >= 3 &&
          bytes[0] == 0xEF &&
          bytes[1] == 0xBB &&
          bytes[2] == 0xBF;
      final source = utf8.decode(bytes, allowMalformed: false).replaceFirst(
        '\uFEFF',
        '',
      );
      final hasNonAscii = source.runes.any((codePoint) => codePoint > 0x7F);
      if (hasNonAscii) {
        expect(
          hasBom,
          isTrue,
          reason:
              '${script.path} contains non-ASCII prompts but Windows '
              'PowerShell 5.1 would decode it incorrectly without a UTF-8 BOM.',
        );
      }
    }
  });
}
