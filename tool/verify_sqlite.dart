import 'dart:io';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> main() async {
  sqfliteFfiInit();
  final database = await databaseFactoryFfi.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(
      version: 1,
      onCreate: (database, version) async {
        await database.execute('''
          CREATE TABLE products (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL
          )
        ''');
      },
    ),
  );

  try {
    await database.insert('products', {'id': 'test-1', 'title': '연결 확인'});
    final rows = await database.query('products');
    if (rows.length != 1 || rows.first['title'] != '연결 확인') {
      throw StateError('SQLite 읽기/쓰기 검증에 실패했습니다.');
    }
    stdout.writeln('Windows SQLite verification passed.');
  } finally {
    await database.close();
  }
}
