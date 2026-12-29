import 'package:flutter/material.dart';
import '../../../core/services/booking_watch.dart';
import '../../../core/utils/fare.dart';
import '../../../core/services/time_rules.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/widgets/women_only_icon.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../../chat/screens/chat_screen.dart';
import '../../navigation/widgets/activity_widgets.dart';
import '../../payments/screens/pay_driver_screen.dart';
import '../../ratings/services/rating_service.dart';
import '../../rides/screens/find_ride_screen.dart';
import '../../rides/screens/my_ride_requests_screen.dart';
import '../../safety/emergency_contact.dart';
import '../../sustainability/widgets/eco_verified_badge.dart';
import '../../trip/screens/booking_confirmed_screen.dart';
import '../../trip/screens/trip_arrived_screen.dart';
import '../../tracking/screens/track_ride_screen.dart';
import '../services/booking_service.dart';

/// Activity → As rider. Shows bookings grouped as Now / Upcoming / Past.
class MyBookingsScreen extends StatefulWidget {
  const MyBookingsScreen({super.key});

  @override
  State<MyBookingsScreen> createState() => _MyBookingsScreenState();
}

class _MyBookingsScreenState extends State<MyBookingsScreen> {
  final BookingService _bookingService = BookingService();

  List<Map<String, dynamic>> _bookings = [];
  bool _isLoading = true;
  String? _errorMessage;
  final Set<String> _processing = {};

  /// Stars I gave: ride id → ratee id → stars.
  Map<String, Map<String, int>> _myRatings = {};

  late final _watch = BookingWatch(() {
    if (mounted) _loadBookings();
  });

  @override
  void initState() {
    super.initState();
    _loadBookings();
    ratingsChanged.addListener(_onRatingsChanged);
    _watch.watch(
      'passenger_id',
      Supabase.instance.client.auth.currentUser?.id ?? '',
    );
  }

  void _onRatingsChanged() {
    if (mounted) _loadBookings();
  }

  @override
  void dispose() {
    ratingsChanged.removeListener(_onRatingsChanged);
    _watch.stop();
    super.dispose();
  }

