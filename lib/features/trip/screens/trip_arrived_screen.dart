import '../../../core/utils/fare.dart';
import '../../../core/services/booking_watch.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../../chat/services/chat_service.dart';
import '../../payments/screens/pay_driver_screen.dart';
import '../../ratings/services/rating_service.dart';
import '../../ratings/widgets/rating_widgets.dart';
import '../trip_service.dart';
import '../trip_widgets.dart';

/// Passenger, after the trip (canvas "You've arrived"): pay, rate, receipt.
class TripArrivedScreen extends StatefulWidget {
  const TripArrivedScreen({super.key, required this.bookingId});

  final String bookingId;

  @override
  State<TripArrivedScreen> createState() => _TripArrivedScreenState();
}

class _TripArrivedScreenState extends State<TripArrivedScreen> {
  final _trip = TripService();
  final _ratings = RatingService();
  final _comment = TextEditingController();

  bool _loading = true;
  String? _error;
  Map<String, dynamic> _booking = {};
  Map<String, dynamic> _ride = {};
  int _passengers = 1;

  bool _rated = false;
  bool _sending = false;
  int _stars = 0;
  final Set<String> _tags = {};

  String get _rideId => _booking['ride_id']?.toString() ?? '';
  String get _driverId =>
      _booking['driver_id']?.toString() ?? _ride['driver_id']?.toString() ?? '';
  String get _driverName => _booking['driver_name']?.toString() ?? 'Driver';
  String get _first => firstName(_driverName);
  double get _fare => bookingShare(_booking, _ride);

  @override
  void initState() {
    super.initState();
    _load();
  }

  late final _watch = BookingWatch(() {
    if (mounted) _load();
  });

