import 'package:flutter/material.dart';
import '../../../core/services/time_rules.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/widgets/women_only_icon.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../drivers/screens/driver_profile_screen.dart';
import '../../sustainability/widgets/eco_verified_badge.dart';
import '../../intelligent_features/smart_matching/smart_matching_service.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../../../core/widgets/safe_ride_dialog.dart';
import '../widgets/location_picker.dart' show nxTimeLabel;

class RideDetailsScreen extends StatefulWidget {
  const RideDetailsScreen({super.key, required this.ride});

  final Map<String, dynamic> ride;

  @override
  State<RideDetailsScreen> createState() => _RideDetailsScreenState();
}

class _RideDetailsScreenState extends State<RideDetailsScreen> {
  @override
  void dispose() {
    // Eco medal levels are cached only while this screen is open.
    EcoMedalAvatar.clearCache();
    super.dispose();
  }

  final _supabase = Supabase.instance.client;

  late Map<String, dynamic> _ride = Map<String, dynamic>.from(widget.ride);
  List<String> _topTags = [];
  bool _isBooking = false;
  String? _myBookingStatus;

  /// Accepted Passengers now, and the Gender Safety Rule info (Item 54).
  int? _pax;
  Map<String, dynamic>? _gender;

  @override
  void initState() {
    super.initState();
    _loadExtras();
  }

  Future<void> _loadExtras() async {
    final rideId = _ride['id']?.toString();
    if (rideId != null) {
      try {
        final res = await Future.wait([
          _supabase.rpc('nx_ride_pax', params: {'p_ride': rideId}),
          _supabase.rpc('ride_gender_info', params: {'p_ride': rideId}),
        ]);
        if (mounted) {
          setState(() {
            _pax = (res[0] as num?)?.toInt();
            final g = res[1];
            _gender = g is Map ? Map<String, dynamic>.from(g) : null;
          });
        }
      } catch (e) {
        debugPrint('Ride extras: $e');
      }
    }

    try {
      if (!_ride.containsKey('driver_name')) {
        final enriched = await SmartMatchingService().enrichRides([_ride]);
        if (mounted && enriched.isNotEmpty) {
          setState(() => _ride = enriched.first);
        }
      }
    } catch (_) {}

    // Most common review tags for this driver, e.g. "On time".
    try {
      final driverId = _ride['driver_id']?.toString();
      if (driverId != null) {
        final rows = await _supabase.rpc(
          'get_reviews',
          params: {'p_user_id': driverId},
        );
        final counts = <String, int>{};
        for (final r in List<Map<String, dynamic>>.from(rows as List)) {
          for (final t in (r['tags'] as List? ?? const [])) {
            counts[t.toString()] = (counts[t.toString()] ?? 0) + 1;
          }
        }
        final sorted = counts.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
        if (mounted) {
          setState(() => _topTags = sorted.take(3).map((e) => e.key).toList());
        }
      }
    } catch (_) {}

    // Has this student already booked this ride?
    try {
      final me = _supabase.auth.currentUser?.id;
      final rideId = _ride['id']?.toString();
      if (me != null && rideId != null) {
        final rows = await _supabase
            .from('bookings')
            .select('status')
            .eq('ride_id', rideId)
            .eq('passenger_id', me)
            .neq('status', 'cancelled')
            .limit(1);
        if (mounted && rows.isNotEmpty) {
          setState(() => _myBookingStatus = rows.first['status']?.toString());
        }
      }
    } catch (_) {}
  }

  DateTime? get _departure =>
      DateTime.tryParse(_ride['departure_time']?.toString() ?? '')?.toLocal();

  bool get _closed => !TimeRules.bookingOpen(
    _departure,
    tripStatus: _ride['trip_status']?.toString(),
  );

