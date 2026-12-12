import 'package:flutter/material.dart';

import '../services/admin_notifications.dart';
import '../services/admin_session.dart';
import '../theme/admin_theme.dart';
import '../widgets/admin_layout.dart';
import '../widgets/common.dart';
import '../widgets/notification_widgets.dart';

/// All admin notifications, 20 per page, filters All / Unread / SOS.
class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key});

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  static const _size = 20;
  final _nt = AdminNotifications.instance;
  NotifFilter _f = NotifFilter.all;
  int _page = 0;
  int _total = 0;
  List<Map<String, dynamic>> _rows = [];
  bool _loading = true;
  bool _refreshing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nt.addListener(_reloadQuietly);
    _load();
  }

  @override
  void dispose() {
    _nt.removeListener(_reloadQuietly);
    super.dispose();
  }

  // Realtime / mark-as-read: refresh the visible page without a spinner.
  void _reloadQuietly() {
    if (!_loading && !_refreshing) _load(quiet: true);
  }

  Future<void> _load({bool quiet = false}) async {
    if (!quiet && _rows.isEmpty) {
      setState(() => _loading = true);
    }
    _refreshing = true;
    try {
      final (rows, total) = await _nt.page(
        filter: _f,
        offset: _page * _size,
        limit: _size,
      );
      _rows = rows;
      _total = total;
      _error = null;
    } catch (e) {
      debugPrint('notifications page: $e');
      _error = 'Could not load notifications. Please try again.';
    }
    if (mounted) {
      setState(() {
        _loading = false;
        _refreshing = false;
      });
    }
  }

  void _setFilter(int i) {
    _f = NotifFilter.values[i];
    _page = 0;
    _rows = [];
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _page == 0 ? notifArrange(_rows, _f) : _rows;
    return ListenableBuilder(
      listenable: Listenable.merge([_nt, AdminSession.instance]),
      builder: (context, _) => AdminPage(
        route: AdminRoutes.notifications,
        refreshing: _refreshing && !_loading,
        crumbs: const [Crumb('Overview'), Crumb('Notifications')],
        children: [
          WPageHeader(
            title: 'Notifications',
            description: 'SOS alerts, driver verifications, reports and more.',
            actions: [
              if (_nt.unread > 0)
                WButton(
                  'Mark all as read',
                  kind: WButtonKind.secondary,
                  onPressed: _nt.markAllRead,
                ),
            ],
          ),
          WCard(
            padding: EdgeInsets.zero,
            footer: _loading
                ? null
                : WPager(
                    total: _total,
                    page: _page,
                    pageSize: _size,
                    text: '$_total notification${_total == 1 ? '' : 's'}',
                    onPage: (p) {
                      _page = p;
                      _load();
                    },
                  ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                WTabs(
                  labels: const ['All', 'Unread', 'SOS'],
                  index: _f.index,
                  onChanged: _setFilter,
                ),
                if (_loading)
                  const WLoading()
                else if (_error != null)
                  WEmpty(_error!, icon: Icons.error_outline_rounded)
                else if (rows.isEmpty)
                  const WEmpty(
                    "You're all caught up.",
                    icon: Icons.notifications_none_rounded,
                  )
                else
                  for (var i = 0; i < rows.length; i++) ...[
                    if (i > 0) const Divider(height: 1, color: W.divider),
                    NotifRow(rows[i], onTap: () => notifOpen(context, rows[i])),
                  ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
