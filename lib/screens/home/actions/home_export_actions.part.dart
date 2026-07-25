part of '../../home_screen.dart';

mixin _HomeExportActions on _HomeStateBase, _HomeErrorFormatting {
  Future<Directory> _resolveOutputDirectory(List<ProductDraft> products) async {
    if (_workingDirectory != null) {
      return AppOutputDirectory.get(selectedDirectory: _workingDirectory);
    }
    final imagePaths = products.expand((product) => product.imagePaths);
    if (imagePaths.isEmpty) {
      throw StateError('내보낼 사진 경로가 없습니다.');
    }
    return AppOutputDirectory.get(
      selectedDirectory: File(imagePaths.first).absolute.parent,
    );
  }

  Future<void> _exportExcel() async {
    if (!_savedProducts.any((product) => product.shopMode == _shopMode)) return;
    setState(() => _busy = true);
    try {
      final products = await _repo.all();
      final modeProducts = products
          .where((product) => product.shopMode == _shopMode)
          .toList();
      final exportable = modeProducts
          .where((product) => product.isExportReady)
          .toList();
      if (exportable.isEmpty) {
        throw StateError('검증 완료 상품이 없습니다. 상품 분석 필요 목록을 먼저 확인해 주세요.');
      }
      final directory = await _resolveOutputDirectory(exportable);
      final analysisEvidence = await _analysisEvidence(modeProducts);
      final package = await _createRecordedExport(
        batchId: '${_shopMode.name}-${const Uuid().v4().split('-').first}',
        products: exportable,
        outputRoot: directory,
        analysisProducts: modeProducts,
        photoRolesByProductId: analysisEvidence.$1,
        marketUrlsByProductId: analysisEvidence.$2,
      );
      final displayPath = Platform.isAndroid
          ? await _publishExcelForPlatform(package.workbook)
          : package.directory.path;
      await _repo.markExcelCreated(
        exportable.map((product) => product.id).toList(),
      );
      await _loadSaved();
      if (!mounted) return;
      setState(() {
        _imageGroups = [];
        _selectedImages = [];
        _lastExcelPath = displayPath;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '번개장터 업로드 패키지 생성 완료: $displayPath '
            '· 내보낸 상품도 기록에 보존했습니다.'
            '${modeProducts.length > exportable.length ? ' · 분석 필요 상품은 그대로 남아 있습니다.' : ''}',
          ),
        ),
      );
    } catch (error, stackTrace) {
      debugPrint('업로드 패키지 생성 실패: $error');
      debugPrintStack(stackTrace: stackTrace);
      await _loadSaved();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('패키지 생성 실패: $error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<BunjangExportPackage> _createRecordedExport({
    required String batchId,
    required List<ProductDraft> products,
    required Directory outputRoot,
    List<ProductDraft>? analysisProducts,
    Map<String, Map<String, String>> photoRolesByProductId = const {},
    Map<String, List<String>> marketUrlsByProductId = const {},
  }) async {
    final now = DateTime.now().toUtc();
    final runId = 'export_${const Uuid().v4()}';
    final itemIdsJson = jsonEncode(
      products.map((product) => product.id).toList(growable: false),
    );
    final snapshotJson = jsonEncode(<String, Object?>{
      'schema_version': 1,
      'shop_mode': products.first.shopMode.name,
      'output_root': outputRoot.absolute.path,
      'template_sha256': BunjangCategoryCatalogLoader.defaultTemplateSha256,
      'catalog_sha256': BunjangCategoryCatalogLoader.defaultCatalogSha256,
      'products': products
          .map((product) => product.toDb())
          .toList(growable: false),
    });
    await _repo.saveExportRun(
      ExportRun(
        id: runId,
        batchId: batchId,
        status: WorkItemStatus.exporting,
        itemCount: products.length,
        itemIdsJson: itemIdsJson,
        snapshotJson: snapshotJson,
        createdAt: now,
        updatedAt: now,
      ),
    );

    try {
      final package = await _exportPackageService.create(
        batchId: batchId,
        products: products,
        outputRoot: outputRoot,
        analysisProducts: analysisProducts,
        photoRolesByProductId: photoRolesByProductId,
        marketUrlsByProductId: marketUrlsByProductId,
      );
      final completedAt = DateTime.now().toUtc();
      await _repo.saveExportRun(
        ExportRun(
          id: runId,
          batchId: batchId,
          status: WorkItemStatus.exported,
          outputPath: package.directory.absolute.path,
          itemCount: package.productCount,
          validationReport: await package.validationReport.readAsString(),
          itemIdsJson: itemIdsJson,
          snapshotJson: snapshotJson,
          completedAt: completedAt,
          createdAt: now,
          updatedAt: completedAt,
        ),
      );
      return package;
    } on Object catch (error) {
      final failedAt = DateTime.now().toUtc();
      await _repo.saveExportRun(
        ExportRun(
          id: runId,
          batchId: batchId,
          status: WorkItemStatus.failed,
          itemCount: products.length,
          itemIdsJson: itemIdsJson,
          snapshotJson: snapshotJson,
          lastError: error.toString(),
          createdAt: now,
          updatedAt: failedAt,
        ),
      );
      rethrow;
    }
  }

  Future<(Map<String, Map<String, String>>, Map<String, List<String>>)>
  _analysisEvidence(List<ProductDraft> products) async {
    final roles = <String, Map<String, String>>{};
    final urls = <String, List<String>>{};
    for (final product in products) {
      final item = await _repo.getWorkItemByProductId(product.id);
      if (item == null) continue;
      final photos = await _repo.listWorkItemPhotos(workItemId: item.id);
      roles[product.id] = <String, String>{
        for (final photo in photos) photo.path: photo.role,
      };
      final observations = await _repo.listMarketObservations(
        workItemId: item.id,
      );
      urls[product.id] = observations
          .where(
            (observation) =>
                observation.citationVerified &&
                observation.decisionStatus == 'included',
          )
          .map((observation) => observation.url)
          .toSet()
          .toList(growable: false);
    }
    return (roles, urls);
  }

  Future<void> _recreateExport(ExportRun source) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final decoded = jsonDecode(source.snapshotJson);
      if (decoded is! Map<String, dynamic> ||
          decoded['schema_version'] != 1 ||
          decoded['products'] is! List<Object?>) {
        throw const FormatException('지원하지 않는 내보내기 스냅샷입니다.');
      }
      if (decoded['template_sha256'] !=
              BunjangCategoryCatalogLoader.defaultTemplateSha256 ||
          decoded['catalog_sha256'] !=
              BunjangCategoryCatalogLoader.defaultCatalogSha256) {
        throw StateError('현재 템플릿/카탈로그와 다른 기록입니다. 원본 버전에서 다시 생성해 주세요.');
      }
      final products = (decoded['products'] as List<Object?>)
          .map(
            (value) =>
                ProductDraft.fromDb(Map<String, Object?>.from(value! as Map)),
          )
          .toList(growable: false);
      if (products.isEmpty) throw StateError('스냅샷에 상품이 없습니다.');
      final storedRoot = decoded['output_root']?.toString().trim() ?? '';
      if (storedRoot.isEmpty) throw StateError('내보내기 원본 폴더 정보가 없습니다.');
      final package = await _createRecordedExport(
        batchId:
            '${source.batchId ?? '${_shopMode.name}-export'}-재생성-${const Uuid().v4().split('-').first}',
        products: products,
        outputRoot: Directory(storedRoot),
      );
      await _loadSaved();
      if (!mounted) return;
      setState(() => _lastExcelPath = package.directory.path);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('기록 스냅샷으로 재생성했습니다: ${package.directory.path}')),
      );
    } on Object catch (error) {
      await _loadSaved();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('재생성 실패: $error')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openExportFolder(ExportRun run) async {
    final path = run.outputPath.trim();
    if (path.isEmpty || !await Directory(path).exists()) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('내보내기 폴더를 찾을 수 없습니다.')));
      return;
    }
    try {
      if (!Platform.isWindows) {
        throw UnsupportedError('폴더 열기는 Windows 운영판에서 지원합니다.');
      }
      await Process.start('explorer.exe', <String>[
        Directory(path).absolute.path,
      ], mode: ProcessStartMode.detached);
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('폴더 열기 실패: $error')));
    }
  }

  Future<String> _publishExcelForPlatform(File file) async {
    if (!Platform.isWindows) {
      throw UnsupportedError('엑셀 내보내기는 Windows 운영판에서 지원합니다.');
    }
    return file.path;
  }
}