  String _hhmm(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  // ------------------------------------------------------------- booking

  Future<void> _requestBooking() async {
    final user = _supabase.auth.currentUser;
    final rideId = _ride['id']?.toString();
    if (user == null || rideId == null) {
      _showMessage('Please sign in again.', error: true);
      return;
    }
    if (_ride['driver_id']?.toString() == user.id) {
      _showMessage('You cannot book your own ride.', error: true);
      return;
    }
    if (_closed) {
      _showMessage('Booking for this ride has closed.', error: true);
      return;
    }
    if (_ride['women_only'] == true) {
      // The database checks this too; this just answers straight away.
      try {
        final me = await _supabase
            .from('profiles')
            .select('gender')
            .eq('id', user.id)
            .maybeSingle();
        if (me?['gender'] != 'female') {
          _showMessage('This ride is for Female passengers only.', error: true);
          return;
        }
      } catch (_) {}
    }
    final seats = (_ride['available_seats'] as num?)?.toInt() ?? 0;
    if (seats <= 0) {
      _showMessage('This Ride Is Full', error: true);
      return;
    }

    // Safe Ride Rules (Item 65). The database checks these too.
    final g = _gender;
    final maleDriver = g?['driver_gender'] == 'male';
    final iAmFemale = g?['my_gender'] == 'female';
    final iAmMale = g?['my_gender'] == 'male';
    final offered = (g?['seats_offered'] as num?)?.toInt() ??
        (_ride['seats_offered'] as num?)?.toInt();
    if (maleDriver && iAmFemale && offered != null && offered <= 1) {
      _showMessage('Safe Ride Rule: This Ride Has Only 1 Seat.', error: true);
      return;
    }
    if (maleDriver && iAmMale && g?['someone_waiting'] == true && seats <= 1) {
      _showMessage(
        'The Last Seat Is Reserved For A Female Passenger (Safe Ride Rule).',
        error: true,
      );
      return;
    }
    // She would be the only woman with a Male Driver.
    final firstWoman = maleDriver &&
        iAmFemale &&
        ((g?['female_passengers'] as num?)?.toInt() ?? 0) == 0;

    setState(() => _isBooking = true);
    try {
      final existing = await _supabase
          .from('bookings')
          .select('id, status')
          .eq('ride_id', rideId)
          .eq('passenger_id', user.id)
          .neq('status', 'cancelled')
          .limit(1);
      if (existing.isNotEmpty) {
        _showMessage(
          'You already booked this ride (${existing.first['status']}).',
          error: true,
        );
        return;
      }

      await _supabase.from('bookings').insert({
        'ride_id': rideId,
        'passenger_id': user.id,
        'status': 'pending',
      });

      if (!mounted) return;
      if (firstWoman) {
        await showSafeRideDialog(
          context,
          'Safe Ride Rule: This Driver Is Male. Your Booking Will Be Confirmed When '
          'Another Female Passenger Joins. If No One Joins Before Start Trip, Your '
          'Booking Is Cancelled For Free.',
        );
        if (!mounted) return;
      }
      _showMessage(
        'Request sent! You will be notified when the driver accepts.',
      );
      await Future<void>.delayed(const Duration(milliseconds: 700));
      if (mounted) Navigator.of(context).pop(true);
    } on PostgrestException catch (e) {
      debugPrint('Book ride failed: ${e.message}');
      _showMessage(
        e.hint == 'nexride_user'
            ? e.message
            : e.message.contains('Female passengers only')
            ? 'This ride is for Female passengers only.'
            : 'Could not send your booking. Please try again.',
        error: true,
      );
    } finally {
      if (mounted) setState(() => _isBooking = false);
    }
  }

  void _showMessage(String message, {bool error = false}) {
    if (!mounted) return;
    showAppSnack(context, message, success: !error);
  }

  // --------------------------------------------------------------- build

  /// Pink "Gender Safety Rule" box: a Female Passenger who would be the 1st
  /// Female Passenger on a Male Driver's ride (or is waiting for a 2nd).
  Widget? _genderWaitBox() {
    final g = _gender;
    if (g == null) return null;
    final female = g['my_gender'] == 'female';
    final maleDriver = g['driver_gender'] == 'male';
    final count = (g['female_passengers'] as num?)?.toInt() ?? 0;
    final waiting = g['my_wait'] == true;
    if (!female || !maleDriver || (!waiting && count != 0)) return null;
    final close = DateTime.tryParse(g['booking_closes_at']?.toString() ?? '')?.toLocal();
    final closeText = close == null
        ? 'the time the trip starts'
        : nxTimeLabel(TimeOfDay(hour: close.hour, minute: close.minute));
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Nx.pinkSoft,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFF9A8D4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.shield_outlined, color: Nx.pink, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  waiting ? 'Waiting for 2nd Female Passenger' : 'Gender Safety Rule · Male Driver',
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Nx.pink),
                ),
                const SizedBox(height: 4),
                Text(
                  '${waiting ? 'You are' : 'You would be'} the 1st Female Passenger. Your seat is confirmed when 1 more '
                  'Female Passenger books (by $closeText). If not, it cancels for free and we show you other rides.',
                  style: const TextStyle(fontSize: 12.5, color: Nx.ink, height: 1.35),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    final t = _departure;
    final fare = (_ride['fare'] as num?)?.toDouble();
    final seats = (_ride['available_seats'] as num?)?.toInt() ?? 0;
    final offered = (_ride['seats_offered'] as num?)?.toInt(); // Item 56
    final distance = (_ride['distance_km'] as num?)?.toDouble();
    final wait = (_ride['wait_minutes'] as num?)?.toInt() ?? 0;
    final notes = _ride['notes']?.toString().trim() ?? '';
    final closesAt = t?.subtract(
      const Duration(minutes: SmartMatchingService.bookingCutoffMinutes),
    );

    return Scaffold(
      backgroundColor: Nx.page,
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          Container(
            color: Nx.purple,
            padding: EdgeInsets.fromLTRB(12, top + 8, 20, 44),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    IconButton(
                      tooltip: 'Back',
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(
                        Icons.arrow_back_rounded,
                        color: Colors.white,
                      ),
                    ),
                    const Text(
                      'Ride Details',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
                const Padding(
                  padding: EdgeInsets.only(left: 12),
                  child: Text(
                    'Check the details before you request a seat.',
                    style: TextStyle(fontSize: 13, color: Nx.onPurpleMuted),
                  ),
                ),
              ],
            ),
          ),
          Transform.translate(
            offset: const Offset(0, -24),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Route + time
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: Nx.cardBox(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            _ride['women_only'] == true
                                ? const WomenOnlyChip('Women Only')
                                : const NxPill(
                                    'UPSI Ride',
                                    color: Nx.purple,
                                    background: Nx.purpleSoft,
                                  ),
                            const Spacer(),
                            if (t != null)
                              Text(
                                nxFriendlyDateTime(t),
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: Nx.subtle,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        _Route(
                          pickup: _ride['pickup_location']?.toString() ?? '-',
                          destination: _ride['destination']?.toString() ?? '-',
                        ),
                        if (wait > 0) ...[
                          const SizedBox(height: 12),
                          Text(
                            'Driver waits up to $wait min at pickup',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: Nx.subtle,
                            ),
                          ),
                        ],
                        if (closesAt != null) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: _closed ? Nx.redSoft : Nx.amberSoft,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  _closed
                                      ? Icons.lock_outline_rounded
                                      : Icons.schedule_rounded,
                                  size: 16,
                                  color: _closed ? Nx.red : Nx.amber,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    TimeRules.isStrict
                                        ? (_closed
                                              ? 'Booking closed · it closes 10 min before departure'
                                              : 'Booking closes ${_hhmm(closesAt)} · 10 min before departure')
                                        : (_closed
                                              ? 'Booking closed · the trip has started'
                                              : 'Booking Open until the Driver Starts the Trip'),
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: _closed
                                          ? Nx.red
                                          : const Color(0xFF713F12),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_ride['women_only'] == true) ...[
                    const WomenOnlyNote(
                      title: 'Women-only Ride',
                      text: 'Only female students can see and book this ride.',
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (_genderWaitBox() case final box?) ...[
                    box,
                    const SizedBox(height: 12),
                  ],
                  // Seats + fare
                  Row(
                    children: [
                      Expanded(
                        child: _StatTile(
                          icon: NxIcons.seat,
                          color: Nx.green,
                          background: Nx.greenSoft,
                          value: offered != null
                              ? '${(offered - seats).clamp(0, offered)}/$offered'
                              : '$seats',
                          label: offered != null ? 'Seats Booked' : 'Seats Left',
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _StatTile(
                          icon: NxIcons.cash,
                          color: Nx.teal,
                          background: Nx.tealSoft,
                          value: fare != null
                              ? 'RM ${fare.toStringAsFixed(2)}'
                              : '--',
                          valueColor: Nx.teal,
                          // rides.fare = the share if I join (Fare v2).
                          label: _pax != null
                              ? 'Your Fare · ${_pax! + 1} Passenger${_pax! + 1 == 1 ? '' : 's'}'
                              : distance != null
                              ? 'Your Fare · ${distance.toStringAsFixed(1)} KM'
                              : 'Your Fare',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: Nx.cardBox(),
                    child: const Row(
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: Nx.tealSoft,
                            borderRadius: BorderRadius.all(Radius.circular(12)),
                          ),
                          child: SizedBox(
                            width: 36,
                            height: 36,
                            child: Center(child: Nx3d(NxIcons.cash, size: 28)),
                          ),
                        ),
                        SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Driver Accepts',
                                style: TextStyle(fontSize: 12, color: Nx.muted),
                              ),
                              Text(
                                'DuitNow QR · Cash',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: Nx.ink,
                                ),
                              ),
                              Text(
                                'Pay during the trip (Start → End)',
                                style: TextStyle(fontSize: 12, color: Nx.muted),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(
                          width: 110,
                          child: Text(
                            'During the ride or up to 24 h after',
                            textAlign: TextAlign.right,
                            style: TextStyle(fontSize: 11.5, color: Nx.muted),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  Padding(
                    padding: const EdgeInsets.only(left: 2, bottom: 10),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Driver',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: Nx.ink,
                            ),
                          ),
                        ),
                        GestureDetector(
                          onTap: () => openDriverProfile(
                            context,
                            _ride['driver_id']?.toString(),
                          ),
                          child: const Text(
                            'View Profile',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: Nx.purple,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  _DriverCard(ride: _ride, topTags: _topTags),
                  if (notes.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    const Padding(
                      padding: EdgeInsets.only(left: 2, bottom: 10),
                      child: Text(
                        'Driver Notes',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: Nx.ink,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: Nx.cardBox(),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Nx3d(NxIcons.doc, size: 24),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              notes,
                              style: const TextStyle(
                                fontSize: 13.5,
                                color: Color(0xFF3F3F46),
                                height: 1.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: Color(0xFFECECEE))),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton(
                    onPressed:
                        (_isBooking || _closed || _myBookingStatus != null)
                        ? null
                        : _requestBooking,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Nx.purple,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: const Color(0xFFD4D4D8),
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    child: _isBooking
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            _myBookingStatus != null
                                ? 'Already Requested'
                                : _closed
                                ? 'Booking Closed'
                                : 'Request Booking',
                          ),
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Your Request stays Pending until the Driver Accepts.',
                  style: TextStyle(fontSize: 12, color: Nx.muted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ pieces

class _Route extends StatelessWidget {
  const _Route({required this.pickup, required this.destination});

  final String pickup;
  final String destination;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          children: [
            const SizedBox(height: 5),
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: Nx.purple, width: 2.5),
              ),
            ),
            Container(width: 2, height: 30, color: Nx.border),
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: Nx.purple,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ],
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                pickup,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: Nx.ink,
                ),
              ),
              const Text(
                'Pickup Location',
                style: TextStyle(fontSize: 12.5, color: Nx.muted),
              ),
              const SizedBox(height: 10),
              Text(
                destination,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: Nx.ink,
                ),
              ),
              const Text(
                'Destination',
                style: TextStyle(fontSize: 12.5, color: Nx.muted),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.icon,
    required this.color,
    required this.background,
    required this.value,
    required this.label,
    this.valueColor = Nx.ink,
  });

  final String icon;
  final Color color;
  final Color background;
  final String value;
  final String label;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: Nx.cardBox(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(12),
            ),
            alignment: Alignment.center,
            child: Nx3d(icon, size: 30),
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: valueColor,
            ),
          ),
          Text(label, style: const TextStyle(fontSize: 12.5, color: Nx.muted)),
        ],
      ),
    );
  }
}

