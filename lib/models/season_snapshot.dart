import 'dart:convert';

import 'package:intl/intl.dart';

class SeasonSnapshot {
  const SeasonSnapshot({
    required this.dateKey,
    required this.fetchedAt,
    required this.locationName,
    required this.averageTemperature,
    required this.averageHumidity,
    required this.season,
  });

  final String dateKey;
  final DateTime fetchedAt;
  final String locationName;
  final double averageTemperature;
  final double averageHumidity;
  final String season;

  bool get isCurrentDay => dateKey == dateKeyFor(DateTime.now());

  String get summary =>
      '$locationName 최근 평균 ${averageTemperature.toStringAsFixed(1)}C · '
      '습도 ${averageHumidity.toStringAsFixed(0)}% · $season';

  Map<String, Object?> toJson() {
    return {
      'date_key': dateKey,
      'fetched_at': fetchedAt.toIso8601String(),
      'location_name': locationName,
      'average_temperature': averageTemperature,
      'average_humidity': averageHumidity,
      'season': season,
    };
  }

  static SeasonSnapshot? tryParse(String? value) {
    if (value == null || value.isEmpty) return null;
    try {
      final decoded = jsonDecode(value);
      if (decoded is! Map) return null;
      final fetchedAt = DateTime.tryParse(
        decoded['fetched_at']?.toString() ?? '',
      );
      final temperature = asDouble(decoded['average_temperature']);
      final humidity = asDouble(decoded['average_humidity']);
      final dateKey = decoded['date_key']?.toString() ?? '';
      final season = decoded['season']?.toString() ?? '';
      if (fetchedAt == null ||
          temperature == null ||
          humidity == null ||
          dateKey.isEmpty ||
          season.isEmpty) {
        return null;
      }
      return SeasonSnapshot(
        dateKey: dateKey,
        fetchedAt: fetchedAt,
        locationName: decoded['location_name']?.toString() ?? '서울',
        averageTemperature: temperature,
        averageHumidity: humidity,
        season: season,
      );
    } catch (_) {
      return null;
    }
  }

  static String dateKeyFor(DateTime value) =>
      DateFormat('yyyy-MM-dd').format(value);

  static double? asDouble(Object? value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '');
  }
}
