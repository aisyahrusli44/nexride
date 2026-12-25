import 'package:flutter/material.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../services/admin_service.dart';
import '../widgets/admin_widgets.dart';
import '../../../core/widgets/nx_snackbar.dart';

String _categoryTitle(Map<String, dynamic> r) {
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
  final t = DateTime.tryParse(r['departure_time']?.toString() ?? '')?.toLocal();
  return '${p ?? '-'} → ${d ?? '-'}${t != null ? ' · ${nxFriendlyDateTime(t)}' : ''}';
}

// ===========================================================================
// Reports list
// ===========================================================================

class AdminReportsScreen extends StatefulWidget {
  const AdminReportsScreen({super.key});

  @override
  State<AdminReportsScreen> createState() => _AdminReportsScreenState();
}

class _AdminReportsScreenState extends State<AdminReportsScreen> {
  final _service = AdminService();
  bool _loading = true;
  List<Map<String, dynamic>> _rows = [];
  int _tab = 0; // 0 = Open, 1 = Resolved

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await _service.reports();
      if (mounted) setState(() => _rows = rows);
    } catch (e) {
      if (mounted) {
        debugPrint('Could not load reports: $e');
        showAppSnack(
          context,
          'Could not load reports. Please try again.',
          success: false,
        );
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _open(Map<String, dynamic> r) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => AdminReportScreen(report: r)));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final open = _rows.where((r) => r['status'] == 'open').toList();
    final closed = _rows.where((r) => r['status'] != 'open').toList();

    final urgentCount = open.where((r) => r['urgent'] == true).length;
    final normalCount = open.length - urgentCount;

    return RefreshIndicator(
      color: Nx.purple,
      onRefresh: _load,
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          AdminHeader(
            title: 'Reports',
            subtitle: 'Safety reports from students.',
            bottomPadding: 20,
            bottom: AdminTabs(
              labels: ['Open (${open.length})', 'Resolved (${closed.length})'],
              index: _tab,
              onChanged: (i) => setState(() => _tab = i),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: _loading
                ? Container(
                    height: 160,
                    decoration: Nx.cardBox(),
                    alignment: Alignment.center,
                    child: const CircularProgressIndicator(color: Nx.purple),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_tab == 0) ...[
                        if (open.isNotEmpty) ...[
                          Row(
                            children: [
                              NxPill(
                                '$urgentCount urgent',
                                color: Nx.red,
                                background: Nx.redSoft,
                              ),
                              const SizedBox(width: 8),
                              NxPill(
                                '$normalCount normal',
                                color: const Color(0xFF3F3F46),
                                background: Colors.white,
                              ),
                              const Spacer(),
                              const Text(
                                'Newest first',
                                style: TextStyle(fontSize: 12, color: Nx.muted),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                        ],
                        if (open.isEmpty)
                          Container(
                            padding: const EdgeInsets.all(18),
                            decoration: Nx.cardBox(),
                            child: const Text(
                              'No open reports.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Nx.muted),
                            ),
                          ),
                        AdminGrid(children: [for (final r in open) _card(r)]),
                      ] else ...[
                        const Text(
                          'Reports you have closed, with the action taken.',
                          style: TextStyle(fontSize: 12, color: Nx.muted),
                        ),
                        const SizedBox(height: 12),
                        if (closed.isEmpty)
                          Container(
                            padding: const EdgeInsets.all(18),
                            decoration: Nx.cardBox(),
                            child: const Text(
                              'No resolved reports yet.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Nx.muted),
                            ),
                          ),
                        AdminGrid(
                          children: [for (final r in closed.take(30)) _card(r)],
                        ),
                      ],
                      const SizedBox(height: 12),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _card(Map<String, dynamic> r) {
    final isOpen = r['status'] == 'open';
    final urgent = r['urgent'] == true;
    final action = r['action']?.toString();
    final (_, Color bg) = !isOpen
        ? (Nx.blue, Nx.blueSoft)
        : urgent
        ? (Nx.red, Nx.redSoft)
        : (Nx.orange, Nx.orangeSoft);
    final NxPill pill = isOpen
        ? (urgent
              ? const NxPill('Urgent', color: Nx.red, background: Nx.redSoft)
              : const NxPill(
                  'Normal',
                  color: Color(0xFF3F3F46),
                  background: Color(0xFFF4F4F5),
                ))
        : switch (action) {
            'warned' => const NxPill(
              'Warned',
              color: Nx.amber,
              background: Nx.amberSoft,
            ),
            'suspended' => const NxPill(
              'Suspended',
              color: Nx.red,
              background: Nx.redSoft,
            ),
            _ => const NxPill(
              'Dismissed',
              color: Nx.subtle,
              background: Color(0xFFF4F4F5),
            ),
          };
    final role = r['reported_is_driver'] == true ? 'driver' : 'passenger';

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _open(r),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            boxShadow: Nx.shadow,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  NxIconTile(
                    NxIcons.shieldX,
                    background: bg,
                    size: 38,
                    iconSize: 28,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _categoryTitle(r),
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Nx.ink,
                      ),
                    ),
                  ),
                  pill,
                ],
              ),
              const SizedBox(height: 10),
              Text.rich(
                TextSpan(
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xFF3F3F46),
                  ),
                  children: [
                    const TextSpan(text: 'Reported by '),
                    TextSpan(
                      text: r['reporter_name']?.toString() ?? 'a student',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    if (r['reported_name'] != null) ...[
                      TextSpan(text: ' against $role '),
                      TextSpan(
                        text: r['reported_name'].toString(),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _route(r),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: Nx.muted),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    isOpen
                        ? adminAgo(r['created_at'])
                        : adminDate(r['resolved_at']),
                    style: const TextStyle(fontSize: 12, color: Nx.muted),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ===========================================================================
// Report details + action
// ===========================================================================

class AdminReportScreen extends StatefulWidget {
  const AdminReportScreen({super.key, required this.report});

  final Map<String, dynamic> report;

  @override
  State<AdminReportScreen> createState() => _AdminReportScreenState();
}

class _AdminReportScreenState extends State<AdminReportScreen> {
  final _service = AdminService();
  Map<String, dynamic> _user = {};
  String _act = 'warned';
  String _len = '7 days';
  bool _busy = false;
  bool _done = false;

  Map<String, dynamic> get r => widget.report;
  bool get _open => r['status'] == 'open' && !_done;
  String get _name => r['reported_name']?.toString() ?? 'this student';
  String get _first => _name.split(' ').first;

  @override
  void initState() {
    super.initState();
    _loadUser();
  }

  Future<void> _loadUser() async {
    final id = r['reported_user_id']?.toString();
    if (id == null) return;
    try {
      final u = await _service.userSummary(id);
      if (mounted) setState(() => _user = u);
    } catch (_) {}
  }

  Future<void> _confirm() async {
    if (!_open) {
      Navigator.of(context).maybePop();
      return;
    }
    setState(() => _busy = true);
    try {
      final days = _act != 'suspended'
          ? null
          : (_len == '7 days' ? 7 : (_len == '30 Days' ? 30 : null));
      await _service.resolveReport(
        r['id'].toString(),
        _act,
        days: days,
        who: r['reported_name']?.toString(),
      );
      if (mounted) setState(() => _done = true);
    } catch (e) {
      if (mounted) {
        debugPrint('Could not save: $e');
        showAppSnack(
          context,
          'Could not save. Please try again.',
          success: false,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String get _hint => switch (_act) {
    'dismissed' =>
      'Close the report with no action. Both users are told it was reviewed.',
    'warned' =>
      '$_first gets a warning notification. 3 warnings lead to suspension.',
    _ => '$_first cannot offer or book rides during the suspension.',
  };

  String get _doneText => switch (_act) {
    'dismissed' => 'Report dismissed and closed.',
    'warned' => 'Warning sent to $_first. Report resolved.',
    _ =>
      '$_first suspended ${_len == 'Permanent' ? 'permanently' : 'for ${_len.toLowerCase()}'}. Report resolved.',
  };

  @override
  Widget build(BuildContext context) {
    final urgent = r['urgent'] == true;
    final details = r['details']?.toString().trim() ?? '';
    final verified = _user['is_verified_driver'] == true;
    final vehicle = _user['vehicle']?.toString();

    return Scaffold(
      backgroundColor: Nx.page,
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          const AdminHeader(title: 'Report Details', showBack: true),
          Transform.translate(
            offset: const Offset(0, -24),
            child: Padding(
              padding: AdminDesktop.pagePadding(context),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: Nx.cardBox(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            NxPill(
                              _categoryTitle(r),
                              color: Nx.red,
                              background: Nx.redSoft,
                            ),
                            if (urgent) ...[
                              const SizedBox(width: 8),
                              const NxPill(
                                'Urgent',
                                color: Nx.red,
                                background: Nx.redSoft,
                              ),
                            ],
                            const Spacer(),
                            Text(
                              adminAgo(r['created_at']),
                              style: const TextStyle(
                                fontSize: 12,
                                color: Nx.muted,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          details.isEmpty
                              ? 'No details were written.'
                              : '"$details"',
                          style: const TextStyle(
                            fontSize: 14,
                            color: Color(0xFF3F3F46),
                            height: 1.55,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text.rich(
                          TextSpan(
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: Nx.muted,
                            ),
                            children: [
                              const TextSpan(text: 'From '),
                              TextSpan(
                                text:
                                    r['reporter_name']?.toString() ??
                                    'a student',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: Nx.ink,
                                ),
                              ),
                              TextSpan(
                                text: r['reported_is_driver'] == true
                                    ? ' · passenger on this ride'
                                    : ' · on this ride',
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (r['reported_user_id'] != null) ...[
                    const SizedBox(height: 16),
                    const NxSectionTitle('Reported user'),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: Nx.cardBox(),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              NxAvatar(
                                name: _name,
                                size: 48,
                                color: Nx.blue,
                                background: Nx.blueSoft,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _name,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: Nx.ink,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      verified
                                          ? 'Verified driver${vehicle != null ? ' · $vehicle' : ''}'
                                          : 'Student',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: verified ? Nx.green : Nx.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          const Divider(height: 1, color: Nx.line),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              _num(
                                '${_user['rides_driven'] ?? '-'}',
                                'Rides driven',
                              ),
                              _num(
                                '${_user['reports_total'] ?? '-'}',
                                'Reports total',
                                color: Nx.orange,
                              ),
                              _num(
                                '${_user['warnings'] ?? '-'}',
                                'Past warnings',
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (r['ride_id'] != null) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: Nx.cardBox(),
                      child: Row(
                        children: [
                          const NxIconTile(
                            NxIcons.car,
                            background: Nx.purpleSoft,
                            size: 38,
                            iconSize: 28,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              _route(r),
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: Nx.ink,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  const NxSectionTitle('Action'),
                  const SizedBox(height: 10),
                  if (r['status'] != 'open' && !_done)
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Nx.greenSoft,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        'Already closed · ${r['action'] ?? r['status']} on ${adminDate(r['resolved_at'])}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: Nx.green,
                        ),
                      ),
                    )
                  else ...[
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: Nx.cardBox(),
                      child: Row(
                        children: [
                          for (final a in const [
                            ('dismissed', 'Dismiss'),
                            ('warned', 'Warn'),
                            ('suspended', 'Suspend'),
                          ]) ...[
                            if (a.$1 != 'dismissed') const SizedBox(width: 4),
                            Expanded(
                              child: GestureDetector(
                                onTap: _done
                                    ? null
                                    : () => setState(() => _act = a.$1),
                                child: Container(
                                  height: 42,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: _act == a.$1
                                        ? (a.$1 == 'suspended'
                                              ? Nx.red
                                              : Nx.purpleDark)
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(11),
                                  ),
                                  child: Text(
                                    a.$2,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: _act == a.$1
                                          ? Colors.white
                                          : Nx.subtle,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (_act == 'suspended') ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          for (final l in const [
                            '7 days',
                            '30 Days',
                            'Permanent',
                          ]) ...[
                            if (l != '7 days') const SizedBox(width: 8),
                            Expanded(
                              child: Material(
                                color: _len == l ? Nx.redSoft : Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  side: BorderSide(
                                    color: _len == l ? Nx.red : Nx.border,
                                    width: 1.5,
                                  ),
                                ),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(12),
                                  onTap: _done
                                      ? null
                                      : () => setState(() => _len = l),
                                  child: SizedBox(
                                    height: 40,
                                    child: Center(
                                      child: Text(
                                        l,
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: _len == l
                                              ? Nx.red
                                              : const Color(0xFF3F3F46),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                    const SizedBox(height: 10),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Text(
                        _hint,
                        style: const TextStyle(fontSize: 12.5, color: Nx.muted),
                      ),
                    ),
                    if (_done) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Nx.greenSoft,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          _doneText,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: Nx.green,
                          ),
                        ),
                      ),
                    ],
                  ],
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: NxBottomBar(
        child: ElevatedButton(
          onPressed: _busy ? null : _confirm,
          style: nxPrimaryButton(background: Nx.purpleDark),
          child: _busy
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : Text(_open ? 'Confirm action' : 'Done'),
        ),
      ),
    );
  }

  Widget _num(String v, String label, {Color color = Nx.ink}) => Expanded(
    child: Column(
      children: [
        Text(
          v,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: color,
          ),
        ),
        Text(label, style: const TextStyle(fontSize: 11.5, color: Nx.muted)),
      ],
    ),
  );
}
