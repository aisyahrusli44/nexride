import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/admin/screens/admin_sos_screen.dart' show sosRoute;
import '../../features/admin/services/admin_service.dart';
import '../services/admin_session.dart';
import '../theme/admin_theme.dart';
import '../widgets/admin_layout.dart';
import '../widgets/busy_places_card.dart';
import '../widgets/common.dart';

const _dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  final _s = AdminSession.instance;
  bool _loading = true;
  ({int rides, double? avg})? _thisWeek;
  ({int rides, double? avg})? _lastWeek;
  int? _newDrivers; // approved in the last 7 days
  int? _newStudents; // joined in the last 7 days
  bool _showLastWeek = false;
  List<(String, int)>? _lastWeekDays;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await _s.refresh();
    try {
      final r = await Future.wait([
        _s.service.weekRides(0),
        _s.service.weekRides(1),
      ]);
      _thisWeek = r[0];
      _lastWeek = r[1];
    } catch (_) {}
    final weekAgo = DateTime.now().subtract(const Duration(days: 7));
    try {
      final approved = await _s.service.verifications('approved');
      _newDrivers = approved
          .where((v) => (wParse(v['reviewed_at'])?.isAfter(weekAgo)) ?? false)
          .length;
    } catch (_) {}
    try {
      final rows = await Supabase.instance.client
          .from('profiles')
          .select('id')
          .gte('created_at', weekAgo.toUtc().toIso8601String())
          .neq('role', 'admin');
      _newStudents = (rows as List).length;
    } catch (_) {}
    if (!mounted) return;
    if (_s.stats.isEmpty) {
      wError(context, 'Could not load the dashboard. Check your connection.');
    }
    setState(() => _loading = false);
  }

  /// Completed rides per day, 7 to 14 days ago (for "Last week").
  Future<void> _loadLastWeek() async {
    if (_lastWeekDays != null) return;
    try {
      final now = DateTime.now();
      final to = DateTime(
        now.year,
        now.month,
        now.day,
      ).subtract(const Duration(days: 6));
      final from = to.subtract(const Duration(days: 7));
      final rows = await Supabase.instance.client
          .from('rides')
          .select('departure_time')
          .eq('status', 'completed')
          .gte('departure_time', from.toUtc().toIso8601String())
          .lt('departure_time', to.toUtc().toIso8601String());
      final counts = <String, int>{};
      for (final r in rows as List) {
        final t = wParse(r['departure_time']);
        if (t == null) continue;
        final k = '${t.year}-${t.month}-${t.day}';
        counts[k] = (counts[k] ?? 0) + 1;
      }
      _lastWeekDays = [
        for (var i = 0; i < 7; i++)
          () {
            final d = from.add(Duration(days: i));
            return (
              _dayNames[d.weekday - 1],
              counts['${d.year}-${d.month}-${d.day}'] ?? 0,
            );
          }(),
      ];
    } catch (e) {
      if (mounted) {
        wError(context, 'Could not load last week. ${wErrorText(e)}');
      }
      _lastWeekDays = null;
    }
    if (mounted) setState(() {});
  }

  String _n(dynamic v) {
    final x = (v as num?)?.toInt() ?? 0;
    return x.toString().replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+$)'),
      (m) => '${m[1]},',
    );
  }

  String get _greeting {
    final h = DateTime.now().hour;
    if (h < 12) return 'Good morning';
    if (h < 18) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    return AdminPage(
      route: AdminRoutes.dashboard,
      crumbs: const [Crumb('Overview'), Crumb('Dashboard')],
      children: [
        WPageHeader(
          title: '$_greeting, Admin',
          description: "Here's what's happening on NexRide today.",
          actions: [
            WButton(
              wLongDate(DateTime.now()),
              icon: Icons.calendar_today_outlined,
              kind: WButtonKind.secondary,
              onPressed: () {},
            ),
            WButton(
              'New announcement',
              icon: Icons.campaign_outlined,
              onPressed: () => wGo(context, AdminRoutes.announcement),
            ),
          ],
        ),
        if (_loading)
          const WCard(child: WLoading())
        else
          ListenableBuilder(
            listenable: _s,
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: W.blockGap,
              children: [
                for (final a in _s.sos.take(3)) _SosBanner(alert: a),
                _stats(),
                WSplit(
                  mainFlex: 175,
                  sideFlex: 100,
                  minSide: 300,
                  main: _chart(),
                  side: _attention(),
                ),
                const BusyPlacesCard(),
              ],
            ),
          ),
      ],
    );
  }

  // ------------------------------------------------------------------ stats
  Widget _stats() {
    final a = _thisWeek?.rides;
    final b = _lastWeek?.rides;
    (String, Tone)? ridesDelta;
    if (a != null && b != null) {
      if (b == 0) {
        ridesDelta = a == 0 ? ('0%', Tone.neutral) : ('+$a', Tone.success);
      } else {
        final p = ((a - b) * 100 / b).round();
        ridesDelta = (
          '${p > 0 ? '+' : ''}$p%',
          p > 0 ? Tone.success : (p < 0 ? Tone.danger : Tone.neutral),
        );
      }
    }
    final avg = _thisWeek?.avg;
    final lastAvg = _lastWeek?.avg;
    (String, Tone)? avgDelta;
    if (avg != null && lastAvg != null) {
      final d = double.parse((avg - lastAvg).toStringAsFixed(1));
      avgDelta = (
        '${d > 0 ? '+' : ''}${d.toStringAsFixed(1)}',
        d > 0 ? Tone.success : (d < 0 ? Tone.danger : Tone.neutral),
      );
    }
    (String, Tone)? newDelta(int? n) =>
        n == null ? null : ('+$n', n > 0 ? Tone.success : Tone.neutral);

    return WRow(
      minWidth: 210,
      children: [
        _StatCard(
          label: 'Rides completed',
          icon: Icons.directions_car_outlined,
          value: _n(_s.stats['rides_week']),
          delta: ridesDelta,
          note: 'vs last week',
        ),
        _StatCard(
          label: 'Verified drivers',
          icon: Icons.verified_user_outlined,
          value: _n(_s.stats['verified_drivers']),
          delta: newDelta(_newDrivers),
          note: _newDrivers == null ? 'total so far' : 'new this week',
        ),
        _StatCard(
          label: 'Registered students',
          icon: Icons.school_outlined,
          value: _n(_s.stats['students']),
          delta: newDelta(_newStudents),
          note: _newStudents == null ? 'total so far' : 'new this week',
        ),
        _StatCard(
          label: 'Avg people per trip',
          icon: Icons.groups_outlined,
          value: avg == null ? '-' : avg.toStringAsFixed(1),
          delta: avgDelta,
          note: 'vs last week',
        ),
      ],
    );
  }

  // ------------------------------------------------------------------ chart
  Widget _chart() {
    final thisWeek = (_s.stats['per_day'] as List? ?? const [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .map(
          (d) =>
              (d['day']?.toString() ?? '', (d['count'] as num?)?.toInt() ?? 0),
        )
        .toList();
    final days = _showLastWeek ? (_lastWeekDays ?? const []) : thisWeek;
    final total = days.fold<int>(0, (a, d) => a + d.$2);
    final today = DateTime.now();
    final end = _showLastWeek ? today.subtract(const Duration(days: 7)) : today;
    final start = end.subtract(const Duration(days: 6));

    return WCard(
      title: _showLastWeek ? 'Rides last week' : 'Rides this week',
      subtitle:
          '$total completed ride${total == 1 ? '' : 's'} · '
          '${wDayMonth(start)} – ${wDayMonth(end)}',
      trailing: PopupMenuButton<bool>(
        tooltip: 'Choose week',
        position: PopupMenuPosition.under,
        onSelected: (last) {
          setState(() => _showLastWeek = last);
          if (last) _loadLastWeek();
        },
        itemBuilder: (_) => const [
          PopupMenuItem(value: false, height: 38, child: Text('This week')),
          PopupMenuItem(value: true, height: 38, child: Text('Last week')),
        ],
        child: IgnorePointer(
          child: WButton(
            _showLastWeek ? 'Last week' : 'This week',
            trailingIcon: Icons.keyboard_arrow_down_rounded,
            kind: WButtonKind.secondary,
            height: 30,
            onPressed: () {},
          ),
        ),
      ),
      child: _showLastWeek && _lastWeekDays == null
          ? const WLoading(height: 220)
          : total == 0
          ? const SizedBox(
              height: 220,
              child: Center(
                child: WEmpty(
                  'No rides this week yet',
                  icon: Icons.bar_chart_rounded,
                ),
              ),
            )
          : _bars(days),
    );
  }

  Widget _bars(List<(String, int)> days) {
    final maxDay = days.fold<int>(0, (a, d) => d.$2 > a ? d.$2 : a);
    return Semantics(
      label: 'Bar chart of completed rides per day',
      child: Column(
        children: [
          SizedBox(
            height: 200,
            child: CustomPaint(
              painter: const _GridPainter(top: 20),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final d in days)
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, c) {
                          final top = d.$2 == maxDay && d.$2 > 0;
                          final frac = maxDay == 0 ? 0.0 : d.$2 / maxDay;
                          final w = (c.maxWidth * 0.6).clamp(6.0, 40.0);
                          return Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Text(
                                '${d.$2}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: top
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  color: top ? W.plum : W.muted,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Container(
                                width: w,
                                height: (180 * frac).clamp(3.0, 180.0),
                                decoration: BoxDecoration(
                                  color: top ? W.plum : W.plum100,
                                  borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(6),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (final d in days)
                Expanded(
                  child: Text(d.$1, textAlign: TextAlign.center, style: W.tiny),
                ),
            ],
          ),
        ],
      ),
    );
  }

  // -------------------------------------------------------------- attention
  Widget _attention() {
    final pending = _s.pending;
    final open = _s.openReports;
    final urgent = _s.urgentReports;
    final total = pending + open;
    return WCard(
      title: 'Needs your attention',
      subtitle: 'Tasks waiting for you today',
      trailing: total == 0
          ? const WBadge('All caught up', Tone.success, dot: false)
          : WBadge('$total to do', Tone.danger, dot: false),
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _attentionRow(
            icon: Icons.verified_user_outlined,
            tone: Tone.warning,
            title: 'Driver verifications',
            sub: pending == 0
                ? 'All caught up'
                : 'Waiting for review · oldest ${adminAgo(_s.stats['oldest_pending']).toLowerCase()}',
            count: pending,
            route: AdminRoutes.drivers,
            first: true,
          ),
          _attentionRow(
            icon: Icons.flag_outlined,
            tone: Tone.danger,
            title: 'Open reports',
            sub: open == 0
                ? 'No open reports'
                : (urgent == 0 ? 'None urgent' : '$urgent marked as urgent'),
            count: open,
            route: AdminRoutes.reports,
          ),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: W.divider)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: WButton(
                    'Pickup locations',
                    icon: Icons.location_on_outlined,
                    kind: WButtonKind.secondary,
                    onPressed: () => wGo(context, AdminRoutes.places),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: WButton(
                    'Announcement',
                    icon: Icons.campaign_outlined,
                    kind: WButtonKind.secondary,
                    onPressed: () => wGo(context, AdminRoutes.announcement),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _attentionRow({
    required IconData icon,
    required Tone tone,
    required String title,
    required String sub,
    required int count,
    required String route,
    bool first = false,
  }) {
    final (bg, fg, _) = toneColors(tone);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: first ? null : const Border(top: BorderSide(color: W.divider)),
      ),
      child: Material(
        color: Colors.white,
        child: InkWell(
          hoverColor: W.tableHead,
          onTap: () => wGo(context, route),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: Row(
              children: [
                WIconSquare(icon, bg: bg, fg: fg),
                const SizedBox(width: 12),
                Expanded(child: WTwoLine(title, sub, weight: FontWeight.w600)),
                const SizedBox(width: 8),
                Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: count == 0 ? W.subtle : fg,
                  ),
                ),
                const SizedBox(width: 6),
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: W.subtle,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 4 dashed horizontal grid lines behind the bars.
class _GridPainter extends CustomPainter {
  const _GridPainter({required this.top});
  final double top;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = W.divider
      ..strokeWidth = 1;
    final h = size.height - top;
    for (var i = 0; i < 4; i++) {
      final y = top + h * i / 4;
      for (double x = 0; x < size.width; x += 8) {
        canvas.drawLine(Offset(x, y), Offset(x + 4, y), p);
      }
    }
    canvas.drawLine(
      Offset(0, size.height - 0.5),
      Offset(size.width, size.height - 0.5),
      p,
    );
  }

  @override
  bool shouldRepaint(covariant _GridPainter old) => old.top != top;
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.label,
    required this.icon,
    required this.value,
    required this.delta,
    required this.note,
  });

  final String label;
  final IconData icon;
  final String value;
  final (String, Tone)? delta;
  final String note;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
    decoration: W.cardBox(),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: W.muted,
                ),
              ),
            ),
            Icon(icon, size: 16, color: W.subtle),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          value,
          style: const TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.52,
            color: W.ink,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            if (delta != null) ...[
              Container(
                height: 20,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: toneColors(delta!.$2).$1,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  delta!.$1,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: toneColors(delta!.$2).$2,
                  ),
                ),
              ),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                delta == null ? 'no data for last week' : note,
                overflow: TextOverflow.ellipsis,
                style: W.small,
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

class _SosBanner extends StatelessWidget {
  const _SosBanner({required this.alert});
  final Map<String, dynamic> alert;

  @override
  Widget build(BuildContext context) {
    final name = alert['student_name']?.toString().trim();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: W.dangerBg,
        borderRadius: BorderRadius.circular(W.rCard),
        border: Border.all(color: W.dangerBorder),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: W.red,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: W.red.withValues(alpha: 0.18),
                  spreadRadius: 4,
                ),
              ],
            ),
            child: const Text(
              'SOS',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Active SOS from ${name == null || name.isEmpty ? 'a student' : name}',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: W.dangerDark,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  '${sosRoute(alert)} · sent ${adminAgo(alert['created_at']).toLowerCase()}',
                  style: const TextStyle(fontSize: 12.5, color: W.danger),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          WButton(
            'View alert',
            trailingIcon: Icons.arrow_forward_rounded,
            kind: WButtonKind.red,
            onPressed: () =>
                wGo(context, AdminRoutes.sos(alert['id'].toString())),
          ),
        ],
      ),
    );
  }
}
