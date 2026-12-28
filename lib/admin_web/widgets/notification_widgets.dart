import 'dart:async';

import 'package:flutter/material.dart';

import '../services/admin_notifications.dart';
import '../services/admin_session.dart';
import '../theme/admin_theme.dart';
import 'admin_layout.dart';
import 'common.dart';

/// Icon tile colours per notification type.
(IconData, Color, Color) notifLook(String? type) => switch (type) {
  'sos' => (Icons.sos_rounded, W.dangerBg, W.danger),
  'driver_verification' => (Icons.verified_user_outlined, W.warnBg, W.warn),
  'report' => (Icons.flag_outlined, W.dangerBg, W.danger),
  'payment' => (Icons.payments_outlined, W.infoBg, W.info),
  'safety' => (Icons.shield_outlined, W.dangerBg, W.danger),
  _ => (Icons.campaign_outlined, W.neutralBg, W.neutral),
};

/// Unhandled SOS = its alert is still in the active SOS list.
bool notifPinned(Map<String, dynamic> n) {
  final id = AdminNotifications.sosId(n);
  if (n['type'] != 'sos' || id == null) return false;
  return AdminSession.instance.sos.any((a) => a['id']?.toString() == id);
}

/// Filter + pin unhandled SOS on top (keeps newest first otherwise).
List<Map<String, dynamic>> notifArrange(
  List<Map<String, dynamic>> rows,
  NotifFilter f,
) {
  final l = rows.where((n) {
    if (f == NotifFilter.unread) return n['is_read'] != true;
    if (f == NotifFilter.sos) return n['type'] == 'sos';
    return true;
  }).toList();
  final pinned = l.where(notifPinned).toList();
  return [...pinned, ...l.where((n) => !notifPinned(n))];
}

/// Mark as read and open the linked page.
void notifOpen(BuildContext context, Map<String, dynamic> n) {
  final id = n['id']?.toString();
  if (id != null) AdminNotifications.instance.markRead(id);
  final link = n['link']?.toString() ?? '';
  if (link.isNotEmpty) wGo(context, link);
}

/// One notification row (dropdown and Notifications page).
class NotifRow extends StatefulWidget {
  const NotifRow(this.n, {super.key, required this.onTap});

  final Map<String, dynamic> n;
  final VoidCallback onTap;

  @override
  State<NotifRow> createState() => _NotifRowState();
}

class _NotifRowState extends State<NotifRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final n = widget.n;
    final unread = n['is_read'] != true;
    final sos = n['type'] == 'sos';
    final pinned = notifPinned(n);
    final look = notifLook(n['type']?.toString());
    final body = n['body']?.toString().trim() ?? '';
    final bg = pinned
        ? (_hover ? const Color(0xFFFDE8E8) : W.dangerBg)
        : (_hover ? W.tableHead : Colors.white);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          color: bg,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              WIconSquare(
                look.$1,
                bg: pinned ? Colors.white : look.$2,
                fg: look.$3,
                size: 34,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      n['title']?.toString() ?? 'Notification',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.35,
                        fontWeight: unread ? FontWeight.w600 : FontWeight.w500,
                        color: sos ? W.danger : W.ink,
                      ),
                    ),
                    if (body.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        body,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          height: 1.4,
                          color: W.muted,
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Text(
                      notifAgo(n['created_at']),
                      style: W.tiny.copyWith(fontSize: 11.5, color: W.subtle),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: unread ? W.plum : Colors.transparent,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Red unread-count badge for the bell: "9+" above 9, nothing at 0.
class NotifCountBadge extends StatelessWidget {
  const NotifCountBadge(this.count, {super.key});

  final int count;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    return Container(
      height: 18,
      constraints: const BoxConstraints(minWidth: 18),
      padding: const EdgeInsets.symmetric(horizontal: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: const Color(0xFFDC2626),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: Colors.white, width: 2),
      ),
      child: Text(
        count > 9 ? '9+' : '$count',
        textAlign: TextAlign.center,
        textHeightBehavior: const TextHeightBehavior(
          applyHeightToFirstAscent: false,
          applyHeightToLastDescent: false,
        ),
        style: const TextStyle(
          fontSize: 10.5,
          height: 1.0,
          fontWeight: FontWeight.w800,
          color: Colors.white,
        ),
      ),
    );
  }
}

// ===========================================================================
// Bell (top bar)
// ===========================================================================

class NotifBell extends StatefulWidget {
  const NotifBell({super.key});

  @override
  State<NotifBell> createState() => _NotifBellState();
}

