import 'dart:async';
import '../../../core/services/time_rules.dart';
import 'join_request_screen.dart';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'pickup_requests_screen.dart';

import '../../../core/widgets/women_only_icon.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../../navigation/ride_actions.dart';
import '../../navigation/widgets/activity_widgets.dart';
import '../../payments/screens/confirm_payments_screen.dart';
import '../../trip/screens/driver_live_trip_screen.dart';
import '../../trip/screens/trip_completed_screen.dart';
import '../../trip/trip_service.dart';
import '../../ratings/services/rating_service.dart';
import '../../safety/emergency_contact.dart';
import '../../tracking/services/tracking_service.dart';
import '../services/ride_service.dart';
import 'booking_requests_screen.dart';
import 'edit_ride_screen.dart';

/// Activity → As driver. Rides you offered, grouped as Now / Upcoming / Past.
class MyRidesScreen extends StatefulWidget {
  const MyRidesScreen({super.key});

  @override
  State<MyRidesScreen> createState() => _MyRidesScreenState();
}

class _MyRidesScreenState extends State<MyRidesScreen> {
  final SupabaseClient _supabase = Supabase.instance.client;

  bool _isLoading = true;
  String? _error;
  bool _isVerified = false;
  List<Map<String, dynamic>> _rides = [];

  /// ride_id -> counts {accepted, pending, paidMarked, paidConfirmed}
  final Map<String, Map<String, int>> _counts = {};
  final Set<String> _processing = {};

