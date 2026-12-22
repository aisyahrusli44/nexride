import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../../chat/services/chat_service.dart';
import '../../navigation/ride_actions.dart';
import '../../payments/services/payment_service.dart';
import '../../ratings/services/rating_service.dart';
import '../../ratings/widgets/rating_widgets.dart';
import '../../sustainability/services/eco_service.dart';
import '../trip_service.dart';
import '../trip_widgets.dart';

/// Driver, after End Trip (canvas "Trip completed (driver)"): payments,
/// summary, rate passengers, eco points.
class TripCompletedScreen extends StatefulWidget {
  const TripCompletedScreen({super.key, required this.rideId});

  final String rideId;

  @override
  State<TripCompletedScreen> createState() => _TripCompletedScreenState();
}

class _TripCompletedScreenState extends State<TripCompletedScreen> {
  final _trip = TripService();
  final _pay = PaymentService();
  final _ratings = RatingService();

  bool _loading = true;
  String? _error;
  Map<String, dynamic> _ride = {};
  List<Map<String, dynamic>> _people = [];
  Set<String> _rated = {};
  EcoStats? _eco; // my Eco Points after this trip
  final Set<String> _busy = {};
  final Map<String, int> _stars = {};
  final Map<String, Set<String>> _tags = {};

  double get _fare => (_ride['fare'] as num?)?.toDouble() ?? 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await _trip.ride(widget.rideId);
      if (r == null) {
        setState(() {
          _error = 'This ride could not be found.';
          _loading = false;
        });
        return;
      }
      _ride = r;
      _people = await _trip.passengers(widget.rideId);
      try {
        _rated = await _ratings.alreadyRated(widget.rideId);
      } catch (_) {}
      _eco = await EcoService().myStats();
      if (mounted) setState(() => _loading = false);
    } catch (e) {
      debugPrint('Trip completed load: $e');
      if (mounted) {
        setState(() {
          _error = 'Could not load this trip. Check your connection.';
          _loading = false;
        });
      }
    }
  }

  Future<void> _confirm(Map<String, dynamic> p, bool received) async {
    final id = p['booking_id'].toString();
    setState(() => _busy.add(id));
    try {
      await _pay.confirmPayment(id, received: received);
      if (!mounted) return;
      nxSuccess(
        context,
        received ? 'Payment confirmed successfully.' : 'Marked as not received.',
      );
      await _load();
    } on PostgrestException catch (e) {
      debugPrint('Confirm payment: ${e.message}');
      if (mounted) nxError(context, 'Could not update payment. Please try again.');
    } catch (e) {
      debugPrint('Confirm payment: $e');
      if (mounted) nxError(context, 'Could not update payment. Please try again.');
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _viewProof(Map<String, dynamic> p) async {
    final url = await _pay.proofUrl(p['payment_proof_path']?.toString());
    if (!mounted) return;
    if (url == null) {
      nxError(context, 'No payment screenshot was uploaded.');
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (d) => Dialog(
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                '${firstName(p['name']?.toString(), 'Passenger')} · Payment Receipt',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
            ),
            Flexible(child: InteractiveViewer(child: Image.network(url, fit: BoxFit.contain))),
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Close')),
          ],
        ),
      ),
    );
  }

  List<String> get _toRate => [
    for (final p in _people)
      if (!_rated.contains(p['passenger_id'].toString()))
        p['passenger_id'].toString(),
  ];

  /// One "Submit Rating" for every passenger not rated yet.
  Future<void> _submitRatings() async {
    final ids = _toRate;
    if (ids.isEmpty || _busy.contains('rate')) return;
    if (ids.any((id) => (_stars[id] ?? 0) == 0)) {
      nxError(context, 'Please give every Passenger a star rating.');
      return;
    }
    setState(() => _busy.add('rate'));
    try {
      await _ratings.rateMany(
        rideId: widget.rideId,
        items: [
          for (final id in ids)
            (rateeId: id, stars: _stars[id]!, tags: (_tags[id] ?? {}).toList()),
        ],
      );
      if (!mounted) return;
      setState(() => _rated.addAll(ids));
      ratingsChanged.value++; // Activity refreshes straight away
      nxSuccess(context, 'Rating Submitted');
    } catch (e) {
      debugPrint('Rate passengers: $e');
      if (mounted) nxError(context, 'Rating not sent. Please try again.');
    } finally {
      if (mounted) setState(() => _busy.remove('rate'));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Nx.page,
      body: Column(
        children: [
          const NxPageHeader(title: 'Trip Completed', subtitle: 'Thanks for driving'),
          Expanded(
            child: Transform.translate(
              offset: const Offset(0, -28),
              child: _loading
                  ? const Center(child: CircularProgressIndicator(color: Nx.purple))
                  : _error != null
                  ? Center(child: Text(_error!, textAlign: TextAlign.center))
                  : RefreshIndicator(
                      color: Nx.purple,
                      onRefresh: _load,
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                        children: _content(),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _content() {
    final n = _people.length;
    final paidCount = _people.where((p) => p['payment_status'] == 'confirmed').length;
    final km = (_ride['distance_km'] as num?)?.toDouble() ?? 0;
    final points = km * n;
    final dep = DateTime.tryParse(_ride['departure_time']?.toString() ?? '')?.toLocal();
    final done = DateTime.tryParse(_ride['completed_at']?.toString() ?? '')?.toLocal();
    final canRate = RatingService.withinRatingWindow(_ride);

    return [
      TripCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TripLabel(
              'Payments',
              trailing: Text(
                'RM ${(_fare * paidCount).toStringAsFixed(2)} of RM ${(_fare * n).toStringAsFixed(2)}',
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Nx.teal),
              ),
            ),
            if (_people.isEmpty)
              const Text('No passengers on this trip.', style: TextStyle(color: Nx.muted)),
            for (final p in _people) _paymentRow(p),
            const Divider(height: 20),
            TripRow(
              'Total Received',
              'RM ${(_fare * paidCount).toStringAsFixed(2)}',
              bold: true,
              color: Nx.teal,
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      TripCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const TripLabel('Trip Summary'),
            TripRow('Route', '${chatPlace(_ride['pickup_location']?.toString())} → ${chatPlace(_ride['destination']?.toString())}'),
            if (dep != null) TripRow('Departed', nxFriendlyDateTime(dep)),
            if (done != null) TripRow('Completed', chatTime(done)),
            if (km > 0) TripRow('Distance', '${km.toStringAsFixed(1)} KM'),
            TripRow('Passengers', '$n'),
            TripRow('Fare Each', 'RM ${_fare.toStringAsFixed(2)}'),
          ],
        ),
      ),
      if (n > 0) ...[
        const SizedBox(height: 12),
        TripCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const TripLabel('Rate Your Passengers'),
              if (!canRate)
                const Text('Ratings close 7 days after the trip.', style: TextStyle(color: Nx.muted))
              else ...[
                for (final p in _people) _rateRow(p),
                if (_toRate.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton(
                      style: nxPrimaryButton(),
                      onPressed: _busy.contains('rate') ? null : _submitRatings,
                      child: _busy.contains('rate')
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                            )
                          : const Text('Submit Rating'),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
      ],
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Nx.greenSoft, borderRadius: BorderRadius.circular(16)),
        child: Row(
          children: [
            const Icon(Icons.eco_rounded, color: Nx.green, size: 28),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '+${ecoPointsText(points)} Eco Points',
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Nx.green),
                  ),
                  Text(
                    '${ecoPointsText(km)} KM × $n Passenger${n == 1 ? '' : 's'}',
                    style: const TextStyle(fontSize: 13, color: Color(0xFF14532D)),
                  ),
                  if (_eco != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      _eco!.next == null
                          ? '${ecoPointsText(_eco!.points30d)} Points · ${_eco!.current!.name}'
                          : '${ecoPointsText(_eco!.points30d)} / ${_eco!.next!.points} Points to ${_eco!.next!.name}',
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF14532D)),
                    ),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: _eco!.progress,
                        minHeight: 8,
                        color: Nx.green,
                        backgroundColor: Colors.white,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      ElevatedButton.icon(
        style: nxPrimaryButton(),
        onPressed: () async {
          await openOfferRide(context);
        },
        icon: const Icon(Icons.add_road_rounded, size: 20),
        label: const Text('Offer Another Ride'),
      ),
      const SizedBox(height: 10),
      TripOutlineButton(
        label: 'Report a Problem',
        icon: Icons.flag_outlined,
        danger: true,
        onPressed: () => showReportProblemSheet(context, rideId: widget.rideId),
      ),
    ];
  }

  Widget _paymentRow(Map<String, dynamic> p) {
    final id = p['booking_id'].toString();
    final name = p['name']?.toString() ?? 'Passenger';
    final status = p['payment_status']?.toString();
    final cash = p['payment_method'] == 'cash';
    final busy = _busy.contains(id);
    final waiting = status == 'rider_marked_paid';

    final Widget chip = waiting && cash
        ? const NxPill('Cash', color: Nx.blue, background: Nx.blueSoft)
        : PayChip(status);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              NxAvatar(name: name, size: 36, photoUrl: p['avatar_url']?.toString()),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Nx.ink),
                ),
              ),
              Text(
                'RM ${_fare.toStringAsFixed(2)}',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Nx.subtle),
              ),
              const SizedBox(width: 8),
              chip,
            ],
          ),
          if (waiting) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: cash
                      ? TripAction(
                          icon: Icons.close_rounded,
                          label: 'Not Received',
                          color: Nx.red,
                          background: Nx.redSoft,
                          onTap: busy ? null : () => _confirm(p, false),
                        )
                      : TripAction(
                          icon: Icons.receipt_long_outlined,
                          label: 'View Receipt',
                          color: Nx.purple,
                          background: Nx.purpleSoft,
                          onTap: () => _viewProof(p),
                        ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TripAction(
                    icon: Icons.check_rounded,
                    label: cash ? 'Confirm' : 'Confirm Received',
                    color: Nx.green,
                    background: Nx.greenSoft,
                    onTap: busy ? null : () => _confirm(p, true),
                  ),
                ),
              ],
            ),
          ] else if (status == null || status == 'unpaid' || status == 'pending')
            const Padding(
              padding: EdgeInsets.only(top: 4, left: 46),
              child: Text(
                'Waiting for the passenger to pay.',
                style: TextStyle(fontSize: 12, color: Nx.muted),
              ),
            ),
        ],
      ),
    );
  }

  Widget _rateRow(Map<String, dynamic> p) {
    final uid = p['passenger_id'].toString();
    final name = firstName(p['name']?.toString(), 'Passenger');
    final done = _rated.contains(uid);
    final stars = _stars[uid] ?? 0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Nx.ink),
                ),
              ),
              if (done)
                const NxPill('Rated', color: Nx.green, background: Nx.greenSoft)
              else
                StarPicker(
                  value: stars,
                  size: 24,
                  onChanged: (v) => setState(() => _stars[uid] = v),
                ),
            ],
          ),
          if (!done && stars > 0) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final t in RatingService.riderTags)
                  TagChip(
                    label: t,
                    small: true,
                    selected: _tags[uid]?.contains(t) ?? false,
                    onTap: () => setState(() {
                      final s = _tags.putIfAbsent(uid, () => {});
                      s.contains(t) ? s.remove(t) : s.add(t);
                    }),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
