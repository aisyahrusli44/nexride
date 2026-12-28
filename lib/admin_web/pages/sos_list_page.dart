import 'package:flutter/material.dart';

import '../../features/admin/screens/admin_sos_screen.dart' show sosRoute;
import '../../features/admin/services/admin_service.dart';
import '../services/admin_session.dart';
import '../theme/admin_theme.dart';
import '../widgets/admin_layout.dart';
import '../widgets/common.dart';

String _s(dynamic v) => v?.toString().trim() ?? '';

/// SOS alerts: Active and Handled, newest first. Click a row to open it.
class SosListPage extends StatefulWidget {
  const SosListPage({super.key});

  @override
  State<SosListPage> createState() => _SosListPageState();
}

class _SosListPageState extends State<SosListPage> {
  final _session = AdminSession.instance;
  static const _statuses = ['active', 'handled'];
  final Map<String, List<Map<String, dynamic>>> _data = {};
  int _tab = 0;
  bool _loading = true;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    final c = _session.cache['sosList'];
    if (c is Map<String, List<Map<String, dynamic>>>) {
      _data.addAll(c);
      _loading = false;
      _refreshing = true;
    }
    _load();
  }

  Future<void> _load() async {
    try {
      for (final st in _statuses) {
        _data[st] = await _session.service.listSos(status: st);
      }
      _session.cache['sosList'] = Map.of(_data);
    } catch (e) {
      if (mounted) {
        wError(context, 'Could not load SOS alerts. ${wErrorText(e)}');
      }
    }
    if (mounted) {
      setState(() {
        _loading = false;
        _refreshing = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _data['active']?.length ?? 0;
    final rows = _data[_statuses[_tab]] ?? const [];
    final isActive = _tab == 0;
    return AdminPage(
      route: AdminRoutes.sosList,
      refreshing: _refreshing,
      crumbs: const [Crumb('Manage'), Crumb('SOS alerts')],
      children: [
        WPageHeader(
          title: 'SOS alerts',
          description: 'Students who pressed SOS during a ride.',
          actions: [
            if (active > 0)
              WBadge('$active active now', Tone.danger, dot: true),
          ],
        ),
        WCard(
          padding: EdgeInsets.zero,
          footer: _loading
              ? null
              : Text(
                  '${rows.length} ${isActive ? 'active' : 'handled'} '
                  'alert${rows.length == 1 ? '' : 's'}',
                  style: W.small,
                ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              WTabs(
                labels: const ['Active', 'Handled'],
                counts: [for (final s in _statuses) _data[s]?.length],
                index: _tab,
                onChanged: (i) => setState(() => _tab = i),
              ),
              if (_loading)
                const WLoading()
              else
                WTable(
                  minWidth: 760,
                  empty: isActive
                      ? 'No active SOS alerts. All safe.'
                      : 'No handled SOS alerts yet.',
                  emptyIcon: Icons.verified_outlined,
                  columns: const [
                    WColumn('Student', flex: 22),
                    WColumn('Ride', flex: 34),
                    WColumn('Sent', flex: 16),
                    WColumn('Status', flex: 22),
                    WColumn('', flex: 14, alignEnd: true),
                  ],
                  rows: [for (final a in rows) _row(a, isActive)],
                ),
            ],
          ),
        ),
      ],
    );
  }

  WTableRow _row(Map<String, dynamic> a, bool active) {
    final name = _s(a['student_name']).isEmpty
        ? 'Student'
        : _s(a['student_name']);
    final sent = wParse(a['created_at']);
    final note = _s(a['admin_note']);
    void open() => wGo(context, AdminRoutes.sos(a['id'].toString()));
    return WTableRow(
      onTap: open,
      color: active ? W.dangerRow : null,
      cells: [
        Row(
          children: [
            WAvatar(
              name,
              size: 30,
              tint: active ? (W.dangerBg, W.danger) : null,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: W.strong,
              ),
            ),
          ],
        ),
        WCell(sosRoute(a)),
        WTwoLine(
          sent == null ? '-' : wShortDate(sent),
          '${wTime(sent)} · ${adminAgo(a['created_at'])}',
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            active
                ? const WBadge('Active', Tone.danger)
                : const WBadge('Handled', Tone.success),
            const SizedBox(height: 3),
            Text(
              active
                  ? (a['safe_at'] != null ? 'Passenger Marked Safe' : 'Waiting for admin')
                  : (note.isEmpty ? 'No note written' : note),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: W.tiny,
            ),
          ],
        ),
        WButton(
          active ? 'Open alert' : 'View',
          kind: active ? WButtonKind.red : WButtonKind.secondary,
          height: 32,
          onPressed: open,
        ),
      ],
    );
  }
}
