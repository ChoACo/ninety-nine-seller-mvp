import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../models/season_snapshot.dart';

class SeasonService {
  static const cacheKey = 'season_snapshot_v1';
  static const _requestTimeout = Duration(seconds: 20);

  Future<SeasonSnapshot> fetchSeoul() async {
    final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': '37.5665',
      'longitude': '126.9780',
      'hourly': 'temperature_2m,relative_humidity_2m',
      'past_days': '7',
      'forecast_days': '1',
      'timezone': 'Asia/Seoul',
    });
    final client = HttpClient();
    client.connectionTimeout = _requestTimeout;
    try {
      final request = await client.getUrl(uri).timeout(_requestTimeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(_requestTimeout);
      final responseText = await utf8.decoder
          .bind(response)
          .join()
          .timeout(_requestTimeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          '날씨 API HTTP ${response.statusCode}: '
          '${_serverErrorMessage(responseText)}',
          uri: uri,
        );
      }
      final decoded = jsonDecode(responseText);
      if (decoded is Map && decoded['error'] == true) {
        throw HttpException(
          '날씨 API 오류: ${_serverErrorMessage(responseText)}',
          uri: uri,
        );
      }
      if (decoded is! Map || decoded['hourly'] is! Map) {
        throw const FormatException('날씨 응답 형식이 올바르지 않습니다.');
      }
      final hourly = decoded['hourly'] as Map;
      final times = hourly['time'];
      final temperatures = hourly['temperature_2m'];
      final humidities = hourly['relative_humidity_2m'];
      if (times is! List || temperatures is! List || humidities is! List) {
        throw const FormatException('날씨 평균에 필요한 항목이 없습니다.');
      }

      final now = DateTime.now();
      var sampleCount = 0;
      var temperatureSum = 0.0;
      var humiditySum = 0.0;
      final count = min(
        times.length,
        min(temperatures.length, humidities.length),
      );
      for (var index = 0; index < count; index++) {
        final timestamp = DateTime.tryParse(times[index]?.toString() ?? '');
        final temperature = SeasonSnapshot.asDouble(temperatures[index]);
        final humidity = SeasonSnapshot.asDouble(humidities[index]);
        if (timestamp == null ||
            timestamp.isAfter(now) ||
            temperature == null ||
            humidity == null) {
          continue;
        }
        sampleCount++;
        temperatureSum += temperature;
        humiditySum += humidity;
      }
      if (sampleCount < 12) {
        throw const FormatException('최근 날씨 표본이 충분하지 않습니다.');
      }
      final averageTemperature = temperatureSum / sampleCount;
      final averageHumidity = humiditySum / sampleCount;
      return SeasonSnapshot(
        dateKey: SeasonSnapshot.dateKeyFor(now),
        fetchedAt: now,
        locationName: '서울',
        averageTemperature: averageTemperature,
        averageHumidity: averageHumidity,
        season: _seasonFor(now, averageTemperature),
      );
    } finally {
      client.close(force: true);
    }
  }

  String _serverErrorMessage(String responseText) {
    String? message;
    try {
      final decoded = jsonDecode(responseText);
      if (decoded is Map) {
        for (final key in const ['reason', 'message']) {
          final value = decoded[key];
          if (value is String && value.trim().isNotEmpty) {
            message = value.trim();
            break;
          }
        }
        final error = decoded['error'];
        if (message == null && error is String && error.trim().isNotEmpty) {
          message = error.trim();
        } else if (message == null && error is Map) {
          final nested = error['message'] ?? error['reason'];
          if (nested is String && nested.trim().isNotEmpty) {
            message = nested.trim();
          }
        }
      }
    } catch (_) {}
    final normalized = (message ?? responseText)
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (normalized.isEmpty) return '응답 본문이 없습니다.';
    return normalized.length <= 300
        ? normalized
        : '${normalized.substring(0, 300)}...';
  }

  String _seasonFor(DateTime date, double averageTemperature) {
    if (averageTemperature <= 8) return '겨울';
    if (averageTemperature >= 23) return '여름';
    if (date.month >= 3 && date.month <= 5) return '봄';
    if (date.month >= 9 && date.month <= 11) return '가을';
    return averageTemperature < 16 ? '겨울' : '여름';
  }
}
