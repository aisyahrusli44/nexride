import 'package:supabase_flutter/supabase_flutter.dart';

/// One badge level: needs [minTrips] completed trips and an average of
/// at least [people] in the car (driver included).
class EcoLevel {
  const EcoLevel(this.name, this.minTrips, this.people, this.asset);
  final String name;
  final int minTrips;
  final int people;
  final String asset;
}

const List<EcoLevel> kEcoLevels = [
  EcoLevel('Eco Starter', 3, 2, 'assets/images/eco_starter.png'),
  EcoLevel('Eco Advocate', 10, 3, 'assets/images/eco_advocate.png'),
  EcoLevel('Eco Champion', 20, 4, 'assets/images/eco_champion.png'),
];

/// Each completed trip scores 1 ÷ people in the car (driver included).
/// We average all trips: lower = car usually full = more eco.
/// The level is worked out again after every trip, so it can go up or down.
class EcoStats {
  const EcoStats({required this.trips, required this.scoreSum});

  final int trips; // completed trips as driver
  final double scoreSum; // sum of 1 ÷ people for those trips

  /// Average score (1.00 = always alone, 0.25 = usually 4 people). null = no trips.
  double? get avgScore => trips == 0 ? null : scoreSum / trips;

  /// Average people per trip, e.g. 2.8.
  double get avgPeople => trips == 0 ? 0 : trips / scoreSum;

  static bool _meets(EcoLevel l, int trips, double sum) =>
      trips >= l.minTrips && sum / trips <= 1 / l.people + 1e-6;

  /// -1 = no badge, 0 = Starter, 1 = Advocate, 2 = Champion.
  int get level {
    var l = -1;
    for (var i = 0; i < kEcoLevels.length; i++) {
      if (_meets(kEcoLevels[i], trips, scoreSum)) l = i;
    }
    return l;
  }

  EcoLevel? get current => level < 0 ? null : kEcoLevels[level];
  EcoLevel? get next =>
      level + 1 < kEcoLevels.length ? kEcoLevels[level + 1] : null;

  /// true if one more solo trip would drop the current badge.
  bool get atRisk {
    final c = current;
    return c != null && !_meets(c, trips + 1, scoreSum + 1);
  }

  /// Trips still needed for the next level (0 if enough).
  int get tripsLeft {
    final n = next;
    return n == null ? 0 : (n.minTrips - trips).clamp(0, n.minTrips);
  }

  /// true if the average is still too low for the next level.
  bool get needsMorePeople {
    final n = next;
    return n != null && avgPeople + 1e-6 < n.people;
  }

  /// Bar values, 0..1.
  double get tripProgress {
    final n = next;
    return n == null ? 1 : (trips / n.minTrips).clamp(0.0, 1.0).toDouble();
  }

  double get peopleProgress {
    final target = (next ?? current)?.people ?? kEcoLevels.first.people;
    return (avgPeople / target).clamp(0.0, 1.0).toDouble();
  }

  /// "2.8", "3" — for display.
  String get peopleText {
    final s = avgPeople.toStringAsFixed(1);
    return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
  }

  /// Short line on how to reach the next level.
  String get nextHint {
    final n = next;
    if (n == null) {
      return 'Keep an average of ${current!.people} people per trip to stay ${current!.name}.';
    }
    final parts = <String>[
      if (tripsLeft > 0) '$tripsLeft more trip${tripsLeft == 1 ? '' : 's'}',
      if (needsMorePeople) 'carry more passengers (average ${n.people} people)',
    ];
    if (parts.isEmpty) return 'Almost there!';
    final text = parts.join(', and ');
    return '${text[0].toUpperCase()}${text.substring(1)} to reach ${n.name}.';
  }
}

class EcoService {
  final _supabase = Supabase.instance.client;

  Future<EcoStats> myStats() async {
    final uid = _supabase.auth.currentUser?.id;
    if (uid == null) return const EcoStats(trips: 0, scoreSum: 0);

    final rows = await _supabase
        .from('rides')
        .select('id, bookings(status)')
        .eq('driver_id', uid)
        .eq('status', 'completed');

    var trips = 0;
    double sum = 0;
    for (final r in rows as List) {
      final passengers = ((r['bookings'] as List?) ?? const [])
          .where((b) => b['status'] == 'accepted')
          .length;
      trips++;
      sum += 1 / (passengers + 1); // + 1 = the driver
    }
    return EcoStats(trips: trips, scoreSum: sum);
  }

  // Short cache so a list of rides by the same driver loads their badge once.
  static final Map<String, (DateTime, EcoStats?)> _cache = {};
  static const _cacheFor = Duration(minutes: 1);

  /// Forget cached badges (e.g. on pull-to-refresh).
  static void clearCache() => _cache.clear();

  /// Badge stats for any driver, via the `get_eco_stats` database function
  /// (supabase/get_eco_stats.sql). null = could not load: show no badge.
  Future<EcoStats?> statsFor(String driverId) async {
    final hit = _cache[driverId];
    if (hit != null && DateTime.now().difference(hit.$1) < _cacheFor) {
      return hit.$2;
    }
    EcoStats? stats;
    try {
      final rows = await _supabase.rpc(
        'get_eco_stats',
        params: {'p_driver_id': driverId},
      );
      final r = (rows as List).isEmpty ? null : rows.first as Map;
      stats = EcoStats(
        trips: (r?['trips'] as num?)?.toInt() ?? 0,
        scoreSum: (r?['score_sum'] as num?)?.toDouble() ?? 0,
      );
    } catch (_) {
      // Function not installed yet: we can still work out our own badge.
      if (driverId == _supabase.auth.currentUser?.id) {
        try {
          stats = await myStats();
        } catch (_) {}
      }
    }
    _cache[driverId] = (DateTime.now(), stats);
    return stats;
  }
}