  Future<void> _loadBookings() async {
    if (mounted) {
      setState(() {
        _isLoading = _bookings.isEmpty;
        _errorMessage = null;
      });
    }
    try {
      final bookings = await _bookingService.getMyBookings();
      var mine = _myRatings;
      try {
        mine = await RatingService().myRatingsFor([
          for (final b in bookings)
            if (b['ride_id'] != null) b['ride_id'].toString(),
        ]);
      } catch (e) {
        debugPrint('My ratings: $e');
      }
      if (!mounted) return;
      setState(() {
        _bookings = bookings;
        _myRatings = mine;
        _isLoading = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => _askAloneOnce());
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _errorMessage = error.toString();
        _isLoading = false;
      });
    }
  }

  // ------------------------------------------------------------ helpers

  /// Stars I gave the driver of this booking's ride, or null if not rated.
  int? _driverStars(Map<String, dynamic> b) {
    final rideId = b['ride_id']?.toString();
    final driver = (b['driver_id'] ?? _ride(b)['driver_id'])?.toString();
    if (rideId == null || driver == null) return null;
    return _myRatings[rideId]?[driver];
  }

  Map<String, dynamic> _ride(Map<String, dynamic> b) => b['ride_details'] is Map
      ? Map<String, dynamic>.from(b['ride_details'] as Map)
      : <String, dynamic>{};

  String _status(Map<String, dynamic> b) =>
      (b['status']?.toString() ?? 'pending').toLowerCase();

  DateTime? _departure(Map<String, dynamic> b) => DateTime.tryParse(
    _ride(b)['departure_time']?.toString() ?? '',
  )?.toLocal();

  bool _isNow(Map<String, dynamic> b) {
    final ride = _ride(b);
    return _status(b) == 'accepted' &&
        ride['started_at'] != null &&
        ride['completed_at'] == null;
  }

  bool _isUpcoming(Map<String, dynamic> b) {
    if (_isNow(b)) return false;
    final status = _status(b);
    final rideStatus = _ride(b)['status']?.toString().toLowerCase() ?? '';
    final time = _departure(b);
    if (status != 'pending' && status != 'accepted') return false;
    if (rideStatus == 'cancelled' ||
        rideStatus == 'completed' ||
        rideStatus == 'expired') {
      return false;
    }
    // A request the driver never answered expires when the ride leaves.
    if (status == 'pending' && time != null && time.isBefore(DateTime.now())) {
      return false;
    }
    return time == null ||
        time.isAfter(DateTime.now().subtract(const Duration(hours: 1)));
  }

  // ------------------------------------------------------------ actions

  /// Safe Ride Rule (Item 67): she must choose Continue or Cancel.
  bool _needsAnswer(Map<String, dynamic> b) =>
      b['status'] == 'pending' && b['alone_prompt_at'] != null && b['alone_ok'] != true;

  final Set<String> _askedAlone = {};

  /// Shows the Continue / Cancel popup once per booking when the list loads.
  Future<void> _askAloneOnce() async {
    for (final b in _bookings) {
      final id = b['id']?.toString() ?? '';
      if (!_needsAnswer(b) || _askedAlone.contains(id)) continue;
      _askedAlone.add(id);
      if (!mounted) return;
      final go = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          icon: const Icon(Icons.shield_outlined, color: Nx.pink, size: 30),
          title: const Text('Safe Ride Rule', textAlign: TextAlign.center),
          content: const Text(
            'No 2nd Female Passenger And No Other Rides Available. Continue With This Ride Or Cancel?',
            textAlign: TextAlign.center,
          ),
          actionsAlignment: MainAxisAlignment.center,
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel For Free')),
            TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Continue')),
          ],
        ),
      );
      if (go != null) await _answerAlone(b, go);
      return;
    }
  }

  Future<void> _answerAlone(Map<String, dynamic> b, bool go) async {
    final id = b['id']?.toString() ?? '';
    if (id.isEmpty || _processing.contains(id)) return;
    setState(() => _processing.add(id));
    try {
      await Supabase.instance.client.rpc(
        go ? 'safe_ride_continue' : 'safe_ride_cancel',
        params: {'p_booking': id},
      );
      if (!mounted) return;
      showAppSnack(
        context,
        go
            ? 'You Chose To Continue. The Driver Can Accept You Now. NexRide Admin Has Been Notified.'
            : 'Request Cancelled For Free.',
      );
      await _loadBookings();
    } on PostgrestException catch (e) {
      if (mounted) showAppSnack(context, e.message, success: false);
    } catch (e) {
      if (mounted) showAppSnack(context, 'Could not save your choice. Please try again.', success: false);
    } finally {
      if (mounted) setState(() => _processing.remove(id));
    }
  }

  Future<void> _cancelBooking(Map<String, dynamic> booking) async {
    final bookingId = booking['id']?.toString();
    final status = _status(booking);
    if (bookingId == null ||
        bookingId.isEmpty ||
        (status != 'pending' && status != 'accepted')) {
      return;
    }

    // Accepted bookings can be cancelled only until 30 min before pickup
    // (the server checks too).
    final dep = _departure(booking);
    if (status == 'accepted' && TimeRules.cancelTooLate(dep)) {
      await _tooLateToCancel(booking);
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Cancel booking?'),
        content: Text(
          status == 'accepted'
              ? 'The driver has already accepted you. Cancel only if you really can\'t make it — your seat will be given to someone else.'
              : 'Cancel this booking request?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep Booking'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: Nx.red),
            child: const Text('Cancel Booking'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _processing.add(bookingId));
    try {
      if (status == 'accepted') {
        await _bookingService.cancelAcceptedBooking(bookingId);
      } else {
        await _bookingService.cancelPendingBooking(bookingId);
      }
      if (!mounted) return;
      nxSuccess(
        context,
        status == 'accepted'
            ? 'Booking cancelled. The seat is free again.'
            : 'Booking request cancelled.',
      );
      await _loadBookings();
    } catch (error) {
      if (!mounted) return;
      debugPrint('Cancel booking failed: $error');
      if (error is PostgrestException &&
          error.hint == 'nexride_user' &&
          error.message.contains('30 minutes')) {
        await _tooLateToCancel(booking);
        return;
      }
      showAppSnack(
        context,
        'Unable to cancel booking. Please try again.',
        success: false,
      );
    } finally {
      if (mounted) setState(() => _processing.remove(bookingId));
    }
  }

  /// Within 30 min of pickup: red message + "Chat [driver] instead".
  Future<void> _tooLateToCancel(Map<String, dynamic> booking) async {
    final driver = (booking['driver_name']?.toString() ?? 'Driver').split(' ').first;
    showAppSnack(
      context,
      "You can't cancel within 30 minutes of pickup. Chat $driver instead.",
      success: false,
    );
    final chat = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Too Late to Cancel'),
        content: Text(
          "Bookings can be cancelled only until 30 minutes before pickup. "
          "If you can't make it, tell $driver in the chat.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Close'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text('Chat $driver Instead'),
          ),
        ],
      ),
    );
    if (chat == true && mounted) _openChat(booking);
  }

  void _openChat(Map<String, dynamic> booking) {
    final id = booking['id']?.toString();
    if (id == null) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChatScreen(
          bookingId: id,
          otherUserName: booking['driver_name']?.toString() ?? 'Driver',
        ),
      ),
    );
  }

  Future<void> _openPay(Map<String, dynamic> booking) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (payContext) => PayDriverScreen(
          booking: booking,
          onRate: () => Navigator.of(payContext).pushReplacement(
            MaterialPageRoute(
              builder: (_) =>
                  TripArrivedScreen(bookingId: booking['id'].toString()),
            ),
          ),
        ),
      ),
    );
    if (mounted) await _loadBookings();
  }

  Future<void> _openRate(Map<String, dynamic> booking) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TripArrivedScreen(bookingId: booking['id'].toString()),
      ),
    );
    if (mounted) await _loadBookings();
  }
  // --------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Nx.page,
      body: RefreshIndicator(
        color: Nx.purple,
        onRefresh: _loadBookings,
        child: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: const [
          SizedBox(height: 160),
          Center(child: CircularProgressIndicator(color: Nx.purple)),
        ],
      );
    }

    if (_errorMessage != null) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          ActivityEmpty(
            icon: Icons.wifi_off_rounded,
            title: 'Could not load your bookings',
            message: _errorMessage!,
            action: ActivityButton(
              label: 'Try Again',
              icon: Icons.refresh_rounded,
              primary: true,
              onPressed: _loadBookings,
            ),
          ),
        ],
      );
    }

    final now = _bookings.where(_isNow).toList();
    final upcoming = _bookings.where(_isUpcoming).toList()
      ..sort(
        (a, b) => (_departure(a) ?? DateTime(2100)).compareTo(
          _departure(b) ?? DateTime(2100),
        ),
      );
    final past = _bookings.where((b) => !_isNow(b) && !_isUpcoming(b)).toList()
      ..sort(
        (a, b) => (_departure(b) ?? DateTime(1970)).compareTo(
          _departure(a) ?? DateTime(1970),
        ),
      );

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        _RequestsLink(
          onTap: () async {
            await Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const MyRideRequestsScreen()),
            );
          },
        ),
        const SizedBox(height: 12),
        if (_bookings.isEmpty)
          ActivityEmpty(
            icon: Icons.directions_car_outlined,
            title: 'No bookings yet',
            message: 'Rides you book will appear here.',
            action: ActivityButton(
              label: 'Find a Ride',
              icon: Icons.search_rounded,
              primary: true,
              onPressed: () => Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => const FindRideScreen())),
            ),
          ),
        ...now.map(_buildNowCard),
        if (upcoming.isNotEmpty) ...[
          const ActivitySection('Upcoming'),
          ...upcoming.map(_buildCard),
        ],
        if (past.isNotEmpty) ...[
          const ActivitySection('Past'),
          ...past.take(20).map(_buildCard),
        ],
      ],
    );
  }

  /// The ride happening now: Trip / Driver / Payment in one clear card.
  Widget _buildNowCard(Map<String, dynamic> booking) {
    final ride = _ride(booking);
    final time = _departure(booking);
    final fare = ((booking['fare_locked'] ?? ride['fare']) as num?)?.toDouble();
    final pay = booking['payment_status']?.toString() ?? 'unpaid';

    return ActivityNowCard(
      status: 'On the Way',
      time: time == null ? '' : nxFriendlyDateTime(time),
      sections: [
        ActivityNowSection(
          label: 'Trip',
          trailing: ride['women_only'] == true
              ? const WomenOnlyChip('Women Only')
              : null,
          children: [
            ActivityRoute(
              pickup: _orDash(bookingPickup(booking, ride)),
              destination: _orDash(bookingDrop(booking, ride)),
            ),
          ],
        ),
        ActivityNowSection(
          label: 'Driver',
          children: [
            _DriverRow(booking: booking, onChat: () => _openChat(booking)),
            const SizedBox(height: 10),
            ActivityButton(
              label: 'Track Driver',
              icon: Icons.location_on_outlined,
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) =>
                      TrackRideScreen(bookingId: booking['id'].toString()),
                ),
              ),
            ),
            const SizedBox(height: 10),
            SosButton(rideId: ride['id']?.toString()),
          ],
        ),
        ActivityNowSection(
          label: 'Payment',
          trailing: fare == null
              ? null
              : Text(
                  'RM ${fare.toStringAsFixed(2)}',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: Nx.teal,
                  ),
                ),
          children: [
            _PaymentStatus(paymentStatus: pay),
            if (pay == 'unpaid' || pay == 'disputed' || pay == 'overdue') ...[
              const SizedBox(height: 10),
              ActivityButton(
                label: 'Pay Driver',
                icon: Icons.payments_outlined,
                primary: true,
                onPressed: () => _openPay(booking),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildCard(Map<String, dynamic> booking) {
    final ride = _ride(booking);
    final status = _status(booking);
    final rideStatus = ride['status']?.toString().toLowerCase() ?? '';
    final isNow = _isNow(booking);
    final isUpcoming = _isUpcoming(booking);
    final bookingId = booking['id']?.toString() ?? '';
    final busy = _processing.contains(bookingId);
    final time = _departure(booking);
    final fare = ((booking['fare_locked'] ?? ride['fare']) as num?)?.toDouble();
    final completed = rideStatus == 'completed' || ride['completed_at'] != null;

    // Status pill (+ a reason line for expired / auto-cancelled)
    NxPill pill;
    String? reason;
    if (isNow) {
      pill = const NxPill(
        'On the Way',
        color: Nx.blue,
        background: Nx.blueSoft,
      );
    } else if (status == 'accepted' && completed) {
      pill = const NxPill(
        'Completed',
        color: Nx.green,
        background: Nx.greenSoft,
      );
    } else if (status == 'accepted' && isUpcoming && booking['gender_wait'] == true) {
      // Gender Safety Rule: 1st Female Passenger on a Male Driver's ride.
      pill = const NxPill(
        'Accepted · Waiting for 2nd Female Passenger',
        color: Nx.pink,
        background: Nx.pinkSoft,
      );
      reason = 'Confirmed when 1 more Female Passenger books. If not, it cancels for free.';
    } else if (status == 'accepted' && isUpcoming) {
      pill = const NxPill(
        'Confirmed',
        color: Nx.green,
        background: Nx.greenSoft,
      );
    } else if (status == 'pending' && isUpcoming && _needsAnswer(booking)) {
      // Safe Ride Rule: no 2nd Female Passenger and no other rides.
      pill = const NxPill(
        'Continue Or Cancel?',
        color: Nx.pink,
        background: Nx.pinkSoft,
      );
      reason = 'No 2nd Female Passenger And No Other Rides Available.';
    } else if (status == 'pending' && isUpcoming && booking['safe_ride_hold'] == true) {
      // Safe Ride Rule: lone Female Passenger with a Male Driver.
      pill = const NxPill(
        'Pending · Waiting for 2nd Female Passenger',
        color: Nx.pink,
        background: Nx.pinkSoft,
      );
      reason = 'The Driver can accept you when another Female Passenger requests this ride.';
    } else if (status == 'pending' && isUpcoming) {
      pill = const NxPill(
        'Waiting for Driver',
        color: Nx.amber,
        background: Nx.amberSoft,
      );
    } else if (status == 'expired' || status == 'pending') {
      // Pending after the ride left = the driver never answered.
      pill = const NxPill(
        'Expired',
        color: Nx.subtle,
        background: Color(0xFFF4F4F5),
      );
      reason = "Driver didn't respond in time";
    } else if (booking['cancel_reason'] == 'auto_ride_not_started' ||
        ride['cancel_reason'] == 'auto_not_started') {
      pill = const NxPill('Cancelled', color: Nx.red, background: Nx.redSoft);
      reason = "Ride didn't start";
    } else if (status == 'rejected') {
      pill = const NxPill(
        'Not Accepted',
        color: Nx.red,
        background: Nx.redSoft,
      );
    } else if (status == 'cancelled' || rideStatus == 'cancelled') {
      pill = const NxPill(
        'Cancelled',
        color: Nx.subtle,
        background: Color(0xFFF4F4F5),
      );
    } else {
      pill = const NxPill(
        'Ended',
        color: Nx.subtle,
        background: Color(0xFFF4F4F5),
      );
    }

    final showPayment = status == 'accepted' && (isNow || completed);
    final canCancel =
        isUpcoming && (status == 'pending' || status == 'accepted');
    final canChat = status == 'accepted' && (isNow || isUpcoming);

    return ActivityCard(
      faded: !isNow && !isUpcoming,
      children: [
        Row(
          children: [
            pill,
            if (ride['women_only'] == true) ...[
              const SizedBox(width: 6),
              const WomenOnlyChip('Women Only'),
            ],
            const Spacer(),
            if (time != null)
              Text(
                nxFriendlyDateTime(time),
                style: const TextStyle(
                  fontSize: 12.5,
                  color: Nx.subtle,
                  fontWeight: FontWeight.w500,
                ),
              ),
          ],
        ),
        if (reason != null) ...[
          const SizedBox(height: 6),
          Text(reason, style: const TextStyle(fontSize: 12.5, color: Nx.muted)),
        ],
        const SizedBox(height: 12),
        ActivityRoute(
          pickup: _orDash(bookingPickup(booking, ride)),
          destination: _orDash(bookingDrop(booking, ride)),
          fare: fare,
          fareLabel: 'Your Fare',
        ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Divider(height: 1, color: Nx.line),
        ),
        _DriverRow(
          booking: booking,
          onChat: canChat ? () => _openChat(booking) : null,
        ),
        if (_isNow(booking)) ...[
          const SizedBox(height: 10),
          ActivityButton(
            label: 'Track Driver',
            icon: Icons.location_on_outlined,
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) =>
                    TrackRideScreen(bookingId: booking['id'].toString()),
              ),
            ),
          ),
          const SizedBox(height: 10),
          SosButton(rideId: ride['id']?.toString()),
        ],
        // Accepted, not started yet: the passenger can already open the map
        // (the driver shows once they start the ride).
        if (status == 'accepted' && isUpcoming) ...[
          const SizedBox(height: 10),
          ActivityButton(
            label: 'Booking Details',
            icon: Icons.receipt_long_outlined,
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => BookingConfirmedScreen(
                    bookingId: booking['id'].toString(),
                  ),
                ),
              );
              if (mounted) await _loadBookings();
            },
          ),
          const SizedBox(height: 10),
          ActivityButton(
            label: 'Track Driver',
            icon: Icons.location_on_outlined,
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) =>
                    TrackRideScreen(bookingId: booking['id'].toString()),
              ),
            ),
          ),
        ],
        if (showPayment) ...[
          const SizedBox(height: 10),
          _PaymentStatus(
            paymentStatus: booking['payment_status']?.toString() ?? 'unpaid',
          ),
          if ((booking['payment_status'] ?? 'unpaid') == 'unpaid' ||
              booking['payment_status'] == 'disputed' ||
              booking['payment_status'] == 'overdue') ...[
            const SizedBox(height: 10),
            ActivityButton(
              label: 'Pay Driver',
              icon: Icons.payments_outlined,
              primary: true,
              onPressed: () => _openPay(booking),
            ),
          ],
        ],
        if (_driverStars(booking) case final given?) ...[
          const SizedBox(height: 10),
          RatedLine(stars: given),
        ] else if (status == 'accepted' &&
            completed &&
            RatingService.withinRatingWindow(ride)) ...[
          const SizedBox(height: 10),
          ActivityButton(
            label: 'Rate Driver',
            icon: Icons.star_outline_rounded,
            onPressed: () => _openRate(booking),
          ),
        ],
        if (status == 'pending' && isUpcoming && _needsAnswer(booking)) ...[
          const SizedBox(height: 12),
          ActivityButton(
            label: 'Continue With This Ride',
            icon: Icons.check_rounded,
            primary: true,
            busy: busy,
            onPressed: () => _answerAlone(booking, true),
          ),
          const SizedBox(height: 8),
          ActivityButton(
            label: 'Cancel For Free',
            icon: Icons.close_rounded,
            danger: true,
            busy: busy,
            onPressed: () => _answerAlone(booking, false),
          ),
        ] else if (canCancel) ...[
          const SizedBox(height: 12),
          ActivityButton(
            label: busy ? 'Cancelling…' : 'Cancel Booking',
            icon: Icons.close_rounded,
            danger: true,
            busy: busy,
            onPressed: () => _cancelBooking(booking),
          ),
        ],
      ],
    );
  }
}

