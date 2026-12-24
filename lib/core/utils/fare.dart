import 'package:supabase_flutter/supabase_flutter.dart';

/// Fare rules set by the Admin in "Fare & commission" (table app_settings).
/// The server (calc_fare) is the source of truth; this mirrors it for the UI.
class FareRules {
  const FareRules({
    this.perKm = 1.00,
    this.commissionRate = 10,
    this.minWallet = 1.00,
  });

  final double perKm;
  final double commissionRate; // percent, 0–20
  final double minWallet;

  static FareRules? _cache;
  static DateTime? _cachedAt;

  /// Current rules, cached for 5 minutes. Falls back to the defaults.
  static Future<FareRules> load({bool force = false}) async {
    if (!force &&
        _cache != null &&
        DateTime.now().difference(_cachedAt!) < const Duration(minutes: 5)) {
      return _cache!;
    }
    try {
      final r = await Supabase.instance.client
          .from('app_settings')
          .select('fare_per_km, commission_rate, min_wallet_balance')
          .maybeSingle();
      if (r != null) {
        _cache = FareRules(
          perKm: (r['fare_per_km'] as num?)?.toDouble() ?? 1.00,
          commissionRate: (r['commission_rate'] as num?)?.toDouble() ?? 10,
          minWallet: (r['min_wallet_balance'] as num?)?.toDouble() ?? 1.00,
        );
        _cachedAt = DateTime.now();
      }
    } catch (_) {}
    return _cache ?? const FareRules();
  }

  String get perKmLabel => 'RM ${perKm.toStringAsFixed(2)}';
  String get commissionLabel =>
      '${commissionRate == commissionRate.roundToDouble() ? commissionRate.toStringAsFixed(0) : commissionRate.toStringAsFixed(1)}%';
}

/// One fare calculation: KM rounded normally (5.4 → 5, 5.5 → 6), each share
/// rounded UP to the next RM 1. Same rules as public.calc_fare().
class Fare {
  const Fare._({
    required this.km,
    required this.kmRounded,
    required this.passengers,
    required this.tripFare,
    required this.eachPays,
    required this.driverCollects,
    required this.commission,
    required this.driverEarns,
  });

  final double km;
  final int kmRounded;
  final int passengers;
  final double tripFare;
  final double eachPays;
  final double driverCollects;
  final double commission;
  final double driverEarns;

  /// Exact share before rounding up (e.g. 1.67), for "1.67 → 2".
  double get exactShare => tripFare / passengers;

  factory Fare.of(
    double km,
    int passengers, [
    FareRules rules = const FareRules(),
  ]) {
    final k = km.isNaN ? 0 : km;
    final kmR = k.round() < 1 ? 1 : k.round();
    final n = passengers < 1 ? 1 : passengers;
    final tripCents = (kmR * rules.perKm * 100).round();
    // ceil(tripCents / n) to the next whole ringgit, in integer cents.
    final eachRm = (tripCents + n * 100 - 1) ~/ (n * 100);
    final collectCents = eachRm * 100 * n;
    final commCents = (collectCents * rules.commissionRate / 100).round();
    return Fare._(
      km: k.toDouble(),
      kmRounded: kmR,
      passengers: n,
      tripFare: tripCents / 100,
      eachPays: eachRm.toDouble(),
      driverCollects: collectCents / 100,
      commission: commCents / 100,
      driverEarns: (collectCents - commCents) / 100,
    );
  }
}

String rm(num v) => 'RM ${v.toStringAsFixed(2)}';

/// The share a booked passenger pays: the locked fare if the server set it,
/// else the ride's current share.
double bookingShare(Map<String, dynamic>? booking, Map<String, dynamic>? ride) {
  final locked = (booking?['fare_locked'] as num?)?.toDouble();
  if (locked != null && locked > 0) return locked;
  return (ride?['fare'] as num?)?.toDouble() ?? 0;
}
