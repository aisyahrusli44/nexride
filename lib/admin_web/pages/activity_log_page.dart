import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/admin/services/admin_service.dart' show adminAgo;
import '../services/admin_session.dart';
import '../theme/admin_theme.dart';
import '../widgets/admin_layout.dart';
import '../widgets/common.dart';
import '../widgets/download/download.dart';

String _s(dynamic v) => v?.toString().trim() ?? '';

/// One filter chip: label + the activity_log types it shows.
typedef _Filter = ({String label, List<String>? types});

const List<_Filter> _filters = [
  (label: 'All', types: null),
  (label: 'Trips', types: ['trip']),
  (label: 'Wallet', types: ['wallet', 'payment']),
  (label: 'Safety', types: ['safety']),
  (label: 'Penalties', types: ['penalty']),
  (label: 'Drivers', types: ['driver']),
  (label: 'Locations', types: ['place']),
  (label: 'Settings', types: ['settings']),
  (label: 'Accounts', types: ['account']),
];

/// Type chip label + colour.
(String, Tone) _typeChip(String type) => switch (type) {
  'trip' => ('Trip', Tone.info),
  'wallet' => ('Wallet', Tone.success),
  'payment' => ('Payment', Tone.success),
  'driver' => ('Driver', Tone.warning),
  'settings' => ('Settings', Tone.plum),
  'place' => ('Location', Tone.info),
  'account' => ('Account', Tone.neutral),
  'sos' => ('SOS', Tone.danger),
  'safety' => ('Safety', Tone.danger),
  _ => (type.isEmpty ? 'Other' : type, Tone.neutral),
};

String _roleLabel(String role) => switch (role) {
  'admin' => 'Admin',
  'driver' => 'Driver',
  'passenger' => 'Passenger',
  _ => 'System',
};

/// Settings → Activity log: who did what and when. Newest first.
/// Data: public.admin_activity_log (2026_12_24_settings_activity_log.sql).
class ActivityLogPage extends StatefulWidget {
  const ActivityLogPage({super.key});

  @override
  State<ActivityLogPage> createState() => _ActivityLogPageState();
}

class _ActivityLogPageState extends State<ActivityLogPage> {
  static const _pageSize = 25;

  final _db = Supabase.instance.client;
  final _session = AdminSession.instance;
  final _search = TextEditingController();
  Timer? _debounce;

  int _filter = 0;

