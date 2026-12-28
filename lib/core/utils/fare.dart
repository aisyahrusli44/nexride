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

/// One fare calculation, same rules as public.calc_fare() / nx_share():
///  * Trip Fare = KM rounded normally (4.6 → 5, 5.4 → 5) × Fare per KM.
///  * Everyone on the whole route: Each Pays = (Trip Fare + Fare per KM × (n − 1)) ÷ n,
///    rounded up to RM 0.10. RM 6 trip: 1 → RM 6.00, 2 → RM 3.50, 3 → RM 2.70.
///  * Passengers who get off earlier pay by route segment (server: nx_seg_fares):
///    each part costs part KM (rounded) × Fare per KM + Fare per KM × (Passengers in it − 1),
///    split equally among the Passengers in the car for that part.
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

  /// Exact share before rounding to the sen, e.g. (8 + 2) ÷ 3 = 3.33.
  double get exactShare => passengers <= 1
      ? tripFare
      : (tripFare + perKm * (passengers - 1)) / passengers;

  /// "(RM 8.00 + RM 2) ÷ 3" (or "Trip Fare" for 1).
  String get formulaText => passengers <= 1
      ? 'Trip Fare, 1 Passenger'
      : '(${rm(tripFare)} + RM ${_plain(perKm * (passengers - 1))}) ÷ $passengers';

  /// Share for one Passenger whose own trip fare is [ownFare], in a ride
  /// with [passengers] Passengers. Integer-cents maths, never floating drift.
  static double share(
    double ownFare,
    int passengers, [
    FareRules rules = const FareRules(),
  ]) {
    final n = passengers < 1 ? 1 : passengers;
    final ownC = (ownFare * 100).round();
    final rawC = ownC + (rules.perKm * 100).round() * (n - 1);
    // rawC / n rounded UP to the next RM 0.10, never more than riding alone.
    final c = ((rawC + 10 * n - 1) ~/ (10 * n)) * 10;
    return (c < ownC ? c : ownC) / 100;
  }

  /// Fare by route segment (same maths as the server's nx_seg_fares).
  /// [riders] = (get-on KM, get-off KM) along a ride [rideKm] KM long.
  /// The route is cut at every get-on / get-off point; each part costs
  /// part KM (rounded) × Fare per KM + Fare per KM × (Passengers in it − 1),
  /// split equally. Returns each rider's fare, rounded up to RM 0.10, never more than
  /// riding alone.
  static List<double> segmentFares(
    List<(double, double)> riders,
    double rideKm, [
    FareRules rules = const FareRules(),
  ]) {
    if (riders.isEmpty) return const [];
    final len = rideKm < 0 ? 0.0 : rideKm;
    double clamp(double v) => v < 0 ? 0 : (v > len ? len : v);
    final ss = [for (final r in riders) clamp(r.$1)];
    final ee = [
      for (var i = 0; i < riders.length; i++)
        clamp(riders[i].$2) < ss[i] ? ss[i] : clamp(riders[i].$2),
    ];
    final cuts = {...ss, ...ee}.toList()..sort();
    final acc = List<double>.filled(riders.length, 0);
    for (var i = 0; i + 1 < cuts.length; i++) {
      final p = cuts[i], q = cuts[i + 1];
      if (q <= p) continue;
      final inCar = [
        for (var j = 0; j < riders.length; j++)
          if (ss[j] <= p && ee[j] >= q) j,
      ];
      if (inCar.isEmpty) continue;
      final cost =
          (q - p).round() * rules.perKm + rules.perKm * (inCar.length - 1);
      for (final j in inCar) {
        acc[j] += cost / inCar.length;
      }
    }
    return [
      for (var j = 0; j < riders.length; j++)
        () {
          final alone = tripFareFor(ee[j] - ss[j], rules);
          // Rounded UP to the next RM 0.10 (4.67 → 4.70), like nx_up10.
          final c4 = (acc[j] * 10000).round();
          var f = ((c4 + 999) ~/ 1000) / 10;
          if (f > alone) f = alone;
          if (f < rules.perKm) f = rules.perKm;
          return f;
        }(),
    ];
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

String _plain(num v) =>
    v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

String rm(num v) => 'RM ${v.toStringAsFixed(2)}';

/// The share a booked passenger pays: the locked fare if the server set it,
/// else the ride's current share.
double bookingShare(Map<String, dynamic>? booking, Map<String, dynamic>? ride) {
  final locked = (booking?['fare_locked'] as num?)?.toDouble();
  if (locked != null && locked > 0) return locked;
  return (ride?['fare'] as num?)?.toDouble() ?? 0;
}

/// This Passenger's own Pickup (Join Request / On Your Way) or the ride start.
String bookingPickup(Map<String, dynamic>? booking, Map<String, dynamic>? ride) {
  final own = booking?['pickup_name']?.toString().trim() ?? '';
  return own.isNotEmpty ? own : (ride?['pickup_location']?.toString() ?? '');
}

/// This Passenger's own Drop or the ride destination.
String bookingDrop(Map<String, dynamic>? booking, Map<String, dynamic>? ride) {
  final own = booking?['drop_name']?.toString().trim() ?? '';
  return own.isNotEmpty ? own : (ride?['destination']?.toString() ?? '');
}