  RealtimeChannel? _channel;
  Timer? _poll;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _loadMyRides();
    ratingsChanged.addListener(_reloadSoon); // "Rated ★ 5" straight away
    // Update by itself when a rider books, pays or cancels.
    _channel = _supabase
        .channel('my-rides-bookings')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'bookings',
          callback: (_) => _reloadSoon(),
        )
        .subscribe();
    // Backup in case live updates are off.
    _poll = Timer.periodic(const Duration(seconds: 30), (_) => _reloadSoon());
  }

  void _reloadSoon() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), () {
      if (mounted) _loadMyRides();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _poll?.cancel();
    ratingsChanged.removeListener(_reloadSoon);
    final c = _channel;
    if (c != null) _supabase.removeChannel(c);
    super.dispose();
  }

  /// Pending Join Requests from Passengers along my routes (Item 54).
  List<Map<String, dynamic>> _joinRequests = const [];

  Future<void> _loadJoinRequests() async {
    try {
      final rows = await _supabase.rpc('driver_join_requests');
      if (mounted) {
        setState(
          () => _joinRequests = List<Map<String, dynamic>>.from(rows as List),
        );
      }
    } catch (e) {
      debugPrint('driver_join_requests: $e');
    }
  }

  Widget _joinRequestCard(Map<String, dynamic> q) => Container(
    margin: const EdgeInsets.only(bottom: 10),
    decoration: BoxDecoration(
      color: const Color(0xFFFEF6E0),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xFFFDE7B0)),
    ),
    child: ListTile(
      leading: const Icon(
        Icons.person_add_alt_1_rounded,
        color: Color(0xFFA16207),
      ),
      title: Text(
        'Join Request · ${q['passenger_name'] ?? 'Passenger'}',
        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
      ),
      subtitle: Text(
        '${q['pickup_name'] ?? ''} → ${q['dropoff_name'] ?? ''} · Reply within 10 min',
      ),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () async {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => JoinRequestScreen(requestId: q['id'].toString()),
          ),
        );
        if (mounted) _loadMyRides();
      },
    ),
  );

  Future<void> _loadMyRides() async {
    if (!mounted) return;
    setState(() {
      _isLoading = _rides.isEmpty;
      _error = null;
    });

    try {
      final userId = _supabase.auth.currentUser?.id;
      final rides = await RideService().getMyRides();
      _loadJoinRequests();

      var verified = false;
      if (userId != null) {
        final profile = await _supabase
            .from('profiles')
            .select('is_verified_driver')
            .eq('id', userId)
            .maybeSingle();
        verified = profile?['is_verified_driver'] == true;
      }

      final counts = <String, Map<String, int>>{};
      final ids = rides
          .map((r) => r['id']?.toString())
          .whereType<String>()
          .toList();
      if (ids.isNotEmpty) {
        try {
          final rows = await _supabase
              .from('bookings')
              .select('ride_id, status, payment_status')
              .inFilter('ride_id', ids);
          for (final row in rows) {
            final c = counts.putIfAbsent(
              row['ride_id'].toString(),
              () => {
                'accepted': 0,
                'pending': 0,
                'paidMarked': 0,
                'paidConfirmed': 0,
                'riders': 0,
              },
            );
            final status = row['status']?.toString();
            if (status == 'accepted' || status == 'completed') {
              c['riders'] = (c['riders'] ?? 0) + 1;
            }
            final pay = row['payment_status']?.toString();
            if (status == 'pending') c['pending'] = c['pending']! + 1;
            if (status == 'accepted') {
              c['accepted'] = c['accepted']! + 1;
              if (pay == 'rider_marked_paid') {
                c['paidMarked'] = c['paidMarked']! + 1;
              }
              if (pay == 'confirmed') {
                c['paidConfirmed'] = c['paidConfirmed']! + 1;
              }
            }
          }
        } on PostgrestException {
          // Counts are optional.
        }
      }

      var mine = _myRatings;
      try {
        mine = await RatingService().myRatingsFor(ids);
      } catch (e) {
        debugPrint('My ratings: $e');
      }

      if (!mounted) return;
      setState(() {
        _rides = rides;
        _myRatings = mine;
        _isVerified = verified;
        _counts
          ..clear()
          ..addAll(counts);
        _isLoading = false;
      });
      _syncLocationSharing(rides);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = 'Failed to load your rides. Please try again.';
      });
    }
  }

  // ------------------------------------------------------------ helpers

  String _status(Map<String, dynamic> r) =>
      (r['status']?.toString() ?? '').toLowerCase();

  DateTime? _departure(Map<String, dynamic> r) =>
      DateTime.tryParse(r['departure_time']?.toString() ?? '')?.toLocal();

  bool _isNow(Map<String, dynamic> r) =>
      r['started_at'] != null &&
      r['completed_at'] == null &&
      _status(r) != 'cancelled';

  /// 'expired' (no one booked, 30 min after departure) or 'auto_cancelled'
  /// (passengers booked but the ride never started, 1 h after departure).
  /// Shown before the server job has updated the ride.
  String? _autoEnd(Map<String, dynamic> r) {
    final s = _status(r);
    if (s == 'expired') return 'expired';
    if (s == 'cancelled') {
      return r['cancel_reason'] == 'auto_not_started' ? 'auto_cancelled' : null;
    }
    if ((s != 'available' && s != 'full') || r['started_at'] != null) {
      return null;
    }
    final t = _departure(r);
    if (t == null) return null;
    final late = DateTime.now().difference(t);
    final accepted = _c(r)['accepted']!;
    if (accepted == 0 && late > const Duration(minutes: 30)) return 'expired';
    if (accepted > 0 && late > const Duration(hours: 1)) {
      return 'auto_cancelled';
    }
    return null;
  }

  bool _isUpcoming(Map<String, dynamic> r) {
    if (_isNow(r)) return false;
    if (_autoEnd(r) != null) return false;
    final s = _status(r);
    if (s != 'available' && s != 'full') return false;
    final t = _departure(r);
    return t == null ||
        t.isAfter(DateTime.now().subtract(const Duration(hours: 3)));
  }

  /// Stars I gave: ride id → passenger id → stars.
  Map<String, Map<String, int>> _myRatings = {};

  /// Average stars I gave, once every passenger of the ride is rated.
  double? _ratedStars(Map<String, dynamic> ride) {
    final id = ride['id']?.toString();
    final given = _myRatings[id];
    if (id == null || given == null || given.isEmpty) return null;
    final riders = _counts[id]?['riders'] ?? 0;
    if (given.length < riders) return null;
    final sum = given.values.fold<int>(0, (a, b) => a + b);
    return ((sum / given.length) * 10).round() / 10;
  }

  Map<String, int> _c(Map<String, dynamic> r) =>
      _counts[r['id']?.toString()] ??
      const {'accepted': 0, 'pending': 0, 'paidMarked': 0, 'paidConfirmed': 0};

  // ------------------------------------------------------------ actions

  Future<void> _runRpc(String rideId, String fn, String doneMessage) async {
    setState(() => _processing.add(rideId));
    try {
      await _supabase.rpc(fn, params: {'p_ride_id': rideId});
      await _loadMyRides();
      if (mounted) nxSuccess(context, doneMessage);
    } catch (e) {
      _showMessage(
        tripErrorText(e, fallback: 'Something went wrong. Please try again.'),
        error: true,
      );
    } finally {
      if (mounted) setState(() => _processing.remove(rideId));
    }
  }

  /// Start Trip: trip_status → on_the_way, then the driver Live trip screen
  /// (which shares the location every 5 s / 20 m).
  Future<void> _startRide(Map<String, dynamic> ride) async {
    final id = ride['id']?.toString();
    if (id == null || _processing.contains(id)) return;
    setState(() => _processing.add(id));
    try {
      await TripService().setStatus(id, TripStage.onTheWay);
      if (!mounted) return;
      nxSuccess(context, 'Trip started. Your passengers have been told.');
      await _openLiveTrip(ride);
    } catch (e) {
      _showMessage(
        tripErrorText(
          e,
          fallback: 'Could not start the trip. Please try again.',
        ),
        error: true,
      );
    } finally {
      if (mounted) setState(() => _processing.remove(id));
    }
  }

  Future<void> _openLiveTrip(Map<String, dynamic> ride) async {
    final id = ride['id']?.toString();
    if (id == null) return;
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => DriverLiveTripScreen(rideId: id)));
    if (mounted) await _loadMyRides();
  }

  Future<void> _shareLocation(String id) async {
    final ok = await DriverLocationSharer.instance.start(id);
    if (!ok) {
      _showMessage(
        'Turn on location so your passengers can see where you are.',
        error: true,
      );
    }
  }

  /// Keep sharing for a ride in progress (e.g. after the app was closed), stop when none.
  void _syncLocationSharing(List<Map<String, dynamic>> rides) {
    final sharer = DriverLocationSharer.instance;
    final live = rides
        .where(_isNow)
        .map((r) => r['id']?.toString())
        .whereType<String>()
        .toList();
    if (live.isEmpty) {
      if (sharer.isSharing) sharer.stop();
    } else if (!live.contains(sharer.sharingRide.value)) {
      sharer.start(live.first);
    }
  }

  Future<void> _completeRide(Map<String, dynamic> ride) async {
    final id = ride['id']?.toString();
    if (id == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Mark ride completed?'),
        content: const Text(
          'Do this after you have dropped off all passengers. Location sharing will stop and passengers can rate the ride.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Not Yet'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Completed'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _runRpc(id, 'complete_ride', 'Ride completed. Thanks for driving!');
  }

  Future<void> _cancelRide(Map<String, dynamic> ride) async {
    final id = ride['id']?.toString();
    if (id == null || _processing.contains(id)) return;

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Cancel ride?'),
        content: const Text(
          'Pending and accepted bookings for this ride will also be cancelled.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep Ride'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: Nx.red),
            child: const Text('Cancel Ride'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    // Within 30 min of departure with passengers = late cancel: reason needed.
    final dep = _departure(ride);
    final hasPax = (_c(ride)['accepted'] ?? 0) > 0;
    String? reason;
    if (hasPax && TimeRules.cancelTooLate(dep)) {
      reason = await _askCancelReason();
      if (reason == null || !mounted) return;
    }

    setState(() => _processing.add(id));
    try {
      await _supabase.rpc(
        'driver_cancel_ride',
        params: {'p_ride': id, 'p_reason': reason},
      );
      await _loadMyRides();
      if (mounted) {
        nxSuccess(context, 'Ride cancelled. Your passengers have been told.');
      }
    } on PostgrestException catch (e) {
      // Server says a reason is needed (late cancel): ask and try again.
      if (e.hint == 'nexride_user' &&
          e.message.contains('needs a reason') &&
          reason == null) {
        if (mounted) setState(() => _processing.remove(id));
        final r = await _askCancelReason();
        if (r == null || !mounted) return;
        setState(() => _processing.add(id));
        try {
          await _supabase.rpc(
            'driver_cancel_ride',
            params: {'p_ride': id, 'p_reason': r},
          );
          await _loadMyRides();
          if (mounted) {
            nxSuccess(
              context,
              'Ride cancelled. Your passengers have been told.',
            );
          }
        } catch (e2) {
          _showMessage(
            tripErrorText(
              e2,
              fallback: 'Could not cancel the ride. Please try again.',
            ),
            error: true,
          );
        }
      } else {
        _showMessage(
          tripErrorText(
            e,
            fallback: 'Could not cancel the ride. Please try again.',
          ),
          error: true,
        );
      }
    } catch (e) {
      _showMessage(
        tripErrorText(
          e,
          fallback: 'Could not cancel the ride. Please try again.',
        ),
        error: true,
      );
    } finally {
      if (mounted) setState(() => _processing.remove(id));
    }
  }

  /// Late driver cancel: the reason is sent to every passenger.
  Future<String?> _askCancelReason() async {
    final c = TextEditingController();
    String? error;
    final r = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setLocal) => AlertDialog(
          title: const Text('Late Cancel'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Your ride leaves in less than 30 minutes. Tell your passengers why you are cancelling. '
                '3 late cancels in 30 days lead to a warning.',
                style: TextStyle(fontSize: 13.5, height: 1.45),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: c,
                maxLength: 150,
                decoration: InputDecoration(
                  labelText: 'Reason',
                  hintText: 'e.g. My car broke down',
                  errorText: error,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Keep Ride'),
            ),
            TextButton(
              onPressed: () {
                if (c.text.trim().isEmpty) {
                  setLocal(() => error = 'Please write a reason.');
                  return;
                }
                Navigator.pop(dialogContext, c.text.trim());
              },
              style: TextButton.styleFrom(foregroundColor: Nx.red),
              child: const Text('Cancel Ride'),
            ),
          ],
        ),
      ),
    );
    c.dispose();
    return r;
  }

  Future<void> _editRide(Map<String, dynamic> ride) async {
    final updated = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => EditRideScreen(ride: ride)));
    if (updated == true && mounted) await _loadMyRides();
  }

  /// Rate passengers now lives on Trip completed.
  Future<void> _openRateRiders(Map<String, dynamic> ride) async {
    final id = ride['id']?.toString();
    if (id == null) return;
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => TripCompletedScreen(rideId: id)));
    if (mounted) await _loadMyRides();
  }

  Future<void> _openRequests() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const BookingRequestsScreen()));
    if (mounted) await _loadMyRides();
  }

  /// After the trip: Trip completed (payments + ratings). During the trip
  /// the payments list stays where it was.
  Future<void> _openPayments(Map<String, dynamic> ride) async {
    final id = ride['id']?.toString();
    final done = tripStageOf(ride) == TripStage.completed;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => done && id != null
            ? TripCompletedScreen(rideId: id)
            : ConfirmPaymentsScreen(ride: ride),
      ),
    );
    if (mounted) await _loadMyRides();
  }

  void _showMessage(String message, {bool error = false}) {
    if (!mounted) return;
    showAppSnack(context, message, success: !error);
  }

  // --------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Nx.page,
      body: RefreshIndicator(
        color: Nx.purple,
        onRefresh: _loadMyRides,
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

    if (_error != null) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          ActivityEmpty(
            icon: Icons.wifi_off_rounded,
            title: 'Could not load your rides',
            message: _error!,
            action: ActivityButton(
              label: 'Try Again',
              icon: Icons.refresh_rounded,
              primary: true,
              onPressed: _loadMyRides,
            ),
          ),
        ],
      );
    }

    final now = _rides.where(_isNow).toList();
    final upcoming = _rides.where(_isUpcoming).toList()
      ..sort(
        (a, b) => (_departure(a) ?? DateTime(2100)).compareTo(
          _departure(b) ?? DateTime(2100),
        ),
      );
    final past = _rides.where((r) => !_isNow(r) && !_isUpcoming(r)).toList()
      ..sort(
        (a, b) => (_departure(b) ?? DateTime(1970)).compareTo(
          _departure(a) ?? DateTime(1970),
        ),
      );

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        _DriverStatusCard(verified: _isVerified),
        const SizedBox(height: 10),
        for (final q in _joinRequests) _joinRequestCard(q),
        _OfferCard(
          onTap: () async {
            await openOfferRide(context);
            if (mounted) await _loadMyRides();
          },
        ),
        const SizedBox(height: 12),
        if (_rides.isEmpty)
          const ActivityEmpty(
            icon: Icons.directions_car_outlined,
            title: 'No rides offered yet',
            message: 'Rides you offer will appear here.',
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

  /// The ride you are driving now: Trip / Riders / Payment / Actions.
  Widget _buildNowCard(Map<String, dynamic> ride) {
    final id = ride['id']?.toString() ?? '';
    final busy = _processing.contains(id);
    final time = _departure(ride);
    final fare = ((ride['trip_fare'] ?? ride['fare']) as num?)?.toDouble();
    final c = _c(ride);
    final accepted = c['accepted']!;
    final free = (ride['available_seats'] as num?)?.toInt() ?? 0;
    // Seats offered for this ride (Item 56); older rides: booked + free.
    final total = (ride['seats_offered'] as num?)?.toInt() ?? accepted + free;
    final allPaid = c['paidConfirmed'] == accepted;

    return ActivityNowCard(
      status: 'On the Way',
      time: time == null ? '' : nxFriendlyDateTime(time),
      sections: [
        ActivityNowSection(
          label: 'Trip',
          trailing: ride['women_only'] == true
              ? const WomenOnlyChip('Women Passengers Only')
              : null,
          children: [
            ActivityRoute(
              pickup: ride['pickup_location']?.toString() ?? '-',
              destination: ride['destination']?.toString() ?? '-',
            ),
            if (total > 0) ...[
              const SizedBox(height: 12),
              _SeatBar(booked: accepted, total: total),
            ],
          ],
        ),
        ActivityNowSection(
          label: 'Passengers',
          children: [
            ActivityBanner(
              icon: Icons.near_me_outlined,
              svg: NxIcons.car,
              text:
                  'On the way with $accepted passenger${accepted == 1 ? '' : 's'}',
              color: Nx.green,
              background: Nx.greenSoft,
            ),
            if (c['pending']! > 0) ...[
              const SizedBox(height: 10),
              ActivityBanner(
                icon: Icons.person_add_alt_1_outlined,
                svg: NxIcons.personPlus,
                text:
                    '${c['pending']} new booking request${c['pending'] == 1 ? '' : 's'}',
                color: Nx.purple,
                background: Nx.purpleSoft,
                trailing: const Icon(
                  Icons.chevron_right,
                  size: 18,
                  color: Nx.purple,
                ),
                onTap: _openRequests,
              ),
            ],
          ],
        ),
        if (accepted > 0)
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
              ActivityBanner(
                icon: Icons.payments_outlined,
                svg: allPaid ? NxIcons.check : NxIcons.cash,
                text: allPaid
                    ? 'All paid · RM ${((ride['total_collect'] as num?)?.toDouble() ?? (fare ?? 0) * accepted).toStringAsFixed(2)} received'
                    : 'Payments · ${c['paidMarked']! + c['paidConfirmed']!} of $accepted marked paid',
                color: allPaid ? Nx.green : Nx.amber,
                background: allPaid ? Nx.greenSoft : Nx.amberSoft,
                trailing: Icon(
                  Icons.chevron_right,
                  size: 18,
                  color: allPaid ? Nx.green : Nx.amber,
                ),
                onTap: () => _openPayments(ride),
              ),
            ],
          ),
        ActivityNowSection(
          label: 'Actions',
          children: [
            ActivityButton(
              label: 'Open Live Trip',
              icon: Icons.play_arrow_rounded,
              primary: true,
              busy: busy,
              onPressed: () => _openLiveTrip(ride),
            ),
            ValueListenableBuilder<String?>(
              valueListenable: DriverLocationSharer.instance.sharingRide,
              builder: (context, sharing, _) {
                if (sharing == id) {
                  return const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.circle, size: 8, color: Nx.green),
                        SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            'Sharing your live location with passengers. Keep NexRide open.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12, color: Nx.green),
                          ),
                        ),
                      ],
                    ),
                  );
                }
                return TextButton.icon(
                  onPressed: () => _shareLocation(id),
                  icon: const Icon(Icons.location_on_outlined, size: 18),
                  label: const Text('Share My Live Location'),
                  style: TextButton.styleFrom(foregroundColor: Nx.purple),
                );
              },
            ),
            const SizedBox(height: 10),
            SosButton(rideId: ride['id']?.toString()),
          ],
        ),
      ],
    );
  }

  Widget _buildCard(Map<String, dynamic> ride) {
    final id = ride['id']?.toString() ?? '';
    final busy = _processing.contains(id);
    final status = _status(ride);
    final isNow = _isNow(ride);
    final isUpcoming = _isUpcoming(ride);
    final time = _departure(ride);
    final fare = ((ride['trip_fare'] ?? ride['fare']) as num?)?.toDouble();
    final c = _c(ride);

    final accepted = c['accepted']!;
    final free = (ride['available_seats'] as num?)?.toInt() ?? 0;
    // Seats offered for this ride (Item 56); older rides: booked + free.
    final total = (ride['seats_offered'] as num?)?.toInt() ?? accepted + free;

    final autoEnd = _autoEnd(ride);
    NxPill pill;
    String? reason;
    if (isNow) {
      pill = const NxPill(
        'On the Way',
        color: Nx.blue,
        background: Nx.blueSoft,
      );
    } else if (autoEnd == 'expired') {
      pill = const NxPill(
        'Expired',
        color: Nx.subtle,
        background: Color(0xFFF4F4F5),
      );
      reason = 'No one booked this ride';
    } else if (autoEnd == 'auto_cancelled') {
      pill = const NxPill('Cancelled', color: Nx.red, background: Nx.redSoft);
      reason = "Ride didn't start";
    } else if (isUpcoming && status == 'full') {
      pill = const NxPill('Full', color: Nx.purple, background: Nx.purpleSoft);
    } else if (isUpcoming) {
      pill = const NxPill('Active', color: Nx.green, background: Nx.greenSoft);
    } else if (status == 'completed') {
      pill = const NxPill(
        'Completed',
        color: Nx.green,
        background: Nx.greenSoft,
      );
    } else if (status == 'cancelled') {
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

    final notCompletedPast =
        !isNow &&
        !isUpcoming &&
        autoEnd == null &&
        (status == 'available' || status == 'full') &&
        accepted > 0;

    return ActivityCard(
      faded: !isNow && !isUpcoming,
      children: [
        Row(
          children: [
            pill,
            if (ride['women_only'] == true) ...[
              const SizedBox(width: 6),
              const WomenOnlyChip('Women Passengers Only'),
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
          pickup: ride['pickup_location']?.toString() ?? '-',
          destination: ride['destination']?.toString() ?? '-',
          fare: fare,
          fareLabel: 'Trip Fare',
        ),
        if (total > 0) ...[
          const SizedBox(height: 12),
          _SeatBar(booked: accepted, total: total),
        ],
        if ((isUpcoming || isNow) && c['pending']! > 0) ...[
          const SizedBox(height: 10),
          ActivityBanner(
            icon: Icons.person_add_alt_1_outlined,
            svg: NxIcons.personPlus,
            text:
                '${c['pending']} new booking request${c['pending'] == 1 ? '' : 's'}',
            color: Nx.purple,
            background: Nx.purpleSoft,
            trailing: const Icon(
              Icons.chevron_right,
              size: 18,
              color: Nx.purple,
            ),
            onTap: _openRequests,
          ),
        ],
        // Item 52 · Part 4: offer the free seats to Pick Up Requests
        // (also shows this ride's offer waiting list).
        if (isUpcoming && total > 0 && accepted < total) ...[
          const SizedBox(height: 10),
          ActivityBanner(
            icon: Icons.groups_2_outlined,
            svg: NxIcons.personPlus,
            text:
                'Fill ${total - accepted} Free Seat${total - accepted == 1 ? '' : 's'} from Pick Up Requests',
            color: Nx.teal,
            background: Nx.tealSoft,
            trailing: const Icon(Icons.chevron_right, size: 18, color: Nx.teal),
            onTap: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      PickUpRequestsScreen(rideId: ride['id']?.toString()),
                ),
              );
              if (mounted) await _loadMyRides();
            },
          ),
        ],
        if (isNow) ...[
          const SizedBox(height: 10),
          ActivityBanner(
            icon: Icons.near_me_outlined,
            svg: NxIcons.car,
            text:
                'On the way with $accepted passenger${accepted == 1 ? '' : 's'}',
            color: Nx.green,
            background: Nx.greenSoft,
          ),
        ],
        if ((isNow || status == 'completed') && accepted > 0) ...[
          const SizedBox(height: 10),
          ActivityBanner(
            icon: Icons.payments_outlined,
            svg: c['paidConfirmed'] == accepted ? NxIcons.check : NxIcons.cash,
            text: c['paidConfirmed'] == accepted
                ? 'All paid · RM ${((ride['total_collect'] as num?)?.toDouble() ?? (fare ?? 0) * accepted).toStringAsFixed(2)} received'
                : 'Payments · ${c['paidMarked']! + c['paidConfirmed']!} of $accepted marked paid',
            color: c['paidConfirmed'] == accepted ? Nx.green : Nx.amber,
            background: c['paidConfirmed'] == accepted
                ? Nx.greenSoft
                : Nx.amberSoft,
            trailing: Icon(
              Icons.chevron_right,
              size: 18,
              color: c['paidConfirmed'] == accepted ? Nx.green : Nx.amber,
            ),
            onTap: () => _openPayments(ride),
          ),
        ],
        if (status == 'completed' &&
            accepted > 0 &&
            ride['commission_status']?.toString() == 'pending') ...[
          const SizedBox(height: 8),
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => _openPayments(ride),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  const Icon(Icons.account_balance_wallet_outlined, size: 15, color: Nx.amber),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Commission Pending · RM ${((ride['commission_amount'] as num?)?.toDouble() ?? ((ride['commission'] as num?)?.toDouble() ?? 0)).toStringAsFixed(2)}',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Nx.amber),
                    ),
                  ),
                  const Icon(Icons.chevron_right, size: 16, color: Nx.amber),
                ],
              ),
            ),
          ),
        ],
        if (_ratedStars(ride) case final avg?) ...[
          const SizedBox(height: 10),
          RatedLine(stars: avg),
        ] else if (status == 'completed' &&
            accepted > 0 &&
            RatingService.withinRatingWindow(ride)) ...[
          const SizedBox(height: 10),
          ActivityButton(
            label: 'Rate Passengers',
            icon: Icons.star_outline_rounded,
            onPressed: () => _openRateRiders(ride),
          ),
        ],
        if (isUpcoming) ...[
          const SizedBox(height: 12),
          ActivityButton(
            label: 'Start Trip',
            icon: Icons.play_arrow_rounded,
            primary: true,
            busy: busy,
            onPressed: accepted > 0 ? () => _startRide(ride) : null,
          ),
          if (accepted == 0)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                'Available once you accept a passenger.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: Nx.muted),
              ),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              if (status == 'available' || status == 'full') ...[
                Expanded(
                  child: ActivityButton(
                    label: 'Edit',
                    icon: Icons.edit_outlined,
                    onPressed: busy ? null : () => _editRide(ride),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: ActivityButton(
                  label: 'Cancel Ride',
                  icon: Icons.close_rounded,
                  danger: true,
                  onPressed: busy ? null : () => _cancelRide(ride),
                ),
              ),
            ],
          ),
        ],
        if (isNow) ...[
          const SizedBox(height: 12),
          SosButton(rideId: ride['id']?.toString()),
        ],
        if (isNow || notCompletedPast) ...[
          const SizedBox(height: 12),
          ActivityButton(
            label: isNow ? 'Open Live Trip' : 'Mark Ride Completed',
            icon: isNow ? Icons.play_arrow_rounded : Icons.check_rounded,
            primary: true,
            busy: busy,
            onPressed: () => isNow ? _openLiveTrip(ride) : _completeRide(ride),
          ),
          if (isNow)
            ValueListenableBuilder<String?>(
              valueListenable: DriverLocationSharer.instance.sharingRide,
              builder: (context, sharing, _) {
                final id = ride['id']?.toString() ?? '';
                if (sharing == id) {
                  return const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.circle, size: 8, color: Nx.green),
                        SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            'Sharing your live location with passengers. Keep NexRide open.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12, color: Nx.green),
                          ),
                        ),
                      ],
                    ),
                  );
                }
                return TextButton.icon(
                  onPressed: () => _shareLocation(id),
                  icon: const Icon(Icons.location_on_outlined, size: 18),
                  label: const Text('Share My Live Location'),
                  style: TextButton.styleFrom(foregroundColor: Nx.purple),
                );
              },
            ),
        ],
      ],
    );
  }
}

