part of '../../upload_page.dart';

class _SeasonControls extends StatelessWidget {
  const _SeasonControls({
    required this.seasonBusy,
    required this.seasonResetTaps,
    required this.onRefreshSeason,
    required this.onResetSeason,
  });

  final bool seasonBusy;
  final int seasonResetTaps;
  final VoidCallback? onRefreshSeason;
  final VoidCallback? onResetSeason;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      key: const Key('upload-season-controls'),
      spacing: 8,
      runSpacing: 8,
      alignment: WrapAlignment.end,
      children: [
        FilledButton.icon(
          onPressed: onRefreshSeason,
          icon: seasonBusy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.wb_sunny_outlined),
          label: const Text('시즌 확인하기'),
        ),
        Tooltip(
          message:
              '5회 누르면 시즌 정보를 다시 불러옵니다. '
              '$seasonResetTaps/5',
          child: OutlinedButton.icon(
            onPressed: onResetSeason,
            icon: const Icon(Icons.refresh),
            label: const Text('초기화'),
          ),
        ),
      ],
    );
  }
}
