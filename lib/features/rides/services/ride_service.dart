import 'package:supabase_flutter/supabase_flutter.dart';

import 'campus_location_service.dart';

class RideService {
  RideService({SupabaseClient? client, CampusLocationService? locationService})
    : _supabase = client ?? Supabase.instance.client,
      _locationService = locationService ?? CampusLocationService();

  final SupabaseClient _supabase;
  final CampusLocationService _locationService;

  String _requireUserId() {
    final user = _supabase.auth.currentUser;

    if (user == null) {
      throw Exception('Please log in to continue.');
    }

    return user.id;
  }

  String _normaliseLocation(String location) {
    final value = location.trim();

    if (value.isEmpty) {
      throw ArgumentError('Please select a valid location.');
    }

    return value;
  }

  // Resolve a campus location directly using its Supabase ID.
  Future<Map<String, dynamic>> _resolveLocationById(String locationId) async {
    final id = locationId.trim();

    if (id.isEmpty) {
      throw ArgumentError('Please select a valid campus location.');
    }

    final locations = await _locationService.getAllCampusLocations();

    final matches = locations.where(
      (location) => location['id']?.toString() == id,
    );

    if (matches.isEmpty) {
      throw ArgumentError('Selected campus location could not be found.');
    }

    return matches.first;
  }

  // "Blok 1 · KSAS" for campus places, just the name for town places.
  String _label(String name, String campus) =>
      campus == 'OTHER' ? name : '$name · $campus';

  // GET ALL RIDES CREATED BY THE CURRENT DRIVER.
  Future<List<Map<String, dynamic>>> getMyRides() async {
    final userId = _requireUserId();

    final response = await _supabase
        .from('rides')
        .select()
        .eq('driver_id', userId)
        .order('departure_time', ascending: true);

    return List<Map<String, dynamic>>.from(response);
  }

  // GET ONE RIDE.
  Future<Map<String, dynamic>?> getRideById(String rideId) async {
    _requireUserId();

    if (rideId.trim().isEmpty) {
      throw ArgumentError('A valid ride ID is required.');
    }

    final response = await _supabase
        .from('rides')
        .select()
        .eq('id', rideId.trim())
        .maybeSingle();

    if (response == null) return null;

    return Map<String, dynamic>.from(response);
  }

  // CREATE A RIDE.
  Future<Map<String, dynamic>> createRide({
    required String pickupLocationId,
    required String destinationLocationId,
    required DateTime departureTime,
    required int availableSeats,
    required double fare,
    required String vehicleId,
    String? notes,
    double? distanceKm,
  }) async {
    final userId = _requireUserId();

    final pickupRecord = await _resolveLocationById(pickupLocationId);
    final destinationRecord = await _resolveLocationById(destinationLocationId);

    final pickupId = pickupRecord['id'].toString();
    final destinationId = destinationRecord['id'].toString();

    final pickup = pickupRecord['location_name'].toString();
    final dropoff = destinationRecord['location_name'].toString();

    final pickupCampusCode = pickupRecord['campus']
        .toString()
        .trim()
        .toUpperCase();
    final destinationCampusCode = destinationRecord['campus']
        .toString()
        .trim()
        .toUpperCase();

    if (pickupId == destinationId) {
      throw ArgumentError(
        'Pickup and destination must be different locations.',
      );
    }

    _validateRide(
      pickupLocation: pickup,
      destination: dropoff,
      departureTime: departureTime,
      availableSeats: availableSeats,
      fare: fare,
      notes: notes,
    );

    if (vehicleId.trim().isEmpty) {
      throw ArgumentError('Please select a registered vehicle.');
    }

    final data = <String, dynamic>{
      'driver_id': userId,
      'vehicle_id': vehicleId.trim(),
      'pickup_location': _label(pickup, pickupCampusCode),
      'destination': _label(dropoff, destinationCampusCode),
      'pickup_location_id': pickupId,
      'destination_location_id': destinationId,
      'departure_time': departureTime.toUtc().toIso8601String(),
      'available_seats': availableSeats,
      'fare': fare, // the server sets the real fixed fare from distance_km
      'distance_km': ?distanceKm,
      'notes': _normaliseNotes(notes),
      'status': 'available',
    };

    final response = await _supabase
        .from('rides')
        .insert(data)
        .select()
        .single();

    return Map<String, dynamic>.from(response);
  }

