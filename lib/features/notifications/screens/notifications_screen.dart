import 'package:flutter/material.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../admin/screens/admin_shell.dart';
import '../../chat/screens/chat_screen.dart';
import '../../navigation/screens/activity_screen.dart';
import '../../navigation/screens/main_navigation_screen.dart';
import '../../rides/screens/booking_requests_screen.dart';
import '../../tracking/screens/track_ride_screen.dart';
import '../../verification/verification_entry.dart';
import '../services/notification_service.dart';
import '../../../core/widgets/nx_snackbar.dart';

/// Notifications grouped into Today and Earlier. Tap a row to open what it is about.
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _Look {
  const _Look(this.icon, this.color, this.background, {this.cta});
  final String icon; // NxIcons svg
  final Color color;
  final Color background;
  final String? cta;
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  final _service = NotificationService();
  late final Stream<List<Map<String, dynamic>>> _stream = _service
      .watchNotifications();

  // ------------------------------------------------------------ what is it?

  String _kind(Map<String, dynamic> n) {
    final t = n['type']?.toString().toLowerCase() ?? '';
    final title = n['title']?.toString().toLowerCase() ?? '';
    final msg = n['message']?.toString().toLowerCase() ?? '';

    if (t == 'message' || t == 'chat') return 'message';
    if (t == 'sos') return 'sos';
    if (t == 'verification' || title.contains('verif')) {
      return title.contains('not approved') ||
              title.contains('changes') ||
              title.contains('reject')
          ? 'verify_bad'
          : 'verify_ok';
    }
    if (t == 'warning' ||
        title.contains('suspend') ||
        title.contains('warning')) {
      return 'warning';
    }
    if (t == 'announcement') return 'announce';
    if (t == 'report') return 'report';
    if (t == 'demand' || title.contains('demand')) return 'demand';
    if (t == 'weather' || title.contains('rain') || title.contains('weather')) {
      return 'weather';
    }
    if (t.contains('payment') ||
        title.contains('payment') ||
        title.contains('paid')) {
      if (title.contains('reminder') || msg.contains('not paid')) {
        return 'pay_reminder';
      }
      return 'pay_received';
    }
    if (t.contains('rating') || title.contains('rate')) return 'rate';
    if (t == 'ride_started' || t == 'track' || title.contains('on the way')) {
      return 'track';
    }
    if (t.contains('request') ||
        title.contains('booking request') ||
        msg.contains('wants to join')) {
      return 'request';
    }
    if (title.contains('accepted') || t == 'booking_accepted') {
      return 'accepted';
    }
    if (title.contains('rejected') ||
        title.contains('cancel') ||
        t == 'booking_rejected') {
      return 'rejected';
    }
    return 'general';
  }

  _Look _look(String kind) => switch (kind) {
    'message' => const _Look(NxIcons.chat, Nx.pink, Nx.pinkSoft),
    'sos' => const _Look(
      NxIcons.phone,
      Nx.red,
      Nx.redSoft,
      cta: 'Open reports',
    ),
    'track' => const _Look(
      NxIcons.pin,
      Nx.purple,
      Nx.purpleSoft,
      cta: 'Track driver',
    ),
    'pay_received' => const _Look(
      NxIcons.cash,
      Nx.green,
      Nx.greenSoft,
      cta: 'Confirm payment',
    ),
    'pay_reminder' => const _Look(
      NxIcons.clockAmber,
      Nx.amber,
      Nx.amberSoft,
      cta: 'Pay now',
    ),
    'rate' => const _Look(
      NxIcons.star,
      Nx.amber,
      Nx.amberSoft,
      cta: 'Rate now',
    ),
    'accepted' => const _Look(NxIcons.check, Nx.green, Nx.greenSoft),
    'request' => const _Look(
      NxIcons.personPlus,
      Nx.purple,
      Nx.purpleSoft,
      cta: 'View request',
    ),
    'rejected' => const _Look(NxIcons.cross, Nx.red, Nx.redSoft),
    'demand' => const _Look(NxIcons.demand, Nx.red, Nx.redSoft),
    'weather' => const _Look(NxIcons.rain, Nx.blue, Nx.blueSoft),
    'verify_ok' => const _Look(NxIcons.shield, Nx.green, Nx.greenSoft),
    'verify_bad' => const _Look(
      NxIcons.shieldX,
      Nx.red,
      Nx.redSoft,
      cta: 'Fix and resubmit',
    ),
    'warning' => const _Look(NxIcons.shieldX, Nx.red, Nx.redSoft),
    'announce' => const _Look(NxIcons.bell, Nx.orange, Nx.orangeSoft),
    'report' => const _Look(NxIcons.question, Nx.blue, Nx.blueSoft),
    _ => const _Look(NxIcons.bell, Nx.purple, Nx.purpleSoft),
  };

  // ------------------------------------------------------------ actions

  void _goActivity(int tab) {
    activityTab.value = tab;
    mainTab.value = 1;
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Future<void> _open(Map<String, dynamic> n) async {
    final id = n['id']?.toString();
    if (id != null && n['is_read'] != true) {
      try {
        await _service.markAsRead(id);
      } catch (_) {}
    }
    if (!mounted) return;

    final bookingId = n['booking_id']?.toString();
    final msg = n['message']?.toString().toLowerCase() ?? '';
    switch (_kind(n)) {
      case 'message':
        if (bookingId != null) {
          await Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => ChatScreen(bookingId: bookingId)),
          );
        }
      case 'request':
        await Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const BookingRequestsScreen()),
        );
      case 'pay_received':
        _goActivity(1);
      case 'rate':
        _goActivity(
          (msg.contains('rider') || msg.contains('passenger')) ? 1 : 0,
        );
      case 'track':
        if (bookingId != null) {
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => TrackRideScreen(bookingId: bookingId),
            ),
          );
        } else {
          _goActivity(0);
        }
      case 'sos':
        await Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const AdminShell(initialIndex: 2)),
        );
      case 'accepted' || 'rejected' || 'pay_reminder':
        _goActivity(0);
      case 'verify_ok' || 'verify_bad':
        await openDriverVerification(context);
      default:
        break;
    }
  }

  Future<void> _markAll() async {
    try {
      await _service.markAllAsRead();
    } catch (e) {
      if (mounted) {
        debugPrint('Mark all read failed: $e');
        showAppSnack(
          context,
          'Could not update. Please try again.',
          success: false,
        );
      }
    }
  }

  // ------------------------------------------------------------ time labels

  bool _isToday(DateTime t) {
    final now = DateTime.now();
    return t.year == now.year && t.month == now.month && t.day == now.day;
  }

  String _when(DateTime t) {
    final now = DateTime.now();
    if (_isToday(t)) {
      final d = now.difference(t);
      if (d.inMinutes < 1) return 'Just now';
      if (d.inMinutes < 60) return '${d.inMinutes} min ago';
      return '${d.inHours} hr ago';
    }
    final days = DateTime(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime(t.year, t.month, t.day)).inDays;
    if (days == 1) return 'Yesterday';
    const wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    if (days < 7) return wd[t.weekday - 1];
    const m = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${t.day} ${m[t.month - 1]}';
  }

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Nx.page,
      body: StreamBuilder<List<Map<String, dynamic>>>(
        stream: _stream,
        builder: (context, snap) {
          final all = snap.data ?? const [];
          final hasUnread = all.any((n) => n['is_read'] != true);
          final today = <Map<String, dynamic>>[];
          final earlier = <Map<String, dynamic>>[];
          for (final n in all) {
            final t = DateTime.tryParse(
              n['created_at']?.toString() ?? '',
            )?.toLocal();
            (t != null && _isToday(t) ? today : earlier).add(n);
          }

          return ListView(
            padding: EdgeInsets.zero,
            children: [
              NxPageHeader(
                title: 'Notifications',
                trailing: hasUnread
                    ? TextButton(
                        onPressed: _markAll,
                        style: TextButton.styleFrom(
                          backgroundColor: Colors.white.withValues(alpha: 0.14),
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        child: const Text('Mark all as read'),
                      )
                    : null,
              ),
              Transform.translate(
                offset: const Offset(0, -24),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (snap.hasError)
                        _empty(
                          'Could not load notifications',
                          'Check your connection and open this page again.',
                        )
                      else if (!snap.hasData)
                        Container(
                          height: 160,
                          decoration: Nx.cardBox(),
                          alignment: Alignment.center,
                          child: const CircularProgressIndicator(
                            color: Nx.purple,
                          ),
                        )
                      else if (all.isEmpty)
                        _empty(
                          'No notifications yet',
                          'Booking updates, messages and payment reminders will show here.',
                        )
                      else ...[
                        if (today.isNotEmpty) ...[
                          _group('Today'),
                          _card(today),
                          const SizedBox(height: 12),
                        ],
                        if (earlier.isNotEmpty) ...[
                          _group('Earlier'),
                          _card(earlier),
                        ],
                      ],
                      const SizedBox(height: 24),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _group(String text) => Padding(
    padding: const EdgeInsets.only(left: 2, bottom: 10, top: 4),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: Nx.subtle,
      ),
    ),
  );

  Widget _card(List<Map<String, dynamic>> list) => Container(
    decoration: Nx.cardBox(),
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        for (var i = 0; i < list.length; i++)
          _row(list[i], last: i == list.length - 1),
      ],
    ),
  );

  Widget _row(Map<String, dynamic> n, {required bool last}) {
    final unread = n['is_read'] != true;
    final look = _look(_kind(n));
    final t = DateTime.tryParse(n['created_at']?.toString() ?? '')?.toLocal();
    final title = n['title']?.toString() ?? 'NexRide';
    final message = n['message']?.toString() ?? '';

    return Semantics(
      button: true,
      label: '${unread ? 'Unread. ' : ''}$title. $message',
      excludeSemantics: true,
      child: Material(
        color: unread ? const Color(0xFFF9F7FB) : Colors.white,
        child: InkWell(
          onTap: () => _open(n),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              border: last
                  ? null
                  : const Border(bottom: BorderSide(color: Nx.line)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                NxIconTile(look.icon, background: look.background),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: Nx.ink,
                        ),
                      ),
                      if (message.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          message,
                          style: const TextStyle(
                            fontSize: 13,
                            color: Nx.subtle,
                            height: 1.4,
                          ),
                        ),
                      ],
                      if (t != null) ...[
                        const SizedBox(height: 3),
                        Text(
                          _when(t),
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: Nx.muted,
                          ),
                        ),
                      ],
                      if (unread && look.cta != null) ...[
                        const SizedBox(height: 7),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Nx.purple,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Text(
                            look.cta!,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (unread)
                  Container(
                    width: 9,
                    height: 9,
                    margin: const EdgeInsets.only(top: 6, left: 8),
                    decoration: const BoxDecoration(
                      color: Nx.purple,
                      shape: BoxShape.circle,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _empty(String title, String message) => Container(
    padding: const EdgeInsets.all(24),
    decoration: Nx.cardBox(),
    child: Column(
      children: [
        const NxIconTile(
          NxIcons.bell,
          background: Nx.purpleSoft,
          size: 56,
          iconSize: 40,
          radius: 16,
        ),
        const SizedBox(height: 12),
        Text(
          title,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: Nx.ink,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13.5, color: Nx.muted, height: 1.45),
        ),
      ],
    ),
  );
}
