import 'package:flutter/material.dart';

import '../services/admin_session.dart';
import '../theme/admin_theme.dart';
import '../widgets/admin_layout.dart';
import '../widgets/common.dart';

const _pageSize = 10;

/// Same titles as the mobile admin.
String _issue(Map<String, dynamic> r) {
  final details = r['details']?.toString().toLowerCase() ?? '';
  if (details.startsWith('sos alert')) return 'SOS alert';
  if (details.startsWith('not this car')) return 'Not This Car';
  if (details.startsWith('driver no-show')) return 'Driver No-show';
  if (details.startsWith('asked for extra money')) return 'Asked for Extra Money';
  switch (r['category']) {
    case 'safety':
      return 'Unsafe driving';
    case 'payment':
      return 'Payment not received';
    case 'behaviour':
      return details.contains('message') ? 'Rude messages' : 'Rude behaviour';
    default:
      return details.contains('show') ? 'Did not show up' : 'Other issue';
  }
}

String _route(Map<String, dynamic> r) {
  final p = r['pickup']?.toString();
  final d = r['destination']?.toString();
  if (p == null && d == null) return 'No ride linked';
  return '${p ?? '-'} → ${d ?? '-'}';
}

String _actionLabel(String? a) => switch (a) {
  'dismissed' => 'Dismissed',
  'warned' => 'Warned',
  'suspended' => 'Suspended',
  _ => 'Closed',
};

int _time(dynamic v) => wParse(v)?.millisecondsSinceEpoch ?? 0;

Widget _priority(Map<String, dynamic> r) {
  if (r['status'] != 'open') {
    final a = r['action']?.toString();
    return WBadge(
      _actionLabel(a),
      a == 'suspended' ? Tone.danger : Tone.neutral,
    );
  }
  return r['urgent'] == true
      ? const WBadge('Urgent', Tone.danger)
      : const WBadge('Normal', Tone.warning);
}

