part of '../../upload_page.dart';

class _UploadAnalysisControls extends StatelessWidget {
  const _UploadAnalysisControls({
    required this.imageGroups,
    required this.valid,
    required this.busy,
    required this.analysisBusy,
    required this.analysisPaused,
    required this.analysisCancelled,
    required this.onAnalyze,
    required this.onTogglePause,
    required this.onCancelAnalysis,
  });

  final List<List<XFile>> imageGroups;
  final bool valid;
  final bool busy;
  final bool analysisBusy;
  final bool analysisPaused;
  final bool analysisCancelled;
  final VoidCallback onAnalyze;
  final VoidCallback onTogglePause;
  final VoidCallback onCancelAnalysis;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.center,
        children: [
          SizedBox(
            width: 360,
            height: 52,
            child: FilledButton.icon(
              onPressed: valid && !busy ? onAnalyze : null,
              icon: analysisBusy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.auto_awesome),
              label: Text(
                analysisBusy ? '분석 중' : '${imageGroups.length}개 상품 분석 후 바로 저장',
              ),
            ),
          ),
          if (analysisBusy) ...[
            OutlinedButton.icon(
              onPressed: analysisCancelled ? null : onTogglePause,
              icon: Icon(analysisPaused ? Icons.play_arrow : Icons.pause),
              label: Text(analysisPaused ? '재개' : '일시정지'),
            ),
            OutlinedButton.icon(
              onPressed: analysisCancelled ? null : onCancelAnalysis,
              icon: const Icon(Icons.stop),
              label: const Text('분석 중단'),
            ),
          ],
        ],
      ),
    );
  }
}
