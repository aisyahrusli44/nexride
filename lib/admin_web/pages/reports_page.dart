import 'package:flutter/material.dart';

import '../services/admin_session.dart';
import '../widgets/admin_layout.dart';
import '../widgets/canvas.dart';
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
    return CChip(
      _actionLabel(a),
      a == 'suspended' ? CTone.red : (a == 'warned' ? CTone.amber : CTone.grey),
    );
  }
  return r['urgent'] == true
      ? const CChip('Urgent', CTone.red)
      : const CChip('Normal', CTone.amber);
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
        Container(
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
                labels: const ['Open', 'Resolved'],
                counts: _loading ? null : [_open().length, _closed().length],
                index: _tab,
                onChanged: (i) => setState(() {
                  _tab = i;
                  _page = 0;
                }),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.divider))),
                alignment: Alignment.centerLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: CSearch(
                    hint: 'Search reports',
                    controller: _search,
                    onChanged: (_) => setState(() => _page = 0),
                  ),
                ),
              ),
              if (_loading)
                const WLoading()
              else
                CTable(
                  empty: _search.text.isNotEmpty
                      ? 'No match for "${_search.text}".'
                      : (_tab == 0 ? 'No open reports. All caught up.' : 'No resolved reports yet.'),
                  columns: const [
                    CCol('Priority', width: 84),
                    CCol('Issue', flex: 2, minWidth: 200),
                    CCol('Reported By', flex: 1.1, minWidth: 120),
                    CCol('Against', flex: 1.3, minWidth: 150),
                    CCol('When', width: 84),
                    CCol('', width: 116, alignEnd: true),
                  ],
                  rows: [
                    for (final r in pageRows)
                      WTableRow(
                        onTap: () => _view(r),
                        cells: [
                          _priority(r),
                          CLink(
                            _issue(r),
                            [
                              _route(r),
                              if (wParse(r['departure_time']) != null) wDayMonth(wParse(r['departure_time'])!),
                            ].join(' · '),
                            onTap: () => _view(r),
                          ),
                          CText(r['reporter_name']?.toString() ?? '-'),
                          CText(
                            '${r['reported_name'] ?? '-'} · '
                            '${r['reported_is_driver'] == true ? 'Driver' : 'Passenger'}',
                          ),
                          CText(wAgoShort(r['created_at']), color: C.faint),
                          CViewDetails(onPressed: () => _view(r)),
                        ],
                      ),
                  ],
                ),
              if (!_loading)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.divider))),
                  child: WPager(
                    total: rows.length,
                    page: _page,
                    pageSize: _pageSize,
                    onPage: (p) => setState(() => _page = p),
                    text: 'Showing ${pageRows.length} of ${rows.length} report${rows.length == 1 ? '' : 's'}',
                  ),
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
  const _ReportPanel({super.key, required this.r, required this.onResolved, required this.back});

  final Widget back;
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

    final when = wParse(r['departure_time']);
    final reportedId = r['reported_user_id']?.toString();

    final reporterRole = r['ride_id'] == null ? '' : (againstDriver ? 'Passenger' : 'Driver');
    final reportedRole = againstDriver ? 'Driver' : 'Passenger';
    final header = CHeader(
      leading: Container(
        width: 56,
        height: 56,
        decoration: BoxDecoration(color: C.redBg, borderRadius: BorderRadius.circular(14)),
        child: const Icon(Icons.flag_outlined, color: C.red, size: 26),
      ),
      title: _issue(r),
      status: _priority(_done ? {...r, 'status': 'resolved', 'action': _act} : r),
      right: Text(
        'Reported ${wAgoShort(r['created_at'])}',
        style: const TextStyle(fontSize: 12.5, color: C.muted),
      ),
      columns: 3,
      narrowColumns: 3,
      tiles: [
        CTile('Reported By', [reporter, if (reporterRole.isNotEmpty) reporterRole].join(' · ')),
        CTile('Reported User', '$_name · $reportedRole'),
        CTile(
          'Ride',
          r['ride_id'] == null ? 'No Ride' : [_route(r), if (when != null) wDayMonth(when)].join(' · '),
        ),
      ],
    );

    final reportCard = CCard(
      title: 'Report',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: const BoxDecoration(
              color: C.quoteBg,
              borderRadius: BorderRadius.only(
                topRight: Radius.circular(8),
                bottomRight: Radius.circular(8),
              ),
              border: Border(left: BorderSide(color: C.primary, width: 3)),
            ),
            child: Text(
              details.isEmpty ? '(No message)' : '"$details"',
              style: const TextStyle(fontSize: 14, height: 1.6, color: C.body),
            ),
          ),
          const SizedBox(height: 8),
          Text.rich(
            TextSpan(
              style: const TextStyle(fontSize: 12.5, color: C.muted),
              children: [
                const TextSpan(text: 'From '),
                TextSpan(
                  text: reporter,
                  style: const TextStyle(fontWeight: FontWeight.w600, color: C.body),
                ),
                if (reporterRole.isNotEmpty) TextSpan(text: ' · $reporterRole on this ride'),
              ],
            ),
          ),
        ],
      ),
    );

    final userCard = CCard(
      title: 'Reported User',
      sub: 'Open in Users to see full history',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CAvatar(_name, size: 44),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: C.title),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _userLoading
                          ? 'Loading…'
                          : verified
                          ? 'Verified Driver${vehicle == null || vehicle.isEmpty ? '' : ' · $vehicle'}'
                          : reportedRole,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5, color: C.muted),
                    ),
                  ],
                ),
              ),
              if (reportedId != null)
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () => wOpen(context, AdminRoutes.user(reportedId)),
                    child: const Text(
                      'View User',
                      style: TextStyle(fontSize: 13, color: C.primary, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          CTileGrid(
            columns: 3,
            minCell: 80,
            children: [
              CTile('Rides', '${_extra['rides'] ?? _user['rides_driven'] ?? '-'}'),
              CTile('Reports', '${_user['reports_total'] ?? '-'}'),
              CTile('Warnings', '${_user['warnings'] ?? '-'}'),
            ],
          ),
        ],
      ),
    );

    final rideCard = CCard(
      title: 'Ride',
      child: r['ride_id'] == null
          ? const Text('This report is not linked to a ride.', style: TextStyle(fontSize: 12.5, color: C.muted))
          : Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(color: C.primarySoft, borderRadius: BorderRadius.circular(10)),
                  child: const Icon(Icons.route_outlined, size: 18, color: C.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _route(r),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: C.title),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (when != null) wDayMonth(when),
                          if (when != null) wTime(when),
                          if (_extra['passengers'] != null)
                            '${_extra['passengers']} Passenger${_extra['passengers'] == 1 ? '' : 's'}',
                        ].join(' · '),
                        style: const TextStyle(fontSize: 12.5, color: C.muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );

    final action = CCard(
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

    return CDetails(back: widget.back, header: header, main: [reportCard, userCard, rideCard], side: action);
  }

  Widget _segment() => Container(
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(color: C.pillBg, borderRadius: BorderRadius.circular(8)),
    child: Row(
      children: [
        for (final (v, l) in const [('dismissed', 'Dismiss'), ('warned', 'Warn'), ('suspended', 'Suspend')])
          Expanded(
            child: Semantics(
              button: true,
              selected: _act == v,
              child: GestureDetector(
                onTap: () => setState(() => _act = v),
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: Container(
                    height: 30,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: _act == v ? Colors.white : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                      boxShadow: _act == v ? C.shadow : null,
                    ),
                    child: Text(
                      l,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: _act == v ? (v == 'suspended' ? C.red : C.title) : C.muted,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  List<Widget> _actionControls() => [
    _segment(),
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
    Text(_hint, style: const TextStyle(fontSize: 12.5, color: C.muted, height: 1.45)),
    const SizedBox(height: 12),
    TextField(
      controller: _note,
      minLines: 2,
      maxLines: 3,
      maxLength: 300,
      style: const TextStyle(fontSize: 13.5, color: C.title),
      decoration: wInputDecoration(hint: 'Add a note (optional)'),
    ),
    const SizedBox(height: 6),
    CButton(
      'Confirm Action',
      height: 38,
      busy: _busy,
      bg: C.primary,
      fg: Colors.white,
      border: C.primary,
      onPressed: _confirm,
    ),
  ];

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
        if (r == null)
          CMax(
            maxWidth: C.detailsMax,
            gap: 14,
            children: [
              CBackBar(page: 'Reports', details: 'Report Details', onBack: () => wBack(context, AdminRoutes.reports)),
              CCard(child: _error == null ? const WLoading() : WResultBox(_error!, success: false)),
            ],
          )
        else
          _ReportPanel(
            key: ValueKey(r['id']),
            r: r,
            onResolved: _resolved,
            back: CBackBar(page: 'Reports', details: _issue(r), onBack: () => wBack(context, AdminRoutes.reports)),
          ),
      ],
    );
  }
}
