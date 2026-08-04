// ignore_for_file: curly_braces_in_flow_control_structures

import 'package:flutter/material.dart';

import '../services/openrouter/api_quota_monitor.dart';

/// Bottom-of-screen quota indicator rendered as a game-style HP bar.
///
/// The gauge fills with `remaining / limit` (the [ApiQuotaMonitor.healthRatio])
/// and recolors dynamically: green >= 50%, amber >= 20%, red below 20%. The
/// exact numbers are shown next to the bar ("API HP: 142 / 200") together with
/// an automatic-pause countdown when the API send queue is resting.
class ApiStatusWidget extends StatelessWidget {
  const ApiStatusWidget({super.key, this.quotaMonitor});

  final ApiQuotaMonitor? quotaMonitor;

  @override
  Widget build(BuildContext context) {
    final monitor = quotaMonitor ?? ApiQuotaMonitor.instance;
    return ListenableBuilder(
      listenable: monitor,
      builder: (context, _) {
        final colors = Theme.of(context).colorScheme;
        final ratio = monitor.healthRatio;
        final level = monitor.level;
        final fillColor = switch (level) {
          ApiQuotaLevel.healthy => Colors.green.shade600,
          ApiQuotaLevel.warning => Colors.amber.shade700,
          ApiQuotaLevel.critical => Colors.red.shade600,
          ApiQuotaLevel.unknown => colors.outline,
        };
        final limit = monitor.limit;
        final remaining = monitor.remaining;
        final creditRemaining = monitor.creditRemaining;
        final creditLimit = monitor.creditLimit;
        final label = creditRemaining != null
            ? creditLimit != null
                ? 'API HP: \$${creditRemaining.toStringAsFixed(2)} / '
                      '\$${creditLimit.toStringAsFixed(2)}'
                : 'API HP: \$${creditRemaining.toStringAsFixed(2)}'
            : remaining == null || limit == null
                ? 'API HP: -- / --'
                : 'API HP: $remaining / $limit';
        final paused = monitor.isPaused;
        final pauseLabel = paused
            ? '일시 정지 · ${monitor.pausedRemaining.inSeconds.ceil()}초 후 재개'
            : null;

        return Container(
          key: const Key('api-status-widget'),
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border(
              top: BorderSide(color: colors.outlineVariant, width: 1),
            ),
          ),
          child: Row(
            children: [
              Icon(
                paused ? Icons.pause_circle_outline : Icons.favorite,
                color: paused ? Colors.orange.shade700 : fillColor,
                size: 20,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Text(
                          'OpenRouter',
                          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            label,
                            key: const Key('api-hp-text'),
                            style: Theme.of(context).textTheme.bodySmall,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (pauseLabel != null)
                          Text(
                            pauseLabel,
                            key: const Key('api-pause-label'),
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: Colors.orange.shade700),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        key: const Key('api-hp-bar'),
                        value: ratio ?? 0,
                        minHeight: 12,
                        backgroundColor: colors.surfaceContainerHighest,
                        valueColor: AlwaysStoppedAnimation<Color>(fillColor),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
