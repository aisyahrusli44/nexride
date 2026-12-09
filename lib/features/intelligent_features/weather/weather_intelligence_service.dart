import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Weather for KSAS / KSAJS from the Google Weather API.
///
/// Students never call Google directly. One shared result for Tanjong Malim
/// is kept in the weather_cache table and refreshed by the Edge Function
/// google-proxy at most every 30 minutes, so one Google call serves everyone.
///
/// The result keeps the same keys as before (weather_code = WMO-style code),
/// so the Weather screen and the Home card work unchanged.
class WeatherIntelligenceService {
  WeatherIntelligenceService();

  static const _maxAge = Duration(minutes: 30);
  static const _cacheId = 'tanjong_malim';

  /// Last result in this app run (saves a database read on every open).
  static Map<String, dynamic>? _raw;
  static DateTime? _rawFetched;

  SupabaseClient get _db => Supabase.instance.client;

  bool _fresh(DateTime? t) =>
      t != null && DateTime.now().difference(t) < _maxAge;

  /// {current: {...}, hours: [...]} plus when Google was asked.
  Future<(Map<String, dynamic>, DateTime?)> _rawWeather() async {
    if (_raw != null && _fresh(_rawFetched)) return (_raw!, _rawFetched);

    // 1. Shared cache (read-only for students).
    try {
      final row = await _db
          .from('weather_cache')
          .select('data, fetched_at')
          .eq('id', _cacheId)
          .maybeSingle();
      final t = DateTime.tryParse(row?['fetched_at']?.toString() ?? '');
      if (row != null && row['data'] is Map && _fresh(t)) {
        _raw = Map<String, dynamic>.from(row['data'] as Map);
        _rawFetched = t;
        return (_raw!, t);
      }
    } catch (_) {}

    // 2. Stale or missing: the Edge Function refreshes it (once for everyone).
    final res = await _db.functions.invoke(
      'google-proxy',
      body: {'action': 'weather'},
    );
    final data = res.data;
    if (data is! Map || data['data'] is! Map) {
      throw Exception('Weather service error.');
    }
    _raw = Map<String, dynamic>.from(data['data'] as Map);
    _rawFetched = DateTime.tryParse(data['fetched_at']?.toString() ?? '');
    return (_raw!, _rawFetched);
  }

  Future<Map<String, dynamic>> getWeatherAdvice({
    required String campus,
  }) async {
    if (campus != 'KSAS' && campus != 'KSAJS') {
      throw ArgumentError('Please select KSAJS or KSAS.');
    }
    try {
      final (raw, fetched) = await _rawWeather();
      final current = raw['current'] is Map
          ? Map<String, dynamic>.from(raw['current'] as Map)
          : <String, dynamic>{};

      final hourlyForecast = <Map<String, dynamic>>[];
      for (final h in (raw['hours'] as List? ?? const [])) {
        if (h is! Map) continue;
        final time = _malaysiaTime(h['time']);
        if (time == null) continue;
        hourlyForecast.add({
          'time': time,
          'temperature': (h['temp'] as num?)?.toDouble(),
          'precipitation_probability': (h['rain_pct'] as num?)?.toInt() ?? 0,
          'weather_code': googleToWmo(h['type']?.toString()),
          'precipitation': (h['rain_mm'] as num?)?.toDouble() ?? 0,
        });
      }

      final code = googleToWmo(current['type']?.toString());
      final temperature = (current['temp'] as num?)?.toDouble();
      final feelsLike = (current['feels_like'] as num?)?.toDouble();
      final humidity = (current['humidity'] as num?)?.toInt();
      final wind = (current['wind_kmh'] as num?)?.toDouble();
      final rainMm = (current['rain_mm'] as num?)?.toDouble() ?? 0;
      final isRainy = _isRainy(code) || rainMm > 0;

      return {
        'campus': campus,
        'temperature': temperature,
        'feels_like': feelsLike,
        'humidity': humidity,
        'wind_speed': wind,
        'weather_code': code,
        'weather_description': _describeWeather(code),
        'hourly_forecast': hourlyForecast,
        'is_rainy': isRainy,
        'advice': _makeAdvice(
          isRainy: isRainy,
          temperature: temperature,
          windSpeed: wind,
        ),
        'observed_at': _malaysiaTime(current['time']),
        'fetched_at': fetched?.toIso8601String(),
        'source': 'Google Weather',
      };
    } catch (error) {
      if (kDebugMode) {
        debugPrint('Weather Intelligence error: $error');
      }
      rethrow;
    }
  }

