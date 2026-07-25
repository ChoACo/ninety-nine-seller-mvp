
import 'package:flutter/services.dart';

Future<Uint8List> readBunjangAssetBytes(String asset) async {
  final data = await rootBundle.load(asset);
  return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}
