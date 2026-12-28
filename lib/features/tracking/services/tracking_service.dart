import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/utils/text_format.dart';

/// Passenger side of live tracking, plus SOS.
class TrackingService {
  TrackingService({SupabaseClient? client})
    : _supabase = client ?? Supabase.instance.client;

  final SupabaseClient _supabase;

  Future<Map<String, dynamic>> trackInfo(String bookingId) async {
    final r = await _supabase.rpc(
      'track_info',
      params: {'p_booking_id': bookingId},
    );
    if (r == null) return {};
    final info = nxTidyCar(Map<String, dynamic>.from(r as Map));
    // This Passenger's own fare (locked share) and own Pickup / Drop, not
    // the ride's next-seat fare or the Driver's start / end.
    try {
      final b = await _supabase
          .from('bookings')
          .select('fare_locked, pickup_name, drop_name')
          .eq('id', bookingId)
          .maybeSingle();
      final locked = b?['fare_locked'];
      if (locked is num) info['fare'] = locked;
      final pu = b?['pickup_name']?.toString().trim() ?? '';
      final dr = b?['drop_name']?.toString().trim() ?? '';
      if (pu.isNotEmpty) info['pickup'] = pu;
      if (dr.isNotEmpty) info['destination'] = dr;
    } catch (e) {
      // pickup_name / drop_name missing until the 56e SQL runs.
      try {
        final b = await _supabase
            .from('bookings')
            .select('fare_locked')
            .eq('id', bookingId)
            .maybeSingle();
        final locked = b?['fare_locked'];
        if (locked is num) info['fare'] = locked;
      } catch (_) {}
    }
    return info;
  }

  /// Pickup + destination places of a ride (ids and pins), for the route line.
  Future<Map<String, dynamic>?> ridePlaces(String rideId) async {
    final r = await _supabase
        .from('rides')
        .select(
          'pickup_location_id, destination_location_id, '
          'pickup:campus_locations!pickup_location_id(latitude, longitude), '
          'destination:campus_locations!destination_location_id(latitude, longitude)',
        )
        .eq('id', rideId)
        .maybeSingle();
    return r == null ? null : Map<String, dynamic>.from(r);
  }

  /// Driver's latest position for this ride. Emits null until the driver shares.
  Stream<Map<String, dynamic>?> watchDriver(String rideId) {
    return _supabase
        .from('ride_locations')
        .stream(primaryKey: ['ride_id'])
        .eq('ride_id', rideId)
        .map(
          (rows) => rows.isEmpty ? null : Map<String, dynamic>.from(rows.first),
        );
  }

  /// Driver's latest position, read once (used when live updates are slow).
  Future<Map<String, dynamic>?> latestDriver(String rideId) async {
    final r = await _supabase
        .from('ride_locations')
        .select()
        .eq('ride_id', rideId)
        .order('updated_at', ascending: false)
        .limit(1);
    return r.isEmpty ? null : Map<String, dynamic>.from(r.first);
  }

  /// Sends an SOS alert. The admin sees it as an urgent report.
  Future<void> sendSos({String? rideId, Position? position}) async {
    final uid = _supabase.auth.currentUser?.id;
    if (uid == null) throw Exception('Please log in again.');
    await _supabase.from('sos_alerts').insert({
      'user_id': uid,
      'ride_id': rideId,
      'lat': position?.latitude,
      'lng': position?.longitude,
    });
  }
}

/// Current phone location, or null if location is off or not allowed.
Future<Position?> currentPosition({bool ask = true}) async {
  try {
    if (!await Geolocator.isLocationServiceEnabled()) return null;
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied && ask) {
      p = await Geolocator.requestPermission();
    }
    if (p == LocationPermission.denied ||
        p == LocationPermission.deniedForever) {
      return null;
    }
    return await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 10),
      ),
    );
  } catch (_) {
    return null;
  }
}

/// Straight-line metres between two points.
double metresBetween(double lat1, double lng1, double lat2, double lng2) =>
    Geolocator.distanceBetween(lat1, lng1, lat2, lng2);

/// Rough minutes by car around campus: roads are ~35% longer than a straight line, ~25 km/h.
int etaMinutes(double metres) {
  final m = (metres * 1.35) / (25000 / 60);
  return m < 1 ? 1 : m.round();
}

