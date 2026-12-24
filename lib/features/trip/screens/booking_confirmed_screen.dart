import '../../../core/utils/fare.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../../bookings/services/booking_service.dart';
import '../../chat/screens/chat_screen.dart';
import '../../chat/services/chat_service.dart';
import '../../drivers/screens/driver_profile_screen.dart';
import '../../payments/screens/pay_driver_screen.dart';
import '../../payments/services/payment_service.dart';
import '../../sustainability/widgets/eco_verified_badge.dart';
import '../../tracking/screens/track_ride_screen.dart';
import '../../tracking/services/tracking_service.dart';
import '../trip_service.dart';
import '../trip_widgets.dart';
import 'trip_arrived_screen.dart';

/// Passenger: everything about one booking (canvas "Booking confirmed").
/// Opens when the driver accepts, and from My bookings.
class BookingConfirmedScreen extends StatefulWidget {
  const BookingConfirmedScreen({super.key, required this.bookingId});

  final String bookingId;

  @override
  State<BookingConfirmedScreen> createState() => _BookingConfirmedScreenState();
}

class _BookingConfirmedScreenState extends State<BookingConfirmedScreen> {
  final _trip = TripService();

  bool _loading = true;
  String? _error;
  bool _busy = false;

  Map<String, dynamic> _booking = {};
  Map<String, dynamic> _ride = {};
  Map<String, dynamic>? _driver; // get_driver_public_profile
  Map<String, dynamic> _track = {}; // track_info (phone)
  Map<String, dynamic> _methods = {};
  List<Map<String, dynamic>> _people = [];

  String get _rideId => _booking['ride_id']?.toString() ?? '';
  String get _driverId => _booking['driver_id']?.toString() ?? _ride['driver_id']?.toString() ?? '';
  String get _driverName =>
      _driver?['name']?.toString() ?? _booking['driver_name']?.toString() ?? 'Driver';
  String get _first => firstName(_driverName);
  bool get _accepted => _booking['status'] == 'accepted' || _booking['status'] == 'completed';
  TripStage get _stage => tripStageOf(_ride);
  double get _fare => bookingShare(_booking, _ride);

