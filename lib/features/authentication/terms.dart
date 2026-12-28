import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/nexride_ui.dart';

/// The NexRide Rules (T&C v1.1), canvas "Create account".
/// (title, one-line summary, full rule). All 7 must be ticked, in this order.
const List<(String, String, String)> kTerms = [
  (
    'Fixed Fare by NexRide',
    "Fare = Google Maps KM × RM 1. Drivers can't change it.",
    'Trip Fare = Google Maps KM × RM 1 (KM rounded: 4.6 → 5, 5.4 → 5). No '
        'Surge Pricing: the fare is the same in rain and peak hours. Drivers '
        "can't change it.",
  ),
  (
    'Shared Fare (Win-Win)',
    'More Passengers = cheaper for you, and every extra Passenger adds RM 1 for the Driver.',
    'Each Pays = my part of the route + RM 1 Shared Ride Fee (2 or more '
        'Passengers), Rounded Up to RM 0.50. Example 9 KM trip: alone RM 9.00, '
        '2 Passengers RM 5.50 each, 4 Passengers RM 3.50 each. Never more than '
        'the fare shown when I book. Recalculated when a Passenger joins or '
        'cancels, locked when the trip starts.',
  ),
  (
    'Along the Route',
    "Join or get off on the Driver's route. Pay by your own KM.",
    "I can join or get off at a place along the Driver's route. The route is "
        'split where each Passenger gets on or off, and I share the cost of each '
        'part only with the Passengers in the car for that part. The Driver '
        'decides to Accept or Decline.',
  ),
  (
    'Payment & Commission',
    'Pay the Driver directly during the trip.',
    'Passengers pay the Driver directly (DuitNow QR or Cash) between the start '
        'and the end of the trip. Unpaid fares get reminders and become Overdue '
        'after 2 hours, which blocks new bookings. Drivers agree to a 10% '
        'NexRide Commission taken from their Wallet.',
  ),
  (
    'Cancel & No-show',
    'Cancel at least 30 min before. Repeated No-shows = Warning.',
    'Cancel at least 30 min before pickup. 3 No-shows in 30 days = Warning. If '
        'the Driver is more than 15 min late, I can cancel for free.',
  ),
  (
    'Gender Safety Rules',
    'Female Drivers: women only. Male Drivers: 2 or more women.',
    'Female Drivers take Female Passengers only. A Male Driver can take Female '
        'Passengers only when 2 or more Female Passengers are in the ride. One '
        'man and one woman alone in a car is never allowed.',
  ),
  (
    'Safety & Privacy',
    'SOS shares your location and ride. Phone numbers stay private.',
    'When I press SOS, my location, ride and Driver details are sent to my '
        'Emergency Contact and NexRide Admin. Phone numbers are shown to Admin '
        'only. I check the car plate before I get in. My data is used only for '
        'NexRide (PDPA).',
  ),
];

