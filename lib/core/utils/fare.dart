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

/// One fare calculation (Fare v2, win-win). Same rules as public.calc_fare():
///  * Trip Fare = KM rounded normally (5.4 → 5, 5.5 → 6) × Fare per KM.
///  * Each Pays = min(Own Trip Fare, (Own Trip Fare + Fare per KM × (n − 1)) ÷ n
///    rounded UP to the next RM 0.50). Sharing is always cheaper than riding
///    alone, and the Driver earns a little more for every extra Passenger.
///  * No Surge Pricing: nothing depends on time, rain or demand.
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
    required this.perKm,
  });

  final double km;
  final int kmRounded;
  final int passengers;
  final double tripFare;
  final double eachPays;
  final double driverCollects;
  final double commission;
  final double driverEarns;
  final double perKm;

  /// Exact share before rounding up, e.g. (8 + 2) ÷ 3 = 3.33.
  double get exactShare =>
      passengers <= 1 ? tripFare : (tripFare + perKm * (passengers - 1)) / passengers;

  /// "(RM 8.00 + RM 2) ÷ 3, Rounded Up to RM 0.50" (or "Trip Fare" for 1).
  String get formulaText => passengers <= 1
      ? 'Trip Fare, 1 Passenger'
      : '(${rm(tripFare)} + RM ${_plain(perKm * (passengers - 1))}) ÷ $passengers, Rounded Up to RM 0.50';

  /// Share for one Passenger whose own trip fare is [ownFare], in a ride
  /// with [passengers] Passengers. Integer-cents maths, never floating drift.
  static double share(double ownFare, int passengers, [FareRules rules = const FareRules()]) {
    final n = passengers < 1 ? 1 : passengers;
    final ownC = (ownFare * 100).round();
    final rawC = ownC + (rules.perKm * 100).round() * (n - 1);
    // ceil(rawC / n) to the next 50 sen.
    final halfUnits = (rawC + n * 50 - 1) ~/ (n * 50);
    final c = halfUnits * 50;
    return (c < ownC ? c : ownC) / 100;
  }

  /// Own Trip Fare for [km] KM (rounded normally, at least 1 KM).
  static double tripFareFor(double km, [FareRules rules = const FareRules()]) {
    final k = km.isNaN ? 0 : km;
    final kmR = k.round() < 1 ? 1 : k.round();
    return (kmR * rules.perKm * 100).round() / 100;
  }

  factory Fare.of(
    double km,
    int passengers, [
    FareRules rules = const FareRules(),
  ]) {
    final k = km.isNaN ? 0 : km;
    final kmR = k.round() < 1 ? 1 : k.round();
    final n = passengers < 1 ? 1 : passengers;
    final trip = tripFareFor(k.toDouble(), rules);
    final each = share(trip, n, rules);
    final collectCents = (each * 100).round() * n;
    final commCents = (collectCents * rules.commissionRate / 100).round();
    return Fare._(
      km: k.toDouble(),
      kmRounded: kmR,
      passengers: n,
      tripFare: trip,
      eachPays: each,
      driverCollects: collectCents / 100,
      commission: commCents / 100,
      driverEarns: (collectCents - commCents) / 100,
      perKm: rules.perKm,
    );
  }
}

String _plain(num v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

String rm(num v) => 'RM ${v.toStringAsFixed(2)}';

/// The share a booked passenger pays: the locked fare if the server set it,
/// else the ride's current share.
double bookingShare(Map<String, dynamic>? booking, Map<String, dynamic>? ride) {
  final locked = (booking?['fare_locked'] as num?)?.toDouble();
  if (locked != null && locked > 0) return locked;
  return (ride?['fare'] as num?)?.toDouble() ?? 0;
}
