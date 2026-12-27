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
    if (n.endsWith('.pdf')) return 'pdf';
    return 'jpg';
  }

  bool get isPdf => extension == 'pdf';

  String get contentType => switch (extension) {
    'pdf' => 'application/pdf',
    'png' => 'image/png',
    _ => 'image/jpeg',
  };
}

/// Everything the student fills in across the 3 steps.
/// No licence number and no vehicle documents: licence photos are enough,
/// and the car photo is optional (keeps personal details private).
/// Who owns the car, as stored in driver_verifications.vehicle_owner.
const Map<String, String> kVehicleOwners = {
  'self': 'Me',
  'parent': 'Parent',
  'sibling': 'Sibling',
  'other_family': 'Other family',
};

/// Admin label for the car owner: Self / Parent / Sibling / Other family.
/// Uses vehicle_owner, or the older owner_relation for older requests.
String vehicleOwnerAdminLabel(String? vehicleOwner, String? ownerRelation) =>
    switch (vehicleOwner ?? ownerRelation) {
      'self' || null => 'Self',
      'parent' || 'father' || 'mother' => 'Parent',
      'sibling' => 'Sibling',
      _ => 'Other family',
    };

/// Malaysian phone: 9 to 12 digits after removing spaces, dashes and "+".
bool nxValidPhone(String text) =>
    RegExp(r'^\d{9,12}$').hasMatch(text.replaceAll(RegExp(r'[\s\-+]'), ''));

class VerificationDraft {
  /// Clear face photo (required), already uploaded to Cloudinary.
  String? facePhotoUrl;

  PickedDoc? licenceFront;
  PickedDoc? licenceBack;
  String licenceClass = 'D'; // D = manual, DA = auto
  DateTime? licenceExpiry;
  DateTime? roadTaxExpiry;

  String plate = '';
  String model = '';
  String colour = '';
  int seats = 6; // seats are chosen per ride now; kept for the vehicles row
  PickedDoc? carPhoto; // optional

  // Who owns the car + the car's grant (no permission letter needed)
  PickedDoc? vehicleDoc; // vehicle grant (geran), photo or PDF (required)
  String? vehicleOwner; // self | parent | sibling | other_family (required)

  bool get ownsCar => vehicleOwner == 'self';
  String get ownerLabel => kVehicleOwners[vehicleOwner] ?? '-';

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
    final row = Map<String, dynamic>.from(rows.first);
    if (row['vehicles'] is Map) {
      row['vehicles'] = nxTidyCar(Map<String, dynamic>.from(row['vehicles'] as Map));
    }
    return row;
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
          fileOptions: FileOptions(upsert: true, contentType: doc.contentType),
        );
    return path;
  }

  /// Uploads the photos, saves the vehicle, and creates a pending request.
  Future<void> submit(VerificationDraft d) async {
    if (d.facePhotoUrl == null) {
      throw ArgumentError('Add a clear face photo.');
    }
    if (d.licenceFront == null) {
      throw ArgumentError('Upload the front of your licence.');
    }
    if (d.licenceExpiry == null) {
      throw ArgumentError('Choose your licence expiry date.');
    }

    if (d.vehicleOwner == null) {
      throw ArgumentError('Choose who owns this car.');
    }
    if (d.vehicleDoc == null) {
      throw ArgumentError("Upload the car's grant (geran).");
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
    final model = nxCar(d.model);
    final colour = nxCar(d.colour);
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
      if (d.roadTaxExpiry case final t?)
        'road_tax_expiry':
            '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}',
      'face_photo_url': d.facePhotoUrl,
      'licence_front_path': front,
      'licence_back_path': back,
      'vehicle_photo_path': carPhoto,
      'vehicle_doc_path': vehicleDoc,
      'vehicle_owner': d.vehicleOwner,
      // Older column, kept filled for older admin screens.
      'owner_relation': d.ownsCar ? 'self' : 'family',
      'driver_note': d.note.trim().isEmpty ? null : nxSentence(d.note),
      'status': 'pending',
    });

    // The face photo is also the profile photo.
    await _supabase
        .from('profiles')
        .update({'avatar_url': d.facePhotoUrl})
        .eq('id', _me);
  }

  /// Verified driver without a face photo yet (asked once per app open).
  Future<bool> needsFacePhoto() async {
    final p = await _supabase
        .from('profiles')
        .select('is_verified_driver, avatar_url')
        .eq('id', _me)
        .maybeSingle();
    if (p?['is_verified_driver'] != true) return false;
    try {
      final v = await _supabase
          .from('driver_verifications')
          .select('face_photo_url')
          .eq('user_id', _me)
          .eq('status', 'approved')
          .order('created_at', ascending: false)
          .limit(1);
      if (v.isEmpty) return false;
      final url = v.first['face_photo_url']?.toString() ?? '';
      return url.isEmpty;
    } on PostgrestException {
      return false; // face_photo_url column not added yet
    }
  }

  /// Saves the face photo of an existing verified driver: profile photo and
  /// their latest approved verification.
  Future<void> saveFacePhoto(String url) async {
    // Database function: only touches avatar_url and face_photo_url.
    await _supabase.rpc('set_my_face_photo', params: {'p_url': url});
  }
}
