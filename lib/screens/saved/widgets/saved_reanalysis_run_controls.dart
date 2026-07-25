import 'package:flutter/material.dart';

class SavedReanalysisRunControls extends StatelessWidget {
  const SavedReanalysisRunControls({
    super.key,
    required this.running,
    required this.paused,
    required this.onTogglePause,
    required this.onStop,
  });

  final bool running;
  final bool paused;
  final VoidCallback? onTogglePause;
  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        children: [
          Text(
            running
                ? paused
                      ? '재분석 일시정지됨'
                      : '재분석 진행 중'
                : '진행 중인 재분석이 없습니다.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const Spacer(),
          OutlinedButton.icon(
            key: const ValueKey('reanalysis-toggle-pause'),
            onPressed: running ? onTogglePause : null,
            icon: Icon(paused ? Icons.play_arrow : Icons.pause),
            label: Text(paused ? '재개' : '일시정지'),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            key: const ValueKey('reanalysis-stop'),
            onPressed: running ? onStop : null,
            icon: const Icon(Icons.stop),
            label: const Text('정지(중단)'),
          ),
        ],
      ),
    );
  }
}
