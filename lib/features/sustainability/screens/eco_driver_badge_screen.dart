import 'package:flutter/material.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../services/eco_service.dart';

const _darkGreen = Color(0xFF14532D);
const _lightGreen = Color(0xFF86EFAC);

class EcoDriverBadgeScreen extends StatefulWidget {
  const EcoDriverBadgeScreen({super.key});

  @override
  State<EcoDriverBadgeScreen> createState() => _EcoDriverBadgeScreenState();
}

class _EcoDriverBadgeScreenState extends State<EcoDriverBadgeScreen> {
  EcoStats? _stats;
  String? _error;
  bool _open = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final s = await EcoService().myStats();
      if (!mounted) return;
      setState(() {
        _stats = s;
        _error = null;
      });
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              _error = 'Could not load your eco badge. Pull down to try again.',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Nx.page,
      body: RefreshIndicator(
        color: Nx.purple,
        onRefresh: _load,
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            const NxPageHeader(
              title: 'Eco Driver Badge',
              subtitle: 'Share Your Seats to Earn Eco Points.',
            ),
            Transform.translate(
              offset: const Offset(0, -24),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: _body(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    if (_error != null) {
      return Container(
        decoration: Nx.cardBox(),
        padding: const EdgeInsets.all(20),
        child: Text(_error!, style: const TextStyle(color: Nx.subtle)),
      );
    }
    final s = _stats;
    if (s == null) {
      return const Padding(
        padding: EdgeInsets.only(top: 60),
        child: Center(child: CircularProgressIndicator(color: Nx.purple)),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _hero(s),
        const SizedBox(height: 12),
        if (s.isHeld) ...[_held(s), const SizedBox(height: 12)],
        if (s.expiringPoints > 0 && !s.isHeld) ...[_expiry(s), const SizedBox(height: 12)],
        Row(
          children: [
            Expanded(
              child: _allTime(
                'CAR KM SAVED',
                '${_thousands(s.lifetimeKm.round())} KM',
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _allTime('SEATS SHARED', _thousands(s.seatsShared)),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const NxSectionTitle('Badge Levels'),
        const SizedBox(height: 10),
        _levels(s),
        const SizedBox(height: 12),
        _howTo(),
        const SizedBox(height: 24),
      ],
    );
  }

  static String _thousands(int n) => n.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );

  // ------------------------------------------------------------ hero card
  Widget _hero(EcoStats s) {
    final cur = s.current;
    final next = s.next;
    return Container(
      decoration: BoxDecoration(
        color: _darkGreen,
        borderRadius: BorderRadius.circular(18),
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _badge((cur ?? kEcoLevels.first).asset, 72, locked: cur == null),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'YOUR BADGE',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: _lightGreen,
                        letterSpacing: 1,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      cur?.name ?? 'No Badge Yet',
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    if (s.isHeld) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEE2E2),
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          'Held until ${_date(s.heldUntil!)}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFB91C1C),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Semantics(
            label: '${ecoPointsText(s.points30d)} Eco Points in the last 30 days',
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  ecoPointsText(s.points30d),
                  style: const TextStyle(
                    fontSize: 40,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                    height: 1,
                  ),
                ),
                const SizedBox(width: 8),
                const Padding(
                  padding: EdgeInsets.only(bottom: 4),
                  child: Text(
                    'Eco Points · Last 30 Days',
                    style: TextStyle(fontSize: 13, color: Color(0xFFD1FAE5)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (next != null) ...[
            _bar(
              'Progress to ${next.name}',
              '${ecoPointsText(s.points30d)} / ${next.points}',
              s.progress,
            ),
            const SizedBox(height: 12),
          ],
          Text(
            s.nextHint,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: Colors.white,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _bar(String label, String value, double progress) => Semantics(
    label: label,
    value: value,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: const TextStyle(fontSize: 13, color: Color(0xFFD1FAE5)),
              ),
            ),
            Text(
              value,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(5),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 10,
            color: _lightGreen,
            backgroundColor: Colors.white.withValues(alpha: 0.18),
          ),
        ),
      ],
    ),
  );

  /// Points leaving the 30-day window in the next 7 days.
  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  static String _date(DateTime d) => '${d.day} ${_months[d.month - 1]}';

  /// Suspension: badge held one level lower (item 52 · Part 6).
  Widget _held(EcoStats s) {
    final from = s.earned?.name ?? 'No Badge';
    final to = s.current?.name ?? 'No Badge';
    return Semantics(
      liveRegion: true,
      child: Container(
        decoration: BoxDecoration(
          color: Nx.redSoft,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFFECACA)),
        ),
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            const Nx3d(NxIcons.shieldX, size: 30),
            const SizedBox(width: 12),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: 'Badge Dropped: $from → $to\n',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    TextSpan(
                      text: 'Your account was suspended, so your Badge is held one level lower until ${_date(s.heldUntil!)}. Your Eco Points still count.',
                    ),
                  ],
                ),
                style: const TextStyle(fontSize: 13.5, color: Color(0xFF7F1D1D), height: 1.45),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _expiry(EcoStats s) {
    final n = ecoPointsText(s.expiringPoints);
    final d = s.expiringInDays ?? 7;
    final days = '$d Day${d == 1 ? '' : 's'}';
    final drop = s.willDrop;
    final lower = s.levelAfterExpiry < 0
        ? 'No Badge'
        : kEcoLevels[s.levelAfterExpiry].name;
    final (Color bg, Color border, Color fg, String icon) = drop
        ? (Nx.redSoft, const Color(0xFFFECACA), const Color(0xFF7F1D1D), NxIcons.shieldX)
        : (Nx.amberSoft, const Color(0xFFFDE68A), const Color(0xFF713F12), NxIcons.car);
    return Semantics(
      liveRegion: true,
      child: Container(
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: border),
        ),
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Nx3d(icon, size: 30),
            const SizedBox(width: 12),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '$n Points expire in $days. ',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    TextSpan(
                      text: drop
                          ? 'Your Badge may drop to $lower. Share a Ride to keep it.'
                          : "You'll keep your Badge. Share a Ride to earn them back.",
                    ),
                  ],
                ),
                style: TextStyle(fontSize: 13.5, color: fg, height: 1.45),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _allTime(String label, String value) => Container(
    decoration: Nx.cardBox(),
    padding: const EdgeInsets.all(14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.6,
            color: Nx.muted,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: _darkGreen,
          ),
        ),
        const SizedBox(height: 2),
        const Text(
          'All Time · Never Drops',
          style: TextStyle(fontSize: 12, color: Nx.muted),
        ),
      ],
    ),
  );

