import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('minimal settings branding retains the application icon', () async {
    const path = 'assets/branding/app-icon.png';
    expect(File(path).existsSync(), isTrue);
    final icon = await _dimensions(path);
    expect(icon, (width: 1024, height: 1024));
    final settingsSource = File(
      'lib/screens/settings_screen.dart',
    ).readAsStringSync().replaceAll('\r\n', '\n');
    expect(settingsSource, contains("Image.asset(\n          '$path'"));
  });

  test('Windows executable icon contains multiple DPI sizes', () {
    final iconBytes = File(
      'windows/runner/resources/app_icon.ico',
    ).readAsBytesSync();
    expect(iconBytes.length, greaterThan(1000));
    expect(_uint16(iconBytes, 0), 0);
    expect(_uint16(iconBytes, 2), 1);
    expect(_uint16(iconBytes, 4), 9);

    final encodedSizes = <int>[];
    for (var index = 0; index < 9; index++) {
      final encoded = iconBytes[6 + (index * 16)];
      encodedSizes.add(encoded == 0 ? 256 : encoded);
    }
    expect(encodedSizes, [16, 20, 24, 32, 40, 48, 64, 128, 256]);
    expect(
      File('windows/runner/Runner.rc').readAsStringSync(),
      contains('resources\\\\app_icon.ico'),
    );
  });
}

Future<({int width, int height})> _dimensions(String path) async {
  final bytes = await File(path).readAsBytes();
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    final frame = await codec.getNextFrame();
    return (width: frame.image.width, height: frame.image.height);
  } finally {
    codec.dispose();
  }
}

int _uint16(Uint8List bytes, int offset) =>
    bytes[offset] | (bytes[offset + 1] << 8);
