import 'package:flutter/painting.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Chat between a rider and a driver. One chat per booking.
class ChatService {
  ChatService({SupabaseClient? client})
    : _supabase = client ?? Supabase.instance.client;

  final SupabaseClient _supabase;

  static const quickReplies = [
    "I'm here",
    'Running 2 min late',
    'Where are you?',
    'Thank you!',
    'On my way to pickup',
  ];

  String get currentUserId {
    final user = _supabase.auth.currentUser;
    if (user == null) throw Exception('Please log in to use NexRide chat.');
    return user.id;
  }

  /// Messages tab list. Newest conversation first.
  Future<List<Map<String, dynamic>>> conversations() async {
    currentUserId;
    final rows = await _supabase.rpc('my_conversations');
    return List<Map<String, dynamic>>.from(rows as List);
  }

  /// Ride, other person and booking status for the chat header.
  Future<Map<String, dynamic>> context(String bookingId) async {
    final r = await _supabase.rpc(
      'chat_context',
      params: {'p_booking_id': bookingId},
    );
    return r == null ? {} : Map<String, dynamic>.from(r as Map);
  }

  Future<void> markRead(String bookingId) async {
    try {
      await _supabase.rpc(
        'mark_chat_read',
        params: {'p_booking_id': bookingId},
      );
    } catch (_) {}
  }

  Future<List<Map<String, dynamic>>> getMessages(String bookingId) async {
    currentUserId;
    final result = await _supabase
        .from('messages')
        .select('id, booking_id, sender_id, content, created_at, read_at')
        .eq('booking_id', bookingId)
        .order('created_at');
    return List<Map<String, dynamic>>.from(result);
  }

  Future<void> sendMessage({
    required String bookingId,
    required String content,
  }) async {
    final trimmed = content.trim();
    if (trimmed.isEmpty) return;
    await _supabase.from('messages').insert({
      'booking_id': bookingId,
      'sender_id': currentUserId,
      'content': trimmed,
    });
  }

  Stream<List<Map<String, dynamic>>> watchMessages(String bookingId) {
    currentUserId;
    return _supabase
        .from('messages')
        .stream(primaryKey: ['id'])
        .eq('booking_id', bookingId)
        .order('created_at')
        .map((rows) => List<Map<String, dynamic>>.from(rows));
  }
}

/// "4:12 PM"
String chatTime(DateTime t) {
  final l = t.toLocal();
  final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
  return '$h:${l.minute.toString().padLeft(2, '0')} ${l.hour < 12 ? 'AM' : 'PM'}';
}

/// "4:12 PM" today, "Yesterday", "Tue" this week, else "14 Nov".
String chatListTime(DateTime t) {
  final l = t.toLocal();
  final now = DateTime.now();
  final days = DateTime(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime(l.year, l.month, l.day)).inDays;
  if (days <= 0) return chatTime(l);
  if (days == 1) return 'Yesterday';
  const wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  if (days < 7) return wd[l.weekday - 1];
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
  return '${l.day} ${m[l.month - 1]}';
}

/// "Fri 4:30 PM" (short ride time for list rows)
String chatRideTime(DateTime t) {
  final l = t.toLocal();
  const wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  return '${wd[l.weekday - 1]} ${chatTime(l)}';
}

/// Place name without the " · KSAS" suffix when it is just the campus.
String chatPlace(String? s) {
  if (s == null || s.isEmpty) return '-';
  final parts = s.split(' · ');
  return parts.length == 2 && parts[0].toUpperCase() == parts[1].toUpperCase()
      ? parts[0]
      : s.replaceAll(' · ', ', ');
}

/// Avatar colours picked from the name, so the same person keeps the same colour.
(Color, Color) chatTint(String name) {
  const tints = [
    (Color(0xFFEFE8F4), Color(0xFF6A2C91)),
    (Color(0xFFFCEEF5), Color(0xFFBE185D)),
    (Color(0xFFE9F6EC), Color(0xFF15803D)),
    (Color(0xFFE8EEFB), Color(0xFF1D4ED8)),
    (Color(0xFFE6F4F1), Color(0xFF0F766E)),
  ];
  var h = 0;
  for (final c in name.codeUnits) {
    h = (h + c) % 997;
  }
  return tints[h % tints.length];
}
