import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../bookings/services/booking_service.dart';
import '../tracking/services/tracking_service.dart';
import '../../core/utils/text_format.dart';

/// Short red text for a failed trip step. Messages the database marks as
/// meant for users (HINT 'nexride_user', e.g. "You can start this trip from
/// 7:00 AM (30 min before departure).") are shown as they are; anything else
/// becomes [fallback]. The full error is always printed to the console.
String tripErrorText(
  Object e, {
  String fallback = 'Could not update the trip. Please try again.',
}) {
  if (e is PostgrestException) {
    debugPrint(
      'Trip error: message=${e.message} | code=${e.code} | '
      'details=${e.details} | hint=${e.hint}',
    );
    if (e.hint == 'nexride_user' && e.message.trim().isNotEmpty) {
      return e.message;
    }
    return fallback;
  }
  debugPrint('Trip error: $e');
  return fallback;
}

/// Trip steps, in order (rides.trip_status).
enum TripStage {
  scheduled('scheduled'),
  onTheWay('on_the_way'),
  arrived('arrived'),
  started('started'),
  completed('completed'),
  cancelled('cancelled'),
  expired('expired');

  const TripStage(this.db);
  final String db;

  bool get isLive =>
      this == onTheWay || this == arrived || this == started;
  bool get isOver => this == completed || this == cancelled || this == expired;

  /// Timeline step reached: 0 none, 1 On the Way … 4 At Destination.
  int get step => switch (this) {
    onTheWay => 1,
    arrived => 2,
    started => 3,
    completed => 4,
    _ => 0,
  };
}

/// Trip stage of a rides row. Works before the SQL is run too (old columns).
TripStage tripStageOf(Map<String, dynamic>? ride) {
  if (ride == null) return TripStage.scheduled;
  final t = ride['trip_status']?.toString();
  for (final s in TripStage.values) {
    if (s.db == t) return s;
  }
  final status = ride['status']?.toString();
  if (status == 'completed' || ride['completed_at'] != null) {
    return TripStage.completed;
  }
  if (status == 'cancelled') return TripStage.cancelled;
  if (status == 'expired') return TripStage.expired;
  if (ride['started_at'] != null) return TripStage.onTheWay;
  return TripStage.scheduled;
}

/// Driving time + distance, from Google Routes or a straight-line estimate.
class TripEta {
  const TripEta({required this.metres, required this.seconds, this.google = false});

  final double metres;
  final int seconds;
  final bool google;

  int get minutes => math.max(1, (seconds / 60).round());
}

class TripService {
  SupabaseClient get _db => Supabase.instance.client;

  String? get me => _db.auth.currentUser?.id;

  /// rides row + pickup/destination pins.
  Future<Map<String, dynamic>?> ride(String rideId) async {
    final r = await _db
        .from('rides')
        .select(
          '*, pickup:campus_locations!pickup_location_id(latitude, longitude), '
          'dest:campus_locations!destination_location_id(latitude, longitude)',
        )
        .eq('id', rideId)
        .maybeSingle();
    return r == null ? null : Map<String, dynamic>.from(r);
  }

  /// Live rides row (trip_status changes).
  Stream<Map<String, dynamic>?> watchRide(String rideId) => _db
      .from('rides')
      .stream(primaryKey: ['id'])
      .eq('id', rideId)
      .map((rows) => rows.isEmpty ? null : Map<String, dynamic>.from(rows.first));

  /// Moves the trip one step forward (only the driver; server checks order).
  /// Returns the server's message when the step did not happen (e.g. the
  /// single waiting Female Passenger was cancelled at Start Trip and no
  /// Passengers are left), else null.
  Future<String?> setStatus(String rideId, TripStage stage) async {
    final r = await _db.rpc(
      'set_trip_status',
      params: {'p_ride': rideId, 'p_status': stage.db},
    );
    if (r is Map && r['changed'] == false && r['message'] != null) {
      return r['message'].toString();
    }
    return null;
  }


