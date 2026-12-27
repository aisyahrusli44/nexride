import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/utils/fare.dart';
import '../../../core/widgets/nx_snackbar.dart';

/// Driver · "Join Request": a Passenger along the route wants to join.
/// Shows the ride, the Passenger (no phone number), the stops in order, the
/// fare table Now / If Accepted, the automatic checks, and Decline / Accept.
/// No reply in 10 min = Declined (no penalty).
class JoinRequestScreen extends StatefulWidget {
  const JoinRequestScreen({super.key, required this.requestId});

  final String requestId;

  @override
  State<JoinRequestScreen> createState() => _JoinRequestScreenState();
}

class _JoinRequestScreenState extends State<JoinRequestScreen> {
  final _db = Supabase.instance.client;
  Map<String, dynamic>? _d;
  String? _error;
  bool _busy = false;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _load();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await _db.rpc('join_request_detail', params: {'p_id': widget.requestId});
      if (mounted) setState(() => _d = Map<String, dynamic>.from(r as Map));
    } on PostgrestException catch (e) {
      debugPrint('join_request_detail: ${e.message}');
      if (mounted) {
        setState(() => _error = e.hint == 'nexride_user' ? e.message : 'Couldn\'t load this Join Request.');
      }
    } catch (e) {
      debugPrint('join_request_detail: $e');
      if (mounted) setState(() => _error = 'Couldn\'t load this Join Request.');
    }
  }

  Future<void> _respond(bool accept) async {
    setState(() => _busy = true);
    try {
      await _db.rpc('respond_join_request', params: {'p_id': widget.requestId, 'p_accept': accept});
      if (!mounted) return;
      if (accept) {
        nxSuccess(context, 'Passenger Added. Everyone was told their new fare.');
      } else {
        nxSuccess(context, 'Join Request Declined. No penalty.');
      }
      Navigator.of(context).pop(true);
    } on PostgrestException catch (e) {
      debugPrint('respond_join_request: ${e.message}');
      if (mounted) {
        nxError(context, (e.hint == 'nexride_user' || e.code == 'P0001') ? e.message : 'Something went wrong. Please try again.');
        _load();
      }
    } catch (e) {
      debugPrint('respond_join_request: $e');
      if (mounted) nxError(context, 'Something went wrong. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _hm(String? iso) {
    final t = DateTime.tryParse(iso ?? '')?.toLocal();
    if (t == null) return '';
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Nx.page,
      appBar: AppBar(title: const Text('Join Request')),
      body: _d == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator(color: Nx.purple)
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Nx.red)),
                    ),
            )
          : _body(_d!),
    );
  }

  Widget _card(String title, List<Widget> children) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: Nx.cardBox(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Nx.ink)),
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      );

  Widget _body(Map<String, dynamic> d) {
    final ride = Map<String, dynamic>.from(d['ride'] as Map? ?? {});
    final p = Map<String, dynamic>.from(d['passenger'] as Map? ?? {});
    final checks = Map<String, dynamic>.from(d['checks'] as Map? ?? {});
    final stops = List<Map<String, dynamic>>.from(d['stops'] as List? ?? []);
    final fares = List<Map<String, dynamic>>.from(d['fares'] as List? ?? []);
    final pending = d['status'] == 'pending';
    final exp = DateTime.tryParse(d['expires_at']?.toString() ?? '')?.toLocal();
    final left = exp == null ? Duration.zero : exp.difference(DateTime.now());
    final expired = pending && left.isNegative;
    final allOk = checks['all_ok'] == true;
    final seatsTaken = (ride['passengers'] as num?)?.toInt() ?? 0;
    final seatsTotal = seatsTaken + ((ride['available_seats'] as num?)?.toInt() ?? 0);

    Widget check(bool ok, String label) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            children: [
              Icon(ok ? Icons.check_circle_rounded : Icons.cancel_rounded, size: 18, color: ok ? Nx.green : Nx.red),
              const SizedBox(width: 8),
              Expanded(child: Text(label, style: const TextStyle(fontSize: 13, color: Nx.ink))),
            ],
          ),
        );

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (pending && !expired)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: const Color(0xFFFEF6E0), borderRadius: BorderRadius.circular(12)),
            child: Text(
              'Reply within ${left.inMinutes}:${(left.inSeconds % 60).toString().padLeft(2, '0')}. No reply = Declined. Declining has no penalty.',
              style: const TextStyle(fontSize: 12.5, color: Color(0xFFA16207), fontWeight: FontWeight.w700),
            ),
          )
        else
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: const Color(0xFFF3F4F6), borderRadius: BorderRadius.circular(12)),
            child: Text(
              switch (expired ? 'expired' : d['status']) {
                'accepted' => 'You accepted this Join Request.',
                'declined' => 'You declined this Join Request.',
                'expired' => 'This Join Request expired (no reply in 10 min).',
                _ => 'This Join Request is closed.',
              },
              style: const TextStyle(fontSize: 12.5, color: Nx.subtle, fontWeight: FontWeight.w700),
            ),
          ),
        _card('Your Ride', [
          Text('${ride['pickup']} → ${ride['destination']}',
              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Nx.ink)),
          const SizedBox(height: 4),
          Text('Leaves ${_hm(ride['departure_time']?.toString())} · $seatsTaken of $seatsTotal Seats Taken',
              style: const TextStyle(fontSize: 12.5, color: Nx.subtle)),
        ]),
        _card('Passenger', [
          Row(
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: Nx.purpleSoft,
                backgroundImage: (p['avatar_url']?.toString().isNotEmpty ?? false)
                    ? NetworkImage(p['avatar_url'].toString())
                    : null,
                child: (p['avatar_url']?.toString().isNotEmpty ?? false)
                    ? null
                    : Text((p['name']?.toString() ?? '?').characters.first,
                        style: const TextStyle(color: Nx.purple, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p['name']?.toString() ?? 'Passenger',
                        style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: Nx.ink)),
                    Text(
                      '${p['gender'] ?? ''} · ★ ${p['rating'] ?? 'New'} · ${p['rides'] ?? 0} Rides · Verified UPSI Student',
                      style: const TextStyle(fontSize: 12.5, color: Nx.subtle),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text('Phone numbers are private. Use Chat in NexRide.',
              style: TextStyle(fontSize: 11.5, color: Nx.muted)),
        ]),
        _card('Stops in Order', [
          for (final s in stops)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Icon(
                    s['kind'] == 'join' || s['kind'] == 'leave' ? Icons.person_pin_circle_rounded : Icons.place_rounded,
                    size: 18,
                    color: s['kind'] == 'join' || s['kind'] == 'leave' ? Nx.teal : Nx.purple,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${switch (s['kind']) {
                        'pickup' => 'Your Pickup',
                        'join' => 'Passenger Joins',
                        'leave' => 'Passenger Gets Off',
                        _ => 'Destination',
                      }} · ${s['name'] ?? ''}',
                      style: const TextStyle(fontSize: 13, color: Nx.ink),
                    ),
                  ),
                  Text(_hm(s['at']?.toString()), style: const TextStyle(fontSize: 12.5, color: Nx.subtle)),
                ],
              ),
            ),
          const SizedBox(height: 6),
          Text('Extra Time +${d['extra_min']} min · Extra ${(d['extra_km'] as num?)?.toStringAsFixed(1) ?? '0.0'} KM',
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Nx.ink)),
        ]),
        _card('Fares', [
          Table(
            columnWidths: const {0: FlexColumnWidth(2), 1: FlexColumnWidth(1.2), 2: FlexColumnWidth(1.4)},
            children: [
              const TableRow(children: [
                Text('Passenger', style: TextStyle(fontSize: 11.5, color: Nx.subtle, fontWeight: FontWeight.w700)),
                Text('Now', style: TextStyle(fontSize: 11.5, color: Nx.subtle, fontWeight: FontWeight.w700)),
                Text('If Accepted', textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 11.5, color: Nx.subtle, fontWeight: FontWeight.w700)),
              ]),
              for (final f in fares)
                TableRow(children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Text('${f['name']}${f['is_new'] == true ? ' (New)' : ''}',
                        style: const TextStyle(fontSize: 13, color: Nx.ink)),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Text(f['now'] == null ? '-' : rm(f['now'] as num), style: const TextStyle(fontSize: 13)),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Text(rm((f['if_accepted'] as num?) ?? 0), textAlign: TextAlign.right,
                        style: const TextStyle(fontSize: 13, color: Nx.teal, fontWeight: FontWeight.w700)),
                  ),
                ]),
            ],
          ),
          const Divider(color: Nx.line),
          Row(
            children: [
              const Expanded(child: Text('You Collect', style: TextStyle(fontWeight: FontWeight.w800))),
              Text('${rm((d['collect_now'] as num?) ?? 0)} → ${rm((d['collect_new'] as num?) ?? 0)}',
                  style: const TextStyle(fontWeight: FontWeight.w800, color: Nx.teal)),
            ],
          ),
        ]),
        _card('Automatic Checks', [
          check(checks['gender'] == true, 'Gender Safety Rule'),
          check(checks['route'] == true, 'On Your Route (within 500 m)'),
          check(checks['no_clash'] == true, 'No Time Clash (±1 Hour)'),
          check(checks['seat'] == true, 'A Free Seat'),
        ]),
        if (pending && !expired)
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _busy ? null : () => _respond(false),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Nx.red,
                    side: const BorderSide(color: Nx.red),
                    minimumSize: const Size.fromHeight(48),
                  ),
                  child: const Text('Decline'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton(
                  style: nxPrimaryButton(),
                  onPressed: _busy || !allOk ? null : () => _respond(true),
                  child: Text(_busy ? 'Saving…' : 'Accept'),
                ),
              ),
            ],
          ),
        if (pending && !expired && !allOk)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('A check failed, so this request can\'t be accepted.',
                textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: Nx.red)),
          ),
      ],
    );
  }
}
