part of '../../admin_screen.dart';

class _AdminBackupPanel extends StatelessWidget {
  const _AdminBackupPanel({
    required this.backupFilesFuture,
    required this.busy,
    required this.onReloadBackups,
    required this.onRestoreBackup,
  });

  final Future<List<File>> backupFilesFuture;
  final bool busy;
  final VoidCallback onReloadBackups;
  final Future<void> Function(File backupFile) onRestoreBackup;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<File>>(
      future: backupFilesFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return _AdminMessage(
            icon: Icons.error_outline,
            message: '백업 목록을 불러오지 못했습니다.\n${snapshot.error}',
            actionLabel: '다시 시도',
            onAction: onReloadBackups,
          );
        }

        final backupFiles = snapshot.data ?? const <File>[];
        if (backupFiles.isEmpty) {
          return const _AdminMessage(
            icon: Icons.backup_outlined,
            message: '사용 가능한 백업 파일이 없습니다.',
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          itemCount: backupFiles.length,
          separatorBuilder: (_, _) => const SizedBox(height: 6),
          itemBuilder: (context, index) {
            final backupFile = backupFiles[index];
            final fileName = backupFile.uri.pathSegments.last;
            final isTemporary = fileName.startsWith('temp_restore_');
            return Card(
              child: ListTile(
                leading: Icon(
                  isTemporary ? Icons.history_outlined : Icons.storage_outlined,
                ),
                title: Tooltip(
                  message: backupFile.path,
                  child: Text(
                    fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                subtitle: Text(isTemporary ? '24시간 임시 복구 파일' : '자동 백업 파일'),
                trailing: OutlinedButton(
                  onPressed: busy ? null : () => onRestoreBackup(backupFile),
                  child: const Text('복구하기'),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
