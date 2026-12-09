import 'package:supabase_flutter/supabase_flutter.dart';

class NotificationService {
  NotificationService({SupabaseClient? client})
    : _supabase = client ?? Supabase.instance.client;

  final SupabaseClient _supabase;

  String get _currentUserId {
    final user = _supabase.auth.currentUser;

    if (user == null) {
      throw Exception('Please log in to view notifications.');
    }

    return user.id;
  }

  Future<List<Map<String, dynamic>>> getNotifications() async {
    final result = await _supabase
        .from('notifications')
        .select(
          'id, user_id, title, message, type, booking_id, is_read, created_at',
        )
        .eq('user_id', _currentUserId)
        .order('created_at', ascending: false);

    return List<Map<String, dynamic>>.from(result);
  }

  Future<void> markAsRead(String notificationId) async {
    await _supabase
        .from('notifications')
        .update({'is_read': true})
        .eq('id', notificationId)
        .eq('user_id', _currentUserId);
  }

  Future<void> markAllAsRead() async {
    await _supabase
        .from('notifications')
        .update({'is_read': true})
        .eq('user_id', _currentUserId)
        .eq('is_read', false);
  }

  Future<int> getUnreadCount() async {
    final result = await _supabase
        .from('notifications')
        .select('id')
        .eq('user_id', _currentUserId)
        .eq('is_read', false);

    return result.length;
  }

  Stream<List<Map<String, dynamic>>> watchNotifications() {
    final userId = _currentUserId;

    return _supabase
        .from('notifications')
        .stream(primaryKey: ['id'])
        .eq('user_id', userId)
        .order('created_at', ascending: false)
        .map((rows) => List<Map<String, dynamic>>.from(rows));
  }
}
