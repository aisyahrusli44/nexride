import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Live counts for the bottom nav:
/// - [messages]: unread chat messages in all conversations.
/// - [bookingUpdates]: unseen booking news for passengers (accepted,
///   declined, cancelled or changed), from unread notifications.
///   The driver's new booking requests come from BookingRequestCount.
class NavBadges {
  NavBadges._();
  static final instance = NavBadges._();

  final messages = ValueNotifier<int>(0);
  final bookingUpdates = ValueNotifier<int>(0);

  final List<RealtimeChannel> _channels = [];
  Timer? _timer;
  List<String> _updateIds = [];

  SupabaseClient get _db => Supabase.instance.client;

  void start() {
    stop();
    refresh();
    // Backup check, in case live updates are off for a table.
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => refresh());
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return;
    try {
      _channels.add(
        _db
            .channel('nav-badges-messages-$uid')
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'messages',
              callback: (_) => refreshMessages(),
            )
            .subscribe(),
      );
      _channels.add(
        _db
            .channel('nav-badges-notifications-$uid')
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'notifications',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'user_id',
                value: uid,
              ),
              callback: (_) => refreshBookingUpdates(),
            )
            .subscribe(),
      );
    } catch (_) {}
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    for (final c in _channels) {
      _db.removeChannel(c);
    }
    _channels.clear();
  }

  Future<void> refresh() =>
      Future.wait([refreshMessages(), refreshBookingUpdates()]);

  Future<void> refreshMessages() async {
    if (_db.auth.currentUser == null) {
      messages.value = 0;
      return;
    }
    try {
      final rows = await _db.rpc('my_conversations');
      var n = 0;
      for (final r in rows as List) {
        n += ((r as Map)['unread'] as num?)?.toInt() ?? 0;
      }
      messages.value = n;
    } catch (_) {
      // Keep the last number if the check fails.
    }
  }

  /// A booking notification for the passenger (same words the
  /// notifications page uses to pick its icon).
  static bool isBookingUpdate(Map<String, dynamic> n) {
    final t = n['type']?.toString().toLowerCase() ?? '';
    final title = n['title']?.toString().toLowerCase() ?? '';
    if (t.contains('request') || title.contains('booking request')) {
      return false; // driver side: counted by BookingRequestCount
    }
    return t == 'booking_accepted' ||
        t == 'booking_rejected' ||
        t == 'booking_cancelled' ||
        t == 'booking_updated' ||
        t == 'ride_updated' ||
        t == 'ride_cancelled' ||
        title.contains('accepted') ||
        title.contains('rejected') ||
        title.contains('declined') ||
        title.contains('cancel') ||
        title.contains('ride updated') ||
        title.contains('ride changed');
  }

  Future<void> refreshBookingUpdates() async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) {
      bookingUpdates.value = 0;
      return;
    }
    try {
      final rows = await _db
          .from('notifications')
          .select('id, type, title')
          .eq('user_id', uid)
          .eq('is_read', false);
      _updateIds = [
        for (final r in rows)
          if (isBookingUpdate(Map<String, dynamic>.from(r))) r['id'].toString(),
      ];
      bookingUpdates.value = _updateIds.length;
    } catch (_) {}
  }

  /// The student opened Activity: booking news counts as seen.
  Future<void> markBookingUpdatesSeen() async {
    final ids = List<String>.from(_updateIds);
    if (ids.isEmpty) return;
    bookingUpdates.value = 0;
    _updateIds = [];
    try {
      await _db
          .from('notifications')
          .update({'is_read': true})
          .inFilter('id', ids);
    } catch (_) {
      refreshBookingUpdates();
    }
  }
}