  // --------------------------------------------------------------- levels
  Widget _levels(EcoStats s) {
    return Container(
      decoration: Nx.cardBox(),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < kEcoLevels.length; i++) ...[
            _levelRow(kEcoLevels[i], i, s.level),
            if (i < kEcoLevels.length - 1)
              const Divider(height: 1, color: Nx.line),
          ],
        ],
      ),
    );
  }

  Widget _levelRow(EcoLevel l, int index, int myLevel) {
    final unlocked = index <= myLevel;
    final (String tag, Color fg, Color bg) = index == myLevel
        ? ('Your Badge', Nx.purple, Nx.purpleSoft)
        : unlocked
        ? ('Unlocked', Nx.green, Nx.greenSoft)
        : ('Locked', const Color(0xFF3F3F46), const Color(0xFFF4F4F5));
    final last = index == kEcoLevels.length - 1;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 48,
            alignment: Alignment.center,
            decoration: unlocked
                ? null
                : BoxDecoration(
                    color: const Color(0xFFF4F4F5),
                    borderRadius: BorderRadius.circular(12),
                  ),
            child: _badge(l.asset, 46, locked: !unlocked),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l.name,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: unlocked ? Nx.ink : Nx.muted,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${l.points} Points${last ? ' · Highest Level' : ''}',
                  style: const TextStyle(fontSize: 12.5, color: Nx.muted),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              tag,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------- how it works
  Widget _howTo() {
    return Container(
      decoration: Nx.cardBox(),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: Colors.white,
            child: InkWell(
              onTap: () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    const NxIconTile(
                      NxIcons.question,
                      background: Nx.greenSoft,
                      size: 36,
                      iconSize: 26,
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        'How It Works',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: Nx.ink,
                        ),
                      ),
                    ),
                    AnimatedRotation(
                      turns: _open ? 0.25 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: const Icon(
                        Icons.chevron_right_rounded,
                        color: Nx.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_open)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Nx.greenSoft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Text(
                      'KM × Passengers = Eco Points',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: _darkGreen,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (final t in const [
                    'Earn 1 Eco Point for every KM you drive with each Passenger.',
                    'Example: 5 KM × 3 Passengers = 15 Points. Driving Alone = 0 Points.',
                    'Only Trips from the Last 30 Days count, so keep Sharing Rides to keep your Badge.',
                    'GPS Verified: a Trip counts only when your GPS moved at least 70% of the route KM. Fake trips earn 0 Points.',
                    'Fair Points: the same Passenger gives you Points for 1 Trip per day only.',
                    'If your Account is Suspended, your Badge drops one level for 30 days. A Banned Account loses its Badge. Each Report against you that the Admin upholds (Warn or Suspend) takes away 25 Eco Points for 30 days. Dismissed Reports don\'t count.',
                  ])
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(top: 6, right: 8),
                            child: Icon(Icons.circle, size: 6, color: Nx.green),
                          ),
                          Expanded(
                            child: Text(
                              t,
                              style: const TextStyle(
                                fontSize: 13,
                                color: Nx.subtle,
                                height: 1.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Badge picture; locked = grey and faded.
Widget _badge(String asset, double height, {bool locked = false}) {
  final img = Image.asset(
    asset,
    height: height,
    fit: BoxFit.contain,
    cacheHeight: (height * 3).round(),
  );
  if (!locked) return img;
  return Opacity(
    opacity: 0.45,
    child: ColorFiltered(
      colorFilter: const ColorFilter.matrix(<double>[
        0.2126, 0.7152, 0.0722, 0, 0, //
        0.2126, 0.7152, 0.0722, 0, 0, //
        0.2126, 0.7152, 0.0722, 0, 0, //
        0, 0, 0, 1, 0,
      ]),
      child: img,
    ),
  );
}
