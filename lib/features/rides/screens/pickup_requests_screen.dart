import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/route_distance_service.dart';
import '../../../core/services/route_service.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../../core/utils/fare.dart';
import '../../../core/utils/route_geo.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../../drivers/vehicle_service.dart';
import '../services/campus_location_service.dart';

String _hm(DateTime t) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
}

String _area(String a) => switch (a.toUpperCase()) {
  'KSAS' => 'KSAS',
  'KSAJS' => 'KSAJS',
  _ => 'Town',
};

String _slotLabel(int slot) {
  String h(int x) =>
      '${x % 12 == 0 ? 12 : x % 12} ${x < 12 || x == 24 ? 'AM' : 'PM'}';
  return '${h(slot)} – ${h(slot + 2)}';
}

/// Driver · Pick Up Requests: open requests "Going Your Way" (same area,
/// same destination, ±30 min), choose up to the car's seats, send ONE offer.
/// The ride is created automatically (pickups by time, leaves at the
/// earliest pickup). Then a Waiting list shows each answer.
class PickUpRequestsScreen extends StatefulWidget {
  const PickUpRequestsScreen({
    super.key,
    this.area,
    this.destinationId,
    this.date,
    this.slot,
    this.rideId,
  });

  /// From a demand alert / Smart Demand: one route + window.
  final String? area;
  final String? destinationId;
  final DateTime? date;
  final int? slot;

  /// Re-offer a freed seat on this ride (opens on the Waiting list).
  final String? rideId;

  @override
  State<PickUpRequestsScreen> createState() => _PickUpRequestsScreenState();
}

class _PickUpRequestsScreenState extends State<PickUpRequestsScreen> {
  final _db = Supabase.instance.client;

  bool _loading = true;
  String? _error;

  // Groups ("Going Your Way") when no route was given.
  List<Map<String, dynamic>> _groups = [];
  Map<String, dynamic>? _group; // chosen route + window

  List<Map<String, dynamic>> _requests = [];
  final Set<String> _picked = {};
  List<Map<String, dynamic>> _vehicles = [];
  String? _vehicleId;
  List<Map<String, dynamic>> _places = [];
  FareRules _rules = const FareRules();
  RouteDistance? _distance;
  bool _distanceLoading = false;
  bool _sending = false;

  // "Also On Your Way": other destinations, pickup + drop-off within 500 m
  // of the main route (Google Maps route of the group).
  List<Map<String, dynamic>> _extras = [];
  final Set<String> _pickedExtra = {};
  RouteDistance? _mainRoute;
  List<List<double>> _routePts = const [];
  int _extraSeq = 0;

  // Waiting list
  String? _rideId;
  Map<String, dynamic> _offerRide = {};
  List<Map<String, dynamic>> _offers = [];
  RealtimeChannel? _channel;
  Timer? _tick;

  int get _capacity {
    final v = _vehicles.where((v) => v['id'].toString() == _vehicleId).toList();
    if (v.isEmpty) return 4;
    return ((v.first['seat_capacity'] as num?)?.toInt() ?? 4).clamp(1, 8);
  }

  int get _mainSeats => _requests
      .where((r) => _picked.contains(r['id'].toString()))
      .fold<int>(0, (a, r) => a + ((r['seats'] as num?)?.toInt() ?? 1));

  int get _extraSeats => _extras
      .where((r) => _pickedExtra.contains(r['id'].toString()))
      .fold<int>(0, (a, r) => a + ((r['seats'] as num?)?.toInt() ?? 1));

  int get _seatsPicked => _mainSeats + _extraSeats;

  int get _pickedCount => _picked.length + _pickedExtra.length;

  List<Map<String, dynamic>> get _chosenExtras {
    final c = _extras.where((r) => _pickedExtra.contains(r['id'].toString())).toList();
    c.sort((a, b) => ((a['pickup_along_m'] as num?) ?? 0).compareTo((b['pickup_along_m'] as num?) ?? 0));
    return c;
  }

  /// KM of the main route used for the fare.
  double? get _routeKm => _distance?.km ?? _mainRoute?.km;

