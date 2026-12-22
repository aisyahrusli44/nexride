import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One point of the driver's trail.
class TrailPoint {
  const TrailPoint(this.lat, this.lng);
  final double lat;
  final double lng;

  List<double> toJson() => [lat, lng];
  static TrailPoint fromJson(List v) =>
      TrailPoint((v[0] as num).toDouble(), (v[1] as num).toDouble());
}

/// Straight-line metres between two points.
double trailMetres(TrailPoint a, TrailPoint b) {
  const r = 6371000.0;
  final dLat = (b.lat - a.lat) * math.pi / 180;
  final dLng = (b.lng - a.lng) * math.pi / 180;
  final la1 = a.lat * math.pi / 180, la2 = b.lat * math.pi / 180;
  final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(la1) * math.cos(la2) * math.sin(dLng / 2) * math.sin(dLng / 2);
  return 2 * r * math.asin(math.min(1, math.sqrt(h)));
}

/// Where the driver has already been on this trip (passenger Live trip map).
///
/// Points come from ride_locations after the accuracy / jump filter. Kept
/// only on this phone (no new table): at most [maxPoints], a point closer
/// than [minStepMetres] to the last one is skipped, and the oldest points
/// are thinned out when the list is full. Saved per ride + phase so the
/// trail is still there if the passenger closes and reopens the screen.
class TripTrail {
  TripTrail({this.maxPoints = 300, this.minStepMetres = 12});

  final int maxPoints;
  final double minStepMetres;

  /// 'pickup' while the driver comes to the pickup, 'trip' after Start Trip.
  String phase = 'pickup';
  final List<TrailPoint> points = [];
  DateTime? startedAt;
  String? startPlace;

  /// Metres driven along the kept points.
  double metres = 0;

  TrailPoint? get start => points.isEmpty ? null : points.first;
  double get km => metres / 1000;

  /// Start again (e.g. trip_status became 'started': from the pickup).
  void restart(String newPhase, {TrailPoint? from, String? place, DateTime? at}) {
    phase = newPhase;
    points.clear();
    metres = 0;
    startedAt = at ?? DateTime.now();
    startPlace = place;
    if (from != null) points.add(from);
  }

  /// Adds a point. Returns true when the trail changed.
  bool add(TrailPoint p, {DateTime? at}) {
    if (points.isEmpty) {
      points.add(p);
      startedAt ??= at ?? DateTime.now();
      return true;
    }
    final step = trailMetres(points.last, p);
    if (step < minStepMetres) return false;
    points.add(p);
    metres += step;
    if (points.length > maxPoints) _thin();
    return true;
  }

  /// Keeps the first point and every second older point, so the line keeps
  /// its shape with half the points. Distance driven is not changed.
  void _thin() {
    final keepRecent = maxPoints ~/ 2;
    final old = points.sublist(0, points.length - keepRecent);
    final recent = points.sublist(points.length - keepRecent);
    final thinned = <TrailPoint>[
      for (var i = 0; i < old.length; i++)
        if (i == 0 || i.isEven) old[i],
    ];
    points
      ..clear()
      ..addAll(thinned)
      ..addAll(recent);
  }

  // ------------------------------------------------------------ saving

  static String _key(String rideId) => 'nx_trail_$rideId';

  Future<void> save(String rideId) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(
        _key(rideId),
        jsonEncode({
          'phase': phase,
          'points': [for (final x in points) x.toJson()],
          'metres': metres,
          'started_at': startedAt?.toIso8601String(),
          'place': startPlace,
          'saved': DateTime.now().toIso8601String(),
        }),
      );
    } catch (e) {
      debugPrint('Trail not saved: $e');
    }
  }

  /// Reads a saved trail. Old ones (over 24 h) are deleted instead.
  Future<void> load(String rideId) async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_key(rideId));
      if (raw == null) return;
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final saved = DateTime.tryParse(m['saved']?.toString() ?? '');
      if (saved == null || DateTime.now().difference(saved).inHours >= 24) {
        await p.remove(_key(rideId));
        return;
      }
      phase = m['phase']?.toString() ?? 'pickup';
      points
        ..clear()
        ..addAll([
          for (final v in (m['points'] as List? ?? const []))
            TrailPoint.fromJson(v as List),
        ]);
      metres = (m['metres'] as num?)?.toDouble() ?? 0;
      startedAt = DateTime.tryParse(m['started_at']?.toString() ?? '');
      startPlace = m['place']?.toString();
    } catch (e) {
      debugPrint('Trail not loaded: $e');
    }
  }

  static Future<void> clear(String rideId) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove(_key(rideId));
    } catch (_) {}
  }
}
