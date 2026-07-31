import 'dart:async';

import 'package:flutter/material.dart';

import '../models/product_analysis_workspace.dart';
import '../models/product_listing.dart';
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
  });

  final ProductAnalysisWorkspace workspace;
  final VoidCallback onOpenProductAnalysis;
  final BunjangExcelExportService exportService;
  final ProductRecognitionLearningRepository learningRepository;
  final String screenTitle;

  @override
  State<ExcelExportScreen> createState() => _ExcelExportScreenState();
}

class _ExcelExportScreenState extends State<ExcelExportScreen> {
  bool _exporting = false;
  String? _lastExportPath;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.screenTitle)),
      body: AnimatedBuilder(
        animation: widget.workspace,
        builder: (context, _) {
          final items = widget.workspace.items;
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
                        '번개장터 엑셀 양식',
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        '보관된 2026년 4월 양식의 1~5행과 서식을 유지하고 '
                        '상품을 6행부터 입력합니다.',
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
                        ],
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
}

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
