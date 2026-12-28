import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/utils/text_format.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../../core/widgets/nx_responsive.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../services/admin_service.dart';
import '../widgets/admin_widgets.dart';
import 'admin_account_screen.dart';
import 'admin_drivers_screens.dart';
import 'admin_locations_screen.dart';
import 'admin_reports_screens.dart';
import 'admin_safety_screen.dart';
import 'admin_sos_screen.dart';

/// Admin app: Dashboard · Drivers · Reports · Account
class AdminShell extends StatefulWidget {
  const AdminShell({super.key, this.initialIndex = 0});

  final int initialIndex;

  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  late final ValueNotifier<int> _tab = ValueNotifier(widget.initialIndex);
  int get _index => _tab.value;

  /// Desktop only: pages opened from a tab (e.g. Review Driver) open here,
  /// next to the sidebar, instead of covering the whole window.
  final _contentNav = GlobalKey<NavigatorState>();

  late final List<Widget> _pages = [
    AdminDashboardScreen(
      onOpenDrivers: () => _go(1),
      onOpenReports: () => _go(2),
    ),
    const AdminDriversScreen(),
    const AdminReportsScreen(),
    const AdminAccountScreen(),
  ];

  static const _items = [
    (Icons.home_outlined, Icons.home_rounded, 'Dashboard'),
    (Icons.verified_user_outlined, Icons.verified_user, 'Drivers'),
    (Icons.help_outline_rounded, Icons.help_rounded, 'Reports'),
    (Icons.person_outline_rounded, Icons.person_rounded, 'Account'),
  ];

