part of '../../admin_screen.dart';

class _AdminCachePanel extends StatelessWidget {
  const _AdminCachePanel({
    required this.cachesFuture,
    required this.busy,
    required this.onReload,
    required this.onDeleteCache,
  });

  final Future<List<Map<String, Object?>>> cachesFuture;
  final bool busy;
  final VoidCallback onReload;
  final Future<void> Function(int id) onDeleteCache;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, Object?>>>(
      future: cachesFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return _AdminMessage(
            icon: Icons.error_outline,
            message: '캐시 목록을 불러오지 못했습니다.\n${snapshot.error}',
            actionLabel: '다시 시도',
            onAction: onReload,
          );
        }

        final caches = snapshot.data ?? const [];
        if (caches.isEmpty) {
          return const _AdminMessage(
            icon: Icons.inventory_2_outlined,
            message: '표시할 가격 캐시가 없습니다.',
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          itemCount: caches.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final cache = caches[index];
            final id = (cache['id'] as num).toInt();
            return Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: _CacheDetails(cache: cache)),
                    IconButton(
                      tooltip: '개별 삭제',
                      onPressed: busy ? null : () => onDeleteCache(id),
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}
