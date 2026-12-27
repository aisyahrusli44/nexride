import 'dart:math' as math;

/// Route geometry for "Places Along Your Route" and Join Requests.
/// Works on Google encoded polylines (Routes API).

class GeoPoint {
  const GeoPoint(this.lat, this.lng);
  final double lat;
  final double lng;
}

/// Decodes a Google encoded polyline.
List<GeoPoint> decodeRoute(String encoded) {
  final out = <GeoPoint>[];
  var index = 0, lat = 0, lng = 0;
  while (index < encoded.length) {
    for (var k = 0; k < 2; k++) {
      var shift = 0, result = 0, b = 0;
      do {
        b = encoded.codeUnitAt(index++) - 63;
        result |= (b & 0x1f) << shift;
        shift += 5;
      } while (b >= 0x20 && index < encoded.length);
      final d = (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
      if (k == 0) {
        lat += d;
      } else {
        lng += d;
      }
    }
    out.add(GeoPoint(lat / 1e5, lng / 1e5));
  }
  return out;
}

double metersBetween(GeoPoint a, GeoPoint b) {
  const r = 6371000.0;
  final dLat = (b.lat - a.lat) * math.pi / 180;
  final dLng = (b.lng - a.lng) * math.pi / 180;
  final h = math.pow(math.sin(dLat / 2), 2) +
      math.cos(a.lat * math.pi / 180) *
          math.cos(b.lat * math.pi / 180) *
          math.pow(math.sin(dLng / 2), 2);
  return 2 * r * math.asin(math.sqrt(h));
}

/// Where a point sits relative to a route.
class RouteHit {
  const RouteHit(this.meters, this.alongMeters, [this.segmentIndex = -1]);

  /// Shortest distance from the point to the route line.
  final double meters;

  /// Distance along the route from the start to the closest spot.
  final double alongMeters;

  /// Index of the closest road segment (point i → i + 1), -1 if none.
  final int segmentIndex;
}

/// Closest spot on [route] to [p] (flat-earth projection per segment, fine
/// for campus distances).
RouteHit hitRoute(List<GeoPoint> route, GeoPoint p) {
  if (route.isEmpty) return const RouteHit(double.infinity, 0);
  if (route.length == 1) return RouteHit(metersBetween(route.first, p), 0, 0);
  final kx = 111320 * math.cos(p.lat * math.pi / 180);
  const ky = 110540.0;
  var best = double.infinity, bestAlong = 0.0, along = 0.0;
  var bestIdx = -1;
  for (var i = 0; i < route.length - 1; i++) {
    final a = route[i], b = route[i + 1];
    final ax = (a.lng - p.lng) * kx, ay = (a.lat - p.lat) * ky;
    final bx = (b.lng - p.lng) * kx, by = (b.lat - p.lat) * ky;
    final dx = bx - ax, dy = by - ay;
    final len2 = dx * dx + dy * dy;
    var t = len2 == 0 ? 0.0 : -(ax * dx + ay * dy) / len2;
    t = t.clamp(0.0, 1.0);
    final cx = ax + t * dx, cy = ay + t * dy;
    final d = math.sqrt(cx * cx + cy * cy);
    final seg = math.sqrt(len2);
    if (d < best) {
      best = d;
      bestAlong = along + t * seg;
      bestIdx = i;
    }
    along += seg;
  }
  return RouteHit(best, bestAlong, bestIdx);
}

/// Keeps a point about every [stepM] metres (plus the last), so the server
/// can check "within 500 m of the route" without the full polyline.
List<List<double>> simplifyRoute(List<GeoPoint> route, {double stepM = 80}) {
  if (route.isEmpty) return const [];
  final out = <List<double>>[
    [route.first.lat, route.first.lng],
  ];
  var last = route.first;
  for (final p in route.skip(1)) {
    if (metersBetween(last, p) >= stepM) {
      out.add([
        double.parse(p.lat.toStringAsFixed(6)),
        double.parse(p.lng.toStringAsFixed(6)),
      ]);
      last = p;
    }
  }
  final end = route.last;
  if (out.last[0] != end.lat || out.last[1] != end.lng) {
    out.add([end.lat, end.lng]);
  }
  return out;
}
