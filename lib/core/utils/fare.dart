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

/// RM 1 Shared Ride Fee each Passenger pays when 2 or more share a ride
/// (server: nx_shared_fee). Riding alone: no fee.
const double kSharedRideFee = 1.00;

/// One fare calculation, same rules as public.calc_fare() / nx_share():
///  * Trip Fare = KM rounded normally (4.6 → 5, 5.4 → 5) × Fare per KM.
///  * Everyone on the whole route: Each Pays = Trip Fare ÷ n + RM 1 Shared
///    Ride Fee (n ≥ 2), rounded up to RM 0.50.
///    9 KM: 1 → 9.00, 2 → 5.50, 3 → 4.00, 4 → 3.50, 5 → 3.00, 6 → 2.50.
///  * Passengers who get off earlier pay by route segment (server: nx_seg_fares):
///    each part costs part KM × Fare per KM, split equally among the Passengers
///    in the car for that part; + RM 1 fee (2+ Passengers), rounded up to RM 0.50.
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

  /// Exact share before rounding up, e.g. 9 ÷ 4 + 1 = 3.25.
  double get exactShare =>
      passengers <= 1 ? tripFare : tripFare / passengers + kSharedRideFee;

  /// "RM 9.00 ÷ 4 + RM 1.00 Shared Ride Fee, Rounded Up to RM 0.50"
  /// (or "Trip Fare" for 1).
  String get formulaText => passengers <= 1
      ? 'Trip Fare, 1 Passenger'
      : '${rm(tripFare)} ÷ $passengers + ${rm(kSharedRideFee)} Shared Ride Fee, Rounded Up to RM 0.50';

  /// Share for one Passenger whose own trip fare is [ownFare], in a ride
  /// with [passengers] Passengers on the whole route: ownFare ÷ n + RM 1
  /// (n ≥ 2), rounded UP to the next RM 0.50, never more than riding alone
  /// (same as nx_share).
  static double share(
    double ownFare,
    int passengers, [
    FareRules rules = const FareRules(),
  ]) {
    final n = passengers < 1 ? 1 : passengers;
    final ownC = (ownFare * 100).round();
    final feeC = n >= 2 ? (kSharedRideFee * 100).round() : 0;
    var c = ((ownC + feeC * n + 50 * n - 1) ~/ (50 * n)) * 50;
    if (c < 50) c = ownC < 50 ? ownC : 50;
    return (c < ownC ? c : ownC) / 100;
  }

  /// Fare by route segment (same maths as the server's nx_seg_fares).
  /// [riders] = (get-on KM, get-off KM) along a ride [rideKm] KM long.
  /// Ride length and every get-on / get-off point are rounded to whole KM.
  /// The route is cut at every point; each part costs part KM × Fare per KM,
  /// split equally among the Passengers in it. Each fare = sum of its parts
  /// + RM 1 Shared Ride Fee (2+ Passengers on the ride), rounded UP to the
  /// next RM 0.50, never more than riding alone.
  static List<double> segmentFares(
    List<(double, double)> riders,
    double rideKm, [
    FareRules rules = const FareRules(),
  ]) {
    if (riders.isEmpty) return const [];
    final len = rideKm.isNaN || rideKm.round() < 1 ? 1 : rideKm.round();
    int clamp(double v) {
      final r = v.isNaN ? 0 : v.round();
      return r < 0 ? 0 : (r > len ? len : r);
    }
    final ss = [for (final r in riders) clamp(r.$1)];
    final ee = [
      for (var i = 0; i < riders.length; i++)
        clamp(riders[i].$2) < ss[i] ? ss[i] : clamp(riders[i].$2),
    ];
    final cuts = {...ss, ...ee}.toList()..sort();
    // Shares in 1/720 sen units so ÷ 1..6 Passengers stays exact.
    const unit = 720;
    final perKmC = (rules.perKm * 100).round();
    // Shared Ride Fee: only when the ride has 2 or more Passengers.
    final feeU = riders.length >= 2 ? (kSharedRideFee * 100).round() * unit : 0;
    final acc = List<int>.filled(riders.length, feeU);
    for (var i = 0; i + 1 < cuts.length; i++) {
      final p = cuts[i], q = cuts[i + 1];
      if (q <= p) continue;
      final inCar = [
        for (var j = 0; j < riders.length; j++)
          if (ss[j] <= p && ee[j] >= q) j,
      ];
      if (inCar.isEmpty) continue;
      final costU = (q - p) * perKmC * unit;
      for (final j in inCar) {
        acc[j] += costU ~/ inCar.length;
      }
    }
    return [
      for (var j = 0; j < riders.length; j++)
        () {
          final aloneC = (tripFareFor((ee[j] - ss[j]).toDouble(), rules) * 100).round();
          const step = 50 * unit; // RM 0.50
          // Allow a tiny remainder from ÷ 7+ Passengers before rounding up.
          var c = ((acc[j] - unit ~/ 100 + step - 1) ~/ step) * 50;
          if (c > aloneC) c = aloneC;
          if (c < 50) c = 50;
          return c / 100;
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
