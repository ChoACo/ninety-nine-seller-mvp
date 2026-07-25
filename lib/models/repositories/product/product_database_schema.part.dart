part of '../../product_repository.dart';

class ProductDatabaseSchema {
  static const currentVersion = 7;

  static const shopModeColumns = <String, String>{
    'shop_mode': "TEXT NOT NULL DEFAULT 'myShop'",
    'pricing_source': "TEXT NOT NULL DEFAULT 'legacySearch'",
    'manual_approved': 'INTEGER NOT NULL DEFAULT 0',
  };

  static const workflowColumns = <String, String>{
    'reanalysis_pending': 'INTEGER NOT NULL DEFAULT 0',
  };

  static const softDeleteColumns = <String, String>{
    'deleted_at': 'TEXT',
    'deletion_reason': "TEXT NOT NULL DEFAULT ''",
  };

  static const marketColumns = <String, String>{
    'market_low': 'INTEGER DEFAULT 0',
    'market_typical': 'INTEGER DEFAULT 0',
    'market_high': 'INTEGER DEFAULT 0',
    'market_confidence': 'INTEGER DEFAULT 0',
    'market_evidence': "TEXT DEFAULT ''",
    'season_discount_percent': 'INTEGER DEFAULT 0',
    'review_required': 'INTEGER DEFAULT 0',
    'review_reason': "TEXT DEFAULT ''",
    'authenticity_confidence': 'INTEGER DEFAULT 0',
  };

  static const priceCacheColumns = <String, String>{
    'brand': 'TEXT',
    'category': 'TEXT',
    'size': 'TEXT',
    'season': 'TEXT',
    'color': 'TEXT',
    'design': 'TEXT',
    'fit': 'TEXT',
    'condition': 'TEXT',
    'final_price': 'INTEGER',
    'created_at': 'TIMESTAMP',
  };

  static Future<void> ensureMarketColumns(DatabaseExecutor database) async {
    await _ensureColumns(database, 'products', marketColumns);
  }

  static Future<void> ensureShopModeColumns(DatabaseExecutor database) async {
    await _ensureColumns(database, 'products', shopModeColumns);
  }

  static Future<void> ensureWorkflowColumns(DatabaseExecutor database) async {
    await _ensureColumns(database, 'products', workflowColumns);
  }

  static Future<void> ensureSoftDeleteColumns(DatabaseExecutor database) async {
    await _ensureColumns(database, 'products', softDeleteColumns);
  }

  static Future<void> _ensureColumns(
    DatabaseExecutor database,
    String table,
    Map<String, String> columns,
  ) async {
    final columnRows = await database.rawQuery('PRAGMA table_info($table)');
    final existingColumns = columnRows
        .map((row) => row['name']?.toString().toLowerCase())
        .whereType<String>()
        .toSet();

    for (final entry in columns.entries) {
      if (existingColumns.contains(entry.key)) continue;
      await database.execute(
        'ALTER TABLE $table ADD COLUMN ${entry.key} ${entry.value}',
      );
      existingColumns.add(entry.key);
    }
  }

