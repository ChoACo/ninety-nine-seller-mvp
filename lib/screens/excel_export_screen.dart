import 'dart:async';

import 'package:flutter/material.dart';

import '../models/product_analysis_workspace.dart';
import '../models/product_listing.dart';
import '../models/seller_work_mode.dart';
import '../services/bunjang_rpa/bunjang_automation_models.dart';
import '../services/bunjang_rpa/bunjang_browser_automation_service.dart';
import '../services/bunjang_excel_export_service.dart';
import '../services/product_recognition_learning_service.dart';

class ExcelExportScreen extends StatefulWidget {
  const ExcelExportScreen({
    super.key,
    required this.workspace,
    required this.onOpenProductAnalysis,
    this.exportService = const BunjangExcelExportService(),
    this.learningRepository = const NoOpProductRecognitionLearningRepository(),
    this.screenTitle = '엑셀 내보내기',
    this.automationService,
  });

  final ProductAnalysisWorkspace workspace;
  final VoidCallback onOpenProductAnalysis;
  final BunjangExcelExportService exportService;
  final ProductRecognitionLearningRepository learningRepository;
  final String screenTitle;
  final BunjangMassUploadAutomation? automationService;

  @override
  State<ExcelExportScreen> createState() => _ExcelExportScreenState();
}

class _ExcelExportScreenState extends State<ExcelExportScreen> {
  bool _exporting = false;
  _BunjangOperation? _bunjangOperation;
  String? _lastExportPath;
  late final BunjangMassUploadAutomation _automationService;

