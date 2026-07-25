import 'package:flutter/material.dart';

import '../models/workflow_models.dart';

class WorkflowQueuePage extends StatelessWidget {
  const WorkflowQueuePage({
    super.key,
    required this.items,
    required this.busy,
    required this.onContinue,
    required this.onMoveToReview,
    required this.onCancel,
  });

  final List<WorkItem> items;
  final bool busy;
  final VoidCallback? onContinue;
  final VoidCallback? onMoveToReview;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '분석 큐 ${items.length}개',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              FilledButton.icon(
                onPressed: busy || items.isEmpty ? null : onContinue,
                icon: const Icon(Icons.play_arrow),
                label: const Text('작업 계속하기'),
              ),
              OutlinedButton(
                onPressed: busy || items.isEmpty ? null : onMoveToReview,
                child: const Text('검수로 이동'),
              ),
              TextButton(
                onPressed: busy || items.isEmpty ? null : onCancel,
                child: const Text('작업 취소'),
              ),
            ],
          ),
        ),
        if (busy) const LinearProgressIndicator(),
        Expanded(
          child: items.isEmpty
              ? const Center(child: Text('대기하거나 중단된 분석 작업이 없습니다.'))
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final item = items[index];
                    return Card(
                      child: ListTile(
                        minTileHeight: 64,
                        leading: Icon(_statusIcon(item.status)),
                        title: Text(
                          '상품 ${item.position + 1} · ${_statusLabel(item.status)}',
                        ),
                        subtitle: Text(
                          item.pauseReason.isEmpty
                              ? '작업 ID ${item.id}'
                              : '${_pauseLabel(item.pauseReason)} · 작업 ID ${item.id}',
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

String _statusLabel(WorkItemStatus status) => switch (status) {
  WorkItemStatus.queued => '대기 중',
  WorkItemStatus.paused => '연결 대기',
  WorkItemStatus.pausedCreditRequired => 'OpenAI 크레딧 충전 필요',
  _ => status.name,
};

IconData _statusIcon(WorkItemStatus status) => switch (status) {
  WorkItemStatus.pausedCreditRequired => Icons.account_balance_wallet_outlined,
  WorkItemStatus.paused => Icons.cloud_off_outlined,
  _ => Icons.schedule,
};

String _pauseLabel(String code) => switch (code) {
  'restartRecovery' => '재부팅 후 복구됨',
  'openai_credit_required' => 'OpenAI 크레딧 충전 필요',
  'openai_rate_limited' => 'OpenAI 요청 대기',
  'openai_connection_waiting' => 'AI 서버 연결 대기',
  _ => '안전하게 일시정지됨',
};