// ------------------------------------------------------------------ pieces

class _DriverRow extends StatelessWidget {
  const _DriverRow({required this.booking, this.onChat});

  final Map<String, dynamic> booking;
  final VoidCallback? onChat;

  @override
  Widget build(BuildContext context) {
    final name = booking['driver_name']?.toString() ?? 'Driver';
    final initials = name
        .split(' ')
        .where((p) => p.isNotEmpty)
        .take(2)
        .map((p) => p[0].toUpperCase())
        .join();

    final rating = booking['driver_rating'] is Map
        ? booking['driver_rating'] as Map
        : null;
    final count = (rating?['rating_count'] as num?)?.toInt() ?? 0;
    final avg = (rating?['avg_stars'] as num?)?.toDouble();

    final vehicle = booking['vehicle'] is Map
        ? booking['vehicle'] as Map
        : null;
    final car = [
      vehicle?['vehicle_model']?.toString(),
      vehicle?['registration_number']?.toString(),
    ].whereType<String>().where((s) => s.isNotEmpty).join(' · ');

    return Row(
      children: [
        EcoMedalAvatar(
          driverId: booking['driver_id']?.toString(),
          medalWidth: 16,
          medalHeight: 20,
          child: CircleAvatar(
            radius: 17,
            backgroundColor: Nx.purpleSoft,
            child: Text(
              initials.isEmpty ? 'D' : initials,
              style: const TextStyle(
                color: Nx.purple,
                fontWeight: FontWeight.w700,
                fontSize: 12,
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: Nx.ink,
                ),
              ),
              const SizedBox(height: 2),
              Row(
                children: [
                  if (count >= 3 && avg != null) ...[
                    const Icon(
                      Icons.star_rounded,
                      size: 14,
                      color: Color(0xFFF59E0B),
                    ),
                    const SizedBox(width: 2),
                    Text(
                      avg.toStringAsFixed(1),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Nx.ink,
                      ),
                    ),
                  ] else
                    const Text(
                      'New Driver',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Nx.blue,
                      ),
                    ),
                  if (car.isNotEmpty)
                    Flexible(
                      child: Text(
                        '  ·  $car',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: Nx.muted),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        if (onChat != null)
          Material(
            color: Nx.pinkSoft,
            shape: const CircleBorder(),
            child: IconButton(
              tooltip: 'Message $name',
              onPressed: onChat,
              icon: const Nx3d(NxIcons.chat, size: 22),
            ),
          ),
      ],
    );
  }
}

class _PaymentStatus extends StatelessWidget {
  const _PaymentStatus({required this.paymentStatus});

  final String paymentStatus;

  @override
  Widget build(BuildContext context) {
    switch (paymentStatus) {
      case 'confirmed':
        return const ActivityBanner(
          icon: Icons.check_circle_outline_rounded,
          svg: NxIcons.check,
          text: 'Paid · confirmed by driver',
          color: Nx.green,
          background: Nx.greenSoft,
        );
      case 'rider_marked_paid':
        return const ActivityBanner(
          icon: Icons.schedule_rounded,
          svg: NxIcons.clockAmber,
          text: 'Marked as paid · waiting for driver to confirm',
          color: Nx.amber,
          background: Nx.amberSoft,
        );
      case 'overdue':
        return const ActivityBanner(
          icon: Icons.error_outline_rounded,
          svg: NxIcons.cross,
          text: 'Payment Overdue · pay now to book new rides',
          color: Nx.red,
          background: Nx.redSoft,
        );
      case 'disputed':
        return const ActivityBanner(
          icon: Icons.error_outline_rounded,
          svg: NxIcons.cross,
          text: 'Driver has not received your payment yet',
          color: Nx.red,
          background: Nx.redSoft,
        );
      default:
        return const ActivityBanner(
          icon: Icons.payments_outlined,
          svg: NxIcons.cash,
          text: 'Not paid yet · DuitNow QR or Cash',
          color: Nx.amber,
          background: Nx.amberSoft,
        );
    }
  }
}

class _RequestsLink extends StatelessWidget {
  const _RequestsLink({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            boxShadow: Nx.shadow,
          ),
          child: const Row(
            children: [
              NxIconTile(NxIcons.request, background: Nx.blueSoft),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'My Ride Requests',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: Nx.ink,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Requests you posted for drivers to see',
                      style: TextStyle(fontSize: 12.5, color: Nx.muted),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: Nx.faint),
            ],
          ),
        ),
      ),
    );
  }
}

String _orDash(String v) => v.trim().isEmpty ? '-' : v;
