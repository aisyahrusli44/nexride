import 'dart:math' as math;

import 'package:supabase_flutter/supabase_flutter.dart';

class RouteDistance {
  const RouteDistance({
    required this.km,
    required this.minutes,
    String? source,
    bool fromGoogle = false, // older code still passes this
    this.polyline,
    this.distanceM,
    this.durationS,
    this.waypointOrder,
  }) : source = source ?? (fromGoogle ? 'google' : 'estimate');

  /// Exact Google numbers (route-engine), saved with a ride.
  final int? distanceM;
  final int? durationS;

  /// Google's best order for the stops (indexes into the stops sent).
  final List<int>? waypointOrder;

  final double km;
  final int minutes;

  /// 'google' = Google Routes (same as Google Maps),
  /// 'estimate' = straight line × 1.3 (no internet / no pin yet).
  final String source;

  /// Google encoded polyline of the route (null for an estimate).
  final String? polyline;

  bool get fromGoogle => source == 'google';

  String get sourceLabel => switch (source) {
    'google' => 'Distance from Google Maps',
    _ => 'Estimated Distance',
  };
}

/// Driving distance between two campus_locations places.
///
/// 1. route_cache table (shared by everyone; places are fixed, so each pair
///    is fetched from Google only once, or again after a pin is moved).
/// 2. Edge Function google-proxy -> Google Routes API (Essentials), which
///    also saves the answer to route_cache.
/// 3. Straight line × 1.3 for roads (offline, or a place has no pin yet).
class RouteDistanceService {
  SupabaseClient get _db => Supabase.instance.client;

  static const Map<String, List<double>> _campusPoint = {
    'KSAS': [3.7090, 101.5320],
    'KSAJS': [3.6840, 101.5210],
    'OTHER': [3.6850, 101.5190],
  };

  /// Results already seen in this app run.
  static final Map<String, RouteDistance> _memory = {};

  /// [lat, lng] of a place, or null if it has no pin yet.
  Future<List<double>?> _point(Map<String, dynamic> location) async {
    double? lat = (location['latitude'] as num?)?.toDouble();
    double? lng = (location['longitude'] as num?)?.toDouble();
    if ((lat == null || lng == null) && location['id'] != null) {
      try {
        final row = await _db
            .from('campus_locations')
            .select('latitude, longitude')
            .eq('id', location['id'].toString())
            .maybeSingle();
        lat = (row?['latitude'] as num?)?.toDouble();
        lng = (row?['longitude'] as num?)?.toDouble();
      } catch (_) {}
    }
    if (lat == null || lng == null) return null;
    return [lat, lng];
  }

  Future<RouteDistance> between(
    Map<String, dynamic> from,
    Map<String, dynamic> to,
  ) async {
    final a = await _point(from);
    final b = await _point(to);
    final fromId = from['id']?.toString();
    final toId = to['id']?.toString();
    if (a != null && b != null && fromId != null && toId != null) {
      final google = await route(fromId, toId, a, b);
      if (google != null) return google;
    }
    return _estimate(from, to, a, b);
  }

  /// Google route for a place pair: cache first, then the Edge Function.
  /// [a] / [b] are the current pins, to spot a moved pin. Null on failure.
  Future<RouteDistance?> route(
    String fromId,
    String toId, [
    List<double>? a,
    List<double>? b,
  ]) async {
    final key = '$fromId>$toId>${a?.join(',')}>${b?.join(',')}';
    final seen = _memory[key];
    if (seen != null) return seen;

    try {
      final row = await _db
          .from('route_cache')
          .select()
          .eq('from_location_id', fromId)
          .eq('to_location_id', toId)
          .maybeSingle();
      if (row != null && (a == null || b == null || _matches(row, a, b))) {
        return _memory[key] = _fromRow(row);
      }
    } catch (_) {
      // Table not created yet: ask the Edge Function.
    }

    try {
      final res = await _db.functions.invoke(
        'google-proxy',
        body: {'action': 'route', 'from_id': fromId, 'to_id': toId},
      );
      final data = res.data;
      if (data is Map && data['distance_m'] != null) {
        return _memory[key] = _fromRow(Map<String, dynamic>.from(data));
      }
    } catch (_) {}
    return null;
  }

  static bool _matches(Map<String, dynamic> r, List<double> a, List<double> b) {
    bool same(dynamic v, double x) =>
        v is num && (v.toDouble() - x).abs() < 1e-6;
    return same(r['from_lat'], a[0]) &&
        same(r['from_lng'], a[1]) &&
        same(r['to_lat'], b[0]) &&
        same(r['to_lng'], b[1]);
  }

  static RouteDistance _fromRow(Map<String, dynamic> r) {
    final meters = (r['distance_m'] as num).toDouble();
    final seconds = (r['duration_s'] as num?)?.toDouble() ?? meters / 8.3;
    return RouteDistance(
      km: (meters / 100).round() / 10, // 1 decimal place
      minutes: (seconds / 60).round(),
      source: 'google',
      polyline: r['polyline']?.toString(),
    );
  }

  /// Straight line × 1.3 for roads. Uses the place coordinates if there are
  /// any, otherwise the campus centre.
  RouteDistance _estimate(
    Map<String, dynamic> from,
    Map<String, dynamic> to,
    List<double>? pa,
    List<double>? pb,
  ) {
    final a =
        pa ?? _campusPoint[from['campus']?.toString()] ?? _campusPoint['KSAS']!;
    final b =
        pb ?? _campusPoint[to['campus']?.toString()] ?? _campusPoint['KSAJS']!;
    const r = 6371.0;
    final dLat = (b[0] - a[0]) * math.pi / 180;
    final dLng = (b[1] - a[1]) * math.pi / 180;
    final h =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(a[0] * math.pi / 180) *
            math.cos(b[0] * math.pi / 180) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    final straight = 2 * r * math.asin(math.sqrt(h));
    final km = math.max(1.0, (straight * 1.3 * 10).round() / 10);
    return RouteDistance(
      km: km,
      minutes: (km / 40 * 60).round(),
      source: 'estimate',
    );
  }
}
