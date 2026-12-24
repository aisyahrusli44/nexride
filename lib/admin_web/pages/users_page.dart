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
  final _reason = TextEditingController();
  Timer? _debounce;

  int _tab = 0;
  bool _loading = true;
  bool _refreshing = false;
  bool _more = false;
  String? _error;
  List<Map<String, dynamic>> _rows = [];
  int _total = 0;
  Map<String, dynamic> _kpi = {};

  Map<String, dynamic>? _sel;
  Map<String, dynamic>? _detail;
  String _action = 'warning';
  bool _busy = false;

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
    _reason.dispose();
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
        if (_sel != null) {
          final again = all.where((x) => x['id'] == _sel!['id']).toList();
          if (again.isNotEmpty) _sel = again.first;
        }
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

  Future<void> _select(Map<String, dynamic> u) async {
    setState(() {
      _sel = u;
      _detail = null;
      _reason.clear();
      _action = _blocked(u) ? 'lift' : 'warning';
    });
    try {
      final r = await _db.rpc('admin_user_detail', params: {'p_user': u['id']});
      if (mounted && _sel?['id'] == u['id']) {
        setState(() => _detail = Map<String, dynamic>.from(r as Map));
      }
    } catch (e) {
      debugPrint('User detail failed: $e');
    }
  }

  bool _blocked(Map<String, dynamic> u) => u['block_status'] != null;

  String _first(Map<String, dynamic> u) {
    final n = (u['full_name'] ?? 'User').toString().trim();
    return n.isEmpty ? 'User' : n.split(' ').first;
  }

  Future<void> _apply() async {
    final u = _sel;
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
      final name = _first(u);
      wSuccess(context, switch (_action) {
        'warning' => 'Warning Sent to $name.',
        'suspension' => '$name Suspended for 7 Days.',
        'ban' => '$name Banned.',
        _ => "$name's Account Restored.",
      });
      _reason.clear();
      await _load();
      final again = _rows.where((x) => x['id'] == u['id']).toList();
      if (again.isNotEmpty) await _select(again.first);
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
          WSplit(
            main: WCard(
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
                      minWidth: 720,
                      empty: 'No users match.',
                      columns: const [
                        WColumn('User', flex: 4),
                        WColumn('Role', flex: 2),
                        WColumn('Rides', flex: 1),
                        WColumn('Rating', flex: 1),
                        WColumn('Warnings', flex: 1),
                        WColumn('No-shows (30 days)', flex: 2),
                        WColumn('Status', flex: 2, alignEnd: true),
                      ],
                      rows: [
                        for (final u in _rows)
                          WTableRow(
                            selected: _sel?['id'] == u['id'],
                            onTap: () => _select(u),
                            cells: [
                              Row(
                                children: [
                                  WAvatar(u['full_name']?.toString() ?? 'User', size: 28),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: WTwoLine(
                                      u['full_name']?.toString() ?? 'User',
                                      u['email']?.toString() ?? '',
                                    ),
                                  ),
                                ],
                              ),
                              WCell(u['is_driver'] == true ? 'Driver' : 'Passenger'),
                              WCell('${(u['rides_given'] as num? ?? 0) + (u['rides_taken'] as num? ?? 0)}'),
                              WCell(u['rating'] == null ? '-' : '★ ${u['rating']}'),
                              _countCell(u['warnings_90d'], warnAt: 1),
                              _countCell(u['no_shows_30d'], warnAt: 1),
                              _statusBadge(u),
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
            side: _panel(),
          ),
      ],
    );
  }

  Widget _countCell(dynamic v, {required int warnAt}) {
    final n = (v as num?)?.toInt() ?? 0;
    return Text(
      '$n',
      style: TextStyle(
        fontSize: 13.5,
        fontWeight: n >= warnAt ? FontWeight.w700 : FontWeight.w400,
        color: n >= 3 ? W.danger : (n >= warnAt ? const Color(0xFFA16207) : W.text2),
      ),
    );
  }

  Widget _statusBadge(Map<String, dynamic> u) => switch (u['block_status']) {
    'banned' => const WBadge('Banned', Tone.neutral),
    'suspended' => const WBadge('Suspended', Tone.danger),
    _ => ((u['warnings_90d'] as num?) ?? 0) > 0
        ? WBadge('Warned ×${u['warnings_90d']}', Tone.warning)
        : const WBadge('Active', Tone.success),
  };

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

  Widget _panel() {
    final u = _sel;
    if (u == null) {
      return const WCard(
        title: 'User',
        child: WEmpty('Choose a user to see their record.', icon: Icons.person_search_outlined),
      );
    }
    final email = u['email']?.toString() ?? '';
    final matric = email.contains('@') ? email.split('@').first.toUpperCase() : '';
    final blocked = _blocked(u);
    final d = _detail;
    final penalties = ((d?['penalties'] as List?) ?? const [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final eco = Map<String, dynamic>.from((d?['eco'] as Map?) ?? const {});
    final first = _first(u);

    final actions = <(String, String)>[
      if (!blocked) ('warning', 'Warn'),
      if (!blocked) ('suspension', 'Suspend 7 Days'),
      if (u['block_status'] != 'banned') ('ban', 'Ban'),
      if (blocked) ('lift', 'Lift'),
    ];
    if (!actions.any((a) => a.$1 == _action)) _action = actions.first.$1;

    final hint = switch (_action) {
      'warning' =>
        '$first gets a warning notification. 3 warnings in 90 days lead to a 7-day suspension.',
      'suspension' =>
        "$first can't book or offer rides for 7 days. Their Eco Badge is held one level lower for 30 days.",
      'ban' => "$first's account is blocked, their Eco Badge is removed and driver status is revoked.",
      _ => '$first can book and offer rides again straight away.',
    };
    final confirm = switch (_action) {
      'warning' => 'Send Warning',
      'suspension' => 'Suspend $first',
      'ban' => 'Ban $first',
      _ => 'Lift Penalty',
    };

    return WCard(
      title: u['full_name']?.toString() ?? 'User',
      subtitle: [if (matric.isNotEmpty) matric, u['is_driver'] == true ? 'Verified driver' : 'Passenger'].join(' · '),
      trailing: _statusBadge(u),
      footer: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Take Action', style: W.strong),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final a in actions)
                ChoiceChip(
                  label: Text(a.$2),
                  selected: _action == a.$1,
                  onSelected: (_) => setState(() => _action = a.$1),
                  selectedColor: a.$1 == 'ban' || a.$1 == 'suspension'
                      ? const Color(0xFFFEE2E2)
                      : const Color(0xFFEFE8F4),
                  labelStyle: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: _action == a.$1 ? W.ink : W.text2,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(hint, style: W.small.copyWith(color: W.text2)),
          const SizedBox(height: 10),
          WField(
            label: 'Reason (sent to $first)',
            controller: _reason,
            hint: 'e.g. Did not show up for 3 booked rides',
            maxLength: 200,
          ),
          const SizedBox(height: 8),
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (u['block_status'] == 'suspended' && u['block_ends'] != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: WResultBox('Suspended until ${_date(u['block_ends'])}.', success: false),
            ),
          _line('UPSI email', email.isEmpty ? '-' : email),
          _line('Phone', (u['phone'] ?? '-').toString()),
          _line('Gender', switch (u['gender']) { 'female' => 'Female', 'male' => 'Male', _ => '-' }),
          _line('Joined', adminAgo(u['created_at'])),
          const SizedBox(height: 10),
          Row(
            children: [
              _stat('Rides', '${(u['rides_given'] as num? ?? 0) + (u['rides_taken'] as num? ?? 0)}'),
              const SizedBox(width: 8),
              _stat('Reports', '${u['reports'] ?? 0}'),
              const SizedBox(width: 8),
              _stat('Warnings', '${u['warnings_90d'] ?? 0}'),
              const SizedBox(width: 8),
              _stat('No-shows', '${u['no_shows_30d'] ?? 0}'),
            ],
          ),
          if (u['is_driver'] == true) ...[
            const SizedBox(height: 10),
            _line('Rides given', '${u['rides_given'] ?? 0}'),
            _line('Late cancels (30 days)', '${d?['late_cancels_30d'] ?? '-'}'),
            _line('Eco Badge', _ecoText(eco)),
          ],
          const SizedBox(height: 12),
          Text('Penalty History', style: W.strong),
          const SizedBox(height: 6),
          if (d == null)
            const WLoading()
          else if (penalties.isEmpty)
            Text('No warnings, suspensions or bans.', style: W.small.copyWith(color: W.muted))
          else
            for (final p in penalties)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _kindBadge(p['kind']?.toString()),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(p['reason']?.toString() ?? '-', style: W.body),
                          Text(
                            '${p['by']}${p['auto'] == true ? ' (automatic)' : ''} · ${adminAgo(p['created_at'])}'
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
    );
  }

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
    return '${t.day} ${_months[t.month - 1]}, $h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  Widget _stat(String label, String value) => Expanded(
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(color: W.page, borderRadius: BorderRadius.circular(W.rControl)),
      child: Column(
        children: [
          Text(value, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: W.ink)),
          Text(label, style: W.caption),
        ],
      ),
    ),
  );

  Widget _line(String k, String v) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 150, child: Text(k, style: W.small.copyWith(color: W.muted))),
        Expanded(child: Text(v, style: W.body)),
      ],
    ),
  );
}