class _DriverCard extends StatelessWidget {
  const _DriverCard({required this.ride, required this.topTags});

  final Map<String, dynamic> ride;
  final List<String> topTags;

  @override
  Widget build(BuildContext context) {
    final name = ride['driver_name']?.toString() ?? 'Driver';
    final initials = name
        .split(' ')
        .where((p) => p.isNotEmpty)
        .take(2)
        .map((p) => p[0].toUpperCase())
        .join();
    final female = ride['driver_gender'] == 'female';
    final count = (ride['driver_rating_count'] as num?)?.toInt() ?? 0;
    final avg = (ride['driver_avg'] as num?)?.toDouble();
    final vehicle = ride['vehicle'] is Map ? ride['vehicle'] as Map : null;
    final car = [
      vehicle?['vehicle_model'],
      vehicle?['color'],
    ].whereType<Object>().map((e) => e.toString()).join(' · ');
    final plate = vehicle?['registration_number']?.toString();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: Nx.cardBox(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () =>
                openDriverProfile(context, ride['driver_id']?.toString()),
            child: Row(
              children: [
                EcoMedalAvatar(
                  driverId: ride['driver_id']?.toString(),
                  medalWidth: 24,
                  medalHeight: 29,
                  child: CircleAvatar(
                    radius: 26,
                    backgroundColor: female ? Nx.pinkSoft : Nx.purpleSoft,
                    child: Text(
                      initials.isEmpty ? 'D' : initials,
                      style: TextStyle(
                        color: female ? Nx.pink : Nx.purple,
                        fontWeight: FontWeight.w700,
                        fontSize: 18,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: Nx.ink,
                              ),
                            ),
                          ),
                          EcoVerifiedBadge(
                            driverId: ride['driver_id']?.toString(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      if (count >= 3 && avg != null)
                        Row(
                          children: [
                            const Icon(
                              Icons.star_rounded,
                              size: 16,
                              color: Color(0xFFF59E0B),
                            ),
                            const SizedBox(width: 3),
                            Text(
                              avg.toStringAsFixed(1),
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: Nx.ink,
                              ),
                            ),
                            Text(
                              '  ·  $count ratings',
                              style: const TextStyle(
                                fontSize: 13,
                                color: Nx.muted,
                              ),
                            ),
                          ],
                        )
                      else
                        const Text(
                          'New driver · fewer than 3 ratings',
                          style: TextStyle(fontSize: 12.5, color: Nx.blue),
                        ),
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (ride['driver_verified'] != false)
                            const _Badge(
                              icon: Icons.verified_user_outlined,
                              text: 'Verified Driver',
                              color: Nx.green,
                              background: Nx.greenSoft,
                            ),
                          if (female)
                            const _Badge(
                              icon: Icons.person_outline_rounded,
                              text: 'Female Driver',
                              color: Nx.pink,
                              background: Nx.pinkSoft,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (topTags.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: topTags
                  .map(
                    (t) => Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Nx.purpleSoft,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        t,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Nx.purpleDark,
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ],
          if (car.isNotEmpty || plate != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Nx.page,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Nx3d(NxIcons.car, size: 28),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      car,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: Nx.ink,
                      ),
                    ),
                  ),
                  if (plate != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Nx.ink, width: 1.5),
                      ),
                      child: Text(
                        plate,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.8,
                          color: Nx.ink,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({
    required this.icon,
    required this.text,
    required this.color,
    required this.background,
  });

  final IconData icon;
  final String text;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            text,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
