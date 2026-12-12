import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Weather for the student's location (or KSAS / KSAJS) from the
/// Google Weather API, called straight from the app.
///
/// The API key is the Maps key already in AndroidManifest.xml (set from
/// android/local.properties), read at runtime through a platform channel,
/// so it is never written in Dart. Android-restricted keys need the
/// X-Android-Package / X-Android-Cert headers, which are sent too.
///
/// Results are cached for 15 minutes in memory and in shared preferences.
/// The result keeps the same keys as before (weather_code = WMO-style code),
/// so the Weather screen and the Home card work unchanged.
class WeatherIntelligenceService {
  WeatherIntelligenceService();

  static const _maxAge = Duration(minutes: 15);
  static const _prefsKey = 'weather_cache_v3';
  static const _channel = MethodChannel('nexride/google_key');
  static const _base = 'https://weather.googleapis.com/v1';

  /// Campus fallbacks when the phone's location is not available.
  static const Map<String, List<double>> _campuses = {
    'KSAS': [3.7090, 101.5320],
    'KSAJS': [3.6840, 101.5210],
  };

  /// Last results in this app run, per place ('here', 'KSAS', 'KSAJS').
  static final Map<String, (Map<String, dynamic>, DateTime)> _mem = {};
  static Map<String, String>? _keyInfo;

  bool _fresh(DateTime? t) =>
      t != null && DateTime.now().difference(t) < _maxAge;

  static Future<Map<String, String>> _googleKey() async {
    if (_keyInfo != null) return _keyInfo!;
    final r = await _channel.invokeMapMethod<String, String>('info');
    final info = Map<String, String>.from(r ?? const {});
    if ((info['key'] ?? '').isEmpty) {
      throw Exception('No Google key in AndroidManifest (ANDROID_MAPS_KEY).');
    }
    return _keyInfo = info;
  }

  /// Phone location if allowed (and wanted), else the campus coordinates.
  /// Returns the cache key too: 'here' or the campus code.
  static Future<(String, double, double)> _where(
    String campus,
    bool useDevice,
  ) async {
    try {
      final perm = useDevice
          ? await Geolocator.checkPermission()
          : LocationPermission.denied;
      if (perm == LocationPermission.always ||
          perm == LocationPermission.whileInUse) {
        final p =
            await Geolocator.getLastKnownPosition() ??
            await Geolocator.getCurrentPosition(
              locationSettings: const LocationSettings(
                accuracy: LocationAccuracy.low,
                timeLimit: Duration(seconds: 6),
              ),
            );
        return ('here', p.latitude, p.longitude);
      }
    } catch (_) {}
    final code = _campuses.containsKey(campus) ? campus : 'KSAS';
    final c = _campuses[code]!;
    return (code, c[0], c[1]);
  }

