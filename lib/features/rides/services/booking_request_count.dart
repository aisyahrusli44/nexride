import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Live number of booking requests waiting for the signed-in driver.
/// Used by the Activity tab badge, the "As driver" tab and the Home strip.
class BookingRequestCount {
  BookingRequestCount._();
  static final instance = BookingRequestCount._();

  final count = ValueNotifier<int>(0);
  RealtimeChannel? _channel;
  Timer? _timer;

  SupabaseClient get _db => Supabase.instance.client;

  void start() {
    stop();
    refresh();
    // Backup check, in case live updates are off for the bookings table.
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => refresh());
    try {
      _channel = _db
          .channel('booking-requests-count')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'bookings',
            callback: (_) => refresh(),
          )
          .subscribe();
    } catch (_) {}
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    final c = _channel;
    _channel = null;
    if (c != null) _db.removeChannel(c);
  }

  /// Pending requests on my rides that haven't left yet
  /// (same rule as the Booking Requests page).
  Future<void> refresh() async {
    final me = _db.auth.currentUser?.id;
    if (me == null) {
      count.value = 0;
      return;
    }
    try {
      final rides = await _db
          .from('rides')
          .select('id')
          .eq('driver_id', me)
          .eq('status', 'available')
          .gte(
            'departure_time',
            DateTime.now()
                .subtract(const Duration(hours: 1))
                .toUtc()
                .toIso8601String(),
          );
      final ids = (rides as List).map((r) => r['id'].toString()).toList();
      if (ids.isEmpty) {
        count.value = 0;
        return;
      }
      final rows = await _db
          .from('bookings')
          .select('id')
          .inFilter('ride_id', ids)
          .eq('status', 'pending');
      count.value = (rows as List).length;
    } catch (_) {
      // Keep the last number if the check fails.
    }
  }
}

/// Small red number badge, e.g. on the Activity tab.
class RequestBadge extends StatelessWidget {
  const RequestBadge(this.count, {super.key, this.border = true});

  final int count;
  final bool border;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 18),
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: const Color(0xFFDC2626),
        borderRadius: BorderRadius.circular(9),
        border: border ? Border.all(color: Colors.white, width: 2) : null,
      ),
      child: Text(
        count > 9 ? '9+' : '$count',
        style: const TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          color: Colors.white,
          height: 1,
        ),
      ),
    );
  }
}
