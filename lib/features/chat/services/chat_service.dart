import 'package:flutter/painting.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Chat between a passenger and a driver. One chat per passenger per ride.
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
        .order('created_at', ascending: true); // oldest first
    return List<Map<String, dynamic>>.from(result);
  }

  /// One chat per passenger per ride. A passenger who cancelled and booked
  /// the same ride again has more than one booking; all of them are one chat.
  /// Returns (all booking ids of that passenger on that ride, the booking to
  /// send new messages to = the newest one that is not cancelled).
  Future<({List<String> ids, String current})> thread(String bookingId) async {
    try {
      final b = await _supabase
          .from('bookings')
          .select('ride_id, passenger_id')
          .eq('id', bookingId)
          .maybeSingle();
      if (b == null) return (ids: [bookingId], current: bookingId);
      final rows = await _supabase
          .from('bookings')
          .select('id, status, created_at')
          .eq('ride_id', b['ride_id'])
          .eq('passenger_id', b['passenger_id'])
          .order('created_at', ascending: false); // newest first
      final ids = {bookingId, for (final r in rows) r['id'].toString()};
      final live = rows.where((r) => r['status'] != 'cancelled').toList();
      final current = live.isNotEmpty ? live.first['id'].toString() : bookingId;
      return (ids: ids.toList(), current: current);
    } catch (_) {
      return (ids: [bookingId], current: bookingId);
    }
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

  /// Live messages of a chat, oldest first (newest at the bottom).
  /// [bookingIds] = every booking of this chat (see [thread]).
  Stream<List<Map<String, dynamic>>> watchMessages(List<String> bookingIds) {
    currentUserId;
    return _supabase
        .from('messages')
        .stream(primaryKey: ['id'])
        .inFilter('booking_id', bookingIds)
        .order('created_at', ascending: true)
        .map((rows) {
          final list = List<Map<String, dynamic>>.from(rows);
          list.sort(
            (a, b) => (a['created_at']?.toString() ?? '').compareTo(
              b['created_at']?.toString() ?? '',
            ),
          );
          return list;
        });
  }

  /// Adds 'other_id', 'other_is_driver' and 'other_photo' to chat list rows
  /// (from the booking: the other person is the driver or the passenger).
  Future<List<Map<String, dynamic>>> addPeople(
    List<Map<String, dynamic>> rows,
  ) async {
    if (rows.isEmpty) return rows;
    final me = currentUserId;
    try {
      final bookingIds = rows.map((c) => c['booking_id'].toString()).toList();
      final bookings = await _supabase
          .from('bookings')
          .select('id, passenger_id, ride_id')
          .inFilter('id', bookingIds);
      final rideIds = bookings.map((b) => b['ride_id'].toString()).toSet();
      final rides = await _supabase
          .from('rides')
          .select('id, driver_id')
          .inFilter('id', rideIds.toList());
      final driverOf = {
        for (final r in rides) r['id'].toString(): r['driver_id']?.toString(),
      };
      final other = <String, (String?, bool)>{};
      for (final b in bookings) {
        final driver = driverOf[b['ride_id'].toString()];
        final passenger = b['passenger_id']?.toString();
        other[b['id'].toString()] = driver == me
            ? (passenger, false)
            : (driver, true);
      }
      final ids = other.values.map((o) => o.$1).whereType<String>().toSet();
      final photos = <String, String?>{};
      if (ids.isNotEmpty) {
        final ps = await _supabase
            .from('profiles')
            .select('id, avatar_url')
            .inFilter('id', ids.toList());
        for (final p in ps) {
          photos[p['id'].toString()] = p['avatar_url']?.toString();
        }
      }
      return [
        for (final c in rows)
          {
            ...c,
            'other_id': c['other_id'] ?? other[c['booking_id'].toString()]?.$1,
            'other_is_driver': other[c['booking_id'].toString()]?.$2 ?? false,
            'other_photo':
                photos[c['other_id'] ?? other[c['booking_id'].toString()]?.$1],
          },
      ];
    } catch (_) {
      return rows; // initials only
    }
  }

  /// Profile photo of one user, or null.
  Future<String?> photoOf(String userId) async {
    try {
      final p = await _supabase
          .from('profiles')
          .select('avatar_url')
          .eq('id', userId)
          .maybeSingle();
      final url = p?['avatar_url']?.toString().trim() ?? '';
      return url.isEmpty ? null : url;
    } catch (_) {
      return null;
    }
  }

  /// Chat list rows with one row per person per ride (newest booking wins).
  static List<Map<String, dynamic>> mergeThreads(
    List<Map<String, dynamic>> rows,
  ) {
    String key(Map<String, dynamic> c) =>
        '${c['ride_id'] ?? '${c['pickup']}|${c['destination']}|${c['departure_time']}'}'
        '#${c['other_id'] ?? c['other_name']}';
    final byKey = <String, Map<String, dynamic>>{};
    final order = <String>[];
    for (final c in rows) {
      final k = key(c);
      final seen = byKey[k];
      if (seen == null) {
        byKey[k] = Map<String, dynamic>.from(c);
        order.add(k);
        continue;
      }
      final merged = Map<String, dynamic>.from(seen);
      merged['unread'] =
          ((seen['unread'] as num?) ?? 0) + ((c['unread'] as num?) ?? 0);
      final seenAt = seen['last_at']?.toString() ?? '';
      final at = c['last_at']?.toString() ?? '';
      if (at.compareTo(seenAt) > 0) {
        for (final f in ['last_at', 'last_content', 'last_sender']) {
          merged[f] = c[f];
        }
      }
      // Open the active booking, not a cancelled one.
      if (seen['booking_status'] == 'cancelled' &&
          c['booking_status'] != 'cancelled') {
        merged['booking_id'] = c['booking_id'];
        merged['booking_status'] = c['booking_status'];
      }
      byKey[k] = merged;
    }
    final list = [for (final k in order) byKey[k]!];
    list.sort(
      (a, b) => (b['last_at']?.toString() ?? '').compareTo(
        a['last_at']?.toString() ?? '',
      ),
    );
    return list;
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