  @override
  void initState() {
    super.initState();
    _automationService =
        widget.automationService ?? BunjangBrowserAutomationService();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.screenTitle)),
      body: AnimatedBuilder(
        animation: widget.workspace,
        builder: (context, _) {
          final items = widget.workspace.items;
          final isBunjangMode =
              widget.workspace.workMode == SellerWorkMode.bunjang;
          final invalidItems = items
              .where((item) => !item.isExportReady)
              .toList(growable: false);
          return ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isBunjangMode ? '번개장터 엑셀 양식' : '밴드 엑셀 양식',
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        isBunjangMode
                            ? '보관된 2026년 4월 양식의 1~5행과 서식을 유지하고 '
                                  '상품을 6행부터 입력합니다.'
                            : '밴드 가격이 적용된 상품을 동일한 엑셀 양식의 '
                                  '6행부터 입력합니다.',
                      ),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          Chip(label: Text('전체 ${items.length}개')),
                          Chip(
                            label: Text(
                              '준비 완료 ${widget.workspace.exportReadyCount}개',
                            ),
                          ),
                          Chip(label: Text('확인 필요 ${invalidItems.length}개')),
                        ],
                      ),
                      const SizedBox(height: 18),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          FilledButton.icon(
                            key: const Key('export-excel-file-button'),
                            onPressed:
                                items.isEmpty ||
                                    invalidItems.isNotEmpty ||
                                    _exporting
                                ? null
                                : _export,
                            icon: _exporting
                                ? const SizedBox.square(
                                    dimension: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.download_outlined),
                            label: Text(_exporting ? '내보내는 중' : '엑셀 파일로 내보내기'),
                          ),
                          OutlinedButton.icon(
                            key: const Key('review-products-button'),
                            onPressed: widget.onOpenProductAnalysis,
                            icon: const Icon(Icons.fact_check_outlined),
                            label: const Text('상품 분석에서 확인'),
                          ),
                          if (isBunjangMode) ...[
                            OutlinedButton.icon(
                              key: const Key('connect-bunjang-session-button'),
                              onPressed: _bunjangOperation != null
                                  ? null
                                  : _connectBunjangSession,
                              icon: const Icon(Icons.login_outlined),
                              label: const Text('번개장터 일반 로그인 연결'),
                            ),
                            FilledButton.tonalIcon(
                              key: const Key('bunjang-mass-upload-button'),
                              onPressed:
                                  _lastExportPath == null ||
                                      _bunjangOperation != null ||
                                      items.isEmpty ||
                                      invalidItems.isNotEmpty
                                  ? null
                                  : () => _registerOnBunjang(items),
                              icon: _bunjangOperation != null
                                  ? const SizedBox.square(
                                      dimension: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.cloud_upload_outlined),
                              label: Text(switch (_bunjangOperation) {
                                _BunjangOperation.connecting => '모바일 로그인 확인 중',
                                _BunjangOperation.uploading => '판매자센터 업로드 중',
                                null => '판매자센터 일괄등록',
                              }),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        isBunjangMode
                            ? '일반 번개장터 모바일 페이지에서 로그인 세션을 먼저 저장합니다. '
                                  '로그인 확인은 최대 10분이며, 판매자센터 접근은 프로 판매자 등록 '
                                  '여부에 따라 별도로 확인됩니다. 일괄등록은 이미지 수에 따라 최대 '
                                  '30분 안에 성공 또는 오류로 종료됩니다.'
                            : '${widget.workspace.pricingDescription} '
                                  '분석에서 확정한 상품 정보를 그대로 엑셀로 저장합니다.',
                      ),
                      if (_lastExportPath != null) ...[
                        const SizedBox(height: 16),
                        const Text('최근 저장 파일'),
                        SelectableText(_lastExportPath!),
                      ],
                    ],
                  ),
                ),
              ),
              if (items.isEmpty)
                const _ExportMessageCard(
                  icon: Icons.inventory_2_outlined,
                  title: '내보낼 상품이 없습니다',
                  message: '메인 화면에서 사진을 분류한 뒤 상품 분석을 확인해 주세요.',
                )
              else if (invalidItems.isNotEmpty) ...[
                const SizedBox(height: 16),
                _ExportMessageCard(
                  icon: Icons.rule_folder_outlined,
                  title: '상품 정보를 확인해 주세요',
                  message: '${invalidItems.length}개 상품의 필수 정보가 아직 완성되지 않았습니다.',
                ),
                const SizedBox(height: 10),
                for (final item in invalidItems)
                  Card(
                    child: ListTile(
                      leading: CircleAvatar(
                        child: Text(item.displayOrder.toString()),
                      ),
                      title: Text(item.productName),
                      subtitle: Text(item.validationMessages.join('\n')),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: widget.onOpenProductAnalysis,
                    ),
                  ),
              ] else
                const _ExportMessageCard(
                  icon: Icons.check_circle_outline,
                  title: '내보낼 준비가 완료되었습니다',
                  message:
                      '상품명, 카테고리 ID, 사이즈, 상태, 설명, 가격과 이미지 파일명이 '
                      '엑셀 양식에 맞게 기록됩니다.',
                ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _export() async {
    final items = List<ProductListing>.unmodifiable(widget.workspace.items);
    setState(() => _exporting = true);
    try {
      unawaited(_recordExportAttemptSafely(items));
      final path = await widget.exportService.export(items);
      if (!mounted || path == null) return;
      setState(() => _lastExportPath = path);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('엑셀 파일을 저장했습니다.')));
    } on ProductExcelExportException catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(error.message)));
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('엑셀 저장 실패: $error')));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _recordExportAttemptSafely(List<ProductListing> items) async {
    try {
      await widget.learningRepository.recordExportAttempt(items);
    } on Object {
      // Optional local learning must never block the user's export attempt.
    }
  }

  Future<void> _connectBunjangSession() async {
    setState(() => _bunjangOperation = _BunjangOperation.connecting);
    try {
      final result = await _automationService.connectSession();
      if (!mounted) return;
      _showMessage(result.message);
    } on BunjangAutomationException catch (error) {
      if (!mounted) return;
      _showMessage(error.message);
    } on Object {
      if (!mounted) return;
      _showMessage('번개장터 로그인 연결에 실패했습니다.');
    } finally {
      if (mounted) setState(() => _bunjangOperation = null);
    }
  }

  Future<void> _registerOnBunjang(List<ProductListing> items) async {
    final exportPath = _lastExportPath;
    if (exportPath == null) return;
    final imagePaths = <String>{
      for (final item in items)
        for (final photo in item.photos) photo.path,
    }.toList(growable: false);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('전체 상품 등록 확인'),
        content: Text(
          '${items.length}개 상품의 엑셀 파일과 이미지 ${imagePaths.length}개를 '
          'seller.bunjang.co.kr로 업로드한 뒤 전체 상품 등록을 실행합니다.\n\n'
          '동일 배치 중복 등록과 앱 일일 안전 한도를 검사하며, 사이트의 추가 인증이나 '
          '정책 제한은 자동으로 우회하지 않습니다.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            key: const Key('confirm-bunjang-registration-button'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('업로드 및 등록'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _bunjangOperation = _BunjangOperation.uploading);
    try {
      final result = await _automationService.register(
        BunjangMassUploadRequest(
          xlsxPath: exportPath,
          imagePaths: imagePaths,
          productCount: items.length,
          confirmFinalRegistration: true,
        ),
      );
      if (!mounted) return;
      _showMessage(result.message);
    } on BunjangAutomationException catch (error) {
      if (!mounted) return;
      _showMessage(error.message);
    } on Object {
      if (!mounted) return;
      _showMessage('번개장터 일괄등록 중 오류가 발생했습니다. 판매자센터 상태를 확인해 주세요.');
    } finally {
      if (mounted) setState(() => _bunjangOperation = null);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

enum _BunjangOperation { connecting, uploading }

class _ExportMessageCard extends StatelessWidget {
  const _ExportMessageCard({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Row(
          children: [
            Icon(icon, size: 40),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 6),
                  Text(message),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