// ------------------------------------------------------------------ pieces

class _SeatBar extends StatelessWidget {
  const _SeatBar({required this.booked, required this.total});

  final int booked;
  final int total;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: List.generate(total, (i) {
            return Expanded(
              child: Container(
                height: 6,
                margin: EdgeInsets.only(right: i == total - 1 ? 0 : 4),
                decoration: BoxDecoration(
                  color: i < booked ? Nx.purple : Nx.border,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            );
          }),
        ),
        const SizedBox(height: 6),
        Text(
          '$booked/$total Seats Booked',
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: Nx.subtle,
          ),
        ),
      ],
    );
  }
}

class _DriverStatusCard extends StatelessWidget {
  const _DriverStatusCard({required this.verified});

  final bool verified;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: Nx.cardBox(),
      child: Row(
        children: [
          NxIconTile(
            verified ? NxIcons.shield : NxIcons.lock,
            background: verified ? Nx.greenSoft : Nx.amberSoft,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  verified ? 'Verified Driver' : 'Not a verified driver yet',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Nx.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  verified
                      ? 'You can offer rides to UPSI students'
                      : 'Verify your licence in Profile to offer rides',
                  style: const TextStyle(fontSize: 12, color: Nx.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _OfferCard extends StatelessWidget {
  const _OfferCard({required this.onTap});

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
              NxIconTile(
                NxIcons.offer,
                background: Nx.tealSoft,
                size: 46,
                iconSize: 36,
                radius: 14,
              ),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Offer a New Ride',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Nx.ink,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Share Your Empty Seats · NexRide Sets the Fare',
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
