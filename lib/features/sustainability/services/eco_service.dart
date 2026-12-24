import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// One badge level, unlocked at [points] Eco Points in the last 30 days.
class EcoLevel {
  const EcoLevel(this.key, this.name, this.points, this.asset);

  /// 'starter' | 'advocate' | 'champion' (as driver_eco_stats returns it).
  final String key;
  final String name;
  final int points;
  final String asset;
}

const List<EcoLevel> kEcoLevels = [
  EcoLevel('starter', 'Eco Starter', 25, 'assets/images/eco_starter.png'),
  EcoLevel('advocate', 'Eco Advocate', 100, 'assets/images/eco_advocate.png'),
  EcoLevel('champion', 'Eco Champion', 250, 'assets/images/eco_champion.png'),
];

/// Index in [kEcoLevels] for a level key, -1 for 'none' / unknown.
int ecoLevelIndex(String? key) =>
    kEcoLevels.indexWhere((l) => l.key == key);

/// "168", "24.6" — Eco Points without a needless ".0".
String ecoPointsText(num v) {
  final s = v.toStringAsFixed(1);
  return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
}

/// Eco Points = KM × passengers per completed trip. The badge uses the last
/// 30 days and is worked out live by `driver_eco_stats()` in the database.
class EcoStats {
  const EcoStats({
    this.points30d = 0,
    this.levelKey = 'none',
    this.nextKey,
    this.pointsToNext = 0,
    this.expiringPoints = 0,
    this.expiringInDays,
    this.levelAfterExpiryKey = 'none',
    this.lifetimeKm = 0,
    this.seatsShared = 0,
    this.earnedKey,
    this.heldUntil,
    this.banned = false,
  });

  factory EcoStats.fromRow(Map row) => EcoStats(
    points30d: (row['points_30d'] as num?)?.toDouble() ?? 0,
    levelKey: row['level']?.toString() ?? 'none',
    nextKey: row['next_level']?.toString(),
    pointsToNext: (row['points_to_next'] as num?)?.toDouble() ?? 0,
    expiringPoints: (row['expiring_points'] as num?)?.toDouble() ?? 0,
    expiringInDays: (row['expiring_in_days'] as num?)?.toInt(),
    levelAfterExpiryKey: row['level_after_expiry']?.toString() ?? 'none',
    lifetimeKm: (row['lifetime_km_saved'] as num?)?.toDouble() ?? 0,
    seatsShared: (row['seats_shared'] as num?)?.toInt() ?? 0,
    earnedKey: row['earned_level']?.toString(),
    heldUntil: DateTime.tryParse(row['held_until']?.toString() ?? '')?.toLocal(),
    banned: row['banned'] == true,
  );

  final double points30d;
  final String levelKey;
  final String? nextKey;
  final double pointsToNext;
  final double expiringPoints;
  final int? expiringInDays;
  final String levelAfterExpiryKey;
  final double lifetimeKm;
  final int seatsShared;

  /// Level from points alone (item 52 · Part 6). Differs from [levelKey]
  /// while a suspension holds the badge one level lower.
  final String? earnedKey;

  /// The badge is held lower until this time (suspension), else null.
  final DateTime? heldUntil;

  /// Banned accounts have no badge.
  final bool banned;

  /// "Badge Dropped: Eco Advocate → Eco Starter" is shown while held.
  bool get isHeld => heldUntil != null && heldUntil!.isAfter(DateTime.now());
  EcoLevel? get earned {
    final i = ecoLevelIndex(earnedKey);
    return i < 0 ? null : kEcoLevels[i];
  }

  /// -1 = no badge, 0 = Starter, 1 = Advocate, 2 = Champion.
  int get level => ecoLevelIndex(levelKey);

  EcoLevel? get current => level < 0 ? null : kEcoLevels[level];
  EcoLevel? get next {
    final i = ecoLevelIndex(nextKey);
    return i < 0 ? null : kEcoLevels[i];
  }

  int get levelAfterExpiry => ecoLevelIndex(levelAfterExpiryKey);

  /// true if points expiring in the next 7 days would drop the badge.
  bool get willDrop => expiringPoints > 0 && levelAfterExpiry < level;

  /// 0..1 towards the next level (1 at Champion).
  double get progress {
    final n = next;
    if (n == null) return 1;
    return (points30d / n.points).clamp(0.0, 1.0).toDouble();
  }

  /// "82 More Points to Eco Champion." / Champion message.
  String get nextHint {
    final n = next;
    if (n == null) {
      return "You've reached the Highest Level! Keep Sharing to stay here.";
    }
    return '${ecoPointsText(pointsToNext)} More Points to ${n.name}.';
  }
}

class EcoService {
  final _supabase = Supabase.instance.client;

  // Short cache so a list of rides by the same driver loads their badge once.
  static final Map<String, (DateTime, EcoStats?)> _cache = {};
  static const _cacheFor = Duration(minutes: 1);

  /// Forget cached badges (e.g. on pull-to-refresh).
  static void clearCache() => _cache.clear();

  /// My own Eco stats.
  Future<EcoStats> myStats() async {
    final uid = _supabase.auth.currentUser?.id;
    if (uid == null) return const EcoStats();
    return await statsFor(uid, fresh: true) ?? const EcoStats();
  }

  /// Eco stats for any driver from `driver_eco_stats()`.
  /// null = could not load: show no badge.
  Future<EcoStats?> statsFor(String driverId, {bool fresh = false}) async {
    final hit = _cache[driverId];
    if (!fresh &&
        hit != null &&
        DateTime.now().difference(hit.$1) < _cacheFor) {
      return hit.$2;
    }
    EcoStats? stats;
    try {
      final rows = await _supabase.rpc(
        'driver_eco_stats',
        params: {'p_driver': driverId},
      );
      final list = rows is List ? rows : [rows];
      stats = list.isEmpty || list.first is! Map
          ? const EcoStats()
          : EcoStats.fromRow(list.first as Map);
    } catch (e) {
      debugPrint('driver_eco_stats failed: $e');
    }
    _cache[driverId] = (DateTime.now(), stats);
    return stats;
  }
}
