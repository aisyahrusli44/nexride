import '../../../core/utils/fare.dart';
import '../../../core/services/booking_watch.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../../chat/services/chat_service.dart';
import '../../navigation/ride_actions.dart';
import '../../payments/screens/driver_wallet_screen.dart';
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

  FareRules _rules = const FareRules();

  double? _balance; // Driver Wallet balance (for "Wallet After")
  bool _paying = false;

  static const _plum = Color(0xFF6B2D6F);

  /// Share for one passenger: their locked fare, else the ride's share.
  double _shareOf(Map<String, dynamic> p) => bookingShare(p, _ride);
  double get _fare => _people.isEmpty ? bookingShare(null, _ride) : _shareOf(_people.first);

  /// "RM 3.00 each", or "RM 2.00 – RM 3.00" when a Passenger rode part of the route.
  String _eachLabel() {
    final shares = [
      for (final p in _people)
        if (p['booking_status']?.toString() != 'no_show') _shareOf(p),
    ];
    if (shares.isEmpty) return '${rm(_fare)} each';
    shares.sort();
    return shares.first == shares.last
        ? '${rm(shares.first)} each'
        : '${rm(shares.first)} – ${rm(shares.last)}';
  }

  @override
  void initState() {
    super.initState();
    _load();
    _loadGps();
  }

  late final _watch = BookingWatch(() async {
    try {
      final people = await _trip.passengers(widget.rideId);
      if (mounted) setState(() => _people = people);
    } catch (_) {}
  });

  @override
  void dispose() {
    _watch.stop();
    super.dispose();
  }

  /// GPS Verified box (hidden unless app_settings.trip_checks_enabled).
  Map<String, dynamic>? _gps;

  Future<void> _loadGps() async {
    try {
      final r = await Supabase.instance.client.rpc('ride_gps_check', params: {'p_ride': widget.rideId});
      if (r is Map && r['enabled'] == true && mounted) {
        setState(() => _gps = Map<String, dynamic>.from(r));
      }
    } catch (e) {
      debugPrint('ride_gps_check: $e');
    }
  }

  Widget _gpsBox() {
    final g = _gps!;
    final ok = g['ok'] == true;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: ok ? Nx.greenSoft : Nx.redSoft,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(ok ? Icons.gps_fixed_rounded : Icons.gps_off_rounded, color: ok ? Nx.green : Nx.red, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              ok
                  ? 'GPS Verified · ${g['gps_km']} of ${g['route_km']} KM driven (${g['pct']}%). Trip counts for Eco Points.'
                  : 'GPS Not Verified · ${g['gps_km']} of ${g['route_km']} KM driven (${g['pct']}%). This trip gives 0 Eco Points.',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: ok ? Nx.green : Nx.red),
            ),
          ),
        ],
      ),
    );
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
      _rules = await FareRules.load();
      _people = await _trip.passengers(widget.rideId);
      _watch.watch('ride_id', widget.rideId);
      try {
        _rated = await _ratings.alreadyRated(widget.rideId);
      } catch (_) {}
      _eco = await EcoService().myStats();
      await _loadBalance();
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

  Future<void> _loadBalance() async {
    try {
      final w = await Supabase.instance.client.rpc('my_wallet');
      if (w is Map) _balance = (w['balance'] as num?)?.toDouble();
    } catch (e) {
      debugPrint('Wallet balance: $e');
    }
  }

  // ---------------------------------------------------------- commission

  List<Map<String, dynamic>> get _riding =>
      _people.where((p) => p['booking_status']?.toString() != 'no_show').toList();
  int get _confirmedCount =>
      _riding.where((p) => p['payment_status']?.toString() == 'confirmed').length;
  bool get _allConfirmed => _riding.isNotEmpty && _confirmedCount == _riding.length;
  String get _commissionStatus => _ride['commission_status']?.toString() ?? 'pending';
  bool get _commissionPending => _commissionStatus == 'pending';
  double get _tripTotal => _riding.fold<double>(0, (a, p) => a + _shareOf(p));

  /// Commission of the full Trip Total (the server's amount once it is saved).
  double get _commissionAmount =>
      (_ride['commission_amount'] as num?)?.toDouble() ??
      (_tripTotal * _rules.commissionRate).round() / 100;

  DateTime? get _autoAt {
    final end = DateTime.tryParse(
      (_ride['ended_at'] ?? _ride['completed_at'])?.toString() ?? '',
    )?.toLocal();
    return end?.add(const Duration(hours: 24));
  }

  static String _whenText(DateTime t) {
    final now = DateTime.now();
    final days = DateTime(t.year, t.month, t.day).difference(DateTime(now.year, now.month, now.day)).inDays;
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final time = '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
    if (days == 0) return '$time today';
    if (days == 1) return '$time tomorrow';
    return '$time, ${t.day}/${t.month}/${t.year}';
  }

  Future<void> _payCommission() async {
    if (_paying) return;
    setState(() => _paying = true);
    try {
      final r = await Supabase.instance.client.rpc(
        'pay_ride_commission',
        params: {'p_ride_id': widget.rideId},
      );
      final m = r is Map ? Map<String, dynamic>.from(r) : <String, dynamic>{};
      final amount = (m['amount'] as num?)?.toDouble() ?? _commissionAmount;
      if (!mounted) return;
      nxSuccess(
        context,
        m['status'] == 'already_paid' ? 'Commission Already Paid' : 'Commission Paid · ${rm(amount)}',
      );
      final ride = await _trip.ride(widget.rideId);
      await _loadBalance();
      if (mounted) setState(() => _ride = ride ?? _ride);
    } on PostgrestException catch (e) {
      debugPrint('Pay commission: ${e.message}');
      if (mounted) {
        nxError(context, e.hint == 'nexride_user' ? e.message : 'Could not pay the Commission. Please try again.');
      }
    } catch (e) {
      debugPrint('Pay commission: $e');
      if (mounted) nxError(context, 'Could not pay the Commission. Please try again.');
    } finally {
      if (mounted) setState(() => _paying = false);
    }
  }

  /// "All Payments Received" popup: Confirm & Pay Commission / Later.
  Future<void> _showCommissionPopup() async {
    if (!_commissionPending || !_allConfirmed) return;
    final total = _tripTotal;
    final comm = _commissionAmount;
    final after = _balance == null ? null : _balance! - comm;
    final go = await showDialog<bool>(
      context: context,
      builder: (d) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 22, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: const BoxDecoration(color: Nx.purpleSoft, shape: BoxShape.circle),
                alignment: Alignment.center,
                child: const Icon(Icons.account_balance_wallet_rounded, color: Nx.purple, size: 28),
              ),
              const SizedBox(height: 12),
              const Text(
                'All Payments Received',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Nx.ink),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(color: const Color(0xFFF6F6F7), borderRadius: BorderRadius.circular(12)),
                child: Column(
                  children: [
                    _popupRow('Trip Total', rm(total)),
                    _popupRow('NexRide Commission (${_rules.commissionLabel})', '− ${rm(comm)}', color: Nx.red),
                    if (after != null) _popupRow('Wallet After', rm(after), bold: true),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                "${rm(comm)} will be deducted from your Wallet. If you don't confirm, "
                'it is deducted automatically 24 hours after End Trip.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12.5, color: Nx.muted, height: 1.4),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _plum,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  onPressed: () => Navigator.pop(d, true),
                  child: const Text('Confirm & Pay Commission'),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.pop(d, false),
                child: const Text('Later', style: TextStyle(color: Nx.muted, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
      ),
    );
    if (go == true && mounted) await _payCommission();
  }

  Widget _popupRow(String k, String v, {Color? color, bool bold = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        Expanded(child: Text(k, style: const TextStyle(fontSize: 13, color: Nx.subtle))),
        Text(
          v,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: bold ? FontWeight.w800 : FontWeight.w700,
            color: color ?? Nx.ink,
          ),
        ),
      ],
    ),
  );

  /// Amber "Commission Pending" box, or green "deducted" box.
  Widget _commissionBox() {
    final comm = _commissionAmount;
    if (!_commissionPending) {
      return Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: const Color(0xFFE9F6EC), borderRadius: BorderRadius.circular(12)),
        child: Row(
          children: [
            const Icon(Icons.check_circle_rounded, color: Nx.green, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${rm(comm)} Commission deducted from your Wallet.'
                    '${_balance == null ? '' : ' Balance: ${rm(_balance!)}'}',
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF14532D)),
                  ),
                  if (_commissionStatus == 'auto_paid')
                    const Text(
                      'Deducted automatically 24 hours after End Trip.',
                      style: TextStyle(fontSize: 12, color: Color(0xFF14532D)),
                    ),
                  const SizedBox(height: 4),
                  InkWell(
                    onTap: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const DriverWalletScreen()),
                      );
                      await _loadBalance();
                      if (mounted) setState(() {});
                    },
                    child: const Text(
                      'View Wallet',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Nx.purple),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    final rode = _riding.length;
    final auto = _autoAt;
    final ready = _allConfirmed;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF6E0),
        border: Border.all(color: const Color(0xFFFDE68A)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Commission Pending · ${rm(comm)}',
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Nx.amber),
          ),
          const SizedBox(height: 4),
          Text(
            ready
                ? 'All $rode Payments received. Tap below to pay. Auto deducted 24 hours after End Trip.'
                : 'Confirm all Payments ($_confirmedCount of $rode), then pay. Auto deducted 24 hours after End Trip'
                      '${auto == null ? '' : ' (${_whenText(auto)})'}.',
            style: const TextStyle(fontSize: 12.5, color: Color(0xFF78350F), height: 1.4),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 46,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _plum,
                foregroundColor: Colors.white,
                disabledBackgroundColor: const Color(0xFFD4D4D8),
                disabledForegroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              ),
              onPressed: ready && !_paying ? _showCommissionPopup : null,
              child: _paying
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                    )
                  : Text('Pay Commission · ${rm(comm)}'),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirm(Map<String, dynamic> p, bool received) async {
    final id = p['booking_id'].toString();
    setState(() => _busy.add(id));
    try {
      final wasAll = _allConfirmed;
      await _pay.confirmPayment(id, received: received);
      if (!mounted) return;
      nxSuccess(
        context,
        received ? 'Payment confirmed successfully.' : 'Marked as not received.',
      );
      await _load();
      // Last Payment confirmed → "All Payments Received" popup.
      if (mounted && received && !wasAll && _allConfirmed && _commissionPending) {
        await _showCommissionPopup();
      }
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
    final riding = _people.where((p) => p['booking_status'] != 'no_show').toList();
    final n = riding.length;
    final collect = riding.fold<double>(0, (a, p) => a + _shareOf(p));
    final received = riding
        .where((p) => p['payment_status'] == 'confirmed')
        .fold<double>(0, (a, p) => a + _shareOf(p));
    final commission = (collect * _rules.commissionRate).round() / 100;
    final km = ((_ride['distance_km'] as num?)?.toDouble() ?? 0).roundToDouble(); // rounded KM, like the fare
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
                '$_confirmedCount of $n Confirmed',
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Nx.teal),
              ),
            ),
            if (_people.isEmpty)
              const Text('No passengers on this trip.', style: TextStyle(color: Nx.muted)),
            for (final p in _people) _paymentRow(p),
            const Divider(height: 20),
            TripRow(
              'Total Received',
              rm(received),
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
            if (km > 0) TripRow('Trip Fare', rm(Fare.of(km, n < 1 ? 1 : n, _rules).tripFare)),
            TripRow('Passengers', '$n'),
            TripRow('Each Passenger Pays', _eachLabel()),
            TripRow('Total', rm(collect)),
            TripRow('Commission (${_rules.commissionLabel})', '− ${rm(commission)}', color: Nx.red),
            TripRow('You Earn', rm(collect - commission), bold: true, color: Nx.teal),
            if (n > 0) _commissionBox(),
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
      if (_gps != null) _gpsBox(),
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

  Future<void> _reportPayment(Map<String, dynamic> p) async {
    final id = p['booking_id'].toString();
    setState(() => _busy.add(id));
    try {
      await Supabase.instance.client.rpc('report_payment_issue', params: {'p_booking': id});
      if (!mounted) return;
      showAppSnack(context, 'Payment issue reported. NexRide Admin will follow up.', success: true);
      await _load();
    } on PostgrestException catch (e) {
      debugPrint('Report payment issue failed: ${e.message}');
      if (mounted) {
        showAppSnack(context, e.hint == 'nexride_user' ? e.message : 'Could not report the issue. Please try again.', success: false);
      }
    } catch (e) {
      debugPrint('Report payment issue failed: $e');
      if (mounted) showAppSnack(context, 'Could not report the issue. Please try again.', success: false);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Widget _paymentRow(Map<String, dynamic> p) {
    final id = p['booking_id'].toString();
    final name = p['name']?.toString() ?? 'Passenger';
    final status = p['payment_status']?.toString();
    final cash = p['payment_method'] == 'cash';
    final busy = _busy.contains(id);
    final waiting = status == 'rider_marked_paid';
    final noShow = p['booking_status'] == 'no_show';

    final Widget chip = noShow
        ? const NxPill('No-show', color: Nx.subtle, background: Color(0xFFF4F4F5))
        : status == 'confirmed'
        ? const NxPill('Paid', color: Nx.green, background: Nx.greenSoft)
        : waiting && cash
        ? const NxPill('Cash', color: Nx.amber, background: Nx.amberSoft)
        : waiting
        ? const NxPill('Waiting', color: Nx.blue, background: Nx.blueSoft)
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
                noShow ? 'No Fare' : rm(_shareOf(p)),
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Nx.subtle),
              ),
              const SizedBox(width: 8),
              chip,
            ],
          ),
          if (noShow)
            const SizedBox.shrink()
          else if (status == 'overdue') ...[
            const SizedBox(height: 8),
            TripAction(
              icon: Icons.report_gmailerrorred_rounded,
              label: 'Report Payment Issue',
              color: Nx.red,
              background: Nx.redSoft,
              onTap: busy ? null : () => _reportPayment(p),
            ),
          ] else if (waiting) ...[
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
