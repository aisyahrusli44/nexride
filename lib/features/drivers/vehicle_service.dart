import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/utils/text_format.dart';

class VehicleService {
  VehicleService({SupabaseClient? client})
    : _supabase = client ?? Supabase.instance.client;

  final SupabaseClient _supabase;

  /// Get the currently authenticated driver's ID.
  String _requireUserId() {
    final userId = _supabase.auth.currentUser?.id;

    if (userId == null) {
      throw const AuthException('Please sign in before managing vehicles.');
    }

    return userId;
  }

  /// Retrieve vehicles belonging to the current driver.
  Future<List<Map<String, dynamic>>> getMyVehicles() async {
    final userId = _requireUserId();

    final response = await _supabase
        .from('vehicles')
        .select(
          'id, owner_id, vehicle_model, registration_number, '
          'color, seat_capacity, created_at, updated_at',
        )
        .eq('owner_id', userId)
        .order('created_at', ascending: false);

    return [
      for (final v in List<Map<String, dynamic>>.from(response)) nxTidyCar(v),
    ];
  }

  /// Add a vehicle for the authenticated driver.
  Future<Map<String, dynamic>> addVehicle({
    required String vehicleModel,
    required String registrationNumber,
    required String color,
    required int seatCapacity,
  }) async {
    final userId = _requireUserId();

    _validateVehicle(
      vehicleModel: vehicleModel,
      registrationNumber: registrationNumber,
      color: color,
      seatCapacity: seatCapacity,
    );

    final response = await _supabase
        .from('vehicles')
        .insert({
          'owner_id': userId,
          'vehicle_model': nxCar(vehicleModel),
          'registration_number': nxPlate(registrationNumber),
          'color': nxCar(color),
          'seat_capacity': seatCapacity,
        })
        .select(
          'id, owner_id, vehicle_model, color, seat_capacity, '
          'created_at, updated_at',
        )
        .single();

    return Map<String, dynamic>.from(response);
  }

  /// Update a vehicle owned by the authenticated driver.
  Future<Map<String, dynamic>> updateVehicle({
    required String vehicleId,
    required String vehicleModel,
    required String registrationNumber,
    required String color,
    required int seatCapacity,
  }) async {
    final userId = _requireUserId();

    _validateVehicle(
      vehicleModel: vehicleModel,
      registrationNumber: registrationNumber,
      color: color,
      seatCapacity: seatCapacity,
    );

    final response = await _supabase
        .from('vehicles')
        .update({
          'vehicle_model': nxCar(vehicleModel),
          'registration_number': nxPlate(registrationNumber),
          'color': nxCar(color),
          'seat_capacity': seatCapacity,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', vehicleId)
        .eq('owner_id', userId)
        .select(
          'id, owner_id, vehicle_model, color, seat_capacity, '
          'created_at, updated_at',
        )
        .maybeSingle();

    if (response == null) {
      throw Exception(
        'Vehicle not found or you do not have permission to update it.',
      );
    }

    return Map<String, dynamic>.from(response);
  }

  /// Delete a vehicle owned by the authenticated driver.
  Future<void> deleteVehicle(String vehicleId) async {
    final userId = _requireUserId();

    await _supabase
        .from('vehicles')
        .delete()
        .eq('id', vehicleId)
        .eq('owner_id', userId);
  }

  void _validateVehicle({
    required String vehicleModel,
    required String registrationNumber,
    required String color,
    required int seatCapacity,
  }) {
    if (vehicleModel.trim().isEmpty || vehicleModel.trim().length > 100) {
      throw ArgumentError('Vehicle model must contain 1–100 characters.');
    }

    if (registrationNumber.trim().isEmpty ||
        registrationNumber.trim().length > 20) {
      throw ArgumentError('Registration number must contain 1–20 characters.');
    }

    if (color.trim().isEmpty || color.trim().length > 50) {
      throw ArgumentError('Vehicle color must contain 1–50 characters.');
    }

    if (seatCapacity < 1 || seatCapacity > 8) {
      throw ArgumentError('Passenger capacity must be between 1 and 8.');
    }
  }
}
