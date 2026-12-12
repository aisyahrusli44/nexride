import 'package:supabase_flutter/supabase_flutter.dart';

/// One route (pickup → destination) in one 2-hour slot today.
/// Demand = how many OPEN ride requests there are. No seats, no division.
class DemandSlot {
  DemandSlot.fromRow(Map<String, dynamic> r)
    : locationId = r['location_id']?.toString() ?? '',
      place = r['place']?.toString() ?? 'Pickup place',
      locationCode = r['location_code']?.toString(),
      campus = r['campus']?.toString() ?? '',
      destinationId = r['destination_id']?.toString() ?? '',
      destination = r['destination']?.toString() ?? '',
      slot = (r['slot'] as num?)?.toInt() ?? 0,
      requests = (r['requests'] as num?)?.toInt() ?? 0;

  DemandSlot.combined(this.slot, this.requests)
    : locationId = '',
      place = '',
      locationCode = null,
      campus = '',
      destinationId = '',
      destination = '';

  final String locationId; // pickup
  final String place; // pickup name
  final String? locationCode;
  final String campus;
  final String destinationId;
  final String destination;
  final int slot; // start hour: 7 = 7–9 AM
  final int requests; // open ride requests today

  /// Same number, kept for older callers (busy places on the web admin).
  int get waiting => requests;

  /// "KSAS Library → KSAJS Main Gate"
  String get route => destination.isEmpty ? place : '$place → $destination';

  /// 3 high (6+) · 2 moderate (3–5) · 1 low (1–2) · 0 nothing
  int get level => levelFor(requests);

  static int levelFor(int n) {
    if (n >= 6) return 3;
    if (n >= 3) return 2;
    if (n >= 1) return 1;
    return 0;
  }

  /// Slot not over yet.
  bool get upcoming => DateTime.now().hour < slot + 2;

  bool get isNow {
    final h = DateTime.now().hour;
    return h >= slot && h < slot + 2;
  }

  String get areaLabel => campus == 'OTHER' ? 'Tanjong Malim' : campus;

  /// For opening Offer a ride with this pickup.
  Map<String, dynamic> get pickupMap => {
    'id': locationId,
    'location_name': place,
    'location_code': locationCode,
    'campus': campus,
  };
}

class DemandAlertService {
  DemandAlertService({SupabaseClient? client})
    : _supabase = client ?? Supabase.instance.client;

  final SupabaseClient _supabase;

  /// Chart slots shown in "Demand across today".
  static const chartSlots = [7, 9, 11, 13, 15, 17, 19];

  Future<List<DemandSlot>> today() async {
    if (_supabase.auth.currentUser == null) {
      throw const AuthException('Please sign in to view demand alerts.');
    }
    // demand_requests_today(): counts open ride requests only
    // (supabase/migrations/2026_12_12_c_reports_and_demand.sql).
    final rows = await _supabase.rpc('demand_requests_today');
    return (rows as List)
        .map((r) => DemandSlot.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  Future<bool> isVerifiedDriver() async {
    final id = _supabase.auth.currentUser?.id;
    if (id == null) return false;
    final p = await _supabase
        .from('profiles')
        .select('is_verified_driver')
        .eq('id', id)
        .maybeSingle();
    return p?['is_verified_driver'] == true;
  }

  /// All routes added together: request count per chart slot.
  static List<DemandSlot> combine(List<DemandSlot> all) => [
    for (final s in chartSlots)
      DemandSlot.combined(
        s,
        all.where((d) => d.slot == s).fold(0, (a, d) => a + d.requests),
      ),
  ];
}

String _h12(int h) {
  final x = h % 24;
  return '${x % 12 == 0 ? 12 : x % 12}';
}

/// 17 → "5–7 PM"
String slotLabel(int s) {
  final e = s + 2;
  final ampm = (e % 24) < 12 ? 'AM' : 'PM';
  return '${_h12(s)}–${_h12(e)} $ampm';
}

/// Short label for the chart: "7–9 AM", "9–11", "1–3 PM", "7–9 PM".
String slotChartLabel(int s) {
  switch (s) {
    case 7:
      return '7–9 AM';
    case 13:
      return '1–3 PM';
    case 19:
      return '7–9 PM';
    default:
      return '${_h12(s)}–${_h12(s + 2)}';
  }
}
