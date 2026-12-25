import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/nexride_ui.dart';

/// The NexRide Terms & Conditions v1.1 (canvas "Create account").
/// Title + one-line explanation. All 7 must be ticked, in this order.
const List<(String, String)> kTerms = [
  (
    'Fixed Fare by NexRide',
    "Trip Fare = Google Maps KM (rounded) × RM 1.00 per KM, a whole Ringgit. "
        "Drivers can't change it. No Surge Pricing: it never changes with time, "
        'rain or demand.',
  ),
  (
    'Shared Fare (Win-Win)',
    'Each Passenger pays (Trip Fare + RM 1 × (Passengers − 1)) ÷ Passengers, '
        'rounded up to the next RM 0.50, and never more than riding alone. '
        'Never more than the fare shown when I book. Locked when booking closes.',
  ),
  (
    'Along the Route',
    "I can join or get off at a place along the Driver's route by sending a "
        'Join Request. A Passenger on part of the route pays for their own KM. '
        'The Driver can Accept or Decline.',
  ),
  (
    'Payment & Commission',
    'Passengers pay the Driver directly (DuitNow QR or Cash) between the '
        'start and the end of the trip. Unpaid fares get reminders and can '
        'block new bookings. Drivers agree to a 10% NexRide Commission taken '
        'from their Wallet at the end of each trip.',
  ),
  (
    'Cancel & No-show',
    'Passengers cancel at least 30 min before pickup. No-show can be marked '
        '5 min after the Pickup Time. If the Driver is 15 min late I can cancel '
        'for free. 3 No-shows in 30 days lead to a Warning.',
  ),
  (
    'Gender Safety Rules',
    'Female Drivers take Female Passengers only. A Male Driver takes Female '
        'Passengers only when 2 or more Female Passengers are in the ride. One '
        'man and one woman alone in a car is never allowed.',
  ),
  (
    'Safety & Privacy',
    'SOS sends my location, ride and Driver details to my Emergency Contact '
        'and NexRide Admin. Phone numbers stay private (only NexRide Admin can '
        'see them). My data is used only for NexRide (PDPA).',
  ),
];

/// Used when app_settings can't be read.
const kTermsFallbackVersion = '1.1';

/// True when [current] is a newer Terms version than [accepted]
/// ("1.1" > "1.0", "2.0" > "1.10"). Never accepted = newer.
bool termsVersionIsNewer(String current, String? accepted) {
  final a = (accepted ?? '').trim();
  if (a.isEmpty) return true;
  List<int> parts(String v) =>
      [for (final p in v.trim().split('.')) int.tryParse(p) ?? 0];
  final c = parts(current), u = parts(a);
  for (var i = 0; i < c.length || i < u.length; i++) {
    final x = i < c.length ? c[i] : 0;
    final y = i < u.length ? u[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

/// Reads and saves Terms acceptance
/// (supabase/migrations/2026_12_24_b_terms_emergency_contacts.sql).
abstract final class TermsService {
  static SupabaseClient get _db => Supabase.instance.client;

  /// app_settings.terms_version, or 1.0 if it can't be read.
  static Future<String> currentVersion() async {
    try {
      final r = await _db
          .from('app_settings')
          .select('terms_version')
          .limit(1)
          .maybeSingle();
      final v = r?['terms_version']?.toString().trim() ?? '';
      return v.isEmpty ? kTermsFallbackVersion : v;
    } catch (_) {
      return kTermsFallbackVersion;
    }
  }

  /// Saves acceptance of the current version (+ activity log).
  /// [acceptedAt] = when the boxes were ticked, if earlier than now.
  static Future<void> accept({DateTime? acceptedAt}) async {
    await _db.rpc(
      'accept_terms',
      params: {'p_accepted_at': acceptedAt?.toUtc().toIso8601String()},
    );
  }
}

/// "Terms & Conditions" + "x of 7 Ticked" + the 7 tick boxes.
class TermsChecklist extends StatelessWidget {
  const TermsChecklist({
    super.key,
    required this.ticked,
    required this.onChanged,
    this.error = false,
    this.errorText =
        'Please tick all Terms & Conditions to create your account.',
  });

  /// Indexes of the ticked terms.
  final Set<int> ticked;
  final ValueChanged<Set<int>> onChanged;

  /// Red borders (tapped Create Account with boxes unticked).
  final bool error;

  /// Shown under the list when [error] is true.
  final String errorText;

  @override
  Widget build(BuildContext context) {
    final n = ticked.length;
    final all = n == kTerms.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              const Expanded(
                child: Text(
                  'Terms & Conditions',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Nx.ink,
                  ),
                ),
              ),
              Text(
                '$n of ${kTerms.length} Ticked',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: all ? const Color(0xFF15803D) : Nx.muted,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: Nx.cardBox().copyWith(
            border: Border.all(
              color: error ? const Color(0xFFFCA5A5) : Colors.transparent,
              width: 1.5,
            ),
          ),
          child: Column(
            children: [
              for (var i = 0; i < kTerms.length; i++)
                _row(i, last: i == kTerms.length - 1),
            ],
          ),
        ),
        if (error) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFFEECEC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFFECACA)),
            ),
            child: Text(
              errorText,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: Color(0xFFB91C1C),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _row(int i, {required bool last}) {
    final on = ticked.contains(i);
    final (title, text) = kTerms[i];
    return Semantics(
      checked: on,
      label: title,
      child: Material(
        color: Colors.white,
        child: InkWell(
          onTap: () {
            final next = {...ticked};
            on ? next.remove(i) : next.add(i);
            onChanged(next);
          },
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
            decoration: BoxDecoration(
              border: last
                  ? null
                  : const Border(bottom: BorderSide(color: Color(0xFFF0F0F2))),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 22,
                  height: 22,
                  margin: const EdgeInsets.only(top: 1),
                  decoration: BoxDecoration(
                    color: on ? Nx.purple : Colors.white,
                    borderRadius: BorderRadius.circular(6),
                    border: on
                        ? null
                        : Border.all(
                            color: error
                                ? const Color(0xFFF87171)
                                : const Color(0xFFC4C4CC),
                            width: 2,
                          ),
                  ),
                  child: on
                      ? const Icon(
                          Icons.check_rounded,
                          size: 15,
                          color: Colors.white,
                        )
                      : null,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Nx.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        text,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF52525B),
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
