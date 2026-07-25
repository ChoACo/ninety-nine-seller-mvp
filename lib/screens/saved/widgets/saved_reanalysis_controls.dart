import 'package:flutter/material.dart';

/// A tab-scoped multi-selection bar for saved products.
///
/// Selection ownership intentionally stays in [SavedPageContent]. This widget
/// only renders the controls for the current tab and never receives IDs from a
/// different tab.
class SavedSelectionControls extends StatelessWidget {
  const SavedSelectionControls({
    super.key,
    required this.scopeKey,
    required this.selectionMode,
    required this.totalCount,
    required this.selectedCount,
    required this.busy,
    required this.primaryLabel,
    required this.primaryIcon,
    required this.onStartSelection,
    required this.onToggleSelectAll,
    required this.onPrimary,
    required this.onCancel,
    this.primaryKey,
    this.secondaryLabel,
    this.secondaryIcon,
    this.secondaryKey,
    this.onSecondary,
  });

  final String scopeKey;
  final bool selectionMode;
  final int totalCount;
  final int selectedCount;
  final bool busy;
  final String primaryLabel;
  final IconData primaryIcon;
  final VoidCallback? onStartSelection;
  final VoidCallback onToggleSelectAll;
  final VoidCallback? onPrimary;
  final VoidCallback onCancel;
  final Key? primaryKey;
  final String? secondaryLabel;
  final IconData? secondaryIcon;
  final Key? secondaryKey;
  final VoidCallback? onSecondary;

  @override
  Widget build(BuildContext context) {
    if (!selectionMode) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Align(
          alignment: Alignment.centerRight,
          child: OutlinedButton.icon(
            key: ValueKey('$scopeKey-selection-start'),
            onPressed: totalCount == 0 || busy ? null : onStartSelection,
            icon: const Icon(Icons.check_box_outlined),
            label: const Text('상품 선택하기'),
          ),
        ),
      );
    }

    final allSelected = totalCount > 0 && selectedCount == totalCount;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        children: [
          Checkbox(
            key: ValueKey('$scopeKey-selection-select-all'),
            value: selectedCount == 0 ? false : (allSelected ? true : null),
            tristate: true,
            visualDensity: VisualDensity.compact,
            onChanged: busy || totalCount == 0
                ? null
                : (_) => onToggleSelectAll(),
          ),
          const Text('전체 선택'),
          const SizedBox(width: 8),
          Text(
            '$selectedCount개 선택됨',
            key: ValueKey('$scopeKey-selection-count'),
          ),
          const Spacer(),
          if (secondaryLabel != null) ...[
            OutlinedButton.icon(
              key: secondaryKey,
              onPressed: busy || selectedCount == 0 ? null : onSecondary,
              icon: Icon(secondaryIcon ?? Icons.rocket_launch),
              label: Text(secondaryLabel!),
            ),
            const SizedBox(width: 8),
          ],
          FilledButton.icon(
            key: primaryKey ?? ValueKey('$scopeKey-selection-primary'),
            onPressed: busy || selectedCount == 0 ? null : onPrimary,
            icon: busy
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(primaryIcon),
            label: Text(primaryLabel),
          ),
          const SizedBox(width: 8),
          TextButton.icon(
            key: ValueKey('$scopeKey-selection-cancel'),
            onPressed: busy ? null : onCancel,
            icon: const Icon(Icons.close),
            label: const Text('취소'),
          ),
        ],
      ),
    );
  }
}
