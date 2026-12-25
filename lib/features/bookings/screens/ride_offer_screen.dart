import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/utils/fare.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../../trip/screens/booking_confirmed_screen.dart';

String _hm(DateTime t) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
}

/// Passenger · Ride Offer: a Driver picked your request. Confirm within
/// 10 minutes, or Decline. The server checks everything in one step.
class RideOfferScreen extends StatefulWidget {
  const RideOfferScreen({super.key, required this.offerId});

  final String offerId;

  @override
  State<RideOfferScreen> createState() => _RideOfferScreenState();
}

class _RideOfferScreenState extends State<RideOfferScreen> {
  final _db = Supabase.instance.client;

  bool _loading = true;
  String? _error;
  Map<String, dynamic> _o = {};
  bool _busy = false;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _load();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _o['status'] == 'waiting') setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await _db.rpc('my_ride_offer', params: {'p_offer': widget.offerId});
      if (!mounted) return;
      setState(() {
        _o = Map<String, dynamic>.from(r as Map);
        _loading = false;
        _error = null;
      });
    } on PostgrestException catch (e) {
      debugPrint('Ride offer load failed: ${e.message}');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.hint == 'nexride_user' ? e.message : 'Could not load this offer. Please try again.';
      });
    } catch (e) {
      debugPrint('Ride offer load failed: $e');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load this offer. Please try again.';
      });
    }
  }

  Duration get _left {
    final exp = DateTime.tryParse(_o['expires_at']?.toString() ?? '')?.toLocal();
    if (exp == null) return Duration.zero;
    final d = exp.difference(DateTime.now());
    return d.isNegative ? Duration.zero : d;
  }

  Future<void> _respond(bool accept) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final r = await _db.rpc(
        'respond_ride_offer',
        params: {'p_offer': widget.offerId, 'p_accept': accept},
      );
      final res = Map<String, dynamic>.from(r as Map);
      final status = res['status']?.toString();
      if (!mounted) return;
      if (status == 'confirmed') {
        showAppSnack(context, 'Ride Confirmed. See you at the pickup!', success: true);
        final booking = res['booking_id']?.toString();
        if (booking != null) {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute<void>(builder: (_) => BookingConfirmedScreen(bookingId: booking)),
          );
          return;
        }
      } else if (status == 'declined') {
        showAppSnack(context, 'Offer Declined. Your request stays open.', success: true);
      } else {
        showAppSnack(
          context,
          res['message']?.toString() ?? 'This offer is no longer available.',
          success: false,
        );
      }
      await _load();
    } on PostgrestException catch (e) {
      debugPrint('Respond offer failed: ${e.message}');
      if (mounted) {
        showAppSnack(
          context,
          e.hint == 'nexride_user' ? e.message : 'Something went wrong. Please try again.',
          success: false,
        );
      }
    } catch (e) {
      debugPrint('Respond offer failed: $e');
      if (mounted) showAppSnack(context, 'Something went wrong. Please try again.', success: false);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Nx.page,
      body: Column(
        children: [
          const NxPageHeader(title: 'Ride Offer', subtitle: 'A Driver can take you. Confirm to book.'),
          Expanded(
            child: Transform.translate(
              offset: const Offset(0, -28),
              child: _loading
                  ? const Center(child: CircularProgressIndicator(color: Nx.purple))
                  : _error != null
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Nx.red)),
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                      children: _content(),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(Widget child) => Container(
    padding: const EdgeInsets.all(16),
    margin: const EdgeInsets.only(bottom: 12),
    decoration: Nx.cardBox(),
    child: child,
  );

  Widget _kv(String k, String v, {bool strong = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 120, child: Text(k, style: const TextStyle(fontSize: 13, color: Nx.subtle))),
        Expanded(
          child: Text(
            v,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: strong ? FontWeight.w800 : FontWeight.w600,
              color: strong ? Nx.teal : Nx.ink,
            ),
          ),
        ),
      ],
    ),
  );

  List<Widget> _content() {
    final status = _o['status']?.toString() ?? 'waiting';
    final waiting = status == 'waiting' && _left > Duration.zero;
    final car = Map<String, dynamic>.from((_o['car'] as Map?) ?? const {});
    final pickupAt = DateTime.tryParse(_o['pickup_at']?.toString() ?? '')?.toLocal();
    final km = (_o['distance_km'] as num?)?.toDouble();
    final fare = (_o['fare'] as num?)?.toDouble() ?? 0;
    final stops = List<Map<String, dynamic>>.from(
      ((_o['stops'] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)),
    );
    final left = _left;

    return [
      if (waiting)
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(color: Nx.amberSoft, borderRadius: BorderRadius.circular(14)),
          child: Row(
            children: [
              const Icon(Icons.timer_outlined, color: Nx.amber, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Confirm within ${left.inMinutes.toString().padLeft(2, '0')}:${(left.inSeconds % 60).toString().padLeft(2, '0')}',
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Nx.amber),
                ),
              ),
            ],
          ),
        )
      else
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: status == 'confirmed' ? Nx.greenSoft : Nx.redSoft,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(
            switch (status) {
              'confirmed' => 'You confirmed this ride.',
              'declined' => 'You declined this offer. Your request stays open.',
              'cancelled' => 'This offer is no longer available.',
              _ => 'This offer has expired. Your request is still open for other Drivers.',
            },
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: status == 'confirmed' ? Nx.green : Nx.red,
            ),
          ),
        ),
      _card(
        Row(
          children: [
            NxAvatar(name: _o['driver_name']?.toString() ?? 'Driver', size: 48, photoUrl: _o['driver_avatar']?.toString()),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _o['driver_name']?.toString() ?? 'Driver',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Nx.ink),
                  ),
                  Text(
                    [car['model'], car['colour'], car['plate']]
                        .where((x) => x != null && x.toString().trim().isNotEmpty)
                        .join(' · '),
                    style: const TextStyle(fontSize: 12.5, color: Nx.muted),
                  ),
                  const SizedBox(height: 4),
                  const NxPill('Verified Driver', color: Nx.green, background: Nx.greenSoft),
                ],
              ),
            ),
          ],
        ),
      ),
      _card(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Your Pickup', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            _kv('Pickup', _o['pickup']?.toString() ?? '-'),
            _kv('Time', pickupAt == null ? '-' : _hm(pickupAt)),
            _kv('Destination', _o['destination']?.toString() ?? '-'),
            if (stops.length > 1) ...[
              const Divider(height: 18),
              const Text('Pickups on This Ride', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Nx.subtle)),
              for (final (i, s) in stops.indexed)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    '${i + 1}. ${s['pickup'] ?? 'Pickup'}${s['at'] == null ? '' : ' · ${_hm(DateTime.parse(s['at'].toString()).toLocal())}'}${s['me'] == true ? ' (You)' : ''}',
                    style: TextStyle(fontSize: 13, color: s['me'] == true ? Nx.purple : Nx.ink),
                  ),
                ),
            ],
          ],
        ),
      ),
      _card(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Fare', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            if (km != null) _kv('Distance', '${km.toStringAsFixed(1)} KM'),
            if (_o['trip_fare'] != null) _kv('Trip Fare', rm((_o['trip_fare'] as num).toDouble())),
            _kv('Your Fare', rm(fare), strong: true),
            _kv('When to Pay', 'During the trip (Start → End)'),
            _kv('Pay By', 'When the trip ends'),
            const SizedBox(height: 4),
            const Text(
              'Fixed by NexRide. No Surge Pricing. Your fare can only go down if more Passengers join.',
              style: TextStyle(fontSize: 12, color: Nx.muted, height: 1.4),
            ),
          ],
        ),
      ),
      if (waiting) ...[
        SizedBox(
          height: 52,
          child: ElevatedButton(
            style: nxPrimaryButton(),
            onPressed: _busy ? null : () => _respond(true),
            child: _busy
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Text('Confirm Ride'),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 48,
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: Nx.red,
              side: const BorderSide(color: Nx.border, width: 1.5),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            onPressed: _busy ? null : () => _respond(false),
            child: const Text('Decline'),
          ),
        ),
      ] else if (status == 'confirmed' && _o['booking_id'] != null)
        SizedBox(
          height: 52,
          child: ElevatedButton(
            style: nxPrimaryButton(),
            onPressed: () => Navigator.of(context).pushReplacement(
              MaterialPageRoute<void>(
                builder: (_) => BookingConfirmedScreen(bookingId: _o['booking_id'].toString()),
              ),
            ),
            child: const Text('View Booking'),
          ),
        ),
    ];
  }
}
