import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/eco_service.dart';

/// Tick colour for each Eco level: Starter, Advocate, Champion.
const List<Color> kEcoTickColors = [
  Color(0xFF16A34A), // Eco Starter  - green
  Color(0xFF0D9488), // Eco Advocate - teal
  Color(0xFFEAB308), // Eco Champion - gold
];

/// Small "verified"-style tick shown after a driver's name when they hold an
/// Eco Driver Badge. The level is worked out from their trips every time it
/// loads, so the tick changes colour when they level up and disappears if
/// they lose the badge. Shows nothing while loading or with no badge.
class EcoVerifiedBadge extends StatefulWidget {
  const EcoVerifiedBadge({super.key, required this.driverId, this.size = 18});

  final String? driverId;
  final double size;

  @override
  State<EcoVerifiedBadge> createState() => _EcoVerifiedBadgeState();
}

class _EcoVerifiedBadgeState extends State<EcoVerifiedBadge> {
  int _level = -1;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(EcoVerifiedBadge old) {
    super.didUpdateWidget(old);
    if (old.driverId != widget.driverId) _load();
  }

  Future<void> _load() async {
    final id = widget.driverId;
    if (id == null || id.isEmpty) {
      if (mounted) setState(() => _level = -1);
      return;
    }
    final stats = await EcoService().statsFor(id);
    if (mounted && widget.driverId == id) {
      setState(() => _level = stats?.level ?? -1);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_level < 0) return const SizedBox.shrink();
    final level = kEcoLevels[_level];
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Tooltip(
        message: '${level.name}: usually drives with ${level.people}+ people',
        triggerMode: TooltipTriggerMode.tap,
        child: Semantics(
          label: level.name,
          child: Icon(
            Icons.verified,
            size: widget.size,
            color: kEcoTickColors[_level],
          ),
        ),
      ),
    );
  }
}

/// Eco badge medal at the bottom-right corner of a driver's picture,
/// slightly outside the circle, with a small shadow. Same images as the
/// Eco badge page. Drivers with no badge show just the picture.
///
/// The level comes from the `eco_level` database function
/// (supabase/migrations/2026_12_09_updates.sql) and is cached per driver,
/// so a list with the same driver many times asks only once.
class EcoMedalAvatar extends StatefulWidget {
  const EcoMedalAvatar({
    super.key,
    required this.driverId,
    required this.child,
    required this.medalWidth,
    required this.medalHeight,
  });

  final String? driverId;

  /// The round profile picture.
  final Widget child;
  final double medalWidth;
  final double medalHeight;

  /// Levels already loaded (1..3, 0 = none), by driver id.
  static final Map<String, int> _levels = {};
  static final Map<String, Future<int>> _loading = {};

  /// Forget cached levels (e.g. when a screen closes or on refresh).
  static void clearCache() {
    _levels.clear();
    _loading.clear();
  }

  /// Eco level of a driver: 0 = none, 1 Starter, 2 Advocate, 3 Champion.
  /// Uses the same cache as the medal.
  static Future<int> levelOf(String id) async {
    final cached = _levels[id];
    if (cached != null) return cached;
    final level = await _loading.putIfAbsent(id, () => _load(id));
    _levels[id] = level;
    _loading.remove(id);
    return level;
  }

  /// Name of a level from [levelOf], or null for none.
  static String? levelName(int level) =>
      level >= 1 && level <= kEcoLevels.length
      ? kEcoLevels[level - 1].name
      : null;

  /// Forget one driver's level so it is read again next time.
  static void forget(String id) {
    _levels.remove(id);
    _loading.remove(id);
  }

  static Future<int> _load(String id) async {
    try {
      final r = await Supabase.instance.client.rpc(
        'eco_level',
        params: {'p_driver': id},
      );
      return (r as num?)?.toInt() ?? 0;
    } catch (_) {
      // eco_level not installed yet: use the existing stats function.
      final stats = await EcoService().statsFor(id);
      return (stats?.level ?? -1) + 1;
    }
  }

  @override
  State<EcoMedalAvatar> createState() => _EcoMedalAvatarState();
}

class _EcoMedalAvatarState extends State<EcoMedalAvatar> {
  int _level = 0;

  @override
  void initState() {
    super.initState();
    _get();
  }

  @override
  void didUpdateWidget(EcoMedalAvatar old) {
    super.didUpdateWidget(old);
    if (old.driverId != widget.driverId) _get();
  }

  Future<void> _get() async {
    final id = widget.driverId;
    if (id == null || id.isEmpty) {
      if (mounted) setState(() => _level = 0);
      return;
    }
    final cached = EcoMedalAvatar._levels[id];
    if (cached != null) {
      if (mounted) setState(() => _level = cached);
      return;
    }
    final level = await EcoMedalAvatar._loading.putIfAbsent(
      id,
      () => EcoMedalAvatar._load(id),
    );
    EcoMedalAvatar._levels[id] = level;
    EcoMedalAvatar._loading.remove(id);
    if (mounted && widget.driverId == id) setState(() => _level = level);
  }

  @override
  Widget build(BuildContext context) {
    if (_level < 1 || _level > kEcoLevels.length) return widget.child;
    final level = kEcoLevels[_level - 1];
    final w = widget.medalWidth;
    final h = widget.medalHeight;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        widget.child,
        Positioned(
          right: -w * 0.3,
          bottom: -h * 0.15,
          child: Semantics(
            label: level.name,
            child: Container(
              decoration: const BoxDecoration(
                boxShadow: [
                  BoxShadow(
                    color: Color(0x40000000),
                    blurRadius: 4,
                    offset: Offset(0, 1.5),
                  ),
                ],
                shape: BoxShape.circle,
              ),
              child: Image.asset(
                level.asset,
                width: w,
                height: h,
                fit: BoxFit.contain,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