class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key});

  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  final _session = AdminSession.instance;
  final _search = TextEditingController();
  List<Map<String, dynamic>> _all = [];
  bool _loading = true;
  bool _refreshing = false;
  int _tab = 0;
  int _page = 0;

  @override
  void initState() {
    super.initState();
    // Same list as the sidebar badge (AdminSession.reports).
    if (_session.reportsLoaded) {
      _all = _session.reports;
      _loading = false;
      _refreshing = true;
    }
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      // SOS rows are filtered out by AdminSession (same rule as the badge).
      _all = await _session.loadReports();
    } catch (e) {
      if (mounted) wError(context, 'Could not load reports. ${wErrorText(e)}');
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _refreshing = false;
    });
  }

  List<Map<String, dynamic>> _open() {
    final l = _all.where(AdminSession.isOpenReport).toList();
    // Urgent first, then newest first.
    l.sort((a, b) {
      final u = (b['urgent'] == true ? 1 : 0) - (a['urgent'] == true ? 1 : 0);
      return u != 0 ? u : _time(b['created_at']) - _time(a['created_at']);
    });
    return l;
  }

  List<Map<String, dynamic>> _closed() {
    final l = _all
        .where((r) => !AdminSession.isSosReport(r) && r['status'] != 'open')
        .toList();
    l.sort((a, b) => _time(b['resolved_at']) - _time(a['resolved_at']));
    return l;
  }

  List<Map<String, dynamic>> _rows() {
    var list = _tab == 0 ? _open() : _closed();
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return list;
    return list.where((r) {
      final hay = [
        _issue(r),
        r['details'],
        r['reporter_name'],
        r['reported_name'],
        r['pickup'],
        r['destination'],
      ].map((x) => x?.toString().toLowerCase() ?? '').join(' ');
      return hay.contains(q);
    }).toList();
  }

  Future<void> _view(Map<String, dynamic> r) async {
    await wOpen<void>(context, AdminRoutes.report(r['id'].toString()), arguments: r);
    if (mounted) await _load(); // a decision moves the report to Resolved
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows();
    final pageRows = wPage(rows, _page, _pageSize);
    return AdminPage(
      route: AdminRoutes.reports,
      refreshing: _refreshing,
      crumbs: const [Crumb('Manage'), Crumb('Reports')],
      children: [
        WPageHeader(
          title: 'Reports',
          description: 'Safety reports from students after a ride.',
        ),
        WCard(
            padding: EdgeInsets.zero,
            footer: _loading
                ? null
                : WPager(
                    total: rows.length,
                    page: _page,
                    pageSize: _pageSize,
                    onPage: (p) => setState(() => _page = p),
                    text:
                        'Showing ${pageRows.length} of ${rows.length} report${rows.length == 1 ? '' : 's'}',
                  ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                WTabs(
                  labels: const ['Open', 'Resolved'],
                  counts: _loading ? null : [_open().length, _closed().length],
                  index: _tab,
                  onChanged: (i) => setState(() {
                    _tab = i;
                    _page = 0;
                  }),
                ),
                WTableSearch(
                  hint: 'Search reports',
                  controller: _search,
                  onChanged: (_) => setState(() => _page = 0),
                ),
                if (_loading)
                  const WLoading()
                else
                  WTable(
                    minWidth: 820,
                    empty: _search.text.isNotEmpty
                        ? 'No match for "${_search.text}".'
                        : (_tab == 0
                              ? 'No open reports. All caught up.'
                              : 'No resolved reports yet.'),
                    columns: const [
                      WColumn('Priority', flex: 4),
                      WColumn('Issue', flex: 10),
                      WColumn('Reported By', flex: 6),
                      WColumn('Against', flex: 6),
                      WColumn('When', flex: 3),
                      WColumn('', flex: 4, alignEnd: true),
                    ],
                    rows: [
                      for (final r in pageRows)
                        WTableRow(
                          onTap: () => _view(r),
                          cells: [
                            _priority(r),
                            WLinkTwoLine(
                              _issue(r),
                              [
                                _route(r),
                                if (wParse(r['departure_time']) != null)
                                  wDayMonth(wParse(r['departure_time'])!),
                              ].join(' · '),
                              onTap: () => _view(r),
                            ),
                            WCell(r['reporter_name']?.toString() ?? '-'),
                            WCell(
                              '${r['reported_name'] ?? '-'} '
                              '(${r['reported_is_driver'] == true ? 'driver' : 'passenger'})',
                            ),
                            WCell(wAgoShort(r['created_at']), color: W.muted),
                            WViewDetails(onPressed: () => _view(r)),
                          ],
                        ),
                    ],
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

// ===========================================================================
// Details + action card
// ===========================================================================

class _ReportPanel extends StatefulWidget {
  const _ReportPanel({super.key, required this.r, required this.onResolved});

  final Map<String, dynamic> r;
  final Future<void> Function(String id) onResolved;

  @override
  State<_ReportPanel> createState() => _ReportPanelState();
}

class _ReportPanelState extends State<_ReportPanel> {
  final _service = AdminSession.instance.service;
  Map<String, dynamic> _user = {};
  Map<String, dynamic> _extra = {};
  bool _userLoading = true;
  final _note = TextEditingController();
  String _act = 'warned';
  String _len = '7 Days';
  bool _busy = false;
  bool _done = false;

  Map<String, dynamic> get r => widget.r;
  bool get _open => r['status'] == 'open' && !_done;
  String get _name => r['reported_name']?.toString() ?? 'this student';
  String get _first => _name.split(' ').first;

  @override
  void initState() {
    super.initState();
    _loadUser();
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _loadUser() async {
    final id = r['reported_user_id']?.toString();
    await Future.wait([
      if (id != null)
        _service
            .userSummary(id)
            .then((u) => _user = u)
            .catchError((_) => <String, dynamic>{}),
      _service.reportExtra(r['id'].toString()).then((x) => _extra = x),
    ]);
    if (mounted) setState(() => _userLoading = false);
  }

  String get _confirmLabel => switch (_act) {
    'dismissed' => 'Dismiss Report',
    'warned' => 'Send Warning',
    _ => 'Suspend $_first',
  };

  String get _hint => switch (_act) {
    'dismissed' =>
      'Close the report with no action. Both users are told it was reviewed.',
    'warned' =>
      '$_first gets a warning notification. 3 warnings lead to suspension.',
    _ => '$_first cannot offer or book rides during the suspension.',
  };

  String get _doneText => switch (_act) {
    'dismissed' => 'Report dismissed and closed. Both users were told.',
    'warned' => 'Warning sent to $_name. Report resolved.',
    _ =>
      '$_name suspended ${_len == 'Permanent' ? 'permanently' : 'for ${_len.toLowerCase()}'}. Report resolved.',
  };

  Future<void> _confirm() async {
    setState(() => _busy = true);
    try {
      final days = _act != 'suspended'
          ? null
          : (_len == '7 Days' ? 7 : (_len == '30 Days' ? 30 : null));
      await _service.resolveReport(
        r['id'].toString(),
        _act,
        days: days,
        who: r['reported_name']?.toString(),
      );
      final note = _note.text.trim();
      if (note.isNotEmpty) {
        try {
          await _service.reportNote(r['id'].toString(), _act, note);
        } catch (e) {
          debugPrint('Report note not sent: $e');
        }
      }
      if (!mounted) return;
      setState(() => _done = true);
      wSuccess(context, _doneText);
      await widget.onResolved(r['id'].toString());
    } catch (e) {
      if (mounted) wError(context, 'Could not save. ${wErrorText(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final details = r['details']?.toString().trim() ?? '';
    final reporter = r['reporter_name']?.toString() ?? 'A student';
    final againstDriver = r['reported_is_driver'] == true;
    final verified = _user['is_verified_driver'] == true;
    final vehicle = _user['vehicle']?.toString();

    final info = WCard(
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _issue(r),
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: W.ink,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              _priority(
                _done ? {...r, 'status': 'resolved', 'action': _act} : r,
              ),
              const SizedBox(width: 8),
              Text(wAgoShort(r['created_at']), style: W.small),
            ],
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Quote
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: W.tableHead,
              borderRadius: BorderRadius.circular(W.rControl),
              border: const Border(left: BorderSide(color: W.border, width: 3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  details.isEmpty ? '(No message)' : '"$details"',
                  style: const TextStyle(
                    fontSize: 13.5,
                    height: 1.6,
                    color: W.text2,
                  ),
                ),
                const SizedBox(height: 8),
                Text.rich(
                  TextSpan(
                    style: W.small,
                    children: [
                      const TextSpan(text: 'From '),
                      TextSpan(
                        text: reporter,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          color: W.text2,
                        ),
                      ),
                      if (r['ride_id'] != null)
                        TextSpan(
                          text:
                              ' · ${againstDriver ? 'Passenger' : 'Driver'} on this ride',
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // Reported user
          const WCaption('Reported User'),
          const SizedBox(height: 10),
          Row(
            children: [
              WAvatar(_name, size: 36, index: 2),
              const SizedBox(width: 10),
              Expanded(
                child: WTwoLine(
                  _name,
                  _userLoading
                      ? 'Loading…'
                      : verified
                      ? 'Verified driver${vehicle == null || vehicle.isEmpty ? '' : ' · $vehicle'}'
                      : (againstDriver ? 'Driver' : 'Passenger'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: W.border),
              borderRadius: BorderRadius.circular(W.rControl),
            ),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _stat(
                    '${_extra['rides'] ?? _user['rides_driven'] ?? '-'}',
                    'Rides',
                  ),
                  const VerticalDivider(width: 1, color: W.divider),
                  _stat('${_user['reports_total'] ?? '-'}', 'Reports'),
                  const VerticalDivider(width: 1, color: W.divider),
                  _stat('${_user['warnings'] ?? '-'}', 'Warnings'),
                ],
              ),
            ),
          ),
          if (r['ride_id'] != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(Icons.route_outlined, size: 16, color: W.muted),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    [
                      _route(r),
                      if (wParse(r['departure_time']) != null)
                        wDayMonth(wParse(r['departure_time'])!),
                      if (wParse(r['departure_time']) != null)
                        wTime(wParse(r['departure_time'])!),
                      if (_extra['passengers'] != null)
                        '${_extra['passengers']} passenger${_extra['passengers'] == 1 ? '' : 's'}',
                    ].join(' · '),
                    style: W.small,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );

    final action = WCard(
      title: _open ? 'Take Action' : 'Decision',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_open)
            ..._actionControls()
          else if (_done)
            WResultBox(_doneText)
          else
            WResultBox(
              'Resolved on ${wDateTime(r['resolved_at'])} · ${_actionLabel(r['action']?.toString())}',
            ),
        ],
      ),
    );

    return WDetailsLayout(main: info, side: action);
  }

  List<Widget> _actionControls() => [
    WSegmented<String>(
      items: const [
        ('dismissed', 'Dismiss'),
        ('warned', 'Warn'),
        ('suspended', 'Suspend'),
      ],
      value: _act,
      selectedColor: (v) => v == 'suspended' ? W.danger : null,
      onChanged: (v) => setState(() => _act = v),
    ),
    if (_act == 'suspended') ...[
      const SizedBox(height: 10),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final l in ['7 Days', '30 Days', 'Permanent'])
            WChip(
              l,
              selected: _len == l,
              onTap: () => setState(() => _len = l),
            ),
        ],
      ),
    ],
    const SizedBox(height: 10),
    Text(_hint, style: W.small.copyWith(height: 1.45)),
    const SizedBox(height: 12),
    TextField(
      controller: _note,
      minLines: 2,
      maxLines: 3,
      maxLength: 300,
      style: const TextStyle(fontSize: 13.5, color: W.ink),
      decoration: wInputDecoration(hint: 'Add a note (optional)'),
    ),
    const SizedBox(height: 6),
    WButton(
      _confirmLabel,
      expand: true,
      busy: _busy,
      kind: _act == 'suspended' ? WButtonKind.danger : WButtonKind.primary,
      onPressed: _confirm,
    ),
  ];

  Widget _stat(String value, String label) => Expanded(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        children: [
          Text(
            value,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: W.ink,
            ),
          ),
          const SizedBox(height: 1),
          Text(label, style: W.tiny),
        ],
      ),
    ),
  );
}

// ===========================================================================
// /reports/:id — one report: the issue on the left, Take Action on the right
// ===========================================================================

class ReportDetailsPage extends StatefulWidget {
  const ReportDetailsPage({super.key, required this.id, this.initial});

  final String id;

  /// The list row (null when opened from a link).
  final Map<String, dynamic>? initial;

  @override
  State<ReportDetailsPage> createState() => _ReportDetailsPageState();
}

class _ReportDetailsPageState extends State<ReportDetailsPage> {
  final _session = AdminSession.instance;
  late Map<String, dynamic>? _r = widget.initial;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (_r == null) _find();
  }

  Map<String, dynamic>? _hit(List<Map<String, dynamic>> l) =>
      l.where((r) => r['id']?.toString() == widget.id).firstOrNull;

  Future<void> _find() async {
    try {
      final list = _session.reportsLoaded ? _session.reports : await _session.loadReports();
      final hit = _hit(list) ?? _hit(await _session.loadReports());
      if (!mounted) return;
      setState(() {
        _r = hit;
        _error = hit == null ? "This report couldn't be found." : null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not load this report. ${wErrorText(e)}');
    }
  }

  Future<void> _resolved(String id) async {
    // Badge + bell counts; the list reloads when you go back.
    await _session.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final r = _r;
    return AdminPage(
      route: AdminRoutes.reports,
      crumbs: [
        const Crumb('Manage'),
        const Crumb('Reports', AdminRoutes.reports),
        Crumb(r == null ? 'Report' : _issue(r)),
      ],
      children: [
        WBackButton('Back to Reports', onPressed: () => wBack(context, AdminRoutes.reports)),
        if (r == null)
          WCard(
            child: _error == null
                ? const WLoading()
                : WResultBox(_error!, success: false),
          )
        else
          _ReportPanel(key: ValueKey(r['id']), r: r, onResolved: _resolved),
      ],
    );
  }
}