  static Future<void> ensurePriceCacheTable(DatabaseExecutor database) async {
    await database.execute('''
      CREATE TABLE IF NOT EXISTS price_cache (
        brand TEXT,
        category TEXT,
        size TEXT,
        season TEXT,
        color TEXT,
        design TEXT,
        fit TEXT,
        condition TEXT,
        final_price INTEGER,
        created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    await _ensureColumns(database, 'price_cache', priceCacheColumns);

    await database.execute('''
      UPDATE price_cache
      SET created_at = CURRENT_TIMESTAMP
      WHERE created_at IS NULL
    ''');

    await database.execute('''
      CREATE INDEX IF NOT EXISTS price_cache_lookup_idx
      ON price_cache (brand COLLATE NOCASE, category COLLATE NOCASE)
    ''');
  }

  static Future<void> ensureOfflineQueueTable(DatabaseExecutor database) async {
    await database.execute('''
      CREATE TABLE IF NOT EXISTS offline_queue (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        image_path TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending',
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
    ''');
  }

  static Future<void> _onCreate(Database database, int version) async {
    await _createProductsTable(database);
    await _createAppSettingsTable(database);
    await ensurePriceCacheTable(database);
    await ensureOfflineQueueTable(database);
    await _createWorkflowTables(database);
    await _recordMigration(database, version, '새 v7 데이터베이스 생성');
  }

  static Future<void> _onUpgrade(
    Database database,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2) {
      await ensureMarketColumns(database);
    }
    if (oldVersion < 3) {
      await _createAppSettingsTable(database);
    }
    if (oldVersion < 4) {
      await ensureShopModeColumns(database);
    }
    if (oldVersion < 5) {
      await ensureWorkflowColumns(database);
    }
    if (oldVersion < 6) {
      // v5 created these objects from onOpen. v6 makes their existence part of
      // the numbered schema contract instead.
      await ensurePriceCacheTable(database);
      await ensureOfflineQueueTable(database);
      await ensureSoftDeleteColumns(database);
      await _createWorkflowTables(database);
      await _migrateLegacyProducts(database);
      await _recordMigration(
        database,
        6,
        'v$oldVersion products 보존 및 로컬 워크플로 기반 생성',
        fromVersion: oldVersion,
      );
    }
    if (oldVersion < 7) {
      await ensureSoftDeleteColumns(database);
      // v7 adds evidence/audit tables and recoverable product trash. Calling
      // the idempotent workflow builder also upgrades early development v6
      // databases that predate the full evidence schema.
      await _createWorkflowTables(database);
      await _recordMigration(
        database,
        7,
        '인식·시세 감사 기록과 상품 휴지통 추가',
        fromVersion: oldVersion < 6 ? 6 : oldVersion,
      );
    }
  }

  /// onOpen performs recovery DML only. Schema changes belong exclusively to
  /// onCreate/onUpgrade so user_version always describes the real schema.
  static Future<void> _onOpen(Database database) async {
    await recoverInterruptedWorkflow(database);
  }

  static Future<WorkflowRecoveryResult> recoverInterruptedWorkflow(
    Database database,
  ) async {
    final now = DateTime.now().toUtc().toIso8601String();
    return database.transaction((transaction) async {
      final interruptedRows = await transaction.query(
        'work_items',
        columns: ['id'],
        where: 'status IN (?, ?)',
        whereArgs: [
          WorkItemStatus.analyzing.name,
          WorkItemStatus.exporting.name,
        ],
        orderBy: 'id ASC',
      );
      final workItemIds = interruptedRows
          .map((row) => row['id']?.toString())
          .whereType<String>()
          .toList(growable: false);

      await transaction.update(
        'work_batches',
        {'status': WorkItemStatus.paused.name, 'updated_at': now},
        where: 'status IN (?, ?)',
        whereArgs: [
          WorkItemStatus.analyzing.name,
          WorkItemStatus.exporting.name,
        ],
      );
      await transaction.rawUpdate(
        '''
        UPDATE work_items
        SET status = ?, pause_reason = 'restartRecovery', updated_at = ?
        WHERE status IN (?, ?)
        ''',
        [
          WorkItemStatus.paused.name,
          now,
          WorkItemStatus.analyzing.name,
          WorkItemStatus.exporting.name,
        ],
      );
      final pausedJobs = await transaction.rawUpdate(
        '''
        UPDATE analysis_jobs
        SET status = ?,
            last_error = CASE WHEN last_error = ''
              THEN 'restartRecovery' ELSE last_error END,
            updated_at = ?
        WHERE status = ?
        ''',
        [WorkItemStatus.paused.name, now, WorkItemStatus.analyzing.name],
      );
      final interruptedRuns = await transaction.rawUpdate(
        '''
        UPDATE analysis_runs
        SET status = ?,
            finished_at = COALESCE(finished_at, ?),
            last_error = CASE WHEN last_error = ''
              THEN 'restartRecovery' ELSE last_error END
        WHERE status = ?
        ''',
        [
          AnalysisRunStatus.interrupted.name,
          now,
          AnalysisRunStatus.running.name,
        ],
      );
      await transaction.rawUpdate(
        '''
        UPDATE export_runs
        SET status = ?,
            last_error = CASE WHEN last_error = ''
              THEN 'restartRecovery' ELSE last_error END,
            updated_at = ?
        WHERE status = ?
        ''',
        [WorkItemStatus.paused.name, now, WorkItemStatus.exporting.name],
      );
      return WorkflowRecoveryResult(
        workItemIds: workItemIds,
        pausedJobCount: pausedJobs,
        interruptedRunCount: interruptedRuns,
      );
    });
  }

  static Future<void> _createProductsTable(DatabaseExecutor database) async {
    await database.execute('''
      CREATE TABLE products (
        id TEXT PRIMARY KEY,
        image_paths TEXT NOT NULL,
        brand TEXT,
        item_name TEXT,
        category_large TEXT,
        category_small TEXT,
        target TEXT,
        color TEXT,
        label_size TEXT,
        recommended_size TEXT,
        material TEXT,
        condition_score INTEGER,
        defects TEXT,
        inner_tag_info TEXT,
        model_no TEXT,
        made_in TEXT,
        estimated_year TEXT,
        price INTEGER,
        title TEXT,
        description TEXT,
        tags TEXT,
        market_low INTEGER DEFAULT 0,
        market_typical INTEGER DEFAULT 0,
        market_high INTEGER DEFAULT 0,
        market_confidence INTEGER DEFAULT 0,
        market_evidence TEXT DEFAULT '',
        season_discount_percent INTEGER DEFAULT 0,
        review_required INTEGER DEFAULT 0,
        review_reason TEXT DEFAULT '',
        authenticity_confidence INTEGER DEFAULT 0,
        shop_mode TEXT NOT NULL DEFAULT 'myShop',
        pricing_source TEXT NOT NULL DEFAULT 'legacySearch',
        manual_approved INTEGER NOT NULL DEFAULT 0,
        reanalysis_pending INTEGER NOT NULL DEFAULT 0,
        deleted_at TEXT,
        deletion_reason TEXT NOT NULL DEFAULT '',
        excel_created INTEGER DEFAULT 0,
        created_at TEXT
      )
    ''');
  }

  static Future<void> _createAppSettingsTable(DatabaseExecutor database) async {
    await database.execute('''
      CREATE TABLE IF NOT EXISTS app_settings (
        setting_key TEXT PRIMARY KEY,
        value TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
  }

  static Future<void> _createWorkflowTables(DatabaseExecutor database) async {
    final allowedStatuses = WorkItemStatus.values
        .map((status) => "'${status.name}'")
        .join(', ');

    await database.execute('''
      CREATE TABLE IF NOT EXISTS work_batches (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        shop_mode TEXT NOT NULL,
        sale_profile TEXT NOT NULL DEFAULT 'general',
        status TEXT NOT NULL CHECK (status IN ($allowedStatuses)),
        source_directory TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        completed_at TEXT
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS work_items (
        id TEXT PRIMARY KEY,
        batch_id TEXT NOT NULL,
        product_id TEXT,
        position INTEGER NOT NULL CHECK (position >= 0),
        status TEXT NOT NULL CHECK (status IN ($allowedStatuses)),
        current_job_id TEXT,
        pause_reason TEXT NOT NULL DEFAULT '',
        last_error TEXT NOT NULL DEFAULT '',
        metadata_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY (batch_id) REFERENCES work_batches(id) ON DELETE CASCADE,
        FOREIGN KEY (product_id) REFERENCES products(id) ON DELETE SET NULL
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS work_item_photos (
        id TEXT PRIMARY KEY,
        work_item_id TEXT NOT NULL,
        path TEXT NOT NULL,
        original_path TEXT,
        position INTEGER NOT NULL CHECK (position >= 0),
        is_cover INTEGER NOT NULL DEFAULT 0 CHECK (is_cover IN (0, 1)),
        role TEXT NOT NULL DEFAULT '',
        content_hash TEXT,
        file_size INTEGER,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        FOREIGN KEY (work_item_id) REFERENCES work_items(id) ON DELETE CASCADE,
        UNIQUE (work_item_id, position)
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS analysis_jobs (
        id TEXT PRIMARY KEY,
        work_item_id TEXT NOT NULL,
        idempotency_key TEXT NOT NULL DEFAULT '',
        stage TEXT NOT NULL DEFAULT 'recognition',
        status TEXT NOT NULL CHECK (status IN ($allowedStatuses)),
        attempt_count INTEGER NOT NULL DEFAULT 0 CHECK (attempt_count >= 0),
        checkpoint TEXT NOT NULL DEFAULT '',
        last_error TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        started_at TEXT,
        updated_at TEXT NOT NULL,
        completed_at TEXT,
        FOREIGN KEY (work_item_id) REFERENCES work_items(id) ON DELETE CASCADE
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS analysis_runs (
        id TEXT PRIMARY KEY,
        analysis_job_id TEXT NOT NULL,
        attempt INTEGER NOT NULL CHECK (attempt >= 1),
        status TEXT NOT NULL,
        model TEXT NOT NULL DEFAULT '',
        prompt_version TEXT NOT NULL DEFAULT '',
        schema_version TEXT NOT NULL DEFAULT '',
        catalog_version TEXT NOT NULL DEFAULT '',
        request_json TEXT NOT NULL DEFAULT '{}',
        result_json TEXT NOT NULL DEFAULT '{}',
        started_at TEXT NOT NULL,
        finished_at TEXT,
        last_error TEXT NOT NULL DEFAULT '',
        FOREIGN KEY (analysis_job_id) REFERENCES analysis_jobs(id)
          ON DELETE CASCADE,
        UNIQUE (analysis_job_id, attempt)
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS recognition_results (
        id TEXT PRIMARY KEY,
        work_item_id TEXT NOT NULL,
        analysis_run_id TEXT NOT NULL,
        model TEXT NOT NULL,
        prompt_version TEXT NOT NULL,
        server_config_version TEXT NOT NULL,
        schema_version INTEGER NOT NULL CHECK (schema_version >= 1),
        evidence_json TEXT NOT NULL,
        created_at TEXT NOT NULL,
        FOREIGN KEY (work_item_id) REFERENCES work_items(id) ON DELETE CASCADE,
        FOREIGN KEY (analysis_run_id) REFERENCES analysis_runs(id)
          ON DELETE CASCADE
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS category_decisions (
        id TEXT PRIMARY KEY,
        work_item_id TEXT NOT NULL,
        recognition_result_id TEXT NOT NULL,
        catalog_version TEXT NOT NULL,
        query_text TEXT NOT NULL DEFAULT '',
        category_id TEXT,
        status TEXT NOT NULL,
        confidence REAL NOT NULL DEFAULT 0
          CHECK (confidence >= 0 AND confidence <= 1),
        runner_up_confidence REAL NOT NULL DEFAULT 0
          CHECK (runner_up_confidence >= 0 AND runner_up_confidence <= 1),
        candidates_json TEXT NOT NULL DEFAULT '[]',
        reason TEXT NOT NULL DEFAULT '',
        decided_by TEXT NOT NULL,
        created_at TEXT NOT NULL,
        FOREIGN KEY (work_item_id) REFERENCES work_items(id) ON DELETE CASCADE,
        FOREIGN KEY (recognition_result_id) REFERENCES recognition_results(id)
          ON DELETE CASCADE
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS market_observations (
        id TEXT PRIMARY KEY,
        work_item_id TEXT NOT NULL,
        analysis_run_id TEXT NOT NULL,
        observation_id TEXT NOT NULL,
        marketplace TEXT NOT NULL,
        url TEXT NOT NULL,
        title TEXT NOT NULL,
        price_krw INTEGER NOT NULL,
        shipping_krw INTEGER,
        listing_status TEXT NOT NULL,
        posted_at TEXT,
        observed_at TEXT NOT NULL,
        brand TEXT,
        model_number TEXT,
        item_type TEXT,
        match_tier TEXT NOT NULL,
        citation_verified INTEGER NOT NULL CHECK (citation_verified IN (0, 1)),
        decision_status TEXT NOT NULL,
        canonical_url TEXT,
        weight REAL,
        reason TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        FOREIGN KEY (work_item_id) REFERENCES work_items(id) ON DELETE CASCADE,
        FOREIGN KEY (analysis_run_id) REFERENCES analysis_runs(id)
          ON DELETE CASCADE,
        UNIQUE (analysis_run_id, observation_id)
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS price_recommendations (
        id TEXT PRIMARY KEY,
        work_item_id TEXT NOT NULL,
        analysis_run_id TEXT NOT NULL,
        profile TEXT NOT NULL,
        status TEXT NOT NULL,
        selected_tier TEXT,
        general_krw INTEGER,
        fast_krw INTEGER,
        clearance_krw INTEGER,
        evidence_json TEXT NOT NULL,
        created_at TEXT NOT NULL,
        FOREIGN KEY (work_item_id) REFERENCES work_items(id) ON DELETE CASCADE,
        FOREIGN KEY (analysis_run_id) REFERENCES analysis_runs(id)
          ON DELETE CASCADE
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS price_outcomes (
        id TEXT PRIMARY KEY,
        work_item_id TEXT NOT NULL,
        recommendation_id TEXT NOT NULL,
        profile TEXT NOT NULL,
        final_price_krw INTEGER,
        source TEXT NOT NULL,
        manual_approved INTEGER NOT NULL CHECK (manual_approved IN (0, 1)),
        requires_review INTEGER NOT NULL CHECK (requires_review IN (0, 1)),
        reason TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        FOREIGN KEY (work_item_id) REFERENCES work_items(id) ON DELETE CASCADE,
        FOREIGN KEY (recommendation_id) REFERENCES price_recommendations(id)
          ON DELETE CASCADE
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS review_issues (
        id TEXT PRIMARY KEY,
        work_item_id TEXT NOT NULL,
        field_name TEXT NOT NULL,
        severity TEXT NOT NULL,
        status TEXT NOT NULL,
        code TEXT NOT NULL,
        message TEXT NOT NULL,
        evidence_photo_ids_json TEXT NOT NULL DEFAULT '[]',
        created_at TEXT NOT NULL,
        resolved_at TEXT,
        resolution TEXT NOT NULL DEFAULT '',
        FOREIGN KEY (work_item_id) REFERENCES work_items(id) ON DELETE CASCADE
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS manual_overrides (
        id TEXT PRIMARY KEY,
        work_item_id TEXT NOT NULL,
        field_name TEXT NOT NULL,
        previous_value_json TEXT NOT NULL,
        new_value_json TEXT NOT NULL,
        reason TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        FOREIGN KEY (work_item_id) REFERENCES work_items(id) ON DELETE CASCADE
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS export_runs (
        id TEXT PRIMARY KEY,
        batch_id TEXT,
        status TEXT NOT NULL CHECK (status IN ($allowedStatuses)),
        output_path TEXT NOT NULL DEFAULT '',
        item_count INTEGER NOT NULL DEFAULT 0 CHECK (item_count >= 0),
        item_ids_json TEXT NOT NULL DEFAULT '[]',
        snapshot_json TEXT NOT NULL DEFAULT '{}',
        validation_report TEXT NOT NULL DEFAULT '',
        last_error TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        completed_at TEXT,
        FOREIGN KEY (batch_id) REFERENCES work_batches(id) ON DELETE SET NULL
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS migration_history (
        version INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        from_version INTEGER NOT NULL,
        applied_at TEXT NOT NULL,
        details TEXT NOT NULL
      )
    ''');

    await database.execute('''
      CREATE INDEX IF NOT EXISTS work_items_batch_position_idx
      ON work_items(batch_id, position)
    ''');
    await database.execute('''
      CREATE INDEX IF NOT EXISTS work_items_product_idx
      ON work_items(product_id)
    ''');
    await database.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS work_item_cover_idx
      ON work_item_photos(work_item_id) WHERE is_cover = 1
    ''');
    await database.execute('''
      CREATE INDEX IF NOT EXISTS analysis_jobs_item_updated_idx
      ON analysis_jobs(work_item_id, updated_at)
    ''');
    await database.execute('''
      CREATE INDEX IF NOT EXISTS recognition_results_item_created_idx
      ON recognition_results(work_item_id, created_at)
    ''');
    await database.execute('''
      CREATE INDEX IF NOT EXISTS category_decisions_item_created_idx
      ON category_decisions(work_item_id, created_at)
    ''');
    await database.execute('''
      CREATE INDEX IF NOT EXISTS market_observations_item_created_idx
      ON market_observations(work_item_id, created_at)
    ''');
    await database.execute('''
      CREATE INDEX IF NOT EXISTS price_recommendations_item_created_idx
      ON price_recommendations(work_item_id, created_at)
    ''');
    await database.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS analysis_jobs_idempotency_idx
      ON analysis_jobs(idempotency_key) WHERE idempotency_key <> ''
    ''');
    await database.execute('''
      CREATE INDEX IF NOT EXISTS review_issues_open_idx
      ON review_issues(work_item_id, status, severity)
    ''');
    await database.execute('''
      CREATE INDEX IF NOT EXISTS export_runs_batch_updated_idx
      ON export_runs(batch_id, updated_at)
    ''');
  }

  static Future<void> _migrateLegacyProducts(DatabaseExecutor database) async {
    final productColumns = (await database.rawQuery(
      'PRAGMA table_info(products)',
    )).map((row) => row['name']?.toString()).whereType<String>().toSet();
    if (!productColumns.contains('id')) return;

    String selectColumn(String name, String fallback) =>
        productColumns.contains(name) ? name : '$fallback AS $name';

    final rows = await database.rawQuery('''
      SELECT
        id,
        ${selectColumn('image_paths', "''")},
        ${selectColumn('shop_mode', "'myShop'")},
        ${selectColumn('review_required', '0')},
        ${selectColumn('reanalysis_pending', '0')},
        ${selectColumn('excel_created', '0')},
        ${selectColumn('created_at', 'NULL')}
      FROM products
      ORDER BY rowid ASC
    ''');
    if (rows.isEmpty) return;

    final now = DateTime.now().toUtc().toIso8601String();
    final rowsByShop = <String, List<Map<String, Object?>>>{};
    for (final row in rows) {
      final rawShop = row['shop_mode']?.toString();
      final shop = ShopMode.values.any((mode) => mode.name == rawShop)
          ? rawShop!
          : ShopMode.myShop.name;
      rowsByShop.putIfAbsent(shop, () => []).add(row);
    }

    for (final entry in rowsByShop.entries) {
      final shop = entry.key;
      final shopRows = entry.value;
      final batchId = 'legacy-products-v6-$shop';
      final hasInterruptedItem = shopRows.any(
        (row) => _databaseInt(row['reanalysis_pending']) == 1,
      );
      await database.rawInsert(
        '''
        INSERT OR IGNORE INTO work_batches (
          id, name, shop_mode, status, created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?)
        ''',
        [
          batchId,
          '기존 상품',
          shop,
          hasInterruptedItem
              ? WorkItemStatus.paused.name
              : WorkItemStatus.needsReview.name,
          now,
          now,
        ],
      );

      for (var index = 0; index < shopRows.length; index++) {
        final row = shopRows[index];
        final productId = row['id']?.toString() ?? '';
        if (productId.isEmpty) continue;
        // Reusing the product ID keeps links stable for diagnostics and future
        // UI adoption while product_id remains the authoritative foreign key.
        final itemId = productId;
        final createdAt = _validDatabaseDate(row['created_at']) ?? now;
        final status = _legacyProductStatus(row);
        await database.rawInsert(
          '''
          INSERT OR IGNORE INTO work_items (
            id, batch_id, product_id, position, status, pause_reason,
            last_error, metadata_json, created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, '', ?, ?, ?)
          ''',
          [
            itemId,
            batchId,
            productId,
            index,
            status.name,
            status == WorkItemStatus.paused ? 'restartRecovery' : '',
            '{"legacyUnverified":true}',
            createdAt,
            now,
          ],
        );

        final imagePaths = (row['image_paths']?.toString() ?? '')
            .split('|')
            .map((path) => path.trim())
            .where((path) => path.isNotEmpty)
            .toList(growable: false);
        for (var photoIndex = 0; photoIndex < imagePaths.length; photoIndex++) {
          await database.rawInsert(
            '''
            INSERT OR IGNORE INTO work_item_photos (
              id, work_item_id, path, original_path, position, is_cover, role,
              content_hash, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, '', NULL, ?, ?)
            ''',
            [
              '$itemId:photo:$photoIndex',
              itemId,
              imagePaths[photoIndex],
              imagePaths[photoIndex],
              photoIndex,
              photoIndex == 0 ? 1 : 0,
              createdAt,
              now,
            ],
          );
        }
      }
    }
  }

  static WorkItemStatus _legacyProductStatus(Map<String, Object?> row) {
    if (_databaseInt(row['reanalysis_pending']) == 1) {
      return WorkItemStatus.paused;
    }
    if (_databaseInt(row['excel_created']) == 1) {
      return WorkItemStatus.exported;
    }
    // Every legacy recognition/price result is intentionally unverified in
    // the v6 evidence model, even when the old boolean considered it ready.
    return WorkItemStatus.needsReview;
  }

  static int _databaseInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  static String? _validDatabaseDate(Object? value) {
    final text = value?.toString().trim() ?? '';
    return DateTime.tryParse(text) == null ? null : text;
  }

  static Future<void> _recordMigration(
    DatabaseExecutor database,
    int version,
    String details, {
    int fromVersion = 0,
  }) async {
    await database.insert('migration_history', {
      'version': version,
      'name': 'durable_workflow_foundation',
      'from_version': fromVersion,
      'applied_at': DateTime.now().toUtc().toIso8601String(),
      'details': details,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }
}
