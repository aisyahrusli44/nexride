import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/utils/text_format.dart';

/// A picked file (photo) kept in memory until the student submits.
class PickedDoc {
  const PickedDoc(this.bytes, this.name);

  final Uint8List bytes;
  final String name;

  String get extension {
    final n = name.toLowerCase();
    if (n.endsWith('.png')) return 'png';
    return 'jpg';
  }
}

/// Everything the student fills in across the 3 steps.
/// No licence number and no vehicle documents: licence photos are enough,
/// and the car photo is optional (keeps personal details private).
/// Who owns the car, as stored in driver_verifications.owner_relation.
const Map<String, String> kOwnerRelations = {
  'self': 'Me',
  'father': 'Father',
  'mother': 'Mother',
  'family': 'Other family',
};

/// Malaysian phone: 9 to 12 digits after removing spaces, dashes and "+".
bool nxValidPhone(String text) =>
    RegExp(r'^\d{9,12}$').hasMatch(text.replaceAll(RegExp(r'[\s\-+]'), ''));

class VerificationDraft {
  PickedDoc? licenceFront;
  PickedDoc? licenceBack;
  String licenceClass = 'D'; // D = manual, DA = auto
  DateTime? licenceExpiry;

  String plate = '';
  String model = '';
  String colour = '';
  int seats = 4;
  PickedDoc? carPhoto; // optional

  // Proof of ownership
  PickedDoc? vehicleDoc; // geran / MyJPJ screenshot (required)
  String ownerRelation = 'self'; // self | father | mother | family
  String ownerName = ''; // only when not self
  String ownerPhone = ''; // only when not self
  bool ownerAgrees = false; // declaration, only when not self

  bool get ownsCar => ownerRelation == 'self';
  String get ownerLabel => kOwnerRelations[ownerRelation] ?? 'Me';

  String note = '';

  String get classLabel => licenceClass == 'DA' ? 'DA · Auto' : 'D · Manual';
  int get licenceFiles =>
      (licenceFront != null ? 1 : 0) + (licenceBack != null ? 1 : 0);
}

class VerificationService {
  VerificationService({SupabaseClient? client})
    : _supabase = client ?? Supabase.instance.client;

  final SupabaseClient _supabase;

  String get _me {
    final id = _supabase.auth.currentUser?.id;
    if (id == null) throw const AuthException('Please sign in again.');
    return id;
  }

  /// My latest verification request (or null), with vehicle details.
  Future<Map<String, dynamic>?> latest() async {
    final rows = await _supabase
        .from('driver_verifications')
        .select(
          '*, vehicles(vehicle_model, registration_number, color, seat_capacity)',
        )
        .eq('user_id', _me)
        .order('created_at', ascending: false)
        .limit(1);
    if ((rows as List).isEmpty) return null;
    return Map<String, dynamic>.from(rows.first);
  }

  Future<bool> isVerifiedDriver() async {
    final p = await _supabase
        .from('profiles')
        .select('is_verified_driver')
        .eq('id', _me)
        .maybeSingle();
    return p?['is_verified_driver'] == true;
  }

  Future<String> _upload(String fileName, PickedDoc doc) async {
    final path =
        '$_me/${DateTime.now().millisecondsSinceEpoch}_$fileName.${doc.extension}';
    await _supabase.storage
        .from('verifications')
        .uploadBinary(
          path,
          doc.bytes,
          fileOptions: FileOptions(
            upsert: true,
            contentType: 'image/${doc.extension == 'png' ? 'png' : 'jpeg'}',
          ),
        );
    return path;
  }

  /// Uploads the photos, saves the vehicle, and creates a pending request.
  Future<void> submit(VerificationDraft d) async {
    if (d.licenceFront == null) {
      throw ArgumentError('Upload the front of your licence.');
    }
    if (d.licenceExpiry == null) {
      throw ArgumentError('Choose your licence expiry date.');
    }

    if (d.vehicleDoc == null) {
      throw ArgumentError('Upload your geran or MyJPJ screenshot.');
    }
    if (!d.ownsCar &&
        (d.ownerName.trim().length < 3 ||
            !nxValidPhone(d.ownerPhone) ||
            !d.ownerAgrees)) {
      throw ArgumentError("Complete the car owner's details.");
    }

    final front = await _upload('licence_front', d.licenceFront!);
    final vehicleDoc = await _upload('vehicle_doc', d.vehicleDoc!);
    final back = d.licenceBack == null
        ? null
        : await _upload('licence_back', d.licenceBack!);
    final carPhoto = d.carPhoto == null
        ? null
        : await _upload('car_photo', d.carPhoto!);

    // Reuse my vehicle with the same plate, or add a new one.
    final plate = nxPlate(d.plate);
    final model = nxTitleCase(d.model);
    final colour = nxTitleCase(d.colour);
    String vehicleId;
    // Compare plates in the same format, so "DDF6444" saved from My Vehicles
    // still matches "DDF 6444" typed here.
    final mine = await _supabase
        .from('vehicles')
        .select('id, registration_number')
        .eq('owner_id', _me);
    final existing = (mine as List).where(
      (v) => nxPlate(v['registration_number']?.toString() ?? '') == plate,
    );
    if (existing.isNotEmpty) {
      vehicleId = existing.first['id'].toString();
      await _supabase
          .from('vehicles')
          .update({
            'vehicle_model': model,
            'color': colour,
            'seat_capacity': d.seats,
          })
          .eq('id', vehicleId);
    } else {
      try {
        final v = await _supabase
            .from('vehicles')
            .insert({
              'owner_id': _me,
              'vehicle_model': model,
              'registration_number': plate,
              'color': colour,
              'seat_capacity': d.seats,
            })
            .select('id')
            .single();
        vehicleId = v['id'].toString();
      } on PostgrestException catch (e) {
        if (e.code == '23505') {
          // Unique plate: it belongs to another NexRide account.
          throw ArgumentError(
            'Plate $plate is already registered to another NexRide account. '
            'Check the plate number, or add a note and contact the admin if this is your car.',
          );
        }
        rethrow;
      }
    }

    final e = d.licenceExpiry!;
    await _supabase.from('driver_verifications').insert({
      'user_id': _me,
      'vehicle_id': vehicleId,
      'licence_class': d.licenceClass,
      'licence_expiry':
          '${e.year.toString().padLeft(4, '0')}-${e.month.toString().padLeft(2, '0')}-${e.day.toString().padLeft(2, '0')}',
      'licence_front_path': front,
      'licence_back_path': back,
      'vehicle_photo_path': carPhoto,
      'vehicle_doc_path': vehicleDoc,
      'owner_relation': d.ownerRelation,
      'owner_name': d.ownsCar
          ? null
          : d.ownerName.trim().replaceAll(RegExp(r'\s+'), ' '),
      'owner_phone': d.ownsCar ? null : d.ownerPhone.trim(),
      'driver_note': d.note.trim().isEmpty ? null : nxSentence(d.note),
      'status': 'pending',
    });
  }
}