class _NotifBellState extends State<NotifBell> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final nt = AdminNotifications.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([nt, AdminSession.instance]),
      builder: (context, _) {
        final count = nt.unread;
        // The badge sits OUTSIDE the button's Material/InkWell, in a Stack
        // that never clips, so its top-right part is always visible.
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Tooltip(
              message: 'Notifications',
              child: Material(
                color: _open ? W.plum50 : Colors.white,
                clipBehavior: Clip.none,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(W.rControl),
                  side: BorderSide(color: _open ? W.plum : W.border),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(W.rControl),
                  onTap: () => _show(context),
                  child: SizedBox(
                    width: 34,
                    height: 34,
                    child: Icon(
                      Icons.notifications_none_rounded,
                      size: 18,
                      color: _open ? W.plum : W.text2,
                    ),
                  ),
                ),
              ),
            ),
            if (count > 0)
              Positioned(
                top: -6,
                right: -6,
                child: IgnorePointer(child: NotifCountBadge(count)),
              ),
          ],
        );
      },
    );
  }

  Future<void> _show(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final pos = box.localToGlobal(
      Offset(box.size.width, box.size.height + 8),
      ancestor: overlay,
    );
    setState(() => _open = true);
    AdminNotifications.instance.load();
    // Dialog route: closes on outside click and on Esc.
    final link = await showGeneralDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close notifications',
      barrierColor: Colors.transparent,
      transitionDuration: Duration.zero,
      pageBuilder: (ctx, _, _) {
        final width = MediaQuery.sizeOf(ctx).width;
        final panelW = width < 420 ? width - 24 : 390.0;
        final right = (overlay.size.width - pos.dx).clamp(12.0, width);
        return Stack(
          children: [
            Positioned(
              top: pos.dy,
              right: right,
              width: panelW,
              child: NotifPanel(
                onPick: (n) => Navigator.of(ctx).pop(n),
                onViewAll: () =>
                    Navigator.of(ctx).pop(const <String, dynamic>{}),
              ),
            ),
          ],
        );
      },
    );
    if (mounted) setState(() => _open = false);
    if (link != null && context.mounted) {
      if (link['id'] == null) {
        wGo(context, AdminRoutes.notifications);
      } else {
        notifOpen(context, link);
      }
    }
  }
}

/// The dropdown under the bell.
class NotifPanel extends StatefulWidget {
  const NotifPanel({super.key, required this.onPick, required this.onViewAll});

  final ValueChanged<Map<String, dynamic>> onPick;
  final VoidCallback onViewAll;

  @override
  State<NotifPanel> createState() => _NotifPanelState();
}

class _NotifPanelState extends State<NotifPanel> {
  NotifFilter _f = NotifFilter.all;

  @override
  Widget build(BuildContext context) {
    final nt = AdminNotifications.instance;
    final maxH = MediaQuery.sizeOf(context).height - 90;
    return Material(
      color: Colors.white,
      elevation: 0,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: Container(
        constraints: BoxConstraints(maxHeight: maxH.clamp(240.0, 640.0)),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: W.border),
          boxShadow: const [
            BoxShadow(
              color: Color(0x1F18181B),
              blurRadius: 32,
              offset: Offset(0, 12),
            ),
          ],
        ),
        child: ListenableBuilder(
          listenable: Listenable.merge([nt, AdminSession.instance]),
          builder: (context, _) {
            final rows = notifArrange(nt.latest, _f).take(8).toList();
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                  child: Row(
                    children: [
                      const Text('Notifications', style: W.cardTitle),
                      if (nt.unread > 0) ...[
                        const SizedBox(width: 8),
                        WBadge('${nt.unread} new', Tone.plum, dot: false),
                      ],
                      const Spacer(),
                      if (nt.unread > 0)
                        WLink('Mark all as read', onTap: nt.markAllRead),
                    ],
                  ),
                ),
                WTabs(
                  labels: const ['All', 'Unread', 'SOS'],
                  index: _f.index,
                  onChanged: (i) => setState(() => _f = NotifFilter.values[i]),
                ),
                Flexible(
                  child: !nt.loaded
                      ? const WLoading()
                      : rows.isEmpty
                      ? WEmpty(
                          nt.unavailable
                              ? 'Notifications are not set up yet.'
                              : "You're all caught up.",
                          icon: Icons.notifications_none_rounded,
                        )
                      : ListView.separated(
                          shrinkWrap: true,
                          padding: EdgeInsets.zero,
                          itemCount: rows.length,
                          separatorBuilder: (_, _) =>
                              const Divider(height: 1, color: W.divider),
                          itemBuilder: (_, i) => NotifRow(
                            rows[i],
                            onTap: () => widget.onPick(rows[i]),
                          ),
                        ),
                ),
                InkWell(
                  onTap: widget.onViewAll,
                  child: Container(
                    height: 44,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      color: W.tableHead,
                      border: Border(top: BorderSide(color: W.divider)),
                    ),
                    child: const Text(
                      'View all notifications',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: W.plum,
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

// ===========================================================================
// Red toast for a new SOS (any page)
// ===========================================================================

class SosToast extends StatefulWidget {
  const SosToast({super.key});

  @override
  State<SosToast> createState() => _SosToastState();
}

class _SosToastState extends State<SosToast> {
  final _nt = AdminNotifications.instance;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    _nt.newSos.addListener(_changed);
  }

  @override
  void dispose() {
    _nt.newSos.removeListener(_changed);
    _hide?.cancel();
    super.dispose();
  }

  void _changed() {
    _hide?.cancel();
    if (_nt.newSos.value != null) {
      _hide = Timer(const Duration(seconds: 12), _close);
    }
    if (mounted) setState(() {});
  }

  void _close() => _nt.newSos.value = null;

  @override
  Widget build(BuildContext context) {
    final n = _nt.newSos.value;
    if (n == null) return const SizedBox.shrink();
    final title = n['title']?.toString() ?? '';
    final name = title.startsWith('Active SOS from ')
        ? title.substring('Active SOS from '.length)
        : 'a student';
    return Positioned(
      top: 16,
      right: 16,
      child: Material(
        color: W.red,
        elevation: 8,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 360,
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          child: Row(
            children: [
              const Icon(Icons.sos_rounded, color: Colors.white, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'New SOS from $name',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ),
              TextButton(
                onPressed: () {
                  final ctx = adminNavKey.currentContext;
                  _close();
                  if (ctx != null) notifOpen(ctx, n);
                },
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                child: const Text(
                  'View',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                tooltip: 'Close',
                onPressed: _close,
                icon: const Icon(
                  Icons.close_rounded,
                  color: Colors.white,
                  size: 18,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