/// "1.2 km" or "350 m"
String distanceLabel(double metres) => metres >= 1000
    ? '${(metres / 1000).toStringAsFixed(1)} KM'
    : '${(metres / 10).round() * 10} m';

/// Driver side: shares the phone's location while a ride is in progress.
/// Works while the app is open. Sharing stops when the ride is completed.
class DriverLocationSharer {
  DriverLocationSharer._();
  static final instance = DriverLocationSharer._();

  final _supabase = Supabase.instance.client;

  /// Ride being shared now, or null.
  final sharingRide = ValueNotifier<String?>(null);

  /// This phone's latest position while sharing (driver live trip screen).
  final lastPosition = ValueNotifier<Position?>(null);

  StreamSubscription<Position>? _sub;
  Timer? _heartbeat;
  Position? _last;
  DateTime _lastSent = DateTime.fromMillisecondsSinceEpoch(0);

  bool get isSharing => sharingRide.value != null;

  /// Returns false if location is off or not allowed.
  Future<bool> start(String rideId) async {
    if (sharingRide.value == rideId && _sub != null) return true;
    await stop(clear: false);

    final first = await currentPosition();
    if (first == null) return false;

    sharingRide.value = rideId;
    _last = first;
    lastPosition.value = first;
    await _send(force: true);

    // Every 20 m moved is sent at once ...
    _sub = Geolocator.getPositionStream(locationSettings: _settings()).listen((
      p,
    ) {
      _last = p;
      lastPosition.value = p;
      _send(force: true);
    }, onError: (_) {});

    // ... and every 5 s anyway, whichever comes first.
    _heartbeat = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _send(force: true),
    );
    return true;
  }

  /// On Android a small "Sharing your location" notification keeps updates
  /// going when the screen is off or another app (e.g. Waze) is open.
  static LocationSettings _settings() {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 20,
        intervalDuration: const Duration(seconds: 5),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'NexRide is sharing your location',
          notificationText: 'Your passengers can see you on the map.',
          notificationChannelName: 'Live location',
          enableWakeLock: true,
          setOngoing: true,
        ),
      );
    }
    return const LocationSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 20,
    );
  }

  /// Starts sharing again after the app was closed, if a ride is in progress.
  Future<void> resumeIfDriving() async {
    final uid = _supabase.auth.currentUser?.id;
    if (uid == null || isSharing) return;
    try {
      final rows = await _supabase
          .from('rides')
          .select('id')
          .eq('driver_id', uid)
          .not('started_at', 'is', null)
          .isFilter('completed_at', null)
          .neq('status', 'cancelled')
          .limit(1);
      if (rows.isNotEmpty) await start(rows.first['id'].toString());
    } catch (e) {
      debugPrint('Resume location sharing: $e');
    }
  }

  Future<void> stop({bool clear = true}) async {
    await _sub?.cancel();
    _sub = null;
    _heartbeat?.cancel();
    _heartbeat = null;
    sharingRide.value = null;
    lastPosition.value = null;
    // The trip location row stays until the auto-expire job deletes it
    // 24 h after the trip (passengers see the last position meanwhile).
  }

  Future<void> _send({bool force = false}) async {
    final ride = sharingRide.value;
    final p = _last;
    final uid = _supabase.auth.currentUser?.id;
    if (ride == null || p == null || uid == null) return;
    if (!force &&
        DateTime.now().difference(_lastSent) < const Duration(seconds: 5)) {
      return;
    }
    // Never two writes within 1 s (stream + timer at the same moment).
    if (DateTime.now().difference(_lastSent) < const Duration(seconds: 1)) {
      return;
    }
    _lastSent = DateTime.now();
    try {
      // One row per ride: update it in place.
      await _supabase.from('ride_locations').upsert({
        'ride_id': ride,
        'driver_id': uid,
        'lat': p.latitude,
        'lng': p.longitude,
        'heading': p.heading,
        'speed_mps': p.speed,
        'accuracy_m': p.accuracy,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }, onConflict: 'ride_id');
    } catch (e) {
      // Try again on the next update.
      debugPrint('Driver location not saved: $e');
    }
  }
}
