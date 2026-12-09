import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

/// Google Maps settings shared by the app and the admin web.
///
/// No API keys here. Keys live in:
/// - Android map:  android/local.properties  -> ANDROID_MAPS_KEY
/// - Web map:      web/maps_key.js            -> WEB_MAPS_KEY
/// - Routes + Weather: Supabase secret GOOGLE_SERVER_KEY (Edge Function)
class MapsConfig {
  MapsConfig._();

  /// Tanjong Malim, between KSAS and KSAJS.
  static const tanjongMalim = LatLng(3.6850, 101.5240);

  /// Shows both KSAS and KSAJS.
  static const zoom = 13.4;

  /// NexRide purple #6A2C91.
  static const purple = Color(0xFF6A2C91);

  /// Marker hue closest to #6A2C91.
  static const purpleHue = 277.0;

  /// Light map style (free: JSON styling has no cost).
  static const lightStyle = '''
[
  {"featureType":"poi.business","stylers":[{"visibility":"off"}]},
  {"featureType":"poi","elementType":"labels.icon","stylers":[{"saturation":-60},{"lightness":20}]},
  {"featureType":"transit","elementType":"labels.icon","stylers":[{"visibility":"off"}]},
  {"featureType":"landscape","elementType":"geometry","stylers":[{"color":"#f6f5f8"}]},
  {"featureType":"water","elementType":"geometry","stylers":[{"color":"#d9e6f2"}]},
  {"featureType":"road","elementType":"geometry","stylers":[{"color":"#ffffff"}]},
  {"featureType":"road","elementType":"geometry.stroke","stylers":[{"color":"#e4e1ea"}]},
  {"featureType":"road.highway","elementType":"geometry","stylers":[{"color":"#ece6f3"}]},
  {"featureType":"road","elementType":"labels.text.fill","stylers":[{"color":"#6b6478"}]},
  {"featureType":"administrative","elementType":"labels.text.fill","stylers":[{"color":"#5b5466"}]}
]
''';

  /// Camera that fits [points] (null if empty).
  static CameraUpdate? fit(List<LatLng> points, {double padding = 48}) {
    if (points.isEmpty) return null;
    if (points.length == 1) return CameraUpdate.newLatLngZoom(points.first, 16);
    var s = points.first.latitude, n = s;
    var w = points.first.longitude, e = w;
    for (final p in points) {
      if (p.latitude < s) s = p.latitude;
      if (p.latitude > n) n = p.latitude;
      if (p.longitude < w) w = p.longitude;
      if (p.longitude > e) e = p.longitude;
    }
    return CameraUpdate.newLatLngBounds(
      LatLngBounds(southwest: LatLng(s, w), northeast: LatLng(n, e)),
      padding,
    );
  }
}

/// Decodes a Google encoded polyline (Routes API) into points.
List<LatLng> decodePolyline(String encoded) {
  final points = <LatLng>[];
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
    points.add(LatLng(lat / 1e5, lng / 1e5));
  }
  return points;
}
