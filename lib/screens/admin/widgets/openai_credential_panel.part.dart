part of '../../admin_screen.dart';

class _OpenAiCredentialPanel extends StatelessWidget {
  const _OpenAiCredentialPanel({
    required this.metadataFuture,
    required this.controller,
    required this.busy,
    required this.onSave,
    required this.onDelete,
    required this.onTest,
  });

  final Future<OpenAiCredentialMetadata> metadataFuture;
  final TextEditingController controller;
  final bool busy;
  final VoidCallback onSave;
  final VoidCallback onDelete;
  final VoidCallback onTest;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<OpenAiCredentialMetadata>(
      future: metadataFuture,
      builder: (context, snapshot) {
        final metadata =
            snapshot.data ?? const OpenAiCredentialMetadata(configured: false);
        final configured = metadata.configured;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    configured ? Icons.key : Icons.key_off_outlined,
                    color: configured
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context).colorScheme.error,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      configured
                          ? 'OpenAI API 키가 이 PC에 등록되어 있습니다.'
                          : '상품 분석을 위해 이 PC의 OpenAI API 키를 등록해 주세요.',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (configured) ...[
                Text(
                  '저장된 키: ${metadata.maskedLabel}'
                  '${metadata.changedAt == null ? '' : ' · 변경 ${metadata.changedAt}'}',
                  style: const TextStyle(fontSize: 12),
                ),
                if (metadata.connectionMessage != null)
                  Text(
                    '연결 확인: ${metadata.connectionSucceeded == true ? '성공' : '실패'}'
                    ' · ${metadata.connectionMessage}'
                    '${metadata.connectionCheckedAt == null ? '' : ' · ${metadata.connectionCheckedAt}'}',
                    style: TextStyle(
                      fontSize: 12,
                      color: metadata.connectionSucceeded == true
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(context).colorScheme.error,
                    ),
                  ),
                const SizedBox(height: 8),
              ],
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: controller,
                      enabled: !busy,
                      obscureText: true,
                      enableSuggestions: false,
                      autocorrect: false,
                      decoration: InputDecoration(
                        labelText: configured
                            ? '새 키를 입력하면 기존 키가 교체됩니다'
                            : 'OpenAI API 키',
                        hintText: 'sk-...',
                        border: const OutlineInputBorder(),
                      ),
                      onSubmitted: (_) {
                        if (!busy) onSave();
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: busy ? null : onSave,
                    icon: busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.save_outlined),
                    label: Text(configured ? '키 교체' : '키 저장'),
                  ),
                  if (configured) ...[
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: busy ? null : onTest,
                      icon: const Icon(Icons.link_outlined),
                      label: const Text('연결 확인'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: busy ? null : onDelete,
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('삭제'),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                '키는 설치 파일이나 SQLite에 포함되지 않고 현재 Windows 계정의 DPAPI로 보호됩니다.',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
        );
      },
    );
  }
}
