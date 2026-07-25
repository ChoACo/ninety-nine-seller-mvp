part of '../../admin_screen.dart';

class _CacheDetails extends StatelessWidget {
  const _CacheDetails({required this.cache});

  final Map<String, Object?> cache;

  String _value(String key) {
    final value = cache[key]?.toString().trim();
    return value == null || value.isEmpty ? '-' : value;
  }

  String _price() {
    final rawPrice = cache['final_price'];
    final price = rawPrice is num
        ? rawPrice.toInt()
        : int.tryParse(rawPrice?.toString() ?? '');
    if (price == null) return '가격 없음';
    final formatted = price.toString().replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
      (match) => '${match[1]},',
    );
    return '$formatted원';
  }

  String _createdAt() {
    final raw = cache['created_at']?.toString().trim();
    if (raw == null || raw.isEmpty) return '-';
    final normalized = raw.contains('T')
        ? raw
        : '${raw.replaceFirst(' ', 'T')}Z';
    final parsed = DateTime.tryParse(normalized)?.toLocal();
    if (parsed == null) return raw;
    String twoDigits(int value) => value.toString().padLeft(2, '0');
    return '${parsed.year}-${twoDigits(parsed.month)}-${twoDigits(parsed.day)} '
        '${twoDigits(parsed.hour)}:${twoDigits(parsed.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${_value('brand')} · ${_value('category')}',
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        Text(_price(), style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        Text(
          '디자인 ${_value('design')}  |  사이즈 ${_value('size')}  |  '
          '연식 ${_value('season')}\n'
          '색상 ${_value('color')}  |  핏 ${_value('fit')}  |  '
          '상태 ${_value('condition')}\n'
          '저장 시각 ${_createdAt()}',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}