  // UPDATE AN EXISTING RIDE.
  Future<Map<String, dynamic>> updateRide({
    required String rideId,
    required String pickupLocationId,
    required String destinationLocationId,
    required DateTime departureTime,
    required int availableSeats,
    required double fare,
    String? notes,
  }) async {
    final userId = _requireUserId();

    if (rideId.trim().isEmpty) {
      throw ArgumentError('A valid ride ID is required.');
    }

    final pickupRecord = await _resolveLocationById(pickupLocationId);
    final destinationRecord = await _resolveLocationById(destinationLocationId);

    final pickupId = pickupRecord['id'].toString();
    final destinationId = destinationRecord['id'].toString();

    final pickup = pickupRecord['location_name'].toString();
    final dropoff = destinationRecord['location_name'].toString();

    final pickupCampusCode = pickupRecord['campus']
        .toString()
        .trim()
        .toUpperCase();
    final destinationCampusCode = destinationRecord['campus']
        .toString()
        .trim()
        .toUpperCase();

    if (pickupId == destinationId) {
      throw ArgumentError(
        'Pickup and destination must be different locations.',
      );
    }

    _validateRide(
      pickupLocation: pickup,
      destination: dropoff,
      departureTime: departureTime,
      // A full ride (0 free seats) can still be edited; seats are checked by set_ride_seats.
      availableSeats: availableSeats < 1 ? 1 : availableSeats,
      fare: fare,
      notes: notes,
    );

    final response = await _supabase
        .from('rides')
        .update({
          'pickup_location': _label(pickup, pickupCampusCode),
          'destination': _label(dropoff, destinationCampusCode),
          'pickup_location_id': pickupId,
          'destination_location_id': destinationId,
          'departure_time': departureTime.toUtc().toIso8601String(),
          'available_seats': availableSeats,
          'fare': fare,
          'notes': _normaliseNotes(notes),
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', rideId.trim())
        .eq('driver_id', userId)
        .inFilter('status', ['available', 'full'])
        .select()
        .maybeSingle();

    if (response == null) {
      throw Exception(
        'Ride was not updated. It may no longer be available '
        'or you may not have permission to edit it.',
      );
    }

    return Map<String, dynamic>.from(response);
  }

  // CANCEL A DRIVER'S RIDE.
  // Requires the cancel_driver_ride(p_ride_id) RPC in Supabase.
  Future<void> cancelRide(String rideId) async {
    _requireUserId();

    if (rideId.trim().isEmpty) {
      throw ArgumentError('A valid ride ID is required.');
    }

    await _supabase.rpc(
      'cancel_driver_ride',
      params: {'p_ride_id': rideId.trim()},
    );
  }

  // SEARCH AVAILABLE RIDES.
  Future<List<Map<String, dynamic>>> searchAvailableRides({
    required String pickupLocation,
    required String destination,
    DateTime? departingAfter,
  }) async {
    final userId = _requireUserId();

    final pickup = _normaliseLocation(pickupLocation);
    final dropoff = _normaliseLocation(destination);

    if (pickup == dropoff) {
      throw ArgumentError('Pickup and destination must be different.');
    }

    final now = DateTime.now();

    final earliestDeparture =
        departingAfter != null && departingAfter.isAfter(now)
        ? departingAfter
        : now;

    final response = await _supabase
        .from('rides')
        .select()
        .eq('pickup_location', pickup)
        .eq('destination', dropoff)
        .eq('status', 'available')
        .gt('available_seats', 0)
        .gt('departure_time', earliestDeparture.toUtc().toIso8601String())
        .neq('driver_id', userId)
        .order('departure_time', ascending: true);

    return List<Map<String, dynamic>>.from(response);
  }

  // VALIDATION.
  void _validateRide({
    required String pickupLocation,
    required String destination,
    required DateTime departureTime,
    required int availableSeats,
    required double fare,
    required String? notes,
  }) {
    if (pickupLocation.trim().isEmpty) {
      throw ArgumentError('Pickup location is required.');
    }

    if (destination.trim().isEmpty) {
      throw ArgumentError('Destination is required.');
    }

    if (pickupLocation.trim() == destination.trim()) {
      throw ArgumentError('Pickup and destination must be different.');
    }

    if (!departureTime.isAfter(DateTime.now())) {
      throw ArgumentError('Departure time must be in the future.');
    }

    if (availableSeats < 1) {
      throw ArgumentError('At least one available seat is required.');
    }

    if (!fare.isFinite || fare < 0) {
      throw ArgumentError('Fare must be a valid non-negative amount.');
    }

    if ((notes?.trim().length ?? 0) > 200) {
      throw ArgumentError('Notes must not exceed 200 characters.');
    }
  }

  String? _normaliseNotes(String? notes) {
    final value = notes?.trim();

    if (value == null || value.isEmpty) {
      return null;
    }

    return value;
  }
}
