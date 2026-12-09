import 'package:flutter/material.dart';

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
