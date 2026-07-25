import 'package:flutter/material.dart';

import '../models/product_draft.dart';
import '../models/workflow_models.dart';

class ExportPage extends StatelessWidget {
  const ExportPage({
    super.key,
    required this.products,
    required this.runs,
    required this.busy,
    required this.lastPath,
    required this.onExport,
    required this.onOpen,
    required this.onRecreate,
    required this.onClear,
  });

  final List<ProductDraft> products;
  final List<ExportRun> runs;
  final bool busy;
  final String? lastPath;
  final VoidCallback onExport;
  final ValueChanged<ExportRun> onOpen;
  final ValueChanged<ExportRun> onRecreate;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final exportable = products
        .where((product) => product.isExportReady)
        .length;
    final reviewCount = products.length - exportable;
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('내보내기 기록', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text('등록 준비 $exportable개 · 검수 필요 $reviewCount개 · 기록 ${runs.length}건'),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: exportable == 0 || busy ? null : onExport,
                icon: busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.table_view),
                label: const Text('업로드 패키지 생성'),
              ),
              OutlinedButton.icon(
                onPressed: products.isEmpty || busy ? null : onClear,
                icon: const Icon(Icons.delete_outline),
                label: const Text('현재 상품을 휴지통으로 이동'),
              ),
            ],
          ),
          if (lastPath != null) ...[
            const SizedBox(height: 12),
            SelectableText('최근 생성: $lastPath'),
          ],
          const SizedBox(height: 12),
          const Divider(height: 1),
          const SizedBox(height: 8),
          Expanded(
            child: runs.isEmpty
                ? const Center(child: Text('아직 내보내기 기록이 없습니다.'))
                : ListView.separated(
                    itemCount: runs.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final run = runs[index];
                      return _ExportRunCard(
                        run: run,
                        busy: busy,
                        onOpen: () => onOpen(run),
                        onRecreate: () => onRecreate(run),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _ExportRunCard extends StatelessWidget {
  const _ExportRunCard({
    required this.run,
    required this.busy,
    required this.onOpen,
    required this.onRecreate,
  });

  final ExportRun run;
  final bool busy;
  final VoidCallback onOpen;
  final VoidCallback onRecreate;

  @override
  Widget build(BuildContext context) {
    final exported = run.status == WorkItemStatus.exported;
    final failed = run.status == WorkItemStatus.failed;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Chip(
                  avatar: Icon(
                    exported
                        ? Icons.check_circle_outline
                        : failed
                        ? Icons.error_outline
                        : Icons.hourglass_top,
                    size: 18,
                  ),
                  label: Text(_statusLabel(run.status)),
                ),
                Text('${run.itemCount}개 상품'),
                Text(_formatTime(run.updatedAt.toLocal())),
              ],
            ),
            if (run.outputPath.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              SelectableText(
                run.outputPath,
                maxLines: 2,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (failed && run.lastError.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                run.lastError,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: exported && !busy ? onOpen : null,
                  icon: const Icon(Icons.folder_open),
                  label: const Text('폴더 열기'),
                ),
                OutlinedButton.icon(
                  onPressed: run.snapshotJson.trim().isNotEmpty && !busy
                      ? onRecreate
                      : null,
                  icon: const Icon(Icons.replay),
                  label: const Text('같은 스냅샷 재생성'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _statusLabel(WorkItemStatus status) => switch (status) {
  WorkItemStatus.exporting => '생성 중',
  WorkItemStatus.exported => '완료',
  WorkItemStatus.failed => '실패',
  WorkItemStatus.cancelled => '취소',
  _ => status.name,
};

String _formatTime(DateTime value) {
  String two(int number) => number.toString().padLeft(2, '0');
  return '${value.year}-${two(value.month)}-${two(value.day)} '
      '${two(value.hour)}:${two(value.minute)}';
}
