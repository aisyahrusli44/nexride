import 'package:supabase_flutter/supabase_flutter.dart';

/// Finds rides around the time a student wants to leave (± a time window),
/// ranks them by how close they are to that time, and adds driver details.
class SmartMatchingService {
  SmartMatchingService({SupabaseClient? client})
    : _supabase = client ?? Supabase.instance.client;

  final SupabaseClient _supabase;

  /// Booking closes this many minutes before departure.
  static const int bookingCutoffMinutes = 10;

  Future<List<Map<String, dynamic>>> findMatchingRides({
    required String pickupLocationId,
    required String destinationLocationId,
    required DateTime preferredDeparture,
    int timeWindowMinutes = 30,
  }) async {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) {
      throw const AuthException('Please sign in to find rides.');
    }

    final pickupId = pickupLocationId.trim();
    final destinationId = destinationLocationId.trim();
    if (pickupId.isEmpty || destinationId.isEmpty) {
      throw ArgumentError('Please select a valid pickup and destination.');
    }
    if (pickupId == destinationId) {
      throw ArgumentError('Pickup and destination must be different.');
    }

    // Fetch the whole chosen day on this route. Rides within the time window
    // are marked as best matches; the rest show as "Other rides" that day.
    final dayStart = DateTime(
      preferredDeparture.year,
      preferredDeparture.month,
      preferredDeparture.day,
    ).toUtc();
    final windowEnd = dayStart.add(const Duration(days: 1));

    // Never show rides that have already left.
    final nowUtc = DateTime.now().toUtc();
    final from = dayStart.isAfter(nowUtc) ? dayStart : nowUtc;
    if (!from.isBefore(windowEnd)) return [];

    final response = await _supabase
        .from('rides')
        .select(
          'id, driver_id, vehicle_id, pickup_location, destination, '
          'departure_time, available_seats, fare, notes, status, '
          'pickup_location_id, destination_location_id, '
          'women_only, wait_minutes, distance_km',
        )
        .eq('status', 'available')
        .eq('pickup_location_id', pickupId)
        .eq('destination_location_id', destinationId)
        .gt('available_seats', 0)
        .neq('driver_id', userId)
        .gte('departure_time', from.toIso8601String())
        .lte('departure_time', windowEnd.toIso8601String())
        .order('departure_time', ascending: true);

    final rides = List<Map<String, dynamic>>.from(response).map((original) {
      final ride = Map<String, dynamic>.from(original);
      final departure = DateTime.tryParse(
        ride['departure_time']?.toString() ?? '',
      )?.toLocal();

      if (departure != null) {
        // Positive = later than wanted, negative = earlier.
        final diff = departure.difference(preferredDeparture).inMinutes;
        ride['minutes_from_wanted'] = diff;
        ride['in_window'] = diff.abs() <= timeWindowMinutes;
        ride['booking_closed'] =
            departure.difference(DateTime.now()).inMinutes <
            bookingCutoffMinutes;
        ride['match_score'] =
            (100 -
                    diff.abs() *
                        100 /
                        (timeWindowMinutes == 0 ? 1 : timeWindowMinutes))
                .clamp(0, 100)
                .round();
      }
      return ride;
    }).toList();

    // Closest to the wanted time first; closed rides at the bottom.
    rides.sort((a, b) {
      final closedA = a['booking_closed'] == true ? 1 : 0;
      final closedB = b['booking_closed'] == true ? 1 : 0;
      if (closedA != closedB) return closedA.compareTo(closedB);
      final da = ((a['minutes_from_wanted'] as num?) ?? 9999).abs();
      final db = ((b['minutes_from_wanted'] as num?) ?? 9999).abs();
      return da.compareTo(db);
    });

    return enrichRides(rides);
  }

  /// Adds driver name, gender, rating and car details to each ride.
  /// Safe to call on rides that come from other screens too.
  Future<List<Map<String, dynamic>>> enrichRides(
    List<Map<String, dynamic>> rides,
  ) async {
    if (rides.isEmpty) return rides;

    final driverIds = rides
        .map((r) => r['driver_id']?.toString())
        .whereType<String>()
        .toSet()
        .toList();
    final vehicleIds = rides
        .map((r) => r['vehicle_id']?.toString())
        .whereType<String>()
        .toSet()
        .toList();

    final profiles = <String, Map<String, dynamic>>{};
    final ratings = <String, Map<String, dynamic>>{};
    final vehicles = <String, Map<String, dynamic>>{};

    if (driverIds.isNotEmpty) {
      try {
        final rows = await _supabase
            .from('profiles')
            .select('id, full_name, gender, is_verified_driver')
            .inFilter('id', driverIds);
        for (final row in rows) {
          profiles[row['id'].toString()] = Map<String, dynamic>.from(row);
        }
      } on PostgrestException {
        // Optional.
      }
      try {
        final rows = await _supabase
            .from('rating_summary')
            .select('user_id, avg_stars, rating_count')
            .inFilter('user_id', driverIds);
        for (final row in rows) {
          ratings[row['user_id'].toString()] = Map<String, dynamic>.from(row);
        }
      } on PostgrestException {
        // Optional.
      }
    }

    if (vehicleIds.isNotEmpty) {
      try {
        final rows = await _supabase
            .from('vehicles')
            .select(
              'id, vehicle_model, registration_number, color, seat_capacity',
            )
            .inFilter('id', vehicleIds);
        for (final row in rows) {
          vehicles[row['id'].toString()] = Map<String, dynamic>.from(row);
        }
      } on PostgrestException {
        // Optional.
      }
    }

    return rides.map((original) {
      final ride = Map<String, dynamic>.from(original);
      final driverId = ride['driver_id']?.toString();
      final profile = profiles[driverId];
      final rating = ratings[driverId];
      ride['driver_name'] = profile?['full_name']?.toString() ?? 'Driver';
      ride['driver_gender'] = profile?['gender'];
      ride['driver_verified'] = profile?['is_verified_driver'] == true;
      ride['driver_avg'] = rating?['avg_stars'];
      ride['driver_rating_count'] =
          (rating?['rating_count'] as num?)?.toInt() ?? 0;
      ride['vehicle'] = vehicles[ride['vehicle_id']?.toString()];
      return ride;
    }).toList();
  }
}
