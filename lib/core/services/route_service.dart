import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'route_distance_service.dart';

/// A point on the map.
class LatLngPoint {
  const LatLngPoint(this.lat, this.lng);
  final double lat;
  final double lng;

  Map<String, double> toJson() => {'lat': lat, 'lng': lng};

  /// From a campus_locations row (null when it has no pin).
  static LatLngPoint? of(Map<String, dynamic>? place) {
    final lat = (place?['latitude'] as num?)?.toDouble();
    final lng = (place?['longitude'] as num?)?.toDouble();
    return lat == null || lng == null ? null : LatLngPoint(lat, lng);
  }
}

/// A Google place along a route.
class RoutePlace {
  const RoutePlace({
    required this.name,
    this.address,
    required this.lat,
    required this.lng,
    required this.distanceFromRouteM,
    required this.alongM,
    required this.onRoute,
    this.source = 'google',
    this.id,
  });

  /// 'nexride' (campus_locations, admin or user-added) or 'google'.
  final String source;

  /// campus_locations id, or the Google place id.
  final String? id;

  bool get isNexRide => source == 'nexride';

  final String name;
  final String? address;
  final double lat;
  final double lng;
  final int distanceFromRouteM;
  final int alongM;
  final bool onRoute;

  /// "On Route" or "0.4 KM from Route".
  String get tag => onRoute
      ? 'On Route'
      : '${(distanceFromRouteM / 1000).toStringAsFixed(1)} KM from Route';
}

/// How far a point is from a route.
class RouteCheck {
  const RouteCheck({required this.distanceM, required this.alongM});
  final int distanceM;
  final int alongM;
  bool get within500m => distanceM <= 500;
}

/// Item 56: talks to the route-engine Edge Function (Google Routes +
/// Places). The Google key stays on the server. When the function can't
/// be reached, compute() falls back to straight line × 1.3
/// ("Estimated Distance").
class RouteService {
  SupabaseClient get _db => Supabase.instance.client;

  static final Map<String, RouteDistance> _memory = {};

  Future<Map<String, dynamic>?> _call(Map<String, dynamic> body) async {
    try {
      final res = await _db.functions.invoke('route-engine', body: body);
      final data = res.data;
      if (data is Map && data['error'] == null) return Map<String, dynamic>.from(data);
      debugPrint('route-engine ${body['action']}: ${data is Map ? data['error'] : data}');
    } catch (e) {
      debugPrint('route-engine ${body['action']} failed: $e');
    }
    return null;
  }

  /// Driving route from [origin] to [destination] through [waypoints].
  Future<RouteDistance> compute(
    LatLngPoint origin,
    LatLngPoint destination, {
    List<LatLngPoint> waypoints = const [],
    bool optimize = false,
  }) async {
    String k(LatLngPoint p) => '${p.lat.toStringAsFixed(4)},${p.lng.toStringAsFixed(4)}';
    final key = '${k(origin)}|${k(destination)}|${waypoints.map(k).join(';')}|$optimize';
    final seen = _memory[key];
    if (seen != null) return seen;

    final d = await _call({
      'action': 'compute',
      'origin': origin.toJson(),
      'destination': destination.toJson(),
      if (waypoints.isNotEmpty) 'waypoints': [for (final w in waypoints) w.toJson()],
      'optimize': optimize,
    });
    if (d != null && d['distance_m'] != null) {
      final m = (d['distance_m'] as num).toInt();
      final s = (d['duration_s'] as num?)?.toInt() ?? (m / 8.3).round();
      return _memory[key] = RouteDistance(
        km: (m / 100).round() / 10,
        minutes: (s / 60).round(),
        source: 'google',
        polyline: d['polyline']?.toString(),
        distanceM: m,
        durationS: s,
        waypointOrder: (d['waypoint_order'] as List?)?.map((e) => (e as num).toInt()).toList(),
      );
    }
    return estimate([origin, ...waypoints, destination]);
  }

  /// Straight line × 1.3 for roads, through every point in order.
  static RouteDistance estimate(List<LatLngPoint> points) {
    var straight = 0.0;
    for (var i = 0; i + 1 < points.length; i++) {
      straight += haversineKm(points[i], points[i + 1]);
    }
    final km = math.max(0.1, (straight * 1.3 * 10).round() / 10);
    return RouteDistance(km: km, minutes: (km / 40 * 60).round(), source: 'estimate');
  }

  static double haversineKm(LatLngPoint a, LatLngPoint b) {
    const r = 6371.0;
    final dLat = (b.lat - a.lat) * math.pi / 180;
    final dLng = (b.lng - a.lng) * math.pi / 180;
    final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(a.lat * math.pi / 180) *
            math.cos(b.lat * math.pi / 180) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return 2 * r * math.asin(math.sqrt(h));
  }

  /// Google places along the route, in route order. Null when it fails.
  Future<List<RoutePlace>?> placesOnRoute(String polyline, {String? query}) =>
      _places({'action': 'places_on_route', 'polyline': polyline, 'query': ?query});

  /// The user's own search along the route (pickup / drop search).
  Future<List<RoutePlace>?> searchAlongRoute(String polyline, String query) =>
      _places({'action': 'search_along_route', 'polyline': polyline, 'query': query});

  Future<List<RoutePlace>?> _places(Map<String, dynamic> body) async {
    final d = await _call(body);
    final list = d?['places'];
    if (list is! List) return null;
    return [
      for (final e in list)
        if (e is Map)
          RoutePlace(
            name: e['name']?.toString() ?? 'Place',
            address: e['address']?.toString(),
            lat: (e['lat'] as num).toDouble(),
            lng: (e['lng'] as num).toDouble(),
            distanceFromRouteM: (e['distance_from_route_m'] as num?)?.toInt() ?? 0,
            alongM: (e['along_m'] as num?)?.toInt() ?? 0,
            onRoute: e['on_route'] == true,
            source: e['source']?.toString() ?? 'google',
            id: e['id']?.toString(),
          ),
    ];
  }

  /// "Add New Place": saves a place (name + pin) to campus_locations for
  /// everyone. Returns the place id; throws the server's message.
  Future<String> addPlace(String name, double lat, double lng) async {
    final res = await _db.rpc('add_place', params: {'p_name': name, 'p_lat': lat, 'p_lng': lng});
    return (res as Map)['id'].toString();
  }

  /// How far [point] is from the route. Null when it fails.
  Future<RouteCheck?> checkOnRoute(String polyline, LatLngPoint point) async {
    final d = await _call({'action': 'check_on_route', 'polyline': polyline, 'point': point.toJson()});
    if (d == null || d['distance_m'] == null) return null;
    return RouteCheck(
      distanceM: (d['distance_m'] as num).toInt(),
      alongM: (d['along_m'] as num?)?.toInt() ?? 0,
    );
  }
}
