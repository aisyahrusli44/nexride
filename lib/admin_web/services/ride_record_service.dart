import 'package:supabase_flutter/supabase_flutter.dart';

/// One person in a ride record.
class RecordPerson {
  RecordPerson.fromMap(Map<String, dynamic> m)
    : id = m['id']?.toString() ?? '',
      name = (m['full_name']?.toString().trim().isNotEmpty ?? false)
          ? m['full_name'].toString().trim()
          : 'Student',
      phone = m['phone']?.toString().trim() ?? '',
      email = m['email']?.toString().trim() ?? '';

  final String id;
  final String name;
  final String phone;
  final String email;

  /// d20231012345@siswa.upsi.edu.my -> D20231012345 ('' if no email).
  String get matric =>
      email.contains('@') ? email.split('@').first.toUpperCase() : '';
}

/// Read-only safety record of one ride: who rode with whom.
class RideRecord {
  RideRecord({
    required this.id,
    required this.pickup,
    required this.destination,
    required this.departure,
    required this.startedAt,
    required this.completedAt,
    required this.driver,
    required this.vehicle,
    required this.riders,
    required this.complete,
  });

  final String id;
  final String pickup;
  final String destination;
  final DateTime? departure;
  final DateTime? startedAt;
  final DateTime? completedAt;

  /// Completed / In progress / Not started.
  String get status => completedAt != null
      ? 'Completed'
      : startedAt != null
      ? 'In progress'
      : 'Not started';
  final RecordPerson? driver;
  final ({String model, String colour, String plate})? vehicle;
  final List<RecordPerson> riders;

  /// False when loaded without admin_ride_record.sql (no matric numbers).
  final bool complete;
}

class RideRecordService {
  SupabaseClient get _db => Supabase.instance.client;

  static DateTime? _t(dynamic v) =>
      DateTime.tryParse(v?.toString() ?? '')?.toLocal();

  Future<RideRecord?> load(String rideId) async {
    try {
      final r = await _db.rpc(
        'admin_ride_record',
        params: {'p_ride_id': rideId},
      );
      if (r == null) return null;
      return _fromJson(Map<String, dynamic>.from(r as Map));
    } on PostgrestException catch (e) {
      // Function not installed yet: read the tables directly.
      if (e.code == 'PGRST202' || e.message.contains('admin_ride_record')) {
        return _direct(rideId);
      }
      rethrow;
    }
  }

  RideRecord _fromJson(Map<String, dynamic> m) {
    final v = m['vehicle'] is Map
        ? Map<String, dynamic>.from(m['vehicle'] as Map)
        : null;
    return RideRecord(
      id: m['id'].toString(),
      pickup: m['pickup']?.toString() ?? '-',
      destination: m['destination']?.toString() ?? '-',
      departure: _t(m['departure_time']),
      startedAt: _t(m['started_at']),
      completedAt: _t(m['completed_at']),
      driver: m['driver'] is Map
          ? RecordPerson.fromMap(Map<String, dynamic>.from(m['driver'] as Map))
          : null,
      vehicle: v == null
          ? null
          : (
              model: v['model']?.toString() ?? '',
              colour: v['colour']?.toString() ?? '',
              plate: v['plate']?.toString() ?? '',
            ),
      riders: [
        for (final x in (m['riders'] as List? ?? const []))
          RecordPerson.fromMap(Map<String, dynamic>.from(x as Map)),
      ],
      complete: true,
    );
  }

  /// Fallback using the normal tables (what RLS lets the admin read).
  Future<RideRecord?> _direct(String rideId) async {
    final ride = await _db
        .from('rides')
        .select(
          'id, driver_id, vehicle_id, pickup_location, destination, '
          'departure_time, started_at, completed_at',
        )
        .eq('id', rideId)
        .maybeSingle();
    if (ride == null) return null;

    final bookings = await _db
        .from('bookings')
        .select('passenger_id, status, created_at')
        .eq('ride_id', rideId)
        .inFilter('status', ['accepted', 'confirmed', 'completed'])
        .order('created_at');
    final riderIds = [
      for (final b in bookings as List) b['passenger_id'].toString(),
    ];
    final ids = {...riderIds, ?ride['driver_id']?.toString()}.toList();

    final people = <String, RecordPerson>{};
    if (ids.isNotEmpty) {
      try {
        final rows = await _db
            .from('profiles')
            .select('id, full_name, phone')
            .inFilter('id', ids);
        for (final p in rows as List) {
          final m = Map<String, dynamic>.from(p as Map);
          people[m['id'].toString()] = RecordPerson.fromMap(m);
        }
      } catch (_) {}
    }

    ({String model, String colour, String plate})? vehicle;
    if (ride['vehicle_id'] != null) {
      try {
        final v = await _db
            .from('vehicles')
            .select('vehicle_model, registration_number, color')
            .eq('id', ride['vehicle_id'])
            .maybeSingle();
        if (v != null) {
          vehicle = (
            model: v['vehicle_model']?.toString() ?? '',
            colour: v['color']?.toString() ?? '',
            plate: v['registration_number']?.toString() ?? '',
          );
        }
      } catch (_) {}
    }

    RecordPerson person(String id) =>
        people[id] ?? RecordPerson.fromMap({'id': id});

    return RideRecord(
      id: ride['id'].toString(),
      pickup: ride['pickup_location']?.toString() ?? '-',
      destination: ride['destination']?.toString() ?? '-',
      departure: _t(ride['departure_time']),
      startedAt: _t(ride['started_at']),
      completedAt: _t(ride['completed_at']),
      driver: ride['driver_id'] == null
          ? null
          : person(ride['driver_id'].toString()),
      vehicle: vehicle,
      riders: [for (final id in riderIds) person(id)],
      complete: false,
    );
  }
}
