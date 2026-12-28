import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Realtime on bookings rows (Item 56e): when a Passenger joins or cancels,
/// the server re-shares the fares (fare_locked) and the page reloads its
/// existing values without being reopened. Only rows the user may read
/// arrive (RLS). Calls [onChange] at most once per 600 ms.
class BookingWatch {
  BookingWatch(this.onChange);

  final VoidCallback onChange;
  RealtimeChannel? _channel;
  Timer? _debounce;
  String? _key;

  /// Watch one column value, e.g. ('ride_id', rideId) or ('id', bookingId)
  /// or ('passenger_id', myId). Calling again with the same filter is a no-op.
  void watch(String column, String value) {
    if (value.isEmpty) return;
    final key = '$column=$value';
    if (_key == key) return;
    stop();
    _key = key;
    try {
      _channel = Supabase.instance.client
          .channel('bookings-$key-${identityHashCode(this)}')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'bookings',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: column,
              value: value,
            ),
            callback: (_) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 600), onChange);
            },
          )
          .subscribe();
    } catch (e) {
      debugPrint('BookingWatch: $e');
    }
  }

  void stop() {
    _debounce?.cancel();
    _channel?.unsubscribe();
    _channel = null;
    _key = null;
  }
}