  void _go(int i) {
    // Leave any page opened inside the content area, then switch tab.
    _contentNav.currentState?.popUntil((r) => r.isFirst);
    setState(() => _tab.value = i);
  }

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  Widget _tabs() => ValueListenableBuilder<int>(
    valueListenable: _tab,
    builder: (_, i, _) => IndexedStack(index: i, children: _pages),
  );

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) =>
          c.maxWidth >= kNxDesktopWidth ? _desktop(c.maxWidth) : _mobile(),
    );
  }

  // ---------------------------------------------------------------- desktop
  Widget _desktop(double width) {
    const sidebar = 248.0;
    return Scaffold(
      backgroundColor: Nx.page,
      body: Row(
        children: [
          _sidebar(sidebar),
          Expanded(
            child: ClipRect(
              child: AdminDesktop(
                width: width - sidebar,
                child: Navigator(
                  key: _contentNav,
                  onGenerateRoute: (_) =>
                      MaterialPageRoute(builder: (_) => _tabs()),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sidebar(double width) {
    return Container(
      width: width,
      color: Nx.purpleDark,
      child: SafeArea(
        right: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 28),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  SizedBox(
                    width: 112,
                    height: 72,
                    child: Image.asset(
                      'assets/images/nexride_logo.png',
                      fit: BoxFit.contain,
                      alignment: Alignment.centerLeft,
                      semanticLabel: 'NexRide',
                    ),
                  ),
                  const Spacer(),
                  const AdminBadge(),
                ],
              ),
            ),
            for (var i = 0; i < _items.length; i++) _sideItem(i),
            const Spacer(),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Text(
                'UPSI NexRide · Admin console',
                style: TextStyle(fontSize: 12, color: Nx.onPurpleMuted),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sideItem(int i) {
    final on = _index == i;
    final (icon, active, label) = _items[i];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: Material(
        color: on ? Colors.white.withValues(alpha: 0.16) : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _go(i),
          child: Semantics(
            selected: on,
            button: true,
            child: SizedBox(
              height: 48,
              child: Row(
                children: [
                  const SizedBox(width: 14),
                  Icon(
                    on ? active : icon,
                    size: 22,
                    color: on ? Colors.white : Nx.onPurpleMuted,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                      color: on ? Colors.white : Nx.onPurpleMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ----------------------------------------------------------------- mobile
  Widget _mobile() {
    return Scaffold(
      backgroundColor: Nx.page,
      body: _tabs(),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: Color(0xFFECECEE))),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 64,
            child: Row(
              children: [
                _item(Icons.home_outlined, Icons.home_rounded, 'Dashboard', 0),
                _item(
                  Icons.verified_user_outlined,
                  Icons.verified_user,
                  'Drivers',
                  1,
                ),
                _item(
                  Icons.help_outline_rounded,
                  Icons.help_rounded,
                  'Reports',
                  2,
                ),
                _item(
                  Icons.person_outline_rounded,
                  Icons.person_rounded,
                  'Account',
                  3,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _item(IconData icon, IconData active, String label, int i) {
    final on = _index == i;
    final c = on ? Nx.purpleDark : Nx.muted;
    return Expanded(
      child: InkWell(
        onTap: () => _go(i),
        child: Semantics(
          selected: on,
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Column(
              children: [
                Icon(on ? active : icon, color: c, size: 24),
                const SizedBox(height: 4),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                    color: c,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ===========================================================================
// Dashboard
// ===========================================================================

class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({
    super.key,
    this.onOpenDrivers,
    this.onOpenReports,
  });

  final VoidCallback? onOpenDrivers;
  final VoidCallback? onOpenReports;

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  final _service = AdminService();
  bool _loading = true;
  Map<String, dynamic> _s = {};
  ({int rides, double? avg})? _thisWeek;
  ({int rides, double? avg})? _lastWeek;
  List<Map<String, dynamic>> _sos = [];
  int _safety = 0;
  int? _places;
  Timer? _sosTimer;

  @override
  void initState() {
    super.initState();
    _load();
    // Check for new SOS alerts every 30 seconds.
    _sosTimer = Timer.periodic(const Duration(seconds: 30), (_) => _loadSos());
  }

  @override
  void dispose() {
    _sosTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadSos() async {
    try {
      final list = await _service.listSos();
      if (mounted) setState(() => _sos = list);
    } catch (_) {}
    try {
      final s = await _service.safetyAlerts();
      final n = s.where((a) => a['reviewed_at'] == null).length;
      if (mounted) setState(() => _safety = n);
    } catch (_) {}
  }

  Future<void> _openSafety() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const AdminSafetyAlertsScreen()),
    );
    await _loadSos();
  }

  Future<void> _openSos(Map<String, dynamic> a) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => AdminSosScreen(alert: a)));
    await _loadSos();
  }

  Future<void> _load() async {
    try {
      final s = await _service.stats();
      if (mounted) setState(() => _s = s);
      await _loadSos();
      final now = await _service.weekRides(0);
      final last = await _service.weekRides(1);
      final places = await _service.countLocations();
      if (mounted) setState(() => _places = places);
      if (mounted) {
        setState(() {
          _thisWeek = now;
          _lastWeek = last;
        });
      }
    } catch (e) {
      if (mounted) {
        debugPrint('Could not load dashboard: $e');
        showAppSnack(
          context,
          'Could not load dashboard. Please try again.',
          success: false,
        );
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _announce() async {
    final n = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _AnnounceSheet(onSend: _service.announce),
    );
    if (n != null && mounted) nxSuccess(context, 'Sent to $n students.');
  }

  String _n(dynamic v) {
    final x = (v as num?)?.toInt() ?? 0;
    final s = x.toString();
    return s.replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');
  }

  (String, Color)? _ridesTrend() {
    final a = _thisWeek?.rides;
    final b = _lastWeek?.rides;
    if (a == null || b == null) return null;
    if (b == 0) return a == 0 ? null : ('▲ $a more than last week', Nx.green);
    final p = ((a - b) * 100 / b).round();
    if (p == 0) return ('Same as last week', Nx.muted);
    return (
      '${p > 0 ? '▲' : '▼'} ${p.abs()}% vs last week',
      p > 0 ? Nx.green : Nx.red,
    );
  }

  (String, Color)? _avgTrend() {
    final a = _thisWeek?.avg;
    final b = _lastWeek?.avg;
    if (a == null || b == null) return null;
    final d = double.parse((a - b).toStringAsFixed(1));
    if (d == 0) return ('Same as last week', Nx.muted);
    return (
      '${d > 0 ? '▲' : '▼'} ${d.abs().toStringAsFixed(1)} vs last week',
      d > 0 ? Nx.green : Nx.red,
    );
  }

  @override
  Widget build(BuildContext context) {
    final pending = (_s['pending_verifications'] as num?)?.toInt() ?? 0;
    final open = (_s['open_reports'] as num?)?.toInt() ?? 0;
    final urgent = (_s['urgent_reports'] as num?)?.toInt() ?? 0;
    final perDay = (_s['per_day'] as List? ?? const [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final maxDay = perDay.fold<int>(
      0,
      (a, b) => ((b['count'] as num?)?.toInt() ?? 0) > a
          ? (b['count'] as num).toInt()
          : a,
    );
    final avg = _thisWeek?.avg;
    final desktop = AdminDesktop.of(context);
    final attention = _attentionCard(
      pending: pending,
      open: open,
      urgent: urgent,
    );
    final stats = [
      _stat(
        NxIcons.car,
        Nx.purpleSoft,
        _n(_s['rides_week']),
        'Rides Completed',
        _ridesTrend(),
      ),
      _stat(
        NxIcons.steering,
        Nx.tealSoft,
        _n(_s['verified_drivers']),
        'Verified Drivers',
        ('Total so far', Nx.faint),
      ),
      _stat(
        NxIcons.person,
        Nx.blueSoft,
        _n(_s['students']),
        'Registered Students',
        ('Total so far', Nx.faint),
      ),
      _stat(
        NxIcons.person,
        Nx.greenSoft,
        avg == null ? '-' : avg.toStringAsFixed(1),
        'Avg people per trip',
        _avgTrend(),
      ),
    ];
    final chart = Container(
      padding: const EdgeInsets.all(16),
      decoration: Nx.cardBox(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Expanded(
                child: Text(
                  'Rides per day',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Nx.ink,
                  ),
                ),
              ),
              Text(
                'Last 7 days',
                style: TextStyle(fontSize: 12, color: Nx.muted),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Semantics(
            label: 'Bar chart of completed rides per day for the last 7 days',
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final d in perDay) ...[
                  Expanded(child: _bar(d, maxDay)),
                  if (d != perDay.last) const SizedBox(width: 8),
                ],
              ],
            ),
          ),
        ],
      ),
    );

    return RefreshIndicator(
      color: Nx.purple,
      onRefresh: _load,
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          const AdminHeader(title: 'Dashboard'),
          Transform.translate(
            offset: const Offset(0, -24),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _loading
                  ? Container(
                      height: 200,
                      decoration: Nx.cardBox(),
                      alignment: Alignment.center,
                      child: const CircularProgressIndicator(color: Nx.purple),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final a in _sos.take(3)) ...[
                          AdminSosBanner(alert: a, onTap: () => _openSos(a)),
                          const SizedBox(height: 10),
                        ],
                        if (desktop) ...[
                          // Tasks and tools side by side.
                          IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(child: attention),
                                const SizedBox(width: 16),
                                Expanded(child: _toolsCard()),
                              ],
                            ),
                          ),
                          const SizedBox(height: 20),
                          const NxSectionTitle('This week'),
                          const SizedBox(height: 10),
                          AdminGrid(columns: 4, gap: 10, children: stats),
                          const SizedBox(height: 12),
                          chart,
                        ] else ...[
                          attention,
                          const SizedBox(height: 16),
                          const NxSectionTitle('This week'),
                          const SizedBox(height: 10),
                          AdminGrid(columns: 2, gap: 10, children: stats),
                          const SizedBox(height: 12),
                          chart,
                          const SizedBox(height: 16),
                          _toolsCard(),
                        ],
                        const SizedBox(height: 24),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }

  /// "Needs your attention": one card with a total and a row per task.
  Widget _attentionCard({
    required int pending,
    required int open,
    required int urgent,
  }) {
    final total = pending + open + _safety;
    return Container(
      decoration: Nx.cardBox(),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
            child: Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Needs your attention',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: Nx.ink,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Tasks waiting for you today',
                        style: TextStyle(fontSize: 12.5, color: Nx.muted),
                      ),
                    ],
                  ),
                ),
                total == 0
                    ? const NxPill(
                        'All caught up',
                        color: Nx.green,
                        background: Nx.greenSoft,
                      )
                    : NxPill(
                        '$total to do',
                        color: Nx.red,
                        background: Nx.redSoft,
                      ),
              ],
            ),
          ),
          const Divider(height: 1, color: Nx.line),
          _attentionRow(
            icon: NxIcons.shield,
            color: Nx.amber,
            bg: Nx.amberSoft,
            title: 'Driver verifications',
            sub: pending == 0
                ? 'All caught up'
                : 'Waiting for review · Oldest ${adminAgo(_s['oldest_pending']).toLowerCase()}',
            count: pending,
            onTap: widget.onOpenDrivers,
          ),
          const Divider(height: 1, color: Nx.line),
          _attentionRow(
            icon: NxIcons.question,
            color: Nx.red,
            bg: Nx.redSoft,
            title: 'Open reports',
            sub: open == 0
                ? 'No open reports'
                : (urgent == 0 ? 'None urgent' : '$urgent marked as urgent'),
            count: open,
            onTap: widget.onOpenReports,
          ),
          const Divider(height: 1, color: Nx.line),
          _attentionRow(
            icon: NxIcons.shield,
            color: Nx.red,
            bg: Nx.pinkSoft,
            title: 'Safety Alerts',
            sub: _safety == 0
                ? 'No new alerts'
                : '1 male + 1 female left in a car after a cancellation',
            count: _safety,
            onTap: _openSafety,
          ),
        ],
      ),
    );
  }

  Widget _attentionRow({
    required String icon,
    required Color color,
    required Color bg,
    required String title,
    required String sub,
    required int count,
    VoidCallback? onTap,
  }) => Material(
    color: Colors.white,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            NxIconTile(icon, background: bg, size: 44, iconSize: 32),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: Nx.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    sub,
                    style: const TextStyle(fontSize: 12.5, color: Nx.muted),
                  ),
                ],
              ),
            ),
            if (count > 0) ...[
              const SizedBox(width: 8),
              Container(
                constraints: const BoxConstraints(minWidth: 28),
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  '$count',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
            const SizedBox(width: 6),
            const Icon(Icons.chevron_right, size: 18, color: Nx.faint),
          ],
        ),
      ),
    ),
  );

  Widget _stat(
    String icon,
    Color bg,
    String value,
    String label,
    (String, Color)? trend,
  ) => Container(
    padding: const EdgeInsets.all(14),
    decoration: Nx.cardBox(),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        NxIconTile(icon, background: bg, size: 36, iconSize: 28, radius: 10),
        const SizedBox(height: 8),
        Text(
          value,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: Nx.ink,
          ),
        ),
        const SizedBox(height: 2),
        Text(label, style: const TextStyle(fontSize: 12.5, color: Nx.muted)),
        if (trend != null) ...[
          const SizedBox(height: 6),
          Text(
            trend.$1,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: trend.$2,
            ),
          ),
        ],
      ],
    ),
  );

  Widget _bar(Map<String, dynamic> d, int maxDay) {
    final c = (d['count'] as num?)?.toInt() ?? 0;
    final frac = maxDay == 0 ? 0.0 : c / maxDay;
    final top = c == maxDay && c > 0;
    return Column(
      children: [
        Text(
          '$c',
          style: const TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            color: Nx.subtle,
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 96,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: FractionallySizedBox(
              heightFactor: frac == 0 ? 0.03 : frac,
              widthFactor: 1,
              child: Container(
                decoration: BoxDecoration(
                  color: top ? Nx.purple : const Color(0xFFD2C3DB),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(6),
                    bottom: Radius.circular(2),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          d['day']?.toString() ?? '',
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: Nx.muted,
          ),
        ),
      ],
    );
  }

  Future<void> _openPlaces() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const AdminLocationsScreen()));
    final n = await _service.countLocations();
    if (mounted) setState(() => _places = n);
  }

  /// "Admin tools": pickup places and announcements as two big buttons.
  Widget _toolsCard() => Container(
    padding: const EdgeInsets.all(14),
    decoration: Nx.cardBox(),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Manage',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: Nx.ink,
          ),
        ),
        const SizedBox(height: 2),
        const Text(
          'Places and messages for all students',
          style: TextStyle(fontSize: 12.5, color: Nx.muted),
        ),
        const SizedBox(height: 12),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _tool(
                NxIcons.pin,
                Nx.purpleSoft,
                'Pickup locations',
                _places == null ? 'Add, edit, delete' : '$_places places',
                _openPlaces,
              ),
              const SizedBox(width: 10),
              _tool(
                NxIcons.bell,
                Nx.orangeSoft,
                'Announcement',
                'Notify everyone',
                _announce,
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _tool(
    String icon,
    Color bg,
    String title,
    String sub,
    VoidCallback onTap,
  ) => Expanded(
    child: Material(
      color: Nx.page,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
          child: Column(
            children: [
              NxIconTile(icon, background: bg, size: 52, iconSize: 38),
              const SizedBox(height: 8),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: Nx.ink,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                sub,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11.5, color: Nx.muted),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

// ===========================================================================
// New announcement sheet
// ===========================================================================

class _AnnounceSheet extends StatefulWidget {
  const _AnnounceSheet({required this.onSend});

  final Future<int> Function(String title, String message) onSend;

  @override
  State<_AnnounceSheet> createState() => _AnnounceSheetState();
}

class _AnnounceSheetState extends State<_AnnounceSheet> {
  final _title = TextEditingController();
  final _msg = TextEditingController();
  bool _sending = false;
  String? _error;

  bool get _ready =>
      _title.text.trim().isNotEmpty && _msg.text.trim().isNotEmpty;

  @override
  void dispose() {
    _title.dispose();
    _msg.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final n = await widget.onSend(
        nxSentence(_title.text.trim()),
        nxSentence(_msg.text.trim()),
      );
      if (mounted) Navigator.pop(context, n);
    } catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = 'Could not send. Check your connection and try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Nx.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Row(
                children: [
                  NxIconTile(
                    NxIcons.bell,
                    background: Nx.orangeSoft,
                    size: 44,
                    iconSize: 30,
                  ),
                  SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'New announcement',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: Nx.ink,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Sent to all students as a notification',
                          style: TextStyle(fontSize: 12.5, color: Nx.muted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _field('Title', _title, 60, 'e.g. Heavy rain this evening', 1),
              const SizedBox(height: 12),
              _field(
                'Message',
                _msg,
                300,
                'What should every student know?',
                4,
              ),
              if (_ready) ...[
                const SizedBox(height: 14),
                const Text(
                  'PREVIEW',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                    color: Nx.muted,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Nx.page,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const NxIconTile(
                        NxIcons.bell,
                        background: Nx.orangeSoft,
                        size: 36,
                        iconSize: 24,
                        radius: 10,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              nxSentence(_title.text.trim()),
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: Nx.ink,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              nxSentence(_msg.text.trim()),
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: Nx.subtle,
                                height: 1.4,
                              ),
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'Just now',
                              style: TextStyle(fontSize: 11, color: Nx.faint),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Nx.red,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              SizedBox(
                height: 52,
                child: ElevatedButton(
                  onPressed: _ready && !_sending ? _send : null,
                  style: nxPrimaryButton(background: Nx.purpleDark),
                  child: _sending
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text('Send to all students'),
                ),
              ),
              TextButton(
                onPressed: _sending ? null : () => Navigator.pop(context),
                style: TextButton.styleFrom(
                  foregroundColor: Nx.subtle,
                  minimumSize: const Size.fromHeight(44),
                ),
                child: const Text(
                  'Cancel',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _field(
    String label,
    TextEditingController c,
    int max,
    String hint,
    int lines,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Color(0xFF3F3F46),
              ),
            ),
          ),
          Text(
            '${c.text.length} / $max',
            style: const TextStyle(fontSize: 12, color: Nx.faint),
          ),
        ],
      ),
      const SizedBox(height: 6),
      TextField(
        controller: c,
        maxLength: max,
        minLines: lines,
        maxLines: lines,
        textCapitalization: TextCapitalization.sentences,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          hintText: hint,
          counterText: '',
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Nx.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Nx.purple, width: 1.5),
          ),
        ),
      ),
    ],
  );
}
