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
              subtitle: 'Fill your car more often to level up.',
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
        if (s.atRisk) ...[_warning(s), const SizedBox(height: 12)],
        _tip(),
        const SizedBox(height: 16),
        const NxSectionTitle('Badge levels'),
        const SizedBox(height: 10),
        _levels(s),
        const SizedBox(height: 12),
        _howTo(),
        const SizedBox(height: 24),
      ],
    );
  }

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
                      cur?.name ?? 'No badge yet',
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    s.trips == 0 ? '-' : s.peopleText,
                    style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      height: 1,
                    ),
                  ),
                  const Text(
                    'People per\ntrip (avg)',
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 12, color: Color(0xFFD1FAE5)),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            next == null
                ? 'TO STAY ${cur!.name.toUpperCase()}'
                : 'TO EARN ${next.name.toUpperCase()}',
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: _lightGreen,
              letterSpacing: 0.8,
            ),
          ),
          const SizedBox(height: 10),
          if (next != null) ...[
            _bar(
              'Completed trips',
              '${s.trips} / ${next.minTrips}',
              s.tripProgress,
            ),
            const SizedBox(height: 10),
          ],
          _bar(
            'People per trip',
            '${s.trips == 0 ? 0 : s.peopleText} / ${(next ?? cur)!.people}',
            s.peopleProgress,
          ),
          const SizedBox(height: 12),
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

  Widget _warning(EcoStats s) {
    final lower = s.level > 0 ? kEcoLevels[s.level - 1].name : 'no badge';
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
                      text: 'Close to dropping to $lower. ',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    TextSpan(
                      text:
                          'Carry more passengers on your next trips to keep ${s.current!.name}.',
                    ),
                  ],
                ),
                style: const TextStyle(
                  fontSize: 13.5,
                  color: Color(0xFF7F1D1D),
                  height: 1.45,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tip() => Container(
    decoration: BoxDecoration(
      color: Nx.amberSoft,
      borderRadius: BorderRadius.circular(16),
    ),
    padding: const EdgeInsets.all(14),
    child: const Row(
      children: [
        Nx3d(NxIcons.car, size: 30),
        SizedBox(width: 12),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: 'Tip: ',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                TextSpan(
                  text:
                      "Your badge follows your average. One solo trip won't hurt much, "
                      'but if your car is often empty your badge can drop a level.',
                ),
              ],
            ),
            style: TextStyle(
              fontSize: 13.5,
              color: Color(0xFF713F12),
              height: 1.45,
            ),
          ),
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
        ? ('Your badge', Nx.purple, Nx.purpleSoft)
        : unlocked
        ? ('Unlocked', Nx.green, Nx.greenSoft)
        : ('Locked', const Color(0xFF3F3F46), const Color(0xFFF4F4F5));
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
                  '${l.minTrips} trips · avg ${l.people} people',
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
                        'How levels work?',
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
                      'More people in one car = more eco',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: _darkGreen,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Row(
                    children: [
                      Expanded(
                        child: _Num('1', 'person', '1 ÷ 1 = 1.00', Nx.red),
                      ),
                      Expanded(
                        child: _Num('2', 'people', '1 ÷ 2 = 0.50', Nx.amber),
                      ),
                      Expanded(
                        child: _Num('3', 'people', '1 ÷ 3 = 0.33', Nx.green),
                      ),
                      Expanded(
                        child: _Num('4', 'people', '1 ÷ 4 = 0.25', Nx.green),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Each completed trip gets a score of 1 ÷ people in the car (you included). '
                    'We average all your trips: a lower average means your car is usually full. '
                    'Your level updates every time a trip is marked completed, so it can go up or down.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: Nx.subtle,
                      height: 1.5,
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

class _Num extends StatelessWidget {
  const _Num(this.value, this.label, this.score, this.color);
  final String value;
  final String label;
  final String score;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Text(
        value,
        style: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w800,
          color: Nx.ink,
        ),
      ),
      Text(label, style: const TextStyle(fontSize: 11, color: Nx.muted)),
      const SizedBox(height: 2),
      Text(
        score,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    ],
  );
}
