part of '../../home_screen.dart';

class _ShopModeSelector extends StatelessWidget {
  const _ShopModeSelector({
    required this.selectedMode,
    required this.onSelectionChanged,
  });

  final ShopMode selectedMode;
  final ValueChanged<Set<ShopMode>>? onSelectionChanged;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<ShopMode>(
      segments: ShopMode.values
          .map(
            (mode) => ButtonSegment<ShopMode>(
              value: mode,
              label: Text(mode.displayName),
            ),
          )
          .toList(growable: false),
      selected: {selectedMode},
      showSelectedIcon: false,
      onSelectionChanged: onSelectionChanged,
    );
  }
}
