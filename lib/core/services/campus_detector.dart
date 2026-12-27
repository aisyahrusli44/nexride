import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';

/// Where the phone is: the UPSI campus (if near one) and the area name.
class CampusLocation {
  const CampusLocation({this.campus, this.area, this.off = false});

  final String? campus; // 'KSAS', 'KSAJS' or null
  final String? area; // e.g. 'Tanjong Malim, Perak'
  final bool off; // location turned off or permission denied
}

/// Works out which UPSI campus the phone is at, using GPS.
class CampusDetector {
  CampusDetector._();

  // Same coordinates as the weather service.
  static const Map<String, List<double>> _campuses = {
    'KSAS': [3.7090, 101.5320],
    'KSAJS': [3.6840, 101.5210],
  };

  /// How close (in metres) counts as "at" a campus.
  static const double _radiusMetres = 1500;

  /// The phone's position, or null (GPS off, permission denied, timeout).
  /// Asks for permission once if needed. Never throws.
  static Future<Position?> currentPosition() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return null;
      }
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 8),
        ),
      );
    } catch (_) {
      return null;
    }
  }

  /// 'KSAS', 'KSAJS', or null. Used by the weather screen.
  static Future<String?> detect() async => (await locate()).campus;

  /// Campus + area name for the Home header.
  static Future<CampusLocation> locate() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return const CampusLocation(off: true);
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return const CampusLocation(off: true);
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 8),
        ),
      );

      String? nearest;
      double nearestDistance = double.infinity;
      _campuses.forEach((code, point) {
        final distance = Geolocator.distanceBetween(
          position.latitude,
          position.longitude,
          point[0],
          point[1],
        );
        if (distance < nearestDistance) {
          nearestDistance = distance;
          nearest = code;
        }
      });

      return CampusLocation(
        campus: nearestDistance <= _radiusMetres ? nearest : null,
        area: await _areaName(position),
      );
    } catch (_) {
      return const CampusLocation(); // Never block the Home screen because of GPS.
    }
  }

  /// "Tanjong Malim, Perak" from the phone's own geocoder (free, no API key).
  static Future<String?> _areaName(Position p) async {
    try {
      final marks = await Geocoding()
          .placemarkFromCoordinates(p.latitude, p.longitude)
          .timeout(const Duration(seconds: 6));

      if (marks.isEmpty) return null;
      final m = marks.first;
      String? clean(String? s) =>
          (s == null || s.trim().isEmpty) ? null : s.trim();
      final town =
          clean(m.locality) ??
          clean(m.subAdministrativeArea) ??
          clean(m.subLocality);
      final state = clean(m.administrativeArea);
      final parts = [?town, ?state];
      return parts.isEmpty ? null : parts.join(', ');
    } catch (_) {
      return null;
    }
  }
}