  /// Each Pays for a full-route Passenger with [n] Passengers.
  double _mainShare(int n) => Fare.share(Fare.tripFareFor(_routeKm ?? 1, _rules), n, _rules);

  /// Each Pays for an "Also On Your Way" Passenger (own KM) with [n] Passengers.
  double _extraShare(Map<String, dynamic> r, int n) {
    final trip = Fare.tripFareFor(_routeKm ?? 1, _rules);
    final own = Fare.tripFareFor(((r['own_km'] as num?) ?? 1).toDouble(), _rules);
    return Fare.share(own < trip ? own : trip, n, _rules);
  }

  String get _seatsFullText => 'Your car has $_capacity Seat${_capacity == 1 ? '' : 's'}. Untick a Passenger to choose another.';

  /// Seats you can still fill: car seats, or free seats on the ride when
  /// re-offering a freed seat.
  int get _limit {
    if (_rideId == null) return _capacity;
    final free = (_offerRide['available_seats'] as num?)?.toInt() ?? 0;
    final waiting = _offers.where((o) => o['status'] == 'waiting').length;
    return (free - waiting).clamp(0, 8);
  }

  @override
  void initState() {
    super.initState();
    _rideId = widget.rideId;
    if (widget.area != null && widget.destinationId != null) {
      _group = {
        'area': widget.area,
        'destination_id': widget.destinationId,
        'date': _dateText(widget.date ?? DateTime.now()),
        'slot': widget.slot,
      };
    }
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _offers.any((o) => o['status'] == 'waiting')) {
        setState(() {});
      }
    });
    _init();
  }

  @override
  void dispose() {
    _tick?.cancel();
    _channel?.unsubscribe();
    super.dispose();
  }

  String _dateText(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _init() async {
    try {
      final r = await Future.wait([
        VehicleService().getMyVehicles(),
        CampusLocationService().getAllCampusLocations(),
        FareRules.load(),
      ]);
      _vehicles = r[0] as List<Map<String, dynamic>>;
      _vehicleId = _vehicles.isEmpty ? null : _vehicles.first['id'].toString();
      _places = r[1] as List<Map<String, dynamic>>;
      _rules = r[2] as FareRules;
    } catch (e) {
      debugPrint('Pick up init failed: $e');
    }
    if (_rideId != null) {
      await _loadOffers();
      _listen();
    }
    await _load();
  }

  Future<void> _load() async {
    try {
      if (_group == null) {
        final g = await _db.rpc('pickup_request_groups');
        _groups = List<Map<String, dynamic>>.from(
          ((g as List?) ?? const []).map(
            (e) => Map<String, dynamic>.from(e as Map),
          ),
        );
      } else {
        final g = _group!;
        final r = await _db.rpc(
          'pickup_requests',
          params: {
            'p_area': g['area'],
            'p_destination': g['destination_id'],
            'p_date': g['date'],
            'p_slot': g['slot'],
            'p_time': null,
          },
        );
        _requests = List<Map<String, dynamic>>.from(
          ((r as List?) ?? const []).map(
            (e) => Map<String, dynamic>.from(e as Map),
          ),
        );
        _picked.removeWhere(
          (id) => !_requests.any((x) => x['id'].toString() == id),
        );
        _loadExtras();
      }
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = null;
      });
      _updateDistance();
    } on PostgrestException catch (e) {
      debugPrint('Pick up load failed: ${e.message}');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.hint == 'nexride_user'
            ? e.message
            : 'Could not load ride requests. Pull down to try again.';
      });
    } catch (e) {
      debugPrint('Pick up load failed: $e');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load ride requests. Pull down to try again.';
      });
    }
  }

  /// Main route (earliest request's pickup → destination) from Google Maps,
  /// then the requests "Also On Your Way" along it.
  Future<void> _loadExtras() async {
    final seq = ++_extraSeq;
    if (_rideId != null || _requests.isEmpty || _group == null) {
      if (mounted) setState(() => _extras = []);
      return;
    }
    try {
      final first = _requests.first;
      final from = _place(first['pickup_id']);
      final to = _place(_group!['destination_id']);
      if (from == null || to == null) return;
      final a = LatLngPoint.of(from);
      final b = LatLngPoint.of(to);
      final d = a != null && b != null
          ? await RouteService().compute(a, b)
          : await RouteDistanceService().between(from, to);
      final line = d.polyline;
      if (line == null || line.isEmpty) {
        // No Google route (estimate only): the section stays hidden.
        if (mounted && seq == _extraSeq) setState(() => _extras = []);
        return;
      }
      final pts = simplifyRoute(decodeRoute(line));
      final times = [
        for (final r in _requests) DateTime.tryParse(r['at']?.toString() ?? ''),
      ].whereType<DateTime>().toList()..sort();
      if (times.isEmpty) return;
      final r = await _db.rpc(
        'pickup_requests_on_route',
        params: {
          'p_destination': _group!['destination_id']?.toString(),
          'p_points': pts,
          'p_from': times.first.subtract(const Duration(minutes: 30)).toUtc().toIso8601String(),
          'p_to': times.last.add(const Duration(minutes: 30)).toUtc().toIso8601String(),
        },
      );
      if (!mounted || seq != _extraSeq) return;
      final list = List<Map<String, dynamic>>.from(
        ((r as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)),
      );
      setState(() {
        _mainRoute = d;
        _routePts = pts;
        _extras = list;
        _pickedExtra.removeWhere((id) => !list.any((x) => x['id'].toString() == id));
      });
      if (a != null && b != null && d.durationS != null) _googleExtraMinutes(a, b, d.durationS!, list, seq);
    } catch (e) {
      // Before the Item 54b SQL runs, or no network: keep the section hidden.
      debugPrint('Also On Your Way failed: $e');
      if (mounted && seq == _extraSeq) setState(() => _extras = []);
    }
  }

  /// "+n min for you" from Google: the route with this Passenger's pickup
  /// and drop-off added (Google picks the best order) minus the main route.
  /// Keeps the server's estimate when Google can't be reached.
  Future<void> _googleExtraMinutes(
    LatLngPoint a,
    LatLngPoint b,
    int baseSeconds,
    List<Map<String, dynamic>> list,
    int seq,
  ) async {
    for (final r in list) {
      final p = LatLngPoint.of(_place(r['pickup_id']));
      final q = LatLngPoint.of(_place(r['dropoff_id']));
      if (p == null || q == null) continue;
      final with_ = await RouteService().compute(a, b, waypoints: [p, q], optimize: true);
      if (!mounted || seq != _extraSeq) return;
      if (!with_.fromGoogle || with_.durationS == null) continue;
      final extra = ((with_.durationS! - baseSeconds) / 60).ceil().clamp(0, 999);
      setState(() => r['extra_min'] = extra);
    }
  }

  void _toggleExtra(Map<String, dynamic> r) {
    final id = r['id'].toString();
    if (_pickedExtra.contains(id)) {
      setState(() => _pickedExtra.remove(id));
      return;
    }
    final seats = (r['seats'] as num?)?.toInt() ?? 1;
    if (_seatsPicked + seats > _limit) {
      showAppSnack(context, _seatsFullText, success: false);
      return;
    }
    setState(() => _pickedExtra.add(id));
  }

  List<Map<String, dynamic>> get _chosen {
    final c = _requests
        .where((r) => _picked.contains(r['id'].toString()))
        .toList();
    c.sort(
      (a, b) =>
          (a['at']?.toString() ?? '').compareTo(b['at']?.toString() ?? ''),
    );
    return c;
  }

  Map<String, dynamic>? _place(dynamic id) {
    for (final p in _places) {
      if (p['id'].toString() == id?.toString()) return p;
    }
    return null;
  }

  int _distSeq = 0;
  Future<void> _updateDistance() async {
    if (_rideId != null) return; // the ride already has its distance
    final c = _chosen;
    if (c.isEmpty) {
      setState(() => _distance = null);
      return;
    }
    final from = _place(c.first['pickup_id']);
    final to = _place(c.first['destination_id']);
    if (from == null || to == null) return;
    final seq = ++_distSeq;
    setState(() => _distanceLoading = true);
    try {
      final d = await RouteDistanceService().between(from, to);
      if (!mounted || seq != _distSeq) return;
      setState(() {
        _distance = d;
        _distanceLoading = false;
      });
    } catch (e) {
      debugPrint('Distance failed: $e');
      if (mounted) setState(() => _distanceLoading = false);
    }
  }

  void _toggle(Map<String, dynamic> r) {
    final id = r['id'].toString();
    if (_picked.contains(id)) {
      setState(() => _picked.remove(id));
    } else {
      final seats = (r['seats'] as num?)?.toInt() ?? 1;
      if (_seatsPicked + seats > _limit) {
        showAppSnack(
          context,
          _rideId == null
              ? _seatsFullText
              : 'Only $_limit seat${_limit == 1 ? '' : 's'} free on this ride.',
          success: false,
        );
        return;
      }
      setState(() => _picked.add(id));
    }
    _updateDistance();
  }

  Future<void> _send() async {
    if (_sending || _pickedCount == 0) return;
    if (_vehicleId == null) {
      return showAppSnack(context, 'Add your vehicle first.', success: false);
    }
    if (_rideId == null && _routeKm == null) {
      return showAppSnack(
        context,
        'Wait for the route distance, then try again.',
        success: false,
      );
    }
    setState(() => _sending = true);
    try {
      final r = await _db.rpc(
        'send_ride_offer',
        params: {
          'p_request_ids': _chosen.map((e) => e['id'].toString()).toList(),
          'p_vehicle': _vehicleId,
          'p_distance_km':
              _routeKm ??
              (_offerRide['distance_km'] as num?)?.toDouble() ??
              1,
          'p_ride': _rideId,
          if (_pickedExtra.isNotEmpty) ...{
            'p_extra_ids': _chosenExtras.map((e) => e['id'].toString()).toList(),
            'p_points': _routePts,
          },
        },
      );
      final res = Map<String, dynamic>.from(r as Map);
      final n = (res['offers'] as num?)?.toInt() ?? _pickedCount;
      if (!mounted) return;
      showAppSnack(
        context,
        'Offer Sent to $n Passenger${n == 1 ? '' : 's'}. They have 10 minutes to confirm.',
        success: true,
      );
      _rideId = res['ride_id']?.toString();
      _picked.clear();
      _pickedExtra.clear();
      _extras = [];
      await _loadOffers();
      _listen();
      await _load();
    } on PostgrestException catch (e) {
      debugPrint('Send offer failed: ${e.message}');
      if (mounted) {
        showAppSnack(
          context,
          e.hint == 'nexride_user'
              ? e.message
              : 'Could not send the offer. Please try again.',
          success: false,
        );
      }
    } catch (e) {
      debugPrint('Send offer failed: $e');
      if (mounted) {
        showAppSnack(
          context,
          'Could not send the offer. Please try again.',
          success: false,
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _loadOffers() async {
    final id = _rideId;
    if (id == null) return;
    try {
      final r = await _db.rpc('driver_offer_list', params: {'p_ride': id});
      final m = Map<String, dynamic>.from(r as Map);
      if (!mounted) return;
      setState(() {
        _offerRide = Map<String, dynamic>.from((m['ride'] as Map?) ?? const {});
        _offers = List<Map<String, dynamic>>.from(
          ((m['offers'] as List?) ?? const []).map(
            (e) => Map<String, dynamic>.from(e as Map),
          ),
        );
        if (_group == null && _offerRide['destination_location_id'] != null) {
          final pickup = _place(_offerRide['pickup_location_id']);
          final dep = DateTime.tryParse(
            _offerRide['departure_time']?.toString() ?? '',
          )?.toLocal();
          _group = {
            'area': (pickup?['campus'] ?? 'OTHER').toString().toUpperCase(),
            'destination_id': _offerRide['destination_location_id'].toString(),
            'date': _dateText(dep ?? DateTime.now()),
            'slot': null,
          };
        }
      });
    } catch (e) {
      debugPrint('Offer list failed: $e');
    }
  }

  void _listen() {
    final id = _rideId;
    if (id == null || _channel != null) return;
    _channel = _db
        .channel('ride-offers-$id')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'ride_offers',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'ride_id',
            value: id,
          ),
          callback: (_) => _loadOffers(),
        )
        .subscribe();
  }

  // ------------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    final picking = _group != null;
    return Scaffold(
      backgroundColor: Nx.page,
      body: Column(
        children: [
          NxPageHeader(
            title: 'Pick Up Requests',
            subtitle: picking
                ? 'Going Your Way · ${_area(_group!['area']?.toString() ?? '')} → ${_place(_group!['destination_id'])?['location_name'] ?? 'Destination'}'
                : 'Passengers going your way. Send one offer.',
          ),
          Expanded(
            child: Transform.translate(
              offset: const Offset(0, -28),
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(color: Nx.purple),
                    )
                  : RefreshIndicator(
                      color: Nx.purple,
                      onRefresh: () async {
                        await _loadOffers();
                        await _load();
                      },
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                        children: _error != null
                            ? [
                                _box(
                                  Text(
                                    _error!,
                                    style: const TextStyle(color: Nx.red),
                                  ),
                                ),
                              ]
                            : picking
                            ? _pickContent()
                            : _groupContent(),
                      ),
                    ),
            ),
          ),
          if (picking && _pickedCount > 0)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: SizedBox(
                  height: 52,
                  width: double.infinity,
                  child: ElevatedButton(
                    style: nxPrimaryButton(),
                    onPressed: _sending ? null : _send,
                    child: _sending
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            'Send Offer to $_pickedCount Passenger${_pickedCount == 1 ? '' : 's'}',
                          ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _box(Widget child, {EdgeInsets padding = const EdgeInsets.all(16)}) =>
      Container(
        padding: padding,
        margin: const EdgeInsets.only(bottom: 12),
        decoration: Nx.cardBox(),
        child: child,
      );

  Widget _label(String t) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      t,
      style: const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w700,
        color: Nx.ink,
      ),
    ),
  );

  List<Widget> _groupContent() {
    if (_groups.isEmpty) {
      return [
        _box(
          const Text(
            'No open ride requests right now. You get a push when Passengers need a ride.',
            style: TextStyle(color: Nx.muted, height: 1.4),
          ),
        ),
      ];
    }
    return [
      for (final g in _groups)
        Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () {
              setState(() {
                _group = {
                  'area': g['area'],
                  'destination_id': g['destination_id'],
                  'date': g['date'],
                  'slot': g['slot'],
                };
                _loading = true;
              });
              _load();
            },
            child: _box(
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${_area(g['area']?.toString() ?? '')} → ${g['destination'] ?? 'Destination'}',
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: Nx.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${_dayLabel(g['date']?.toString())} · ${_slotLabel((g['slot'] as num?)?.toInt() ?? 7)}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Nx.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _levelPill((g['requests'] as num?)?.toInt() ?? 0),
                  const SizedBox(width: 6),
                  const Icon(Icons.chevron_right_rounded, color: Nx.faint),
                ],
              ),
            ),
          ),
        ),
    ];
  }

  String _dayLabel(String? date) {
    final d = DateTime.tryParse(date ?? '');
    if (d == null) return '';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final diff = DateTime(d.year, d.month, d.day).difference(today).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Tomorrow';
    const m = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${d.day} ${m[d.month - 1]}';
  }

  Widget _levelPill(int n) {
    final (fg, bg) = n >= 6
        ? (Nx.red, Nx.redSoft)
        : n >= 3
        ? (const Color(0xFFA16207), const Color(0xFFFEF6E0))
        : (Nx.green, Nx.greenSoft);
    return NxPill('$n Request${n == 1 ? '' : 's'}', color: fg, background: bg);
  }

  List<Widget> _pickContent() {
    final chosen = _chosen;
    final out = <Widget>[];

    if (_rideId != null && _offers.isNotEmpty) out.add(_waitingList());

    out.add(
      _box(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: _label(
                    _rideId == null
                        ? 'Choose Passengers'
                        : 'Offer a Freed Seat',
                  ),
                ),
                Text(
                  '$_seatsPicked of $_limit seat${_limit == 1 ? '' : 's'}',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: Nx.purple,
                  ),
                ),
              ],
            ),
            if (_rideId == null && _vehicles.length > 1) ...[
              DropdownButtonFormField<String>(
                initialValue: _vehicleId,
                decoration: const InputDecoration(
                  labelText: 'Vehicle',
                  isDense: true,
                ),
                items: [
                  for (final v in _vehicles)
                    DropdownMenuItem(
                      value: v['id'].toString(),
                      child: Text(
                        '${v['vehicle_model'] ?? 'Car'} · ${v['registration_number'] ?? ''}',
                      ),
                    ),
                ],
                onChanged: (v) => setState(() {
                  _vehicleId = v;
                  _picked.clear();
                  _pickedExtra.clear();
                }),
              ),
              const SizedBox(height: 10),
            ],
            if (_requests.isEmpty)
              const Text(
                'No open requests on this route right now.',
                style: TextStyle(color: Nx.muted),
              ),
            for (final r in _requests) _requestRow(r),
          ],
        ),
      ),
    );

    if (_rideId == null && _extras.isNotEmpty) out.add(_alsoOnYourWay());

    final extras = _chosenExtras;
    if (_rideId == null && (chosen.isNotEmpty || extras.isNotEmpty)) {
      final n = _seatsPicked;
      final starts = [
        for (final c in chosen) DateTime.tryParse(c['at']?.toString() ?? '')?.toLocal(),
        for (final e in extras) DateTime.tryParse(e['at']?.toString() ?? '')?.toLocal(),
      ].whereType<DateTime>().toList()..sort();
      final first = starts.isEmpty ? null : starts.first;
      final km = _routeKm;
      final mainEach = km == null ? null : _mainShare(n);
      final collect = km == null
          ? null
          : mainEach! * _mainSeats +
                extras.fold<double>(
                  0,
                  (a, e) => a + _extraShare(e, n) * ((e['seats'] as num?)?.toInt() ?? 1),
                );
      final destName = chosen.isNotEmpty
          ? chosen.first['destination']?.toString()
          : _place(_group?['destination_id'])?['location_name']?.toString();
      out.add(
        _box(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _label('Your Ride (Created Automatically)'),
              const Text(
                'Stops',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Nx.subtle),
              ),
              const SizedBox(height: 2),
              for (final (i, c) in chosen.indexed)
                _stopRow(
                  '${i + 1}',
                  '${c['pickup'] ?? 'Pickup'} · ${c['name']?.toString().split(' ').first ?? ''}',
                  DateTime.tryParse(c['at']?.toString() ?? '')?.toLocal(),
                ),
              for (final e in extras)
                _stopRow(
                  '+',
                  '${e['pickup'] ?? 'Pickup'} → ${e['dropoff'] ?? 'Drop-off'} · ${e['name']?.toString().split(' ').first ?? ''}',
                  DateTime.tryParse(e['at']?.toString() ?? '')?.toLocal(),
                  teal: true,
                ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    const Icon(Icons.flag_rounded, size: 20, color: Nx.teal),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        destName ?? 'Destination',
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: Nx.ink,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (extras.isNotEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: Text(
                    'NexRide orders the stops along your route when you send the offer.',
                    style: TextStyle(fontSize: 12, color: Nx.muted, height: 1.4),
                  ),
                ),
              const Divider(height: 18),
              _kv(
                'Leave At',
                first == null ? '-' : '${_hm(first)} (earliest pickup)',
              ),
              _kv(
                'Distance',
                _distanceLoading
                    ? 'Getting distance…'
                    : (km == null ? '-' : '${km.round()} KM'),
              ),
              if (km != null) ...[
                _kv('Trip Fare', rm(Fare.tripFareFor(km, _rules))),
                const SizedBox(height: 4),
                const Text(
                  'Each Pays',
                  style: TextStyle(fontSize: 13, color: Nx.subtle),
                ),
                if (chosen.isNotEmpty)
                  _kv(
                    '   Full Route ${km.round()} KM${_mainSeats > 1 ? ' × $_mainSeats' : ''}',
                    rm(mainEach!),
                    strong: true,
                  ),
                for (final e in extras)
                  _kv(
                    '   ${e['name']?.toString().split(' ').first ?? 'Passenger'} ${((e['own_km'] as num?) ?? 1).round()} KM',
                    rm(_extraShare(e, n)),
                    strong: true,
                  ),
                const SizedBox(height: 4),
                _kv('You Collect', rm(collect!)),
              ],
              const SizedBox(height: 6),
              const Text(
                'Passengers have 10 minutes to confirm. A declined or expired seat opens again.',
                style: TextStyle(fontSize: 12, color: Nx.muted, height: 1.4),
              ),
            ],
          ),
        ),
      );
    }
    return out;
  }

  Widget _stopRow(String badge, String text, DateTime? at, {bool teal = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        CircleAvatar(
          radius: 11,
          backgroundColor: teal ? Nx.tealSoft : Nx.purpleSoft,
          child: Text(
            badge,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: teal ? Nx.teal : Nx.purple,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(text, style: const TextStyle(fontSize: 13.5, color: Nx.ink)),
        ),
        if (at != null)
          Text(
            _hm(at),
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Nx.subtle),
          ),
      ],
    ),
  );

  /// "Also On Your Way": other destinations along the main route.
  Widget _alsoOnYourWay() => _box(
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Also On Your Way',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Nx.ink),
              ),
            ),
            NxPill('Google Maps', color: Nx.teal, background: Nx.tealSoft),
          ],
        ),
        const SizedBox(height: 4),
        const Text(
          'Other destinations, but pickup and drop-off are within 500 m of your route.',
          style: TextStyle(fontSize: 12.5, color: Nx.muted, height: 1.4),
        ),
        for (final r in _extras) _extraRow(r),
      ],
    ),
  );

  Widget _extraRow(Map<String, dynamic> r) {
    final id = r['id'].toString();
    final on = _pickedExtra.contains(id);
    final at = DateTime.tryParse(r['at']?.toString() ?? '')?.toLocal();
    final seats = (r['seats'] as num?)?.toInt() ?? 1;
    final waiting = r['my_offer']?.toString() == 'waiting';
    // Live fare: what they pay with everyone ticked (+ them if not yet).
    final n = on ? _seatsPicked : _seatsPicked + seats;
    final fare = _routeKm == null ? null : _extraShare(r, n < 1 ? 1 : n);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        color: on ? const Color(0xFFF2FAF8) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: on ? Nx.teal : Nx.border, width: 1.5),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: waiting ? null : () => _toggleExtra(r),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                Icon(
                  on ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                  color: on ? Nx.teal : Nx.faint,
                ),
                const SizedBox(width: 8),
                NxAvatar(
                  name: r['name']?.toString() ?? 'Passenger',
                  size: 36,
                  color: Nx.teal,
                  background: Nx.tealSoft,
                  photoUrl: r['avatar_url']?.toString(),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        r['name']?.toString() ?? 'Passenger',
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Nx.ink),
                      ),
                      Text(
                        '${r['pickup'] ?? 'Pickup'} → ${r['dropoff'] ?? 'Drop-off'}${at == null ? '' : ' · ${_hm(at)}'}${seats > 1 ? ' · $seats Seats' : ''}',
                        style: const TextStyle(fontSize: 12.5, color: Nx.muted),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          NxPill('+${r['extra_min'] ?? 0} min for you', color: Nx.amber, background: Nx.amberSoft),
                          NxPill('${((r['own_km'] as num?) ?? 1).round()} KM', color: Nx.teal, background: Nx.tealSoft),
                          if (waiting) const NxPill('Offer Sent', color: Nx.amber, background: Nx.amberSoft),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (fare != null)
                  Text(
                    rm(fare),
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Nx.teal),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _kv(String k, String v, {bool strong = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Expanded(
          child: Text(
            k,
            style: const TextStyle(fontSize: 13, color: Nx.subtle),
          ),
        ),
        Text(
          v,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: strong ? FontWeight.w800 : FontWeight.w600,
            color: strong ? Nx.teal : Nx.ink,
          ),
        ),
      ],
    ),
  );

  Widget _requestRow(Map<String, dynamic> r) {
    final id = r['id'].toString();
    final on = _picked.contains(id);
    final at = DateTime.tryParse(r['at']?.toString() ?? '')?.toLocal();
    final seats = (r['seats'] as num?)?.toInt() ?? 1;
    final offered = r['my_offer']?.toString();
    final waiting = offered == 'waiting';
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        color: on ? const Color(0xFFF9F7FB) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: on ? Nx.purple : Nx.border, width: 1.5),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: waiting ? null : () => _toggle(r),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                NxAvatar(
                  name: r['name']?.toString() ?? 'Passenger',
                  size: 38,
                  photoUrl: r['avatar_url']?.toString(),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        r['name']?.toString() ?? 'Passenger',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: Nx.ink,
                        ),
                      ),
                      Text(
                        '${r['pickup'] ?? 'Pickup'} · ${at == null ? '' : _hm(at)}${seats > 1 ? ' · $seats seats' : ''}',
                        style: const TextStyle(fontSize: 12.5, color: Nx.muted),
                      ),
                    ],
                  ),
                ),
                if (waiting)
                  const NxPill(
                    'Offer Sent',
                    color: Nx.amber,
                    background: Nx.amberSoft,
                  )
                else
                  Icon(
                    on
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: on ? Nx.purple : Nx.faint,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _waitingList() {
    final confirmed = _offers.where((o) => o['status'] == 'confirmed').length;
    return _box(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: _label('Waiting List')),
              Text(
                '$confirmed Confirmed',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Nx.green,
                ),
              ),
            ],
          ),
          for (final o in _offers) _offerRow(o),
          if (_limit > 0) ...[
            const SizedBox(height: 6),
            Text(
              '$_limit seat${_limit == 1 ? '' : 's'} free. Choose another Passenger below to offer it.',
              style: const TextStyle(fontSize: 12, color: Nx.muted),
            ),
          ],
        ],
      ),
    );
  }

  Widget _offerRow(Map<String, dynamic> o) {
    var status = o['status']?.toString() ?? 'waiting';
    final exp = DateTime.tryParse(o['expires_at']?.toString() ?? '')?.toLocal();
    var left = exp == null ? Duration.zero : exp.difference(DateTime.now());
    if (status == 'waiting' && left.isNegative) {
      status = 'expired';
      left = Duration.zero;
    }
    final (text, fg, bg) = switch (status) {
      'confirmed' => ('Confirmed', Nx.green, Nx.greenSoft),
      'declined' => ('Declined', Nx.red, Nx.redSoft),
      'expired' => ('Expired', Nx.subtle, const Color(0xFFF4F4F5)),
      'cancelled' => ('Took Another Ride', Nx.subtle, const Color(0xFFF4F4F5)),
      _ => (
        'Waiting ${left.inMinutes.toString().padLeft(2, '0')}:${(left.inSeconds % 60).toString().padLeft(2, '0')}',
        Nx.amber,
        Nx.amberSoft,
      ),
    };
    final at = DateTime.tryParse(o['pickup_at']?.toString() ?? '')?.toLocal();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          NxAvatar(
            name: o['name']?.toString() ?? 'Passenger',
            size: 34,
            photoUrl: o['avatar_url']?.toString(),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  o['name']?.toString() ?? 'Passenger',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  '${o['pickup'] ?? 'Pickup'}${at == null ? '' : ' · ${_hm(at)}'}',
                  style: const TextStyle(fontSize: 12, color: Nx.muted),
                ),
              ],
            ),
          ),
          NxPill(text, color: fg, background: bg),
        ],
      ),
    );
  }
}