/// Rule groups on the checklist: (title, rule indexes).
const List<(String, List<int>)> kTermGroups = [
  ('Fare & Payment', [0, 1, 2, 3]),
  ('Trip', [4]),
  ('Safety', [5, 6]),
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

/// "NexRide Rules (T&C v1.1)" card: "x of 7 Ticked" + progress bar, then
/// the rules in groups (Fare & Payment, Trip, Safety), each with a number,
/// title, summary, Read / Hide and its own tick box.
class TermsChecklist extends StatefulWidget {
  const TermsChecklist({
    super.key,
    required this.ticked,
    required this.onChanged,
    this.error = false,
    this.errorText = 'Please tick all 7 Rules to create your account.',
    this.version = kTermsFallbackVersion,
  });

  /// Indexes of the ticked rules.
  final Set<int> ticked;
  final ValueChanged<Set<int>> onChanged;

  /// Red borders on groups that are not complete.
  final bool error;

  /// Shown under the groups when [error] is true.
  final String errorText;

  /// Shown in the title, e.g. "1.1".
  final String version;

  @override
  State<TermsChecklist> createState() => _TermsChecklistState();
}

class _TermsChecklistState extends State<TermsChecklist> {
  final Set<int> _open = {};

  static const _green = Color(0xFF15803D);

  @override
  Widget build(BuildContext context) {
    final n = widget.ticked.length;
    final all = n == kTerms.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: Nx.cardBox(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'NexRide Rules (T&C v${widget.version})',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Nx.ink,
                      ),
                    ),
                  ),
                  Text(
                    '$n of ${kTerms.length} Ticked',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: all ? _green : const Color(0xFF52525B),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: n / kTerms.length,
                  minHeight: 6,
                  backgroundColor: const Color(0xFFF0F0F2),
                  color: all ? _green : Nx.purple,
                ),
              ),
              const SizedBox(height: 8),
              const Text.rich(
                TextSpan(
                  text: 'Tick each rule to agree. Tap ',
                  children: [
                    TextSpan(
                      text: 'Read',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    TextSpan(text: ' to see the full rule.'),
                  ],
                ),
                style: TextStyle(
                  fontSize: 12,
                  color: Color(0xFF52525B),
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
        for (final (title, ids) in kTermGroups) ...[
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
            child: Text(
              title.toUpperCase(),
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.7,
                color: Color(0xFF71717A),
              ),
            ),
          ),
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: Nx.cardBox().copyWith(
              border: Border.all(
                color: widget.error && ids.any((i) => !widget.ticked.contains(i))
                    ? const Color(0xFFFCA5A5)
                    : Colors.transparent,
                width: 1.5,
              ),
            ),
            child: Column(
              children: [
                for (var k = 0; k < ids.length; k++)
                  _row(ids[k], last: k == ids.length - 1),
              ],
            ),
          ),
        ],
        if (widget.error) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFFEECEC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFFECACA)),
            ),
            child: Text(
              widget.errorText,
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
    final on = widget.ticked.contains(i);
    final open = _open.contains(i);
    final (title, summary, full) = kTerms[i];
    void toggle() {
      final next = {...widget.ticked};
      on ? next.remove(i) : next.add(i);
      widget.onChanged(next);
    }

    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
      decoration: null,
      foregroundDecoration: last
          ? null
          : const BoxDecoration(
              border: Border(bottom: BorderSide(color: Color(0xFFF0F0F2))),
            ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            checked: on,
            label: 'Agree: $title',
            child: GestureDetector(
              onTap: toggle,
              child: Container(
                width: 24,
                height: 24,
                margin: const EdgeInsets.only(top: 1),
                decoration: BoxDecoration(
                  color: on ? Nx.purple : Colors.white,
                  borderRadius: BorderRadius.circular(7),
                  border: on
                      ? null
                      : Border.all(
                          color: widget.error
                              ? const Color(0xFFF87171)
                              : const Color(0xFFC4C4CC),
                          width: 2,
                        ),
                ),
                child: on
                    ? const Icon(Icons.check_rounded,
                        size: 15, color: Colors.white)
                    : null,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: toggle,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 18,
                        height: 18,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: const Color(0xFFF3E8F4),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Text(
                          '${i + 1}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: Nx.purple,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          title,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: Nx.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    summary,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: Color(0xFF3F3F46),
                      height: 1.45,
                    ),
                  ),
                  if (open)
                    Container(
                      margin: const EdgeInsets.only(top: 6),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF6F6F7),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        full,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF52525B),
                          height: 1.5,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            height: 28,
            child: OutlinedButton(
              onPressed: () => setState(
                  () => open ? _open.remove(i) : _open.add(i)),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                minimumSize: const Size(0, 28),
                side: const BorderSide(color: Color(0xFFE4E4E7)),
                shape: const StadiumBorder(),
                foregroundColor: Nx.purple,
                textStyle: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w700),
              ),
              child: Text(open ? 'Hide' : 'Read'),
            ),
          ),
        ],
      ),
    );
  }
}
