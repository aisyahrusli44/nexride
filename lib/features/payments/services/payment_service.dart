import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

/// Payments are made directly to the driver (DuitNow QR or cash).
/// NexRide only records who marked what — it never holds money.
class PaymentService {
  PaymentService({SupabaseClient? client})
    : _supabase = client ?? Supabase.instance.client;

  final SupabaseClient _supabase;

  String get _me {
    final id = _supabase.auth.currentUser?.id;
    if (id == null) throw const AuthException('Please sign in again.');
    return id;
  }

  // ------------------------------------------------------------- driver side

  /// My own payment methods (QR path + accepts cash). Null if never set.
  Future<Map<String, dynamic>?> getMyMethods() async {
    final row = await _supabase
        .from('driver_payment_methods')
        .select('duitnow_qr_path, accepts_cash')
        .eq('driver_id', _me)
        .maybeSingle();
    return row == null ? null : Map<String, dynamic>.from(row);
  }

  /// Upload / replace my DuitNow QR image. Returns the storage path.
  Future<String> uploadMyQr(Uint8List bytes, {String extension = 'jpg'}) async {
    final path = '$_me/duitnow_qr.$extension';
    await _supabase.storage
        .from('payment-qr')
        .uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(
            upsert: true,
            contentType: 'image/$extension',
          ),
        );
    await _supabase.from('driver_payment_methods').upsert({
      'driver_id': _me,
      'duitnow_qr_path': path,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });
    return path;
  }

  Future<void> removeMyQr() async {
    await _supabase.from('driver_payment_methods').upsert({
      'driver_id': _me,
      'duitnow_qr_path': null,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  Future<void> setAcceptsCash(bool value) async {
    await _supabase.from('driver_payment_methods').upsert({
      'driver_id': _me,
      'accepts_cash': value,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  /// Riders with an accepted booking on a ride, with their payment status.
  Future<List<Map<String, dynamic>>> getRidePayments(String rideId) async {
    final rows = await _supabase
        .from('bookings')
        .select(
          'id, passenger_id, payment_status, payment_method, payment_proof_path, paid_marked_at',
        )
        .eq('ride_id', rideId)
        .eq('status', 'accepted')
        .order('created_at');
    final list = List<Map<String, dynamic>>.from(rows);
    final ids = list.map((b) => b['passenger_id'].toString()).toSet().toList();
    if (ids.isEmpty) return list;

    final names = <String, String>{};
    final genders = <String, String?>{};
    try {
      final profiles = await _supabase
          .from('profiles')
          .select('id, full_name, gender')
          .inFilter('id', ids);
      for (final p in profiles) {
        names[p['id'].toString()] = p['full_name']?.toString() ?? 'Passenger';
        genders[p['id'].toString()] = p['gender']?.toString();
      }
    } catch (_) {}

    return list.map((b) {
      final item = Map<String, dynamic>.from(b);
      item['rider_name'] = names[b['passenger_id'].toString()] ?? 'Passenger';
      item['rider_gender'] = genders[b['passenger_id'].toString()];
      return item;
    }).toList();
  }

  Future<void> confirmPayment(
    String bookingId, {
    required bool received,
  }) async {
    await _supabase.rpc(
      'confirm_booking_payment',
      params: {'p_booking_id': bookingId, 'p_received': received},
    );
  }

  // -------------------------------------------------------------- rider side

  /// The driver's payment methods + a temporary link to their QR image.
  Future<Map<String, dynamic>> getDriverMethods(String driverId) async {
    Map<String, dynamic>? row;
    try {
      final r = await _supabase
          .from('driver_payment_methods')
          .select('duitnow_qr_path, accepts_cash')
          .eq('driver_id', driverId)
          .maybeSingle();
      if (r != null) row = Map<String, dynamic>.from(r);
    } catch (_) {}

    String? qrUrl;
    final path = row?['duitnow_qr_path']?.toString();
    if (path != null && path.isNotEmpty) {
      try {
        qrUrl = await _supabase.storage
            .from('payment-qr')
            .createSignedUrl(path, 60 * 30);
      } catch (_) {}
    }
    return {
      'qr_url': qrUrl,
      // Cash is allowed unless the driver switched it off.
      'accepts_cash': row == null ? true : row['accepts_cash'] != false,
    };
  }

  /// Rider taps "I've paid". Screenshot is optional.
  Future<void> markPaid({
    required String bookingId,
    required String method, // 'duitnow_qr' or 'cash'
    Uint8List? screenshot,
  }) async {
    String? proofPath;
    if (screenshot != null) {
      proofPath = '$_me/$bookingId.jpg';
      await _supabase.storage
          .from('payment-proofs')
          .uploadBinary(
            proofPath,
            screenshot,
            fileOptions: const FileOptions(
              upsert: true,
              contentType: 'image/jpeg',
            ),
          );
    }
    await _supabase.rpc(
      'mark_booking_paid',
      params: {
        'p_booking_id': bookingId,
        'p_method': method,
        'p_proof_path': proofPath,
      },
    );
  }

  /// Temporary link to a rider's payment screenshot (driver or admin only).
  Future<String?> proofUrl(String? path) async {
    if (path == null || path.isEmpty) return null;
    try {
      return await _supabase.storage
          .from('payment-proofs')
          .createSignedUrl(path, 60 * 30);
    } catch (_) {
      return null;
    }
  }

  // ----------------------------------------------------------------- reports

  Future<void> reportIssue({
    required String category, // payment | safety | behaviour | other
    String? reportedUserId,
    String? rideId,
    String? bookingId,
    String? details,
  }) async {
    await _supabase.from('reports').insert({
      'reporter_id': _me,
      'reported_user_id': reportedUserId,
      'ride_id': rideId,
      'booking_id': bookingId,
      'category': category,
      if (details != null && details.trim().isNotEmpty)
        'details': details.trim(),
    });
  }
}
