import 'package:supabase_flutter/supabase_flutter.dart';

/// One pickup place in one 2-hour slot today.
class DemandSlot {
  DemandSlot.fromRow(Map<String, dynamic> r)
    : locationId = r['location_id']?.toString() ?? '',
      place = r['place']?.toString() ?? 'Pickup place',
      locationCode = r['location_code']?.toString(),
      campus = r['campus']?.toString() ?? '',
      slot = (r['slot'] as num?)?.toInt() ?? 0,
      waiting = (r['waiting'] as num?)?.toInt() ?? 0,
      seats = (r['seats'] as num?)?.toInt() ?? 0;

  DemandSlot.combined(this.slot, this.waiting, this.seats)
    : locationId = '',
      place = '',
      locationCode = null,
      campus = '';

  final String locationId;
  final String place;
  final String? locationCode;
  final String campus;
  final int slot; // start hour: 7 = 7–9 AM
  final int waiting; // students who need a seat
  final int seats; // empty seats offered

  /// students waiting ÷ seats offered
  double get ratio => seats == 0 ? (waiting > 0 ? 99 : 0) : waiting / seats;

  /// 3 high · 2 moderate · 1 low · 0 nothing
  int get level {
    if (waiting == 0 && seats == 0) return 0;
    if (waiting > 0 && ratio >= 1) return 3;
    if (ratio >= 0.5) return 2;
    return 1;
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
    final rows = await _supabase.rpc('demand_today');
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

  /// All places added together, per chart slot.
  static List<DemandSlot> combine(List<DemandSlot> all) => [
    for (final s in chartSlots)
      DemandSlot.combined(
        s,
        all.where((d) => d.slot == s).fold(0, (a, d) => a + d.waiting),
        all.where((d) => d.slot == s).fold(0, (a, d) => a + d.seats),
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
