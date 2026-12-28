import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/admin_session.dart';
import '../theme/admin_theme.dart';
import '../widgets/admin_layout.dart';
import '../widgets/canvas.dart';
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

  /// Rating filter: 0 All Ratings, 1 ★ 4.5+, 2 ★ 3.0 – 4.4, 3 Below ★ 3.0.
  int _rating = 0;
  static const _ratingLabels = ['All Ratings', '★ 4.5+', '★ 3.0 – 4.4', 'Below ★ 3.0'];

  bool _ratingOk(Map<String, dynamic> u) {
    if (_rating == 0) return true;
    final r = (u['rating'] as num?)?.toDouble();
    if (r == null) return false;
    return switch (_rating) {
      1 => r >= 4.5,
      2 => r >= 3.0 && r < 4.5,
      _ => r < 3.0,
    };
  }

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
      _loadMatrics(rows);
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
          _listCard(n),
      ],
    );
  }

  void _searchChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      setState(() => _loading = true);
      _load();
    });
  }

  /// Saved Matric No. per user id (profiles.matric_no).
  final Map<String, String> _matrics = {};

  Future<void> _loadMatrics(List<Map<String, dynamic>> rows) async {
    final ids = [for (final u in rows) u['id']?.toString()].whereType<String>().toList();
    if (ids.isEmpty) return;
    try {
      final r = await _db.rpc('admin_user_matrics', params: {'p_ids': ids});
      if (!mounted) return;
      setState(() {
        for (final m in (r as List)) {
          final row = Map<String, dynamic>.from(m as Map);
          _matrics[row['id'].toString()] = row['matric_no'].toString();
        }
      });
    } catch (e) {
      debugPrint('admin_user_matrics: $e');
    }
  }

  /// "D20231077777 · Joined Dec 2026".
  String _rowSub(Map<String, dynamic> u) {
    final saved = _matrics[u['id']?.toString()] ?? u['matric_no']?.toString().trim() ?? '';
    final matric = saved.isNotEmpty ? saved.toUpperCase() : matricFromUpsi(u['email']?.toString());
    return [if (matric.isNotEmpty) matric, 'Joined ${cMonth(u['created_at'])}'].join(' · ');
  }

  Widget _listCard(int Function(String) n) {
    final shown = _rows.where(_ratingOk).toList();
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: C.border),
        boxShadow: C.shadow,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CTabs(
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
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.divider))),
            child: LayoutBuilder(
              builder: (context, c) {
                final chips = Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (var i = 0; i < _ratingLabels.length; i++)
                      _RatingChip(
                        _ratingLabels[i],
                        selected: _rating == i,
                        onTap: () => setState(() => _rating = i),
                      ),
                  ],
                );
                final search = CSearch(
                  hint: 'Search name, matric no. or email',
                  controller: _search,
                  onChanged: _searchChanged,
                );
                // Search box min 220 + the 4 chips (~390) on one line.
                if (c.maxWidth < 640) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 10,
                    children: [search, chips],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: search),
                    const SizedBox(width: 12),
                    chips,
                  ],
                );
              },
            ),
          ),
          if (_loading)
            const WLoading()
          else ...[
            CTable(
              empty: 'No users match.',
              columns: const [
                CCol('User', flex: 1.8, minWidth: 200),
                CCol('Role', flex: 1.1, minWidth: 120),
                CCol('Phone', width: 120),
                CCol('Rating', width: 70),
                CCol('Status', width: 100),
                CCol('', width: 116, alignEnd: true),
              ],
              rows: [
                for (final u in shown)
                  WTableRow(
                    onTap: () => _open(u),
                    cells: [
                      CPerson(u['full_name']?.toString() ?? 'User', _rowSub(u), onTap: () => _open(u)),
                      CText(u['is_driver'] == true ? 'Verified Driver' : 'Passenger'),
                      CText((u['phone'] ?? '-').toString()),
                      CText(u['rating'] == null ? '-' : '★ ${u['rating']}', weight: FontWeight.w500),
                      userStatusChip(u),
                      CViewDetails(onPressed: () => _open(u)),
                    ],
                  ),
              ],
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.divider))),
              child: Row(
                children: [
                  Expanded(
                    child: CFooterText(
                      _rating == 0
                          ? 'Showing ${_rows.length} of $_total users'
                          : 'Showing ${shown.length} with ${_ratingLabels[_rating]} (of ${_rows.length} loaded)',
                    ),
                  ),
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

/// The Matric No. of a UPSI siswa email: the part before "@", uppercased
/// (d20231077777@siswa.upsi.edu.my -> D20231077777). '' for other emails.
String matricFromUpsi(String? email) {
  final e = (email ?? '').trim();
  if (!e.toLowerCase().endsWith('@siswa.upsi.edu.my')) return '';
  return e.substring(0, e.indexOf('@')).toUpperCase();
}

/// Status chip in the canvas colours (Users list + details).
Widget userStatusChip(Map<String, dynamic> u) => switch (u['block_status']) {
  'banned' => const CChip('Banned', CTone.banned),
  'suspended' => const CChip('Suspended', CTone.red),
  _ => ((u['warnings_90d'] as num?) ?? 0) > 0
      ? CChip('Warned ×${u['warnings_90d']}', CTone.amber)
      : const CChip('Active', CTone.green),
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
  bool _reasonMissing = false;

  @override
  void initState() {
    super.initState();
    if (_u != null && _blocked) _action = 'lift';
    _load();
    _loadRides();
    _loadUnpaid();
    _loadMatric();
  }

  /// profiles.matric_no; the server fills it from the UPSI email when empty.
  String? _matric;

  Future<void> _loadMatric() async {
    try {
      final r = await _db.rpc('admin_user_matric', params: {'p_user': widget.id});
      if (mounted) setState(() => _matric = r?.toString() ?? '');
    } catch (e) {
      debugPrint('admin_user_matric: $e');
    }
  }

  /// Unpaid (overdue) fares as a Passenger. Null until
  /// 2026_12_28_a_item55_unpaid.sql is run, then the tile shows "-".
  int? _unpaid;

  Future<void> _loadUnpaid() async {
    try {
      final r = await _db.rpc('admin_user_unpaid', params: {'p_user': widget.id});
      if (mounted) setState(() => _unpaid = (r as num?)?.toInt() ?? 0);
    } catch (e) {
      debugPrint('admin_user_unpaid: $e');
    }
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

  Widget _rideStatusChip(String? st) => switch (st) {
    'completed' => const CChip('Completed', CTone.green),
    'cancelled' => const CChip('Cancelled', CTone.grey),
    'no_show' => const CChip('No-show', CTone.red),
    'driver_no_show' => const CChip('Driver No-show', CTone.red),
    'expired' => const CChip('Expired', CTone.grey),
    'accepted' || 'available' || 'full' || 'scheduled' => const CChip('Upcoming', CTone.plum),
    'pending' => const CChip('Pending', CTone.amber),
    'on_the_way' || 'arrived' || 'started' => const CChip('Live', CTone.plum),
    _ => CChip(
      st == null || st.isEmpty ? '-' : st[0].toUpperCase() + st.substring(1).replaceAll('_', ' '),
      CTone.grey,
    ),
  };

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
    // Item 56: Seats Offered + route KM.
    String? seatsLine;
    try {
      final row = await _db
          .from('rides')
          .select('seats_offered, route_distance_m, distance_km, trip_status, commission_amount, commission_status, commission')
          .eq('id', ride['ride_id'].toString())
          .maybeSingle();
      if (row != null) {
        final m = (row['route_distance_m'] as num?)?.toDouble();
        final km = m != null ? m / 1000 : (row['distance_km'] as num?)?.toDouble();
        seatsLine = [
          if (row['seats_offered'] != null) 'Seats Offered: ${row['seats_offered']}',
          if (km != null) '${km.toStringAsFixed(1)} KM',
          if (row['trip_status'] == 'completed')
            'Commission: RM ${((row['commission_amount'] as num?) ?? (row['commission'] as num?) ?? 0).toStringAsFixed(2)} · '
                '${switch (row['commission_status']?.toString()) { 'paid' => 'Paid', 'auto_paid' => 'Auto Paid', _ => 'Pending' }}',
        ].join(' · ');
      }
    } catch (e) {
      debugPrint('ride seats: $e');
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
                    if (seatsLine != null && seatsLine.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(seatsLine, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: C.body)),
                      ),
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

  int _rideLimit = 10;

  Widget _rideHistoryCard() {
    final all = _rides ?? const <Map<String, dynamic>>[];
    final shown = all.take(_rideLimit).toList();
    return CCard(
      title: 'Ride History',
      sub: 'As Driver or Passenger · open a ride to see everyone in it',
      padding: EdgeInsets.zero,
      footer: _rides == null || all.isEmpty
          ? null
          : Row(
              children: [
                Expanded(
                  child: CFooterText('Showing ${shown.length} of ${all.length} ride${all.length == 1 ? '' : 's'}'),
                ),
                if (shown.length < all.length)
                  WButton('Show More', kind: WButtonKind.secondary,
                      onPressed: () => setState(() => _rideLimit += 10)),
              ],
            ),
      child: _rides == null
          ? const Padding(padding: EdgeInsets.all(18), child: WLoading())
          : all.isEmpty
          ? const Padding(
              padding: EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Text('No rides yet.', style: TextStyle(fontSize: 12.5, color: C.muted)),
            )
          : CTable(
              columns: const [
                CCol('Ride', flex: 0.9, minWidth: 120),
                CCol('Route', flex: 1.6, minWidth: 180),
                CCol('Fare', width: 80),
                CCol('Status', width: 96),
              ],
              rows: [
                for (final r in shown)
                  WTableRow(
                    onTap: () => _openRide(r),
                    cells: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CText('${r['ride_code']}', color: C.primary, weight: FontWeight.w600),
                          CText(_date(r['departure_time']), size: 12, color: C.faint),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CText('${r['route']}', weight: FontWeight.w500),
                          CText('${r['role_label']}', size: 12, color: C.faint),
                        ],
                      ),
                      CText(
                        (r['fare'] as num?) == null || (r['fare'] as num) == 0
                            ? '—'
                            : 'RM ${(r['fare'] as num).toStringAsFixed(2)}',
                        weight: FontWeight.w600,
                        color: C.title,
                      ),
                      _rideStatusChip(r['status']?.toString()),
                    ],
                  ),
              ],
            ),
    );
  }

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
    if (reason.isEmpty) {
      setState(() => _reasonMissing = true);
      return wError(context, 'Write a reason first.');
    }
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
    final back = CBackBar(page: 'Users', details: u == null ? 'User Details' : name, onBack: _back);
    return AdminPage(
      route: AdminRoutes.users,
      refreshing: u != null && _detail == null && _error == null,
      crumbs: [
        const Crumb('Manage'),
        const Crumb('Users', AdminRoutes.users),
        Crumb(u == null ? 'User' : name),
      ],
      children: [
        if (u == null)
          CMax(
            maxWidth: C.detailsMax,
            gap: 14,
            children: [
              back,
              CCard(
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
              ),
            ],
          )
        else
          CDetails(back: back, header: _header(u), main: _info(u), side: _actionCard(u)),
      ],
    );
  }

  // ------------------------------------------------------------- header

  Widget _header(Map<String, dynamic> u) {
    final d = _detail;
    final email = u['email']?.toString() ?? '';
    final saved = (_matric ?? u['matric_no']?.toString() ?? '').trim();
    final matric = saved.isNotEmpty ? saved.toUpperCase() : matricFromUpsi(email);
    String n(dynamic v) => v == null ? '-' : '$v';
    final reports = (u['reports'] as num?)?.toInt() ?? 0;
    final wallet = d?['wallet_balance'] as num?;
    final status = switch (u['block_status']) {
      'banned' => 'Banned',
      'suspended' => 'Suspended',
      _ => ((u['warnings_90d'] as num?) ?? 0) > 0 ? 'Warned' : 'Active',
    };
    return CHeader(
      leading: CAvatar(u['full_name']?.toString() ?? 'User', size: 56),
      title: u['full_name']?.toString() ?? 'User',
      status: userStatusChip(u),
      pills: [
        matric,
        email,
        u['phone']?.toString() ?? '',
        switch (u['gender']) { 'female' => 'Female', 'male' => 'Male', _ => 'Gender Not Set' },
        'Joined ${cMonth(u['created_at'])}',
      ],
      columns: 8,
      narrowColumns: 4,
      tiles: [
        CTile('Rating', u['rating'] == null ? '-' : '★ ${u['rating']}', valueSize: 15),
        CTile('Rides Driven', n(u['rides_given']), valueSize: 15),
        CTile('Rides Taken', n(u['rides_taken']), valueSize: 15),
        CTile('Wallet', wallet == null ? '-' : 'RM ${wallet.toStringAsFixed(2)}', valueSize: 15),
        CTile(
          'Unpaid Fares',
          _unpaid == null ? '-' : '$_unpaid',
          valueSize: 15,
          valueColor: (_unpaid ?? 0) > 0 ? C.red : null,
        ),
        CTile('Reports Against', '$reports', valueSize: 15, valueColor: reports > 0 ? C.red : null),
        CTile('Warnings (90 Days)', n(u['warnings_90d']), valueSize: 15),
        CTile('Status', status, valueSize: 15),
      ],
    );
  }

  // ------------------------------------------------------------- left side

  List<Widget> _info(Map<String, dynamic> u) {
    final d = _detail;
    final eco = Map<String, dynamic>.from((d?['eco'] as Map?) ?? const {});
    final penalties = ((d?['penalties'] as List?) ?? const [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final vehicle = Map<String, dynamic>.from((d?['vehicle'] as Map?) ?? const {});
    final contact = Map<String, dynamic>.from((d?['emergency_contact'] as Map?) ?? const {});
    final isDriver = u['is_driver'] == true;

    return [
      if (u['block_status'] == 'suspended' && u['block_ends'] != null)
        WResultBox('Suspended until ${_date(u['block_ends'])}.', success: false),
      CCard(
        title: 'Profile Details',
        child: CTileGrid(
          columns: 2,
          minCell: 160,
          children: [
            CTile('Role', isDriver ? 'Verified Driver' : 'Passenger'),
            CTile(
              'Vehicle',
              vehicle.isEmpty
                  ? (isDriver ? '-' : 'No Vehicle')
                  : [
                      [vehicle['color'], vehicle['vehicle_model']]
                          .where((x) => x != null && '$x'.isNotEmpty)
                          .join(' '),
                      vehicle['registration_number'],
                    ].where((x) => x != null && '$x'.isNotEmpty).join(' · '),
            ),
            CTile('Eco Badge', isDriver ? _ecoText(eco) : '-'),
            CTile(
              'Emergency Contact',
              contact.isEmpty
                  ? 'Not Set'
                  : [
                      contact['name'],
                      contact['relationship'],
                      contact['phone'],
                    ].where((x) => x != null && '$x'.isNotEmpty).join(' · '),
            ),
          ],
        ),
      ),
      _rideHistoryCard(),
      CCard(
        title: 'Account History',
        sub: 'Warnings, suspensions and bans',
        child: d == null
            ? const WLoading()
            : penalties.isEmpty
            ? const Text('No warnings, suspensions or bans.', style: TextStyle(fontSize: 12.5, color: C.muted))
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  for (final p in penalties)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 5, right: 10),
                          child: Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: _kindColor(p['kind']?.toString()),
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${_kindLabel(p['kind']?.toString())} · ${_date(p['created_at'])} · '
                                '${p['by']}${p['auto'] == true ? ' (Automatic)' : ''}'
                                '${p['ends_at'] != null ? ' · Ends ${_date(p['ends_at'])}' : ''}'
                                '${p['lifted_at'] != null ? ' · Lifted' : ''}',
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: C.title),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                p['reason']?.toString() ?? '-',
                                style: const TextStyle(fontSize: 12.5, color: C.muted, height: 1.45),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                ],
              ),
      ),
    ];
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
    final danger = _action == 'ban' || _action == 'suspension';

    return CCard(
      title: 'Take Action',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Reason (Required for any action)',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: C.body),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 36,
            child: TextField(
              controller: _reason,
              maxLength: 200,
              onChanged: (_) {
                if (_reasonMissing) setState(() => _reasonMissing = false);
              },
              style: const TextStyle(fontSize: 13, color: C.title),
              decoration: InputDecoration(
                isDense: true,
                counterText: '',
                hintText: 'e.g. Did not show up for 3 booked rides',
                hintStyle: const TextStyle(fontSize: 13, color: C.faint),
                filled: true,
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: _reasonMissing ? const Color(0xFFF87171) : const Color(0xFFD4D4D8)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(
                    color: _reasonMissing ? const Color(0xFFF87171) : C.primary,
                    width: 1.5,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final a in actions)
                CButton(
                  a.$2,
                  onPressed: () => setState(() => _action = a.$1),
                  bg: _action == a.$1
                      ? (a.$1 == 'ban' || a.$1 == 'suspension' ? C.redBg : C.primarySoft)
                      : Colors.white,
                  fg: _action == a.$1
                      ? (a.$1 == 'ban' || a.$1 == 'suspension' ? C.red : C.primary)
                      : C.body,
                  border: _action == a.$1
                      ? (a.$1 == 'ban' || a.$1 == 'suspension' ? C.redBorder : C.primary)
                      : C.border,
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(hint, style: const TextStyle(fontSize: 12.5, color: C.muted, height: 1.45)),
          const SizedBox(height: 12),
          CButton(
            confirm,
            height: 38,
            busy: _busy,
            bg: _action == 'lift' ? C.green : (danger ? const Color(0xFFDC2626) : C.primary),
            fg: Colors.white,
            border: _action == 'lift' ? C.green : (danger ? const Color(0xFFDC2626) : C.primary),
            onPressed: _busy ? null : _apply,
          ),
          const SizedBox(height: 14),
          CNoteBox(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 6,
              children: const [
                Text('Penalty Rules', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: C.body)),
                _Rule('Warning: the student gets a notification with your reason.'),
                _Rule('3 Warnings in 90 Days lead to an automatic 7-day Suspension.'),
                _Rule("Suspension: can't book or offer rides for 7 Days. Eco Badge is held one level lower for 30 Days."),
                _Rule('Ban: the account is blocked, the Eco Badge is removed and driver status is revoked.'),
                _Rule('Lift: ends an active Suspension or Ban straight away.'),
              ],
            ),
          ),
        ],
      ),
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

  String _kindLabel(String? k) => switch (k) {
    'ban' => 'Ban',
    'suspension' => 'Suspension',
    'lift' => 'Lifted',
    _ => 'Warning',
  };

  Color _kindColor(String? k) => switch (k) {
    'ban' => C.banned,
    'suspension' => C.red,
    'lift' => C.green,
    _ => const Color(0xFFF59E0B),
  };

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  String _date(dynamic v) {
    final t = DateTime.tryParse(v?.toString() ?? '')?.toLocal();
    if (t == null) return '-';
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '${t.day} ${_months[t.month - 1]} ${t.year}, $h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
  }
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
      Expanded(child: Text(text, style: const TextStyle(fontSize: 12, color: C.muted, height: 1.45))),
    ],
  );
}

/// Rating filter chip (Users list): height 30, radius 15.
class _RatingChip extends StatelessWidget {
  const _RatingChip(this.label, {required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    child: Material(
      color: selected ? C.primarySoft : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(15),
        side: BorderSide(color: selected ? C.primary : C.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(15),
        onTap: onTap,
        child: SizedBox(
          height: 30,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Center(
              widthFactor: 1,
              child: Text(
                label,
                softWrap: false,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: selected ? C.primary : C.pillText,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