  Future<Map<String, dynamic>> _get(
    String path,
    Map<String, String> info,
    double lat,
    double lng, [
    String extra = '',
  ]) async {
    final uri = Uri.parse(
      '$_base/$path?key=${info['key']}'
      '&location.latitude=$lat&location.longitude=$lng'
      '&unitsSystem=METRIC$extra',
    );
    final res = await http
        .get(
          uri,
          headers: {
            if ((info['package'] ?? '').isNotEmpty)
              'X-Android-Package': info['package']!,
            if ((info['sha1'] ?? '').isNotEmpty)
              'X-Android-Cert': info['sha1']!,
          },
        )
        .timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) {
      // Debug console only (never shown to users). The body has Google's
      // reason, e.g. API not enabled / key restricted / billing.
      debugPrint('Weather API $path -> HTTP ${res.statusCode}: ${res.body}');
      throw Exception('Weather API HTTP ${res.statusCode}');
    }
    return Map<String, dynamic>.from(jsonDecode(res.body) as Map);
  }

  /// {current: {...}, hours: [...]} plus when Google was asked.
  Future<(Map<String, dynamic>, DateTime?)> _rawWeather(
    String campus, {
    bool force = false,
    bool useDevice = true,
  }) async {
    final (place, lat, lng) = await _where(campus, useDevice);
    final mem = _mem[place];
    if (!force && mem != null && _fresh(mem.$2)) return (mem.$1, mem.$2);

    SharedPreferences? prefs;
    final prefsKey = '${_prefsKey}_$place';
    try {
      prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(prefsKey);
      if (!force && saved != null) {
        final m = jsonDecode(saved) as Map;
        final t = DateTime.tryParse(m['fetched_at']?.toString() ?? '');
        if (m['data'] is Map && t != null && _fresh(t)) {
          final data = Map<String, dynamic>.from(m['data'] as Map);
          _mem[place] = (data, t);
          return (data, t);
        }
      }
    } catch (_) {}

    try {
      final info = await _googleKey();
      final results = await Future.wait([
        _get('currentConditions:lookup', info, lat, lng),
        _get(
          'forecast/hours:lookup',
          info,
          lat,
          lng,
          '&hours=12&pageSize=12',
        ).catchError((_) => <String, dynamic>{'forecastHours': []}),
      ]);
      final c = results[0];
      final h = results[1];
      num? n(dynamic v) => v is num ? v : null;
      Map m(dynamic v) => v is Map ? v : const {};

      final data = <String, dynamic>{
        'current': {
          'time': c['currentTime'],
          'is_day': c['isDaytime'],
          'type': m(c['weatherCondition'])['type'],
          'text': m(m(c['weatherCondition'])['description'])['text'],
          'temp': n(m(c['temperature'])['degrees']),
          'feels_like': n(m(c['feelsLikeTemperature'])['degrees']),
          'humidity': n(c['relativeHumidity']),
          'wind_kmh': n(m(m(c['wind'])['speed'])['value']),
          'rain_pct': n(m(m(c['precipitation'])['probability'])['percent']),
          'rain_mm': n(m(m(c['precipitation'])['qpf'])['quantity']),
          'uv': n(c['uvIndex']),
        },
        'hours': [
          for (final x in (h['forecastHours'] as List? ?? const []))
            if (x is Map)
              {
                'time': m(x['interval'])['startTime'],
                'type': m(x['weatherCondition'])['type'],
                'is_day': x['isDaytime'],
                'uv': n(x['uvIndex']),
                'temp': n(m(x['temperature'])['degrees']),
                'rain_pct': n(
                  m(m(x['precipitation'])['probability'])['percent'],
                ),
                'rain_mm': n(m(m(x['precipitation'])['qpf'])['quantity']),
              },
        ],
      };
      final now = DateTime.now();
      _mem[place] = (data, now);
      try {
        await prefs?.setString(
          prefsKey,
          jsonEncode({'data': data, 'fetched_at': now.toIso8601String()}),
        );
      } catch (_) {}
      return (data, now);
    } catch (e) {
      debugPrint('Google Weather failed: $e');
      // An older result is better than nothing (pull-to-refresh failed).
      if (mem != null) return (mem.$1, mem.$2);
      rethrow;
    }
  }

  Future<Map<String, dynamic>> getWeatherAdvice({
    required String campus,
    bool force = false,
    bool useDeviceLocation = true,
  }) async {
    if (campus != 'KSAS' && campus != 'KSAJS') {
      throw ArgumentError('Please select KSAJS or KSAS.');
    }
    try {
      final (raw, fetched) = await _rawWeather(
        campus,
        force: force,
        useDevice: useDeviceLocation,
      );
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
          // Raw Google values for weatherImageFor().
          'type': h['type']?.toString(),
          'is_day': h['is_day'] is bool ? h['is_day'] : null,
          'uv': (h['uv'] as num?)?.toDouble(),
        });
      }

      final code = googleToWmo(current['type']?.toString());
      final temperature = (current['temp'] as num?)?.toDouble();
      final feelsLike = (current['feels_like'] as num?)?.toDouble();
      final humidity = (current['humidity'] as num?)?.toInt();
      final wind = (current['wind_kmh'] as num?)?.toDouble();
      final rainMm = (current['rain_mm'] as num?)?.toDouble() ?? 0;
      final rainPct = (current['rain_pct'] as num?)?.toInt() ?? 0;
      final text = current['text']?.toString().trim() ?? '';
      final isRainy = _isRainy(code) || rainMm > 0;

      return {
        'campus': campus,
        'temperature': temperature,
        'feels_like': feelsLike,
        'humidity': humidity,
        'wind_speed': wind,
        'weather_code': code,
        'weather_description': _describeWeather(code),
        'condition_text': text.isEmpty ? _describeWeather(code) : text,
        'rain_chance': rainPct,
        // Raw Google values for weatherImageFor().
        'condition_type': current['type']?.toString(),
        'is_daytime': current['is_day'] is bool ? current['is_day'] : null,
        'uv_index': (current['uv'] as num?)?.toDouble(),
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
