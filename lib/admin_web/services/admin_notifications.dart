import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Filter tabs of the bell dropdown and the Notifications page.
enum NotifFilter { all, unread, sos }

/// Admin notifications (table admin_notifications, filled by triggers in
/// supabase/migrations/2026_12_12_e_admin_notifications.sql). Realtime:
/// new rows show at once, and a new SOS raises [newSos] for the red toast.
class AdminNotifications extends ChangeNotifier {
  AdminNotifications._();
  static final instance = AdminNotifications._();

  static const table = 'admin_notifications';
  SupabaseClient get _db => Supabase.instance.client;

  /// Latest rows (dropdown shows 8 after filtering).
  List<Map<String, dynamic>> latest = [];
  int unread = 0;
  bool loaded = false;

  /// Table missing (SQL not run yet) or no access.
  bool unavailable = false;

  /// Set when a new SOS notification arrives (cleared by the toast).
  final newSos = ValueNotifier<Map<String, dynamic>?>(null);

  RealtimeChannel? _channel;

  Future<void> start() async {
    await load();
    _channel?.unsubscribe();
    _channel = _db
        .channel('admin-notifications')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: table,
          callback: (p) {
            if (p.eventType == PostgresChangeEvent.insert &&
                p.newRecord['type'] == 'sos') {
              newSos.value = Map<String, dynamic>.from(p.newRecord);
            }
            load();
          },
        )
        .subscribe();
  }

  void stop() {
    _channel?.unsubscribe();
    _channel = null;
    latest = [];
    unread = 0;
    loaded = false;
    newSos.value = null;
  }

  Future<void> load() async {
    try {
      final rows = await _db
          .from(table)
          .select()
          .order('created_at', ascending: false)
          .limit(30);
      latest = List<Map<String, dynamic>>.from(rows);
      unread = await _db
          .from(table)
          .count(CountOption.exact)
          .eq('is_read', false);
      unavailable = false;
    } catch (e) {
      debugPrint('admin_notifications load: $e');
      unavailable = true;
    }
    loaded = true;
    notifyListeners();
  }

  /// One page for the Notifications page.
  Future<(List<Map<String, dynamic>>, int)> page({
    required NotifFilter filter,
    required int offset,
    required int limit,
  }) async {
    var q = _db.from(table).select();
    if (filter == NotifFilter.unread) q = q.eq('is_read', false);
    if (filter == NotifFilter.sos) q = q.eq('type', 'sos');
    final res = await q
        .order('created_at', ascending: false)
        .range(offset, offset + limit - 1)
        .count(CountOption.exact);
    return (List<Map<String, dynamic>>.from(res.data), res.count);
  }

  Future<void> markRead(String id) async {
    for (final n in latest) {
      if (n['id'] == id && n['is_read'] != true) {
        n['is_read'] = true;
        if (unread > 0) unread--;
      }
    }
    notifyListeners();
    try {
      await _db.from(table).update({'is_read': true}).eq('id', id);
    } catch (e) {
      debugPrint('admin_notifications markRead: $e');
    }
  }

  Future<void> markAllRead() async {
    for (final n in latest) {
      n['is_read'] = true;
    }
    unread = 0;
    notifyListeners();
    try {
      await _db.from(table).update({'is_read': true}).eq('is_read', false);
    } catch (e) {
      debugPrint('admin_notifications markAllRead: $e');
    }
    await load();
  }

  /// Id of the SOS alert a notification links to (`/sos/<id>`), if any.
  static String? sosId(Map<String, dynamic> n) {
    final link = n['link']?.toString() ?? '';
    return link.startsWith('/sos/') ? link.substring(5) : null;
  }
}

/// "Just now", "12 min ago", "3 h ago", "Yesterday", "4 days ago", "12 Dec".
String notifAgo(dynamic value) {
  final t = DateTime.tryParse(value?.toString() ?? '')?.toLocal();
  if (t == null) return '';
  final now = DateTime.now();
  final d = now.difference(t);
  if (d.inMinutes < 1) return 'Just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(t.year, t.month, t.day);
  final days = today.difference(day).inDays;
  if (days == 0) return '${d.inHours} h ago';
  if (days == 1) return 'Yesterday';
  if (days < 7) return '$days days ago';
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
