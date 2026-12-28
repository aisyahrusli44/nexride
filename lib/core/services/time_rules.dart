import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Hidden setting app_settings.strict_time_rules (Item 56c).
///
/// false (default, demo): Start Trip any time with 1+ Passenger, booking
/// stays open until the trip starts, no 30 min cancel cutoff, Driver Late
/// actions any time.
/// true: the exact time rules (60 min start window, booking closes 10 min
/// before, cancel cutoff 30 min, Driver Late 15 min).
///
/// The server checks every rule again; this only decides what the app shows.
/// Read once at app start and again when the app comes back to the front.
class TimeRules {
  TimeRules._();

  static final strict = ValueNotifier<bool>(false);
  static bool get isStrict => strict.value;

  static Future<void> load() async {
    try {
      final r = await Supabase.instance.client.rpc('strict_time_rules');
      strict.value = r == true;
    } catch (e) {
      debugPrint('strict_time_rules: $e');   // keep the last value
    }
  }

  // The strict-mode numbers.
  static const startWindowMinutes = 60;
  static const bookingCloseMinutes = 10;
  static const cancelCutoffMinutes = 30;
  static const driverLateMinutes = 15;

  /// Booking still open for a ride leaving at [departure] with [tripStatus].
  static bool bookingOpen(DateTime? departure, {String? tripStatus}) {
    // Closes when the Driver taps Start Trip (trip leaves 'scheduled').
    if ((tripStatus ?? 'scheduled') != 'scheduled') return false;
    if (!isStrict) return true;   // demo: closes when the trip starts
    if (departure == null) return false;
    return departure.difference(DateTime.now()).inMinutes >= bookingCloseMinutes;
  }

  /// Too late to cancel without the strict 30 min rule.
  static bool cancelTooLate(DateTime? departure) =>
      isStrict &&
      departure != null &&
      DateTime.now().isAfter(
        departure.subtract(const Duration(minutes: cancelCutoffMinutes)),
      );

  /// Driver Late box (Passenger Live Trip): strict = 15 min after Pickup
  /// Time; demo = any time before the Driver taps Arrived.
  static bool driverLate(DateTime? departure) {
    if (!isStrict) return true;
    return departure != null &&
        DateTime.now().isAfter(
          departure.add(const Duration(minutes: driverLateMinutes)),
        );
  }
}
