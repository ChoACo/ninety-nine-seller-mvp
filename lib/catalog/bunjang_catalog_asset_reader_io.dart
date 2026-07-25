import 'dart:io';
import 'dart:typed_data';

Future<Uint8List> readBunjangAssetBytes(String asset) =>
    File(asset).readAsBytes();