  /// Google gives UTC ("…Z"). The screens expect Malaysian wall-clock time
  /// without a zone, e.g. "2026-12-09T14:00:00".
  static String? _malaysiaTime(dynamic v) {
    final t = DateTime.tryParse(v?.toString() ?? '');
    if (t == null) return null;
    final my = t.toUtc().add(const Duration(hours: 8));
    return DateTime(
      my.year,
      my.month,
      my.day,
      my.hour,
      my.minute,
    ).toIso8601String();
  }

  /// Google weatherCondition.type -> the WMO-style codes our screens use.
  static int googleToWmo(String? type) {
    final t = (type ?? '').toUpperCase();
    if (t.isEmpty) return -1;
    // "Chance of showers" is not rain yet: cloudy, the rain % shows the risk.
    if (t.startsWith('CHANCE_OF')) return 3;
    if (t.contains('THUNDER')) return t.contains('HEAVY') ? 99 : 95;
    if (t.contains('HAIL')) return 96;
    if (t.contains('SNOW') || t.contains('SLEET') || t.contains('BLIZZARD')) {
      return 71;
    }
    if (t.contains('SHOWER')) {
      if (t.contains('HEAVY')) return 82;
      if (t.contains('LIGHT') ||
          t.contains('CHANCE') ||
          t.contains('SCATTERED')) {
        return 80;
      }
      return 81;
    }
    if (t.contains('DRIZZLE')) return 51;
    if (t.contains('RAIN')) {
      if (t.contains('HEAVY')) return 65;
      if (t == 'LIGHT_RAIN') return 61;
      return 63;
    }
    if (t.contains('FOG') || t.contains('HAZE') || t.contains('MIST')) {
      return 45;
    }
    return switch (t) {
      'CLEAR' => 0,
      'MOSTLY_CLEAR' => 1,
      'PARTLY_CLOUDY' => 2,
      'MOSTLY_CLOUDY' || 'CLOUDY' => 3,
      'WINDY' => 1,
      _ => 2,
    };
  }

  bool _isRainy(int code) =>
      (code >= 51 && code <= 67) ||
      (code >= 80 && code <= 82) ||
      (code >= 95 && code <= 99);

  String _describeWeather(int code) {
    if (code == 0) return 'Clear sky';
    if (code == 1) return 'Mainly clear';
    if (code == 2) return 'Partly cloudy';
    if (code == 3) return 'Overcast';
    if (code == 45 || code == 48) return 'Foggy';
    if (code >= 51 && code <= 57) return 'Drizzle';
    if (code >= 61 && code <= 67) return 'Rain';
    if (code >= 71 && code <= 77) return 'Snow';
    if (code >= 80 && code <= 82) return 'Rain showers';
    if (code == 85 || code == 86) return 'Snow showers';
    if (code >= 95 && code <= 99) return 'Thunderstorm';

    return 'Weather information unavailable';
  }

  String _makeAdvice({
    required bool isRainy,
    required double? temperature,
    required double? windSpeed,
  }) {
    final advice = <String>[];

    if (isRainy) {
      advice.add(
        'Rain may affect your journey. Bring an umbrella '
        'and confirm pickup arrangements with your driver.',
      );
    } else {
      advice.add(
        'Check your pickup point and departure time before travelling.',
      );
    }

    if (temperature != null && temperature >= 33) {
      advice.add(
        'It may feel hot. Bring water and avoid waiting in direct sunlight.',
      );
    }

    if (windSpeed != null && windSpeed >= 30) {
      advice.add(
        'Wind speeds are elevated. Travel carefully and follow local advisories.',
      );
    }

    return advice.join(' ');
  }

  void dispose() {}
}