  /// Accepted passengers of a ride (driver sees payment details too).
  Future<List<Map<String, dynamic>>> passengers(String rideId) async {
    final r = await _db.rpc('trip_passengers', params: {'p_ride': rideId});
    if (r is! List) return [];
    return r.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>?> driverProfile(String driverId) async {
    try {
      final r = await _db.rpc(
        'get_driver_public_profile',
        params: {'p_driver_id': driverId},
      );
      return r is Map ? nxTidyCar(Map<String, dynamic>.from(r)) : null;
    } catch (e) {
      debugPrint('Driver profile: $e');
      return null;
    }
  }

  /// One of my bookings, in the same shape as My bookings uses
  /// (ride_details, driver_id, driver_name, vehicle, driver_rating).
  Future<Map<String, dynamic>?> myBooking(String bookingId) async {
    final all = await BookingService().getMyBookings();
    for (final b in all) {
      if (b['id']?.toString() == bookingId) return b;
    }
    return null;
  }

  /// Google Routes from the driver's live position (server reads it) to the
  /// pickup or destination. Falls back to straight line ÷ 30 km/h.
  Future<TripEta?> eta({
    required String rideId,
    required bool toPickup,
    required double fromLat,
    required double fromLng,
    double? toLat,
    double? toLng,
  }) async {
    try {
      final res = await _db.functions.invoke(
        'google-proxy',
        body: {
          'action': 'eta',
          'ride_id': rideId,
          'to': toPickup ? 'pickup' : 'destination',
        },
      );
      final d = res.data;
      if (d is Map && d['distance_m'] != null) {
        return TripEta(
          metres: (d['distance_m'] as num).toDouble(),
          seconds: (d['duration_s'] as num?)?.toInt() ?? 0,
          google: true,
        );
      }
    } catch (e) {
      debugPrint('Trip ETA (Routes) failed, using estimate: $e');
    }
    if (toLat == null || toLng == null) return null;
    final m = metresBetween(fromLat, fromLng, toLat, toLng);
    return TripEta(metres: m, seconds: (m / (30000 / 3600)).round());
  }
}

/// Recalculate the ETA only every 90 s or after the car moved 300 m.
class EtaThrottle {
  DateTime? _at;
  double? _lat;
  double? _lng;
  Object? _target;

  bool due(double lat, double lng, Object target) {
    if (_at == null || _target != target) return true;
    if (DateTime.now().difference(_at!) >= const Duration(seconds: 90)) {
      return true;
    }
    return metresBetween(_lat!, _lng!, lat, lng) >= 300;
  }

  void mark(double lat, double lng, Object target) {
    _at = DateTime.now();
    _lat = lat;
    _lng = lng;
    _target = target;
  }
}

/// Map smoothing: drops points with accuracy > 50 m and jumps that would
/// need more than 150 km/h.
class LocationFilter {
  double? _lat;
  double? _lng;
  DateTime? _at;

  /// True if [row] (ride_locations) should move the car marker.
  bool accept(Map<String, dynamic> row) {
    final lat = (row['lat'] as num?)?.toDouble();
    final lng = (row['lng'] as num?)?.toDouble();
    if (lat == null || lng == null) return false;
    final acc = (row['accuracy_m'] as num?)?.toDouble();
    if (acc != null && acc > 50) return false;
    final at =
        DateTime.tryParse(row['updated_at']?.toString() ?? '') ?? DateTime.now();
    if (_lat != null && _at != null) {
      final secs = at.difference(_at!).inMilliseconds / 1000;
      final m = metresBetween(_lat!, _lng!, lat, lng);
      if (secs <= 0 && m > 5) return false; // older or same time, moved
      if (secs > 0 && m / secs > 150 / 3.6) return false; // > 150 km/h
    }
    _lat = lat;
    _lng = lng;
    _at = at;
    return true;
  }
}

/// "8 s ago", "1 min ago"
String agoLabel(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inSeconds < 60) return '${math.max(1, d.inSeconds)} s ago';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  return '${d.inHours} h ago';
}

/// First name, capitalised.
String firstName(String? full, [String fallback = 'Driver']) {
  final f = (full ?? '').trim().split(RegExp(r'\s+')).first;
  if (f.isEmpty) return fallback;
  return f[0].toUpperCase() + f.substring(1);
}

/// Payment chip text + colours for a booking's payment_status.
/// Not Paid → Waiting → Paid (Not Received when the driver said so).
(String, bool, bool) paymentState(String? status) => switch (status) {
  'confirmed' => ('Paid', true, false),
  'rider_marked_paid' => ('Waiting', false, false),
  'disputed' => ('Not Received', false, true),
  'overdue' => ('Overdue', false, true),
  _ => ('Not Paid', false, false),
};

/// Short booking id shown to people: "NX-1A2B3C4D".
String bookingCode(String id) {
  final raw = id.replaceAll('-', '');
  return 'NX-${raw.substring(0, math.min(8, raw.length)).toUpperCase()}';
}