  @override
  void initState() {
    super.initState();
    _load();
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
      _ride = b['ride_details'] is Map
          ? Map<String, dynamic>.from(b['ride_details'] as Map)
          : {};
      try {
        final r = await _trip.ride(_rideId);
        if (r != null) _ride = r;
      } catch (_) {}
      final driverId = _driverId;
      await Future.wait([
        if (driverId.isNotEmpty)
          _trip.driverProfile(driverId).then((v) => _driver = v),
        if (driverId.isNotEmpty)
          PaymentService().getDriverMethods(driverId).then((v) => _methods = v).catchError((_) => <String, dynamic>{}),
        if (_accepted)
          _trip.passengers(_rideId).then((v) => _people = v).catchError((_) => <Map<String, dynamic>>[]),
        if (_accepted)
          TrackingService().trackInfo(widget.bookingId).then((v) => _track = v).catchError((_) => <String, dynamic>{}),
      ]);
      if (mounted) setState(() => _loading = false);
    } catch (e) {
      debugPrint('Booking confirmed load: $e');
      if (mounted) {
        setState(() {
          _error = 'Could not load this booking. Check your connection.';
          _loading = false;
        });
      }
    }
  }

  // ------------------------------------------------------------ actions

  Future<void> _call() async {
    final phone = _track['driver_phone']?.toString().trim() ?? '';
    if (phone.isEmpty) {
      nxError(context, '$_first has not added a phone number. Use Chat instead.');
      return;
    }
    if (!await launchUrl(Uri(scheme: 'tel', path: phone)) && mounted) {
      nxError(context, 'Could not open the phone app.');
    }
  }

  void _chat() => Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => ChatScreen(bookingId: widget.bookingId, otherUserName: _driverName),
    ),
  );

  Future<void> _cancel() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Cancel Booking?'),
        content: Text('$_first will be told that you are not coming.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep Booking')),
          TextButton(
            onPressed: () => Navigator.pop(d, true),
            style: TextButton.styleFrom(foregroundColor: Nx.red),
            child: const Text('Cancel Booking'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final s = BookingService();
      if (_booking['status'] == 'pending') {
        await s.cancelPendingBooking(widget.bookingId);
      } else {
        await s.cancelAcceptedBooking(widget.bookingId);
      }
      if (!mounted) return;
      nxSuccess(context, 'Booking cancelled successfully.');
      Navigator.of(context).pop(true);
    } on PostgrestException catch (e) {
      debugPrint('Cancel booking: ${e.message}');
      if (mounted) nxError(context, 'Could not cancel. Please try again.');
    } catch (e) {
      debugPrint('Cancel booking: $e');
      if (mounted) nxError(context, 'Could not cancel. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    if (mounted) _load();
  }

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final code = bookingCode(widget.bookingId);
    return Scaffold(
      backgroundColor: Nx.page,
      body: Column(
        children: [
          NxPageHeader(
            title: _accepted ? 'Booking Confirmed' : 'Booking Details',
            subtitle: 'Booking ID $code',
          ),
          Expanded(
            child: Transform.translate(
              offset: const Offset(0, -28),
              child: _loading
                  ? const Center(child: CircularProgressIndicator(color: Nx.purple))
                  : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(_error!, textAlign: TextAlign.center),
                      ),
                    )
                  : RefreshIndicator(
                      color: Nx.purple,
                      onRefresh: _load,
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                        children: _content(code),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _content(String code) {
    final dep = DateTime.tryParse(_ride['departure_time']?.toString() ?? '')?.toLocal();
    final pickup = chatPlace(_ride['pickup_location']?.toString());
    final dest = chatPlace(_ride['destination']?.toString());
    final status = _booking['payment_status']?.toString();
    final n = _people.isEmpty ? 1 : _people.length;
    final km = (_ride['distance_km'] as num?)?.toDouble();
    final method = switch (_booking['payment_method']?.toString()) {
      'cash' => 'Cash',
      'duitnow_qr' => 'DuitNow QR',
      _ => [
        if (_methods['qr_url'] != null) 'DuitNow QR',
        if (_methods['accepts_cash'] != false) 'Cash',
      ].join(' or '),
    };
    final over = _stage.isOver;
    final completed = _stage == TripStage.completed;

    return [
      _driverCard(),
      const SizedBox(height: 12),
      if (_accepted && !over)
        TripNotice(
          icon: Icons.info_outline_rounded,
          title: 'Pickup Note',
          text: _pickupNote(pickup, dep),
          color: Nx.blue,
          background: Nx.blueSoft,
        ),
      if (_accepted && !over) const SizedBox(height: 12),
      TripCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const TripLabel('Booking Details'),
            TripRow('Booking ID', code),
            TripRow('Date', dep == null ? '-' : nxFriendlyDateTime(dep).split(',').first),
            TripRow('Time', dep == null ? '-' : chatTime(dep)),
            TripRow('Pickup', pickup),
            TripRow('Drop-off', dest),
            const TripRow('Seats', '1'),
          ],
        ),
      ),
      const SizedBox(height: 12),
      TripCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TripLabel('Payment', trailing: PayChip(status)),
            TripRow('Method', method.isEmpty ? '-' : method),
            if (km != null) TripRow('Distance', '${km.toStringAsFixed(1)} KM'),
            if (km != null) TripRow('Trip Fare', rm(Fare.of(km, n).tripFare)),
            TripRow('Passengers', '$n'),
            TripRow('Your Fare (Rounded Up)', rm(_fare), bold: true, color: Nx.teal),
            const TripRow('When to Pay', 'During the trip (Start → End)'),
            const TripRow('Pay By', 'When the trip ends'),
            TripRow('Pay To', _driverName),
            if (_accepted && status != 'confirmed') ...[
              const SizedBox(height: 8),
              TripOutlineButton(
                label: status == 'rider_marked_paid' ? 'View Payment' : 'Pay Now',
                icon: Icons.payments_outlined,
                onPressed: () => _open(PayDriverScreen(booking: _booking)),
              ),
            ],
          ],
        ),
      ),
      if (_people.isNotEmpty) ...[
        const SizedBox(height: 12),
        TripCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TripLabel('Your Ride · ${_people.length} Passenger${_people.length == 1 ? '' : 's'}'),
              for (final p in _people)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      NxAvatar(
                        name: p['name']?.toString() ?? 'Passenger',
                        size: 34,
                        photoUrl: p['avatar_url']?.toString(),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          p['is_me'] == true ? '${p['name']} (You)' : '${p['name']}',
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Nx.ink),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
      const SizedBox(height: 18),
      if (_accepted && !over)
        ElevatedButton.icon(
          style: nxPrimaryButton(),
          onPressed: () => _open(TrackRideScreen(bookingId: widget.bookingId)),
          icon: const Icon(Icons.near_me_rounded, size: 20),
          label: const Text('Track Driver'),
        ),
      const SizedBox(height: 10),
      TripOutlineButton(
        label: 'Rate Your Ride',
        icon: Icons.star_outline_rounded,
        onPressed: completed ? () => _open(TripArrivedScreen(bookingId: widget.bookingId)) : null,
      ),
      if (!completed)
        const Padding(
          padding: EdgeInsets.only(top: 6),
          child: Text(
            'Available after the trip.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: Nx.muted),
          ),
        ),
      if (!over && (_stage == TripStage.scheduled) &&
          (_booking['status'] == 'accepted' || _booking['status'] == 'pending')) ...[
        const SizedBox(height: 10),
        TripOutlineButton(
          label: 'Cancel Booking',
          icon: Icons.close_rounded,
          danger: true,
          onPressed: _busy ? null : _cancel,
        ),
      ],
    ];
  }

  String _pickupNote(String pickup, DateTime? dep) {
    final note = (_ride['pickup_note'] ?? _ride['note'] ?? _ride['notes'])?.toString().trim();
    if (note != null && note.isNotEmpty) return note;
    final car = [_driver?['car_color'], _driver?['car_model']]
        .whereType<Object>()
        .map((e) => e.toString())
        .where((e) => e.isNotEmpty)
        .join(' ');
    final plate = _driver?['plate']?.toString() ?? '';
    final wait = (_ride['wait_minutes'] as num?)?.toInt() ?? 0;
    return 'Be at $pickup 5 min before ${dep == null ? 'departure' : chatTime(dep)}'
        '${car.isEmpty ? '' : '. Look for a $car${plate.isEmpty ? '' : ' ($plate)'}'}'
        '. ${wait == 0 ? '$_first leaves on time' : '$_first waits up to $wait min'}.';
  }

  Widget _driverCard() {
    final d = _driver ?? {};
    final avg = (d['avg_rating'] as num?)?.toDouble();
    final count = (d['rating_count'] as num?)?.toInt() ?? 0;
    final rides = (d['rides_given'] as num?)?.toInt() ?? 0;
    final car = [d['car_model'], d['car_color']]
        .whereType<Object>()
        .map((e) => e.toString())
        .where((e) => e.isNotEmpty)
        .join(' · ');
    final seats = (d['seats'] as num?)?.toInt();
    final plate = d['plate']?.toString() ?? '';
    return TripCard(
      padding: 14,
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: _driverId.isEmpty
                ? null
                : () => _open(DriverProfileScreen(driverId: _driverId)),
            child: Row(
              children: [
                NxAvatar(name: _driverName, size: 52, photoUrl: d['avatar_url']?.toString()),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              _driverName,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Nx.ink),
                            ),
                          ),
                          if (_driverId.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            EcoVerifiedBadge(driverId: _driverId),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        [
                          count >= 3 && avg != null ? '★ ${avg.toStringAsFixed(1)}' : 'New Driver',
                          '$rides Ride${rides == 1 ? '' : 's'} Given',
                        ].join(' · '),
                        style: const TextStyle(fontSize: 12.5, color: Nx.muted),
                      ),
                      if (car.isNotEmpty || seats != null)
                        Text(
                          [if (car.isNotEmpty) car, if (seats != null) '$seats Seats'].join(' · '),
                          style: const TextStyle(fontSize: 12.5, color: Nx.subtle),
                        ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: Nx.faint),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Container(
                  height: 46,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Nx.ink, width: 1.5),
                  ),
                  child: Text(
                    plate.isEmpty ? 'Plate Shown After Accept' : plate,
                    style: TextStyle(
                      fontSize: plate.isEmpty ? 12 : 15,
                      fontWeight: FontWeight.w800,
                      letterSpacing: plate.isEmpty ? 0 : 1,
                      color: Nx.ink,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TripAction(
                  icon: Icons.chat_bubble_outline_rounded,
                  label: 'Chat',
                  color: Nx.pink,
                  background: Nx.pinkSoft,
                  onTap: _accepted ? _chat : null,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TripAction(
                  icon: Icons.call_outlined,
                  label: 'Call',
                  color: Nx.teal,
                  background: Nx.tealSoft,
                  onTap: _accepted ? _call : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
