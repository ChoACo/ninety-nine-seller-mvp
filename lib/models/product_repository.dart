library product_repository;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../config/shop_mode.dart';
import 'product_draft.dart';
import 'workflow_models.dart';

part 'repositories/product/product_database_schema.part.dart';
part 'repositories/product/product_database.part.dart';
part 'repositories/product/product_store.part.dart';
part 'repositories/product/price_cache_store.part.dart';
part 'repositories/product/offline_queue_store.part.dart';
part 'repositories/product/database_backup_service.part.dart';
part 'repositories/product/workflow_store.part.dart';

class ProductRepository
    with
        _ProductDatabase,
        _ProductStore,
        _PriceCacheStore,
        _OfflineQueueStore,
        _DatabaseBackupService,
        _WorkflowStore {
  ProductRepository({
    this.databasePathOverride,
    this.databaseBackupDirectoryPathOverride,
  });

  @override
  final String? databasePathOverride;

  @override
  final String? databaseBackupDirectoryPathOverride;
}
