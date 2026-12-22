import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/utils/text_format.dart';

class BookingService {
  BookingService({SupabaseClient? client})
    : _supabase = client ?? Supabase.instance.client;

  final SupabaseClient _supabase;

  String _requireUserId() {
    final userId = _supabase.auth.currentUser?.id;

    if (userId == null) {
      throw const AuthException('Please sign in to manage your bookings.');
    }

    return userId;
  }

  Future<List<Map<String, dynamic>>> getMyBookings() async {
    final userId = _requireUserId();

    final response = await _supabase
        .from('bookings')
        .select() // all columns, incl. cancel_reason once it exists
        .eq('passenger_id', userId)
        .order('created_at', ascending: false);

    final bookings = List<Map<String, dynamic>>.from(response);

    if (bookings.isEmpty) return [];

    final rideIds = bookings
        .map((booking) => booking['ride_id']?.toString())
        .whereType<String>()
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();

    if (rideIds.isEmpty) return bookings;

    final ridesResponse = await _supabase
        .from('rides')
        .select() // all columns, incl. cancel_reason once it exists
        .inFilter('id', rideIds);

    final rides = List<Map<String, dynamic>>.from(ridesResponse);

    final ridesById = <String, Map<String, dynamic>>{
      for (final ride in rides) ride['id'].toString(): ride,
    };

    // A ride the passenger cannot read directly (e.g. it became full after
    // the driver accepted) is loaded through track_info for this booking.
    final fromTrackInfo = <String, Map<String, dynamic>>{};
    for (final booking in bookings) {
      final rideId = booking['ride_id']?.toString();
      final status = booking['status']?.toString();
      if (rideId == null ||
          ridesById.containsKey(rideId) ||
          (status != 'accepted' && status != 'pending')) {
        continue;
      }
      try {
        final r = await _supabase.rpc(
          'track_info',
          params: {'p_booking_id': booking['id']},
        );
        if (r is! Map || r.isEmpty) continue;
        final t = Map<String, dynamic>.from(r);
        fromTrackInfo[rideId] = t;
        ridesById[rideId] = {
          'id': rideId,
          'pickup_location': t['pickup'],
          'destination': t['destination'],
          'departure_time': t['departure_time'],
          'fare': t['fare'],
          'wait_minutes': t['wait_minutes'],
          'started_at': t['started_at'],
          'completed_at': t['completed_at'],
        };
      } catch (_) {
        // Keep the booking even if the ride cannot load.
      }
    }

    final driverIds = rides
        .map((ride) => ride['driver_id']?.toString())
        .whereType<String>()
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();

    final driverNames = <String, String>{};

    if (driverIds.isNotEmpty) {
      try {
        final profilesResponse = await _supabase
            .from('profiles')
            .select('id, full_name')
            .inFilter('id', driverIds);

        for (final profile in profilesResponse) {
          final id = profile['id']?.toString();
          final name = profile['full_name']?.toString().trim();

          if (id != null && name != null && name.isNotEmpty) {
            driverNames[id] = name;
          }
        }
      } on PostgrestException {
        // Keep booking information available if profiles cannot load.
      }
    }

    // Driver ratings (average shows after 3 ratings).
    final driverRatings = <String, Map<String, dynamic>>{};
    if (driverIds.isNotEmpty) {
      try {
        final ratingRows = await _supabase
            .from('rating_summary')
            .select('user_id, avg_stars, rating_count')
            .inFilter('user_id', driverIds);
        for (final row in ratingRows) {
          driverRatings[row['user_id'].toString()] = Map<String, dynamic>.from(
            row,
          );
        }
      } on PostgrestException {
        // Ratings are optional on this screen.
      }
    }

    // Car details (model, colour, plate) so passengers get into the right car.
    final vehicleIds = rides
        .map((ride) => ride['vehicle_id']?.toString())
        .whereType<String>()
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();
    final vehicles = <String, Map<String, dynamic>>{};
    if (vehicleIds.isNotEmpty) {
      try {
        final vehicleRows = await _supabase
            .from('vehicles')
            .select('id, vehicle_model, registration_number, color')
            .inFilter('id', vehicleIds);
        for (final row in vehicleRows) {
          vehicles[row['id'].toString()] = nxTidyCar(Map<String, dynamic>.from(row));
        }
      } on PostgrestException {
        // Vehicle details are optional on this screen.
      }
    }

    return bookings.map((booking) {
      final item = Map<String, dynamic>.from(booking);
      final rideId = item['ride_id']?.toString();
      final ride = ridesById[rideId];

      item['ride_details'] = ride;

      final driverId = ride?['driver_id']?.toString();
      item['driver_id'] = driverId;
      item['driver_name'] = driverNames[driverId] ?? 'Driver name unavailable';
      item['driver_rating'] = driverRatings[driverId];
      item['vehicle'] = vehicles[ride?['vehicle_id']?.toString()];
      final t = fromTrackInfo[rideId];
      if (t != null) {
        item['driver_name'] = t['driver_name']?.toString() ?? 'Driver';
        item['driver_rating'] = {
          'avg_stars': t['avg_stars'],
          'rating_count': t['rating_count'],
        };
        item['vehicle'] = nxTidyCar({
          'vehicle_model': t['vehicle_model'],
          'registration_number': t['plate'],
          'color': t['vehicle_color'],
        });
      }

      return item;
    }).toList();
  }

  Future<void> cancelPendingBooking(String bookingId) async {
    final userId = _requireUserId();

    if (bookingId.trim().isEmpty) {
      throw ArgumentError('A valid booking ID is required.');
    }

    final response = await _supabase
        .from('bookings')
        .update({
          'status': 'cancelled',
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', bookingId)
        .eq('passenger_id', userId)
        .eq('status', 'pending')
        .select('id');

    if (response.isEmpty) {
      throw Exception(
        'This booking could not be cancelled. It may already '
        'have been processed or you may not have permission.',
      );
    }

    // The database trigger handles notifying the driver.
  }

  Future<void> cancelAcceptedBooking(String bookingId) async {
    _requireUserId();

    if (bookingId.trim().isEmpty) {
      throw ArgumentError('A valid booking ID is required.');
    }

    await _supabase.rpc(
      'cancel_accepted_ride_booking',
      params: {'p_booking_id': bookingId.trim()},
    );
  }
}
