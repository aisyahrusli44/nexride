import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/admin/services/admin_service.dart' show adminAgo;
import '../services/admin_session.dart';
import '../theme/admin_theme.dart';
import '../widgets/admin_layout.dart';
import '../widgets/common.dart';

/// Manage → Users: every student, their record, and penalties.
/// Data: admin_users / admin_user_detail / apply_penalty
/// (2026_12_24_h_p6_users_penalties.sql).
class UsersPage extends StatefulWidget {
  const UsersPage({super.key});

  @override
  State<UsersPage> createState() => _UsersPageState();
}

class _UsersPageState extends State<UsersPage> {
  static const _filters = ['all', 'passengers', 'drivers', 'suspended', 'banned'];
  static const _pageSize = 50;

  final _db = Supabase.instance.client;
  final _search = TextEditingController();
  Timer? _debounce;

  int _tab = 0;
  bool _loading = true;
  bool _refreshing = false;
  bool _more = false;
  String? _error;
  List<Map<String, dynamic>> _rows = [];
  int _total = 0;
  Map<String, dynamic> _kpi = {};

  @override
  void initState() {
    super.initState();
    final c = AdminSession.instance.cache['users'];
    if (c is List && c.length == 3) {
      _rows = c[0] as List<Map<String, dynamic>>;
      _total = c[1] as int;
      _kpi = c[2] as Map<String, dynamic>;
      _loading = false;
      _refreshing = true;
    }
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool more = false}) async {
    try {
      final r = await _db.rpc('admin_users', params: {
        'p_filter': _filters[_tab],
        'p_search': _search.text.trim().isEmpty ? null : _search.text.trim(),
        'p_limit': _pageSize,
        'p_offset': more ? _rows.length : 0,
      });
      final m = Map<String, dynamic>.from(r as Map);
      final rows = List<Map<String, dynamic>>.from(
        ((m['rows'] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)),
      );
      final total = (m['total'] as num?)?.toInt() ?? rows.length;
      final kpi = Map<String, dynamic>.from((m['kpis'] as Map?) ?? const {});
      final all = more ? [..._rows, ...rows] : rows;
      if (_tab == 0 && _search.text.trim().isEmpty && !more) {
        AdminSession.instance.cache['users'] = [all, total, kpi];
      }
      if (!mounted) return;
      setState(() {
        _rows = all;
        _total = total;
        _kpi = kpi;
        _error = null;
        _loading = false;
        _refreshing = false;
        _more = false;
      });
    } catch (e) {
      debugPrint('Users load failed: $e');
      if (!mounted) return;
      setState(() {
        _error = "Couldn't load Users. Try again.";
        _loading = false;
        _refreshing = false;
        _more = false;
      });
    }
  }

  Future<void> _open(Map<String, dynamic> u) async {
    await wOpen<void>(context, AdminRoutes.user(u['id'].toString()), arguments: u);
    if (mounted) _load(); // a penalty may have changed the row
  }

  // ------------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    final k = _kpi;
    int n(String key) => (k[key] as num?)?.toInt() ?? 0;
    return AdminPage(
      route: AdminRoutes.users,
      refreshing: _refreshing,
      crumbs: const [Crumb('Manage'), Crumb('Users')],
      children: [
        const WPageHeader(
          title: 'Users',
          description:
              'Every NexRide student: their rides, ratings, warnings and No-shows. '
              'Warn, suspend or ban with a reason. 3 warnings in 90 days lead to a 7-day suspension.',
        ),
        WRow(
          minWidth: 180,
          children: [
            _kpiCard('All users', '${n('total')}', '${n('drivers')} drivers · ${n('passengers')} passengers',
                Icons.people_alt_outlined, Tone.plum),
            _kpiCard('Warned (90 days)', '${n('warned_90d')}', 'At least 1 warning', Icons.flag_outlined,
                Tone.warning),
            _kpiCard('Suspended', '${n('suspended')}', "Can't book or offer", Icons.pause_circle_outline_rounded,
                Tone.danger),
            _kpiCard('Banned', '${n('banned')}', 'Blocked accounts', Icons.block_rounded, Tone.neutral),
          ],
        ),
        if (_error != null)
          WCard(
            child: Row(
              children: [
                Expanded(child: WResultBox(_error!, success: false)),
                const SizedBox(width: 12),
                WButton('Retry', kind: WButtonKind.secondary, onPressed: () {
                  setState(() => _loading = true);
                  _load();
                }),
              ],
            ),
          )
        else
          WCard(
              padding: EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    child: WTabs(
                      labels: const ['All', 'Passengers', 'Drivers', 'Suspended', 'Banned'],
                      counts: [n('total'), n('passengers'), n('drivers'), n('suspended'), n('banned')],
                      index: _tab,
                      onChanged: (i) {
                        setState(() {
                          _tab = i;
                          _loading = true;
                        });
                        _load();
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 18, 4),
                    child: WField(
                      label: 'Search',
                      controller: _search,
                      hint: 'Name, UPSI email or phone',
                      onChanged: (_) {
                        _debounce?.cancel();
                        _debounce = Timer(const Duration(milliseconds: 350), () {
                          setState(() => _loading = true);
                          _load();
                        });
                      },
                    ),
                  ),
                  if (_loading)
                    const WLoading()
                  else ...[
                    WTable(
                      minWidth: 820,
                      empty: 'No users match.',
                      columns: const [
                        WColumn('User', flex: 5),
                        WColumn('Role', flex: 2),
                        WColumn('Phone', flex: 3),
                        WColumn('Rating', flex: 2),
                        WColumn('Status', flex: 2),
                        WColumn('', flex: 2, alignEnd: true),
                      ],
                      rows: [
                        for (final u in _rows)
                          WTableRow(
                            onTap: () => _open(u),
                            cells: [
                              Row(
                                children: [
                                  WAvatar(u['full_name']?.toString() ?? 'User', size: 28),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: WLinkTwoLine(
                                      u['full_name']?.toString() ?? 'User',
                                      u['email']?.toString() ?? '',
                                      onTap: () => _open(u),
                                    ),
                                  ),
                                ],
                              ),
                              WCell(u['is_driver'] == true ? 'Driver' : 'Passenger'),
                              WCell((u['phone'] ?? '-').toString()),
                              WCell(u['rating'] == null ? '-' : '★ ${u['rating']}'),
                              userStatusBadge(u),
                              WViewDetails(onPressed: () => _open(u)),
                            ],
                          ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
                      child: Row(
                        children: [
                          Text('Showing ${_rows.length} of $_total', style: W.small.copyWith(color: W.muted)),
                          const Spacer(),
                          if (_rows.length < _total)
                            WButton('Load More', kind: WButtonKind.secondary, busy: _more, onPressed: () {
                              setState(() => _more = true);
                              _load(more: true);
                            }),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
      ],
    );
  }

  Widget _kpiCard(String label, String value, String note, IconData icon, Tone tone) {
    final (bg, fg, _) = toneColors(tone);
    return WCard(
      child: Row(
        children: [
          WIconSquare(icon, bg: bg, fg: fg, size: 38),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: W.caption),
                const SizedBox(height: 2),
                Text(value, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: W.ink)),
                Text(note, style: W.small.copyWith(color: W.muted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Widget userStatusBadge(Map<String, dynamic> u) => switch (u['block_status']) {
  'banned' => const WBadge('Banned', Tone.neutral),
  'suspended' => const WBadge('Suspended', Tone.danger),
  _ => ((u['warnings_90d'] as num?) ?? 0) > 0
      ? WBadge('Warned ×${u['warnings_90d']}', Tone.warning)
      : const WBadge('Active', Tone.success),
};

// ===========================================================================
// /users/:id — one student's record + Take Action
// ===========================================================================

class UserDetailsPage extends StatefulWidget {
  const UserDetailsPage({super.key, required this.id, this.initial});

  final String id;

  /// The list row, so the page shows at once (null when opened from a link).
  final Map<String, dynamic>? initial;

  @override
  State<UserDetailsPage> createState() => _UserDetailsPageState();
}

class _UserDetailsPageState extends State<UserDetailsPage> {
  final _db = Supabase.instance.client;
  final _reason = TextEditingController();

  late Map<String, dynamic>? _u = widget.initial;
  Map<String, dynamic>? _detail;
  String? _error;
  String _action = 'warning';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (_u != null && _blocked) _action = 'lift';
    _load();
    _loadRides();
  }

  /// Ride History (Item 54): rides as Driver and as Passenger.
  List<Map<String, dynamic>>? _rides;

  Future<void> _loadRides() async {
    try {
      final r = await _db.rpc('admin_user_rides', params: {'p_user': widget.id});
      if (mounted) setState(() => _rides = List<Map<String, dynamic>>.from(r as List));
    } catch (e) {
      debugPrint('admin_user_rides: $e');
      if (mounted) setState(() => _rides = const []);
    }
  }

  Widget _rideStatusChip(String? st) {
    final (label, fg, bg) = switch (st) {
      'completed' => ('Completed', const Color(0xFF15803D), const Color(0xFFDCFCE7)),
      'cancelled' => ('Cancelled', const Color(0xFFDC2626), const Color(0xFFFEE2E2)),
      'no_show' => ('No-show', const Color(0xFFDC2626), const Color(0xFFFEE2E2)),
      'driver_no_show' => ('Driver No-show', const Color(0xFFDC2626), const Color(0xFFFEE2E2)),
      'expired' => ('Expired', W.muted, const Color(0xFFF4F4F5)),
      'accepted' || 'available' || 'full' || 'scheduled' => ('Upcoming', const Color(0xFF1D4ED8), const Color(0xFFDBEAFE)),
      'pending' => ('Pending', const Color(0xFFB45309), const Color(0xFFFEF3C7)),
      'on_the_way' || 'arrived' || 'started' => ('Live', const Color(0xFF6A2C91), const Color(0xFFEFE8F4)),
      _ => (st == null || st.isEmpty ? '-' : st[0].toUpperCase() + st.substring(1).replaceAll('_', ' '), W.muted, const Color(0xFFF4F4F5)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: fg)),
    );
  }

  Future<void> _openRide(Map<String, dynamic> ride) async {
    List<Map<String, dynamic>>? people;
    String? err;
    try {
      final r = await _db.rpc('admin_ride_people', params: {'p_ride': ride['ride_id'].toString()});
      people = List<Map<String, dynamic>>.from(r as List);
    } catch (e) {
      debugPrint('admin_ride_people: $e');
      err = "Couldn't load this ride.";
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Ride ${ride['ride_code']} · ${ride['route']}'),
        content: SizedBox(
          width: 560,
          child: err != null
              ? Text(err, style: const TextStyle(color: Color(0xFFDC2626)))
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final p in people!)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${p['name'] ?? '-'} · ${p['role']}', style: W.body.copyWith(fontWeight: FontWeight.w700)),
                                  Text('${p['pickup'] ?? '-'} → ${p['dropoff'] ?? '-'}', style: W.small.copyWith(color: W.muted)),
                                ],
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                p['role'] == 'Driver'
                                    ? ''
                                    : 'RM ${((p['fare'] as num?) ?? 0).toStringAsFixed(2)} · ${_payLabel(p['payment_status']?.toString())}',
                                style: W.small,
                              ),
                            ),
                            _rideStatusChip(p['booking_status']?.toString()),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Close'))],
      ),
    );
  }

  String _payLabel(String? s) => switch (s) {
        'paid' || 'confirmed' || 'driver_confirmed' => 'Paid',
        'rider_marked_paid' => 'Marked Paid',
        'overdue' => 'Overdue',
        'disputed' => 'Not Received',
        null || '' => 'Not Paid',
        _ => s[0].toUpperCase() + s.substring(1).replaceAll('_', ' '),
      };

  Widget _rideHistoryCard() => WCard(
        title: 'Ride History',
        subtitle: 'Click a ride to see everyone in it',
        child: _rides == null
            ? const WLoading()
            : _rides!.isEmpty
            ? Text('No rides yet.', style: W.small.copyWith(color: W.muted))
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final r in _rides!)
                    InkWell(
                      onTap: () => _openRide(r),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 90,
                              child: Text('${r['ride_code']}',
                                  style: W.body.copyWith(color: W.plum, fontWeight: FontWeight.w700)),
                            ),
                            SizedBox(width: 110, child: Text(_date(r['departure_time']), style: W.small)),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${r['route']}', style: W.body, maxLines: 1, overflow: TextOverflow.ellipsis),
                                  Text('${r['role_label']}', style: W.small.copyWith(color: W.muted)),
                                ],
                              ),
                            ),
                            SizedBox(
                              width: 80,
                              child: Text('RM ${((r['fare'] as num?) ?? 0).toStringAsFixed(2)}', style: W.small),
                            ),
                            _rideStatusChip(r['status']?.toString()),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
      );

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  bool get _blocked => _u?['block_status'] != null;

  String get _first {
    final n = (_u?['full_name'] ?? 'User').toString().trim();
    return n.isEmpty ? 'User' : n.split(' ').first;
  }

  Future<void> _load() async {
    try {
      final r = await _db.rpc('admin_user_detail', params: {'p_user': widget.id});
      final d = Map<String, dynamic>.from(r as Map);
      if (!mounted) return;
      setState(() {
        _detail = d;
        if (d['user'] is Map) _u = Map<String, dynamic>.from(d['user'] as Map);
        _error = _u == null ? "This user couldn't be found." : null;
      });
    } catch (e) {
      debugPrint('User detail failed: $e');
      if (!mounted) return;
      setState(() => _error = _u == null ? "Couldn't load this user. Try again." : null);
    }
  }

  Future<void> _apply() async {
    final u = _u;
    if (u == null || _busy) return;
    final reason = _reason.text.trim();
    if (reason.isEmpty) return wError(context, 'Write a reason first.');
    setState(() => _busy = true);
    try {
      await _db.rpc('apply_penalty', params: {
        'p_user': u['id'],
        'p_kind': _action,
        'p_reason': reason,
      });
      if (!mounted) return;
      final name = _first;
      wSuccess(context, switch (_action) {
        'warning' => 'Warning Sent to $name.',
        'suspension' => '$name Suspended for 7 Days.',
        'ban' => '$name Banned.',
        _ => "$name's Account Restored.",
      });
      _reason.clear();
      await _load();
    } on PostgrestException catch (e) {
      debugPrint('apply_penalty failed: ${e.message}');
      if (mounted) {
        wError(context, e.hint == 'nexride_user' ? e.message : 'Could not save. Try again.');
      }
    } catch (e) {
      debugPrint('apply_penalty failed: $e');
      if (mounted) wError(context, 'Could not save. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _back() => wBack(context, AdminRoutes.users);

  @override
  Widget build(BuildContext context) {
    final u = _u;
    final name = u?['full_name']?.toString() ?? 'User';
    return AdminPage(
      route: AdminRoutes.users,
      refreshing: u != null && _detail == null && _error == null,
      crumbs: [
        const Crumb('Manage'),
        const Crumb('Users', AdminRoutes.users),
        Crumb(u == null ? 'User' : name),
      ],
      children: [
        WBackButton('Back to Users', onPressed: _back),
        if (u == null)
          WCard(
            child: _error == null
                ? const WLoading()
                : Row(
                    children: [
                      Expanded(child: WResultBox(_error!, success: false)),
                      const SizedBox(width: 12),
                      WButton('Retry', kind: WButtonKind.secondary, onPressed: () {
                        setState(() => _error = null);
                        _load();
                      }),
                    ],
                  ),
          )
        else
          WDetailsLayout(main: _info(u), side: _actionCard(u)),
      ],
    );
  }

  // ------------------------------------------------------------- left side

  Widget _info(Map<String, dynamic> u) {
    final d = _detail;
    final email = u['email']?.toString() ?? '';
    final matric = email.contains('@') ? email.split('@').first.toUpperCase() : '';
    final eco = Map<String, dynamic>.from((d?['eco'] as Map?) ?? const {});
    final penalties = ((d?['penalties'] as List?) ?? const [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final vehicle = Map<String, dynamic>.from((d?['vehicle'] as Map?) ?? const {});
    final contact = Map<String, dynamic>.from((d?['emergency_contact'] as Map?) ?? const {});
    final isDriver = u['is_driver'] == true;
    String n(dynamic v) => v == null ? '-' : '$v';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: W.gap,
      children: [
        WCard(
          child: Row(
            children: [
              WAvatar(u['full_name']?.toString() ?? 'User', size: 52),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          u['full_name']?.toString() ?? 'User',
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: W.ink),
                        ),
                        userStatusBadge(u),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        if (matric.isNotEmpty) matric,
                        if (email.isNotEmpty) email,
                        if ((u['phone'] ?? '').toString().isNotEmpty) u['phone'].toString(),
                      ].join(' · '),
                      style: W.small,
                    ),
                    Text(
                      [
                        switch (u['gender']) { 'female' => 'Female', 'male' => 'Male', _ => 'Gender not set' },
                        'Joined ${adminAgo(u['created_at'])}',
                      ].join(' · '),
                      style: W.small,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (u['block_status'] == 'suspended' && u['block_ends'] != null)
          WResultBox('Suspended until ${_date(u['block_ends'])}.', success: false),
        WRow(
          minWidth: 130,
          gap: 10,
          children: [
            _stat('Rides Given', n(u['rides_given'])),
            _stat('Rides Taken', n(u['rides_taken'])),
            _stat('Rating', u['rating'] == null ? '-' : '★ ${u['rating']}'),
            _stat('Reports', n(u['reports'])),
            _stat('Warnings (90 Days)', n(u['warnings_90d'])),
            _stat('No-shows (30 Days)', n(u['no_shows_30d'])),
            _stat('Late Cancels (30 Days)', d == null ? '-' : n(d['late_cancels_30d'])),
            _stat('Eco Points', eco.isEmpty ? '-' : n(eco['points_30d'])),
          ],
        ),
        WCard(
          title: 'Details',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _line('Role', isDriver ? 'Verified Driver' : 'Passenger'),
              _line(
                'Vehicle',
                vehicle.isEmpty
                    ? (isDriver ? '-' : 'No vehicle')
                    : [
                        [vehicle['color'], vehicle['vehicle_model']]
                            .where((x) => x != null && '$x'.isNotEmpty)
                            .join(' '),
                        vehicle['registration_number'],
                        if (vehicle['seat_capacity'] != null) '${vehicle['seat_capacity']} Seats',
                      ].where((x) => x != null && '$x'.isNotEmpty).join(' · '),
              ),
              _line('Eco Badge', isDriver ? _ecoText(eco) : '-'),
              _line(
                'Emergency Contact',
                contact.isEmpty
                    ? 'Not set'
                    : [
                        contact['name'],
                        contact['relationship'],
                        contact['phone'],
                      ].where((x) => x != null && '$x'.isNotEmpty).join(' · '),
              ),
              if (d?['wallet_balance'] != null)
                _line('Driver Wallet', 'RM ${(d!['wallet_balance'] as num).toStringAsFixed(2)}'),
            ],
          ),
        ),
        _rideHistoryCard(),
        WCard(
          title: 'Account History',
          subtitle: 'Warnings, suspensions, bans and lifts',
          child: d == null
              ? const WLoading()
              : penalties.isEmpty
              ? Text('No warnings, suspensions or bans.', style: W.small.copyWith(color: W.muted))
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final p in penalties)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _kindBadge(p['kind']?.toString()),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(p['reason']?.toString() ?? '-', style: W.body),
                                  Text(
                                    '${p['by']}${p['auto'] == true ? ' (automatic)' : ''} · ${_date(p['created_at'])}'
                                    '${p['ends_at'] != null ? ' · Ends ${_date(p['ends_at'])}' : ''}'
                                    '${p['lifted_at'] != null ? ' · Lifted' : ''}',
                                    style: W.small.copyWith(color: W.muted),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  // ------------------------------------------------------------ right side

  Widget _actionCard(Map<String, dynamic> u) {
    final first = _first;
    final blocked = _blocked;
    final actions = <(String, String)>[
      if (!blocked) ('warning', 'Warning'),
      if (!blocked) ('suspension', 'Suspend'),
      if (u['block_status'] != 'banned') ('ban', 'Ban'),
      if (blocked) ('lift', 'Lift'),
    ];
    if (!actions.any((a) => a.$1 == _action)) _action = actions.first.$1;

    final hint = switch (_action) {
      'warning' => '$first gets a warning notification. 3 warnings in 90 days lead to a 7-day suspension.',
      'suspension' => "$first can't book or offer rides for 7 days. Their Eco Badge is held one level lower for 30 days.",
      'ban' => "$first's account is blocked, their Eco Badge is removed and driver status is revoked.",
      _ => '$first can book and offer rides again straight away.',
    };
    final confirm = switch (_action) {
      'warning' => 'Send Warning',
      'suspension' => 'Suspend $first for 7 Days',
      'ban' => 'Ban $first',
      _ => 'Lift Penalty',
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: W.gap,
      children: [
        WCard(
          title: 'Take Action',
          subtitle: 'A reason is required and is sent to $first.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              WSegmented<String>(
                items: actions,
                value: _action,
                selectedColor: (v) => v == 'ban' || v == 'suspension' ? W.danger : null,
                onChanged: (v) => setState(() => _action = v),
              ),
              const SizedBox(height: 10),
              Text(hint, style: W.small.copyWith(color: W.text2, height: 1.45)),
              const SizedBox(height: 12),
              WField(
                label: 'Reason (Required)',
                controller: _reason,
                hint: 'e.g. Did not show up for 3 booked rides',
                maxLength: 200,
              ),
              const SizedBox(height: 10),
              WButton(
                confirm,
                kind: _action == 'lift'
                    ? WButtonKind.success
                    : (_action == 'warning' ? WButtonKind.primary : WButtonKind.danger),
                expand: true,
                busy: _busy,
                onPressed: _busy ? null : _apply,
              ),
            ],
          ),
        ),
        WCard(
          title: 'Penalty Rules',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: const [
              _Rule('Warning: the student gets a notification with your reason.'),
              _Rule('3 Warnings in 90 Days lead to an automatic 7-day Suspension.'),
              _Rule("Suspension: can't book or offer rides for 7 Days. Eco Badge is held one level lower for 30 Days."),
              _Rule('Ban: the account is blocked, the Eco Badge is removed and driver status is revoked.'),
              _Rule('Lift: ends an active Suspension or Ban straight away.'),
            ],
          ),
        ),
      ],
    );
  }

  // ------------------------------------------------------------------ bits

  String _ecoText(Map<String, dynamic> eco) {
    if (eco.isEmpty) return '-';
    String name(String? k) => switch (k) {
      'starter' => 'Eco Starter',
      'advocate' => 'Eco Advocate',
      'champion' => 'Eco Champion',
      _ => 'No Badge',
    };
    final level = name(eco['level']?.toString());
    if (eco['banned'] == true) return 'Removed (banned)';
    if (eco['held_until'] != null) {
      return '$level · held (earned ${name(eco['earned_level']?.toString())}) until ${_date(eco['held_until'])}';
    }
    return '$level · ${eco['points_30d'] ?? 0} Eco Points';
  }

  Widget _kindBadge(String? k) => switch (k) {
    'ban' => const WBadge('Ban', Tone.neutral),
    'suspension' => const WBadge('Suspension', Tone.danger),
    'lift' => const WBadge('Lifted', Tone.success),
    _ => const WBadge('Warning', Tone.warning),
  };

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  String _date(dynamic v) {
    final t = DateTime.tryParse(v?.toString() ?? '')?.toLocal();
    if (t == null) return '-';
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '${t.day} ${_months[t.month - 1]} ${t.year}, $h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  Widget _stat(String label, String value) => Container(
    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: W.border),
      borderRadius: BorderRadius.circular(W.rCard),
    ),
    child: Column(
      children: [
        Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: W.ink)),
        const SizedBox(height: 2),
        Text(label, textAlign: TextAlign.center, style: W.caption),
      ],
    ),
  );

  Widget _line(String k, String v) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 160, child: Text(k, style: W.small.copyWith(color: W.muted))),
        Expanded(child: Text(v, style: W.body)),
      ],
    ),
  );
}

class _Rule extends StatelessWidget {
  const _Rule(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Padding(
        padding: EdgeInsets.only(top: 6, right: 8),
        child: Icon(Icons.circle, size: 5, color: W.muted),
      ),
      Expanded(child: Text(text, style: W.small.copyWith(color: W.text2, height: 1.45))),
    ],
  );
}