  /// Date chips: null = all time, else days back (1 = Today).
  int? _days;
  Map<String, dynamic> _kpi = {};
  int _page = 0;
  int _total = 0;
  List<Map<String, dynamic>> _rows = [];
  bool _loading = true;
  bool _refreshing = false;
  bool _exporting = false;
  String? _error;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    // "View My Activity" on Account.
    final mine = _session.cache.remove('activitySearch');
    if (mine is String && mine.trim().isNotEmpty) _search.text = mine;
    final c = _session.cache['activityLog'];
    if (_search.text.isEmpty && c is ({List<Map<String, dynamic>> rows, int total})) {
      _rows = c.rows;
      _total = c.total;
      _loading = false;
      _refreshing = true;
    }
    _load();
    _loadKpis();
  }

  Future<void> _loadKpis() async {
    try {
      final r = await _db.rpc('admin_activity_kpis');
      if (mounted) setState(() => _kpi = Map<String, dynamic>.from(r as Map));
    } catch (e) {
      debugPrint('admin_activity_kpis: $e');
    }
  }

  /// Start of the chosen range (Malaysia time = UTC+8).
  DateTime? get _since {
    final d = _days;
    if (d == null) return null;
    final my = DateTime.now().toUtc().add(const Duration(hours: 8));
    final startMy = DateTime.utc(my.year, my.month, my.day).subtract(Duration(days: d - 1));
    return startMy.subtract(const Duration(hours: 8));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _fetch({
    required int limit,
    required int offset,
  }) async {
    final params = <String, dynamic>{
      'p_types': _filters[_filter].types,
      'p_search': _search.text.trim(),
      'p_limit': limit,
      'p_offset': offset,
      'p_since': _since?.toIso8601String(),
    };
    dynamic r;
    try {
      r = await _db.rpc('admin_activity_log', params: params);
    } on PostgrestException catch (e) {
      // Before 2026_12_26_d runs there is no p_since parameter.
      if (e.code != 'PGRST202') rethrow;
      params.remove('p_since');
      r = await _db.rpc('admin_activity_log', params: params);
    }
    return [
      for (final e in (r as List? ?? const []))
        Map<String, dynamic>.from(e as Map),
    ];
  }

  Future<void> _load() async {
    final req = ++_request;
    try {
      final rows = await _fetch(limit: _pageSize, offset: _page * _pageSize);
      if (!mounted || req != _request) return;
      final total = rows.isEmpty
          ? 0
          : ((rows.first['total_count'] as num?)?.toInt() ?? rows.length);
      setState(() {
        _rows = rows;
        _total = total;
        _error = null;
      });
      if (_filter == 0 && _days == null && _page == 0 && _search.text.trim().isEmpty) {
        _session.cache['activityLog'] = (rows: rows, total: total);
      }
    } catch (e) {
      debugPrint('admin_activity_log: $e');
      if (!mounted || req != _request) return;
      setState(() => _error = "Couldn't load the activity log. Try again.");
    }
    if (mounted && req == _request) {
      setState(() {
        _loading = false;
        _refreshing = false;
      });
    }
  }

  void _reload({bool resetPage = true}) {
    if (resetPage) _page = 0;
    setState(() => _refreshing = true);
    _load();
    if (resetPage) _loadKpis();
  }

  void _onSearch(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _reload);
  }

  // ------------------------------------------------------------ CSV export

  static String _csvCell(String v) {
    final t = v.replaceAll('\r', ' ').replaceAll('\n', ' ');
    return RegExp(r'[",]').hasMatch(t) ? '"${t.replaceAll('"', '""')}"' : t;
  }

  Future<void> _export() async {
    setState(() => _exporting = true);
    try {
      final rows = await _fetch(limit: 5000, offset: 0);
      final b = StringBuffer(
        'ID,Date,Time,Who,Role,Type,Action,Target type,Record ID\r\n',
      );
      for (final r in rows) {
        final t = wParse(r['created_at']);
        b.write(
          [
            _s(r['id']),
            t == null ? '' : wShortDate(t),
            wTime(t),
            _s(r['actor_name']),
            _roleLabel(_s(r['actor_role'])),
            _typeChip(_s(r['type'])).$1,
            _s(r['action']),
            _s(r['target_type']),
            _s(r['target_id']),
          ].map(_csvCell).join(','),
        );
        b.write('\r\n');
      }
      final now = DateTime.now();
      final name =
          'nexride-activity-log-${_filters[_filter].label.toLowerCase()}-'
          '${now.year}${now.month.toString().padLeft(2, '0')}'
          '${now.day.toString().padLeft(2, '0')}.csv';
      if (!mounted) return;
      if (wDownloadText(name, b.toString())) {
        wSuccess(
          context,
          'Exported ${rows.length} record${rows.length == 1 ? '' : 's'}.',
        );
      } else {
        wError(context, 'Export failed. Please try again.');
      }
    } catch (e) {
      debugPrint('Activity log export: $e');
      if (mounted) wError(context, 'Export failed. Please try again.');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  // ------------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    final searching = _search.text.trim().isNotEmpty;
    final from = _total == 0 ? 0 : _page * _pageSize + 1;
    final to = _page * _pageSize + _rows.length;
    return AdminPage(
      route: AdminRoutes.activityLog,
      refreshing: _refreshing,
      crumbs: const [Crumb('Settings'), Crumb('Activity log')],
      children: [
        WPageHeader(
          title: 'Activity log',
          description:
              'Every important action by admins, drivers, passengers and the '
              'system. Records can’t be edited or deleted.',
          actions: [
            WButton(
              'Export CSV',
              icon: Icons.download_rounded,
              busy: _exporting,
              onPressed: _loading || _total == 0 ? null : _export,
            ),
          ],
        ),
        WRow(
          minWidth: 190,
          children: [
            _kpiCard('Records Today', _kpi['today'], Icons.history_rounded, Tone.plum),
            _kpiCard('Admin Actions', _kpi['admin'], Icons.admin_panel_settings_outlined, Tone.info),
            _kpiCard('Automatic Actions', _kpi['automatic'], Icons.settings_suggest_outlined, Tone.success),
            _kpiCard('Penalties This Week', _kpi['penalties'], Icons.gavel_rounded, Tone.danger),
          ],
        ),
        WCard(
          padding: EdgeInsets.zero,
          footer: _loading || _error != null
              ? null
              : WPager(
                  total: _total,
                  page: _page,
                  pageSize: _pageSize,
                  onPage: (p) {
                    _page = p;
                    _reload(resetPage: false);
                  },
                  text: _total == 0
                      ? 'Showing 0 of 0 records'
                      : 'Showing $from–$to of $_total '
                            'record${_total == 1 ? '' : 's'}',
                ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 4),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (var i = 0; i < _filters.length; i++)
                      _FilterChip(
                        _filters[i].label,
                        selected: i == _filter,
                        onTap: () {
                          if (i == _filter) return;
                          _filter = i;
                          _reload();
                        },
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    WSearchField(
                      width: 420,
                      hint: 'Search name, action, Ride ID or Reference',
                      controller: _search,
                      onChanged: _onSearch,
                    ),
                    const SizedBox(width: 4),
                    for (final (label, days) in const [
                      ('Today', 1),
                      ('Last 7 Days', 7),
                      ('Last 30 Days', 30),
                    ])
                      _FilterChip(
                        label,
                        selected: _days == days,
                        onTap: () {
                          _days = _days == days ? null : days;
                          _reload();
                        },
                      ),
                  ],
                ),
              ),
              if (_loading)
                const WLoading()
              else if (_error != null)
                _ErrorBox(_error!, onRetry: () => _reload(resetPage: false))
              else
                WTable(
                  minWidth: 820,
                  empty: searching
                      ? 'No activity matches your search.'
                      : 'No activity yet.',
                  emptyIcon: Icons.history_rounded,
                  columns: const [
                    WColumn('When', flex: 18),
                    WColumn('Who', flex: 22),
                    WColumn('Type', flex: 12),
                    WColumn('Action', flex: 40),
                    WColumn('Record ID', flex: 14),
                  ],
                  rows: [for (final r in _rows) _row(r)],
                ),
            ],
          ),
        ),
      ],
    );
  }

  WTableRow _row(Map<String, dynamic> r) {
    final t = wParse(r['created_at']);
    final role = _s(r['actor_role']);
    final name = _s(r['actor_name']).isEmpty ? 'System' : _s(r['actor_name']);
    final (typeLabel, tone) = _typeChip(_s(r['type']));
    final target = _s(r['target_id']);
    return WTableRow(
      cells: [
        WTwoLine(
          t == null ? '-' : wShortDate(t),
          '${wTime(t)} · ${adminAgo(r['created_at'])}',
        ),
        Row(
          children: [
            role == 'system'
                ? const WIconSquare(Icons.settings_suggest_outlined, size: 30)
                : WAvatar(name, size: 30),
            const SizedBox(width: 10),
            Expanded(child: WTwoLine(name, _roleLabel(role))),
          ],
        ),
        WBadge(typeLabel, tone),
        Text(_s(r['action']), style: W.body),
        WCell(target.isEmpty ? '#${_s(r['id'])}' : _shortId(target)),
      ],
    );
  }

  /// UUIDs are long: show the first 8 characters (search still matches all).
  static String _shortId(String id) =>
      RegExp(r'^[0-9a-f-]{36}$').hasMatch(id) ? id.substring(0, 8).toUpperCase() : id;

  Widget _kpiCard(String label, dynamic value, IconData icon, Tone tone) {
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
                Text(
                  value == null ? '-' : '$value',
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: W.ink),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip(this.label, {required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: selected ? W.plum : Colors.white,
    shape: StadiumBorder(
      side: BorderSide(color: selected ? W.plum : W.border),
    ),
    child: InkWell(
      customBorder: const StadiumBorder(),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : W.text2,
          ),
        ),
      ),
    ),
  );
}

class _ErrorBox extends StatelessWidget {
  const _ErrorBox(this.message, {required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 18, 18, 22),
    child: Row(
      children: [
        const Icon(Icons.error_outline_rounded, color: W.red, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            message,
            style: const TextStyle(fontSize: 13.5, color: W.red),
          ),
        ),
        WButton(
          'Retry',
          kind: WButtonKind.secondary,
          height: 32,
          onPressed: onRetry,
        ),
      ],
    ),
  );
}
