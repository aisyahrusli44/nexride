import 'package:flutter/material.dart';

import '../../features/admin/services/admin_service.dart';
import '../services/admin_session.dart';
import '../theme/admin_theme.dart';
import '../widgets/admin_layout.dart';
import '../widgets/common.dart';

String _s(dynamic v) => v?.toString().trim() ?? '';

/// Safety Alerts: a cancellation left one male and one female in a car.
/// The trip goes on as normal; Admin is told automatically. Newest first.
class SafetyAlertsPage extends StatefulWidget {
  const SafetyAlertsPage({super.key});

  @override
  State<SafetyAlertsPage> createState() => _SafetyAlertsPageState();
}

class _SafetyAlertsPageState extends State<SafetyAlertsPage> {
  final _session = AdminSession.instance;
  int _tab = 0;
  bool _loading = true;
  bool _refreshing = false;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    if (_session.safetyAlerts.isNotEmpty) {
      _loading = false;
      _refreshing = true;
    }
    _session.addListener(_changed);
    _load();
  }

  @override
  void dispose() {
    _session.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    try {
      await _session.loadSafetyAlerts();
    } catch (e) {
      if (mounted) {
        wError(context, 'Could not load Safety Alerts. ${wErrorText(e)}');
      }
    }
    if (mounted) {
      setState(() {
        _loading = false;
        _refreshing = false;
      });
    }
  }

  Future<void> _review(Map<String, dynamic> a) async {
    final id = a['id'].toString();
    setState(() => _busy.add(id));
    try {
      await _session.service.reviewSafetyAlert(id);
      await _session.loadSafetyAlerts();
      if (mounted) wSuccess(context, 'Safety Alert Marked as Reviewed.');
    } catch (e) {
      if (mounted) {
        wError(context, 'Could not update the alert. ${wErrorText(e)}');
      }
    }
    if (mounted) setState(() => _busy.remove(id));
  }

  @override
  Widget build(BuildContext context) {
    final all = _session.safetyAlerts;
    final fresh = all.where((a) => a['reviewed_at'] == null).toList();
    final done = all.where((a) => a['reviewed_at'] != null).toList();
    final rows = _tab == 0 ? fresh : done;
    final isNew = _tab == 0;
    return AdminPage(
      route: AdminRoutes.safetyAlerts,
      refreshing: _refreshing,
      crumbs: const [Crumb('Manage'), Crumb('Safety alerts')],
      children: [
        WPageHeader(
          title: 'Safety alerts',
          description:
              'A cancellation left one male and one female in the car. '
              'The trip continues as normal; check the ride if needed.',
          actions: [
            if (fresh.isNotEmpty)
              WBadge('${fresh.length} New', Tone.danger, dot: true),
          ],
        ),
        WCard(
          padding: EdgeInsets.zero,
          footer: _loading
              ? null
              : Text(
                  '${rows.length} ${isNew ? 'new' : 'reviewed'} '
                  'alert${rows.length == 1 ? '' : 's'}',
                  style: W.small,
                ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              WTabs(
                labels: const ['New', 'Reviewed'],
                counts: [fresh.length, done.length],
                index: _tab,
                onChanged: (i) => setState(() => _tab = i),
              ),
              if (_loading)
                const WLoading()
              else
                WTable(
                  minWidth: 900,
                  empty: isNew
                      ? 'No new Safety Alerts. All good.'
                      : 'No reviewed Safety Alerts yet.',
                  emptyIcon: Icons.verified_outlined,
                  columns: const [
                    WColumn('In the Car', flex: 26),
                    WColumn('Ride', flex: 30),
                    WColumn('Cancelled', flex: 18),
                    WColumn('Alert', flex: 14),
                    WColumn('', flex: 16, alignEnd: true),
                  ],
                  rows: [for (final a in rows) _row(a, isNew)],
                ),
            ],
          ),
        ),
      ],
    );
  }

  WTableRow _row(Map<String, dynamic> a, bool isNew) {
    final driver = _s(a['driver_name']).isEmpty
        ? 'Driver'
        : _s(a['driver_name']);
    final pax = _s(a['passenger_name']).isEmpty
        ? 'Passenger'
        : _s(a['passenger_name']);
    final cancelled = _s(a['cancelled_name']).isEmpty
        ? 'A Passenger'
        : _s(a['cancelled_name']);
    final dep = wParse(a['departure_time']);
    final v = a['vehicle'] is Map
        ? Map<String, dynamic>.from(a['vehicle'])
        : null;
    final car = [
      _s(v?['colour']),
      _s(v?['model']),
      _s(v?['plate']),
    ].where((x) => x.isNotEmpty).join(' · ');
    final status = switch (_s(a['cancel_status'])) {
      'no_show' => 'Marked No-show',
      'declined' => 'Declined',
      'removed' => 'Removed',
      'continued_alone' => 'Continued Alone (No Other Rides)',
      'start_backup' => 'Trip Started With 1 Male + 1 Female',
      _ => 'Cancelled',
    };
    final id = a['id'].toString();
    final reviewedBy = _s(a['reviewed_by_name']);
    return WTableRow(
      color: isNew ? W.dangerRow : null,
      cells: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _person(
              driver,
              'Driver · ${_s(a['driver_gender'])}',
              a['driver_id'],
            ),
            const SizedBox(height: 6),
            _person(
              pax,
              'Passenger · ${_s(a['passenger_gender'])}',
              a['passenger_id'],
            ),
          ],
        ),
        WTwoLine(
          '${_s(a['pickup'])} → ${_s(a['destination'])}',
          [
            if (dep != null) '${wShortDate(dep)} · ${wTime(dep)}',
            if (car.isNotEmpty) car,
          ].join(' · '),
        ),
        WTwoLine(cancelled, status),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            isNew
                ? const WBadge('New', Tone.danger)
                : const WBadge('Reviewed', Tone.success),
            const SizedBox(height: 3),
            Text(
              isNew
                  ? adminAgo(a['created_at'])
                  : (reviewedBy.isEmpty ? 'Reviewed' : 'By $reviewedBy'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: W.tiny,
            ),
          ],
        ),
        isNew
            ? WButton(
                _busy.contains(id) ? 'Saving…' : 'Mark Reviewed',
                kind: WButtonKind.secondary,
                height: 32,
                onPressed: _busy.contains(id) ? null : () => _review(a),
              )
            : const SizedBox.shrink(),
      ],
    );
  }

  Widget _person(String name, String sub, dynamic userId) {
    final id = _s(userId);
    return InkWell(
      onTap: id.isEmpty ? null : () => wGo(context, AdminRoutes.user(id)),
      child: Row(
        children: [
          WAvatar(name, size: 28),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: W.strong.copyWith(color: W.plum),
                ),
                Text(sub, maxLines: 1, style: W.tiny),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