  @override
  void dispose() {
    _watch.stop();
    _comment.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final b = await _trip.myBooking(widget.bookingId);
      if (b == null) {
        setState(() {
          _error = 'This booking could not be found.';
          _loading = false;
        });
        return;
      }
      _booking = b;
      _watch.watch('id', b['id']?.toString() ?? '');
      _ride = b['ride_details'] is Map
          ? Map<String, dynamic>.from(b['ride_details'] as Map)
          : {};
      try {
        final r = await _trip.ride(_rideId);
        if (r != null) _ride = r;
      } catch (_) {}
      try {
        _passengers = (await _trip.passengers(_rideId)).length;
        if (_passengers == 0) _passengers = 1;
      } catch (_) {}
      try {
        _rated = (await _ratings.alreadyRated(_rideId)).contains(_driverId);
      } catch (_) {}
      if (mounted) setState(() => _loading = false);
    } catch (e) {
      debugPrint('Trip arrived load: $e');
      if (mounted) {
        setState(() {
          _error = 'Could not load this trip. Check your connection.';
          _loading = false;
        });
      }
    }
  }

  Future<void> _rate() async {
    if (_stars == 0 || _driverId.isEmpty) return;
    setState(() => _sending = true);
    try {
      await _ratings.rate(
        rideId: _rideId,
        rateeId: _driverId,
        stars: _stars,
        tags: _tags.toList(),
        comment: _comment.text,
      );
      if (!mounted) return;
      setState(() => _rated = true);
      ratingsChanged.value++; // Activity shows "Rated" straight away
      nxSuccess(context, 'Rating sent successfully.');
    } catch (e) {
      debugPrint('Rate driver: $e');
      if (mounted) nxError(context, 'Rating not sent. Please try again.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _pay() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => PayDriverScreen(booking: _booking)),
    );
    if (mounted) _load();
  }

  void _receipt() {
    final dep = DateTime.tryParse(_ride['departure_time']?.toString() ?? '')?.toLocal();
    final km = (_ride['distance_km'] as num?)?.toDouble();
    final (paidText, _, _) = paymentState(_booking['payment_status']?.toString());
    showReceiptSheet(
      context,
      lines: [
        ('Booking ID', bookingCode(widget.bookingId)),
        ('Route', '${chatPlace(bookingPickup(_booking, _ride))} → ${chatPlace(bookingDrop(_booking, _ride))}'),
        if (dep != null) ('Date', nxFriendlyDateTime(dep)),
        if (km != null) ('Distance', '${km.toStringAsFixed(1)} KM'),
        ('Driver', _driverName),
        ('Payment', paidText),
      ],
      total: 'RM ${_fare.toStringAsFixed(2)}',
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Nx.page,
      body: Column(
        children: [
          const NxPageHeader(title: "You've Arrived", subtitle: 'Thanks for sharing the ride'),
          Expanded(
            child: Transform.translate(
              offset: const Offset(0, -28),
              child: _loading
                  ? const Center(child: CircularProgressIndicator(color: Nx.purple))
                  : _error != null
                  ? Center(child: Text(_error!, textAlign: TextAlign.center))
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

  List<Widget> _content() {
    final status = _booking['payment_status']?.toString();
    final (_, paid, _) = paymentState(status);
    final dep = DateTime.tryParse(_ride['departure_time']?.toString() ?? '')?.toLocal();
    final done = DateTime.tryParse(_ride['completed_at']?.toString() ?? '')?.toLocal();
    final km = (_ride['distance_km'] as num?)?.toDouble();
    final canRate = RatingService.withinRatingWindow(_ride);
    final cars = _passengers + 1;
    final bad = _stars > 0 && _stars <= 2;
    final tags = bad ? RatingService.driverBadTags : RatingService.driverGoodTags;

    return [
      // Payment
      TripCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TripLabel('Payment', trailing: PayChip(status)),
            Text(
              paid
                  ? 'RM ${_fare.toStringAsFixed(2)} paid to $_first. Thank you!'
                  : status == 'overdue'
                  ? 'Your RM ${_fare.toStringAsFixed(2)} is overdue. Pay $_first now to book new rides.'
                  : status == 'rider_marked_paid'
                  ? 'Waiting for $_first to confirm your RM ${_fare.toStringAsFixed(2)}.'
                  : 'Please pay $_first RM ${_fare.toStringAsFixed(2)}.',
              style: const TextStyle(fontSize: 14, color: Nx.ink, height: 1.4),
            ),
            if (!paid && status != 'rider_marked_paid') ...[
              const SizedBox(height: 12),
              ElevatedButton.icon(
                style: nxPrimaryButton(),
                onPressed: _pay,
                icon: const Icon(Icons.payments_outlined, size: 20),
                label: const Text('Pay Now'),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 12),
      // Trip summary
      TripCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const TripLabel('Trip Summary'),
            TripRow('Route', '${chatPlace(bookingPickup(_booking, _ride))} → ${chatPlace(bookingDrop(_booking, _ride))}'),
            if (dep != null) TripRow('Departed', nxFriendlyDateTime(dep)),
            if (done != null) TripRow('Arrived', chatTime(done)),
            if (km != null) TripRow('Distance', '${km.toStringAsFixed(1)} KM'),
            TripRow('Driver', _driverName),
            if (km != null) TripRow('Trip Fare', rm(Fare.of(km, _passengers < 1 ? 1 : _passengers).tripFare)),
            TripRow('Passengers', '${_passengers < 1 ? 1 : _passengers}'),
            TripRow('Your Fare · ${_passengers < 1 ? 1 : _passengers} Passenger${_passengers > 1 ? 's' : ''}', rm(_fare), bold: true, color: Nx.teal),
          ],
        ),
      ),
      const SizedBox(height: 12),
      // Rate
      TripCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TripLabel('Rate $_first'),
            if (_rated)
              const Row(
                children: [
                  Icon(Icons.check_circle_rounded, color: Nx.green, size: 20),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Thanks! Your rating was sent.',
                      style: TextStyle(fontSize: 14, color: Nx.green, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              )
            else if (!canRate)
              const Text(
                'Ratings close 7 days after the trip.',
                style: TextStyle(fontSize: 13.5, color: Nx.muted),
              )
            else ...[
              Center(
                child: StarPicker(
                  value: _stars,
                  size: 36,
                  onChanged: (v) => setState(() {
                    _stars = v;
                    _tags.clear();
                  }),
                ),
              ),
              if (_stars > 0) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final t in tags)
                      TagChip(
                        label: t,
                        selected: _tags.contains(t),
                        danger: bad,
                        small: true,
                        onTap: () => setState(() {
                          _tags.contains(t) ? _tags.remove(t) : _tags.add(t);
                        }),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _comment,
                  maxLength: 300,
                  maxLines: 2,
                  decoration: InputDecoration(
                    hintText: 'Add a comment (optional)',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
                ElevatedButton(
                  style: nxPrimaryButton(),
                  onPressed: _sending ? null : _rate,
                  child: Text(_sending ? 'Sending…' : 'Submit Rating'),
                ),
              ],
            ],
          ],
        ),
      ),
      const SizedBox(height: 12),
      // Eco
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Nx.greenSoft,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            const Icon(Icons.eco_rounded, color: Nx.green),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '1 car instead of $cars. You helped cut traffic and CO₂ around campus.',
                style: const TextStyle(fontSize: 13.5, color: Color(0xFF14532D), height: 1.35),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      TripOutlineButton(label: 'View Receipt', icon: Icons.receipt_long_outlined, onPressed: _receipt),
      const SizedBox(height: 10),
      TripOutlineButton(
        label: 'Report a Problem',
        icon: Icons.flag_outlined,
        danger: true,
        onPressed: () => showReportProblemSheet(
          context,
          rideId: _rideId,
          bookingId: widget.bookingId,
          reportedUserId: _driverId.isEmpty ? null : _driverId,
        ),
      ),
    ];
  }
}
