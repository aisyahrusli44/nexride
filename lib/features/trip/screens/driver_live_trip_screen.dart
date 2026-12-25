import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/config/maps_config.dart';
import '../../../core/services/route_distance_service.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../../chat/screens/chat_screen.dart';
import '../../chat/services/chat_service.dart';
import '../../safety/emergency_contact.dart';
import '../../tracking/services/tracking_service.dart';
import '../trip_service.dart';
import '../trip_widgets.dart';
import 'trip_completed_screen.dart';

/// Driver: the trip in progress (canvas "Driver · Live trip").
/// Shares the phone's location (every 5 s or 20 m) until the trip ends.
class DriverLiveTripScreen extends StatefulWidget {
  const DriverLiveTripScreen({super.key, required this.rideId});

  final String rideId;

  @override
  State<DriverLiveTripScreen> createState() => _DriverLiveTripScreenState();
}

class _DriverLiveTripScreenState extends State<DriverLiveTripScreen> {
  static const _ksas = LatLng(3.7090, 101.5320);

  final _trip = TripService();
  final _sharer = DriverLocationSharer.instance;
  final _etaThrottle = EtaThrottle();
  GoogleMapController? _map;

  bool _loading = true;
  String? _error;
  String? _locError;
  bool _busy = false;
  bool _leaving = false;

  Map<String, dynamic> _ride = {};
  List<Map<String, dynamic>> _people = [];
  final Set<String> _here = {}; // passengers the driver marked "Here"
  LatLng? _pickup;
  LatLng? _dest;
  List<LatLng> _route = const [];
  TripEta? _eta;
  bool _fitted = false;

  StreamSubscription<Map<String, dynamic>?>? _rideSub;
  Timer? _clock;
  final Set<String> _marking = {};

  TripStage get _stage => tripStageOf(_ride);
  String get _pickupName => chatPlace(_ride['pickup_location']?.toString());
  String get _destName => chatPlace(_ride['destination']?.toString());
  bool get _toPickup => _stage == TripStage.onTheWay || _stage == TripStage.scheduled;

  @override
  void initState() {
    super.initState();
    _sharer.lastPosition.addListener(_onMove);
    _load();
    // No-show countdown (5 min after Arrived).
    _clock = Timer.periodic(const Duration(seconds: 1), (t) {
      if (mounted && _stage == TripStage.arrived) {
        setState(() {});
        if (t.tick % 5 == 0) _loadCarChecks();
      }
    });
  }

  @override
  void dispose() {
    _sharer.lastPosition.removeListener(_onMove);
    _rideSub?.cancel();
    _clock?.cancel();
    super.dispose();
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
      _pickup = _pin(r['pickup']);
      _dest = _pin(r['dest']);
      try {
        _people = await _trip.passengers(widget.rideId);
      } catch (e) {
        debugPrint('Trip passengers: $e');
      }
      if (!mounted) return;
      setState(() => _loading = false);
      _loadRoute();
      _rideSub = _trip.watchRide(widget.rideId).listen((row) {
        if (row == null || !mounted) return;
        setState(() => _ride = {..._ride, ...row});
        if (_stage == TripStage.arrived) _loadCarChecks();
        if (_stage == TripStage.completed) _goCompleted();
      }, onError: (e) => debugPrint('Ride live: $e'));
      if (_stage == TripStage.completed) {
        _goCompleted();
      } else if (_stage.isLive) {
        await _startSharing();
      }
    } catch (e) {
      debugPrint('Driver live trip load: $e');
      if (mounted) {
        setState(() {
          _error = 'Could not load this trip. Check your connection.';
          _loading = false;
        });
      }
    }
  }

  LatLng? _pin(dynamic m) {
    if (m is! Map) return null;
    final lat = (m['latitude'] as num?)?.toDouble();
    final lng = (m['longitude'] as num?)?.toDouble();
    return lat == null || lng == null ? null : LatLng(lat, lng);
  }

  Future<void> _loadRoute() async {
    final a = _pickup, b = _dest;
    final from = _ride['pickup_location_id']?.toString();
    final to = _ride['destination_location_id']?.toString();
    if (a == null || b == null || from == null || to == null) return;
    try {
      final d = await RouteDistanceService().route(
        from,
        to,
        [a.latitude, a.longitude],
        [b.latitude, b.longitude],
      );
      final line = d?.polyline;
      if (mounted && line != null && line.isNotEmpty) {
        setState(() => _route = decodePolyline(line));
      }
    } catch (_) {}
  }

  // ------------------------------------------------------------ location

  /// Explains why, then asks for location. Shows a red error if refused.
  Future<bool> _ensureLocation() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      _setLocError('Location is off. Turn on Location so your passengers can see the car.');
      return false;
    }
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) {
      if (!mounted) return false;
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Share Your Location'),
          content: const Text(
            'NexRide shares your location only with the passengers of this ride, '
            'and only until you tap End Trip. They use it to see where the car is.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Not Now')),
            TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Continue')),
          ],
        ),
      );
      if (ok != true) {
        _setLocError('Location not allowed. Your passengers cannot see the car.');
        return false;
      }
      p = await Geolocator.requestPermission();
    }
    if (p == LocationPermission.denied || p == LocationPermission.deniedForever) {
      _setLocError(
        p == LocationPermission.deniedForever
            ? 'Location is blocked for NexRide. Allow it in Settings so passengers can see the car.'
            : 'Location not allowed. Your passengers cannot see the car.',
      );
      return false;
    }
    return true;
  }

  void _setLocError(String m) {
    if (!mounted) return;
    setState(() => _locError = m);
    nxError(context, m);
  }

  Future<void> _startSharing() async {
    if (!await _ensureLocation()) return;
    final ok = await _sharer.start(widget.rideId);
    if (!mounted) return;
    if (!ok) {
      _setLocError('Could not get your location. Check that Location is on.');
    } else {
      setState(() => _locError = null);
      _onMove();
    }
  }

  void _onMove() {
    final p = _sharer.lastPosition.value;
    if (!mounted || p == null) return;
    setState(() {});
    if (!_fitted && _map != null) {
      _fitted = true;
      _fit();
    }
    _maybeEta(p);
  }

  Future<void> _maybeEta(Position p) async {
    final target = _toPickup ? _pickup : _dest;
    if (target == null || !_stage.isLive || _stage == TripStage.arrived) return;
    final key = _toPickup ? 'pickup' : 'dest';
    if (!_etaThrottle.due(p.latitude, p.longitude, key)) return;
    _etaThrottle.mark(p.latitude, p.longitude, key);
    final e = await _trip.eta(
      rideId: widget.rideId,
      toPickup: _toPickup,
      fromLat: p.latitude,
      fromLng: p.longitude,
      toLat: target.latitude,
      toLng: target.longitude,
    );
    if (mounted && e != null) setState(() => _eta = e);
  }

  void _fit() {
    final me = _sharer.lastPosition.value;
    final target = _toPickup ? _pickup : _dest;
    final pts = [
      if (me != null) LatLng(me.latitude, me.longitude),
      ?target,
    ];
    if (pts.isEmpty || _map == null) return;
    if (pts.length == 1) {
      _map!.animateCamera(CameraUpdate.newLatLngZoom(pts.first, 16));
    } else {
      final u = MapsConfig.fit(pts, padding: 70);
      if (u != null) _map!.animateCamera(u);
    }
  }

  // ------------------------------------------------------------ actions

  Future<void> _next() async {
    final next = switch (_stage) {
      TripStage.scheduled => TripStage.onTheWay,
      TripStage.onTheWay => TripStage.arrived,
      TripStage.arrived => TripStage.started,
      TripStage.started => TripStage.completed,
      _ => null,
    };
    if (next == null) return;
    if (next == TripStage.completed) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('End Trip?'),
          content: const Text(
            'Do this after you have dropped off all passengers. Location sharing stops and passengers can pay and rate.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Not Yet')),
            TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('End Trip')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      await _trip.setStatus(widget.rideId, next);
      if (!mounted) return;
      setState(() => _ride = {..._ride, 'trip_status': next.db});
      _eta = null;
      final msg = switch (next) {
        TripStage.onTheWay => 'Trip started. Your passengers have been told.',
        TripStage.arrived => 'Passengers told that you have arrived.',
        TripStage.started => 'Trip started. Drive safely!',
        TripStage.completed => 'Trip ended successfully.',
        _ => 'Updated successfully.',
      };
      nxSuccess(context, msg);
      if (next == TripStage.onTheWay) await _startSharing();
      if (next == TripStage.completed) {
        _goCompleted();
      } else {
        final p = _sharer.lastPosition.value;
        if (p != null) _maybeEta(p);
      }
    } catch (e) {
      if (mounted) nxError(context, tripErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _goCompleted() {
    if (_leaving || !mounted) return;
    _leaving = true;
    _sharer.stop();
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => TripCompletedScreen(rideId: widget.rideId)),
    );
  }

  Future<void> _openMaps() async {
    final t = _toPickup || _stage == TripStage.arrived ? _pickup : _dest;
    if (t == null) {
      nxError(context, 'This place has no map pin yet.');
      return;
    }
    final nav = Uri.parse('google.navigation:q=${t.latitude},${t.longitude}&mode=d');
    final web = Uri.parse(
      'https://www.google.com/maps/dir/?api=1&destination=${t.latitude},${t.longitude}&travelmode=driving',
    );
    try {
      if (await launchUrl(nav, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (!await launchUrl(web, mode: LaunchMode.externalApplication) && mounted) {
      nxError(context, 'Could not open Google Maps.');
    }
  }

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    if (_loading) {
      return const Scaffold(
        backgroundColor: Nx.page,
        body: Center(child: CircularProgressIndicator(color: Nx.purple)),
      );
    }
    if (_error != null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(child: Text(_error!, textAlign: TextAlign.center)),
      );
    }
    final me = _sharer.lastPosition.value;
    final n = _people.length;
    return Scaffold(
      backgroundColor: Nx.page,
      bottomNavigationBar: _bigButton(),
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          SizedBox(
            height: 360,
            child: Stack(
              children: [
                Positioned.fill(child: _mapView(me)),
                Positioned(
                  top: top + 6,
                  left: 16,
                  child: MapRoundButton(
                    icon: Icons.arrow_back_rounded,
                    label: 'Back',
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                ),
                Positioned(
                  top: top + 4,
                  right: 16,
                  child: SosButton(rideId: widget.rideId, compact: true),
                ),
                Positioned(
                  top: top + 58,
                  left: 16,
                  right: 16,
                  child: LiveBar(
                    dot: _locError != null || me == null ? Nx.amber : Nx.green,
                    title: 'Live · ${switch (_stage) {
                      TripStage.arrived => 'Waiting at Pickup',
                      TripStage.started => 'Heading to $_destName',
                      _ => 'Heading to Pickup',
                    }}',
                    sub: _locError != null || me == null
                        ? 'Location not shared yet'
                        : 'Sharing your location with $n passenger${n == 1 ? '' : 's'}',
                  ),
                ),
                Positioned(
                  right: 16,
                  bottom: 36,
                  child: MapRoundButton(
                    icon: Icons.my_location_rounded,
                    label: 'Re-centre map',
                    onTap: _fit,
                  ),
                ),
              ],
            ),
          ),
          Transform.translate(
            offset: const Offset(0, -24),
            child: Container(
              decoration: const BoxDecoration(
                color: Nx.page,
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_locError != null) ...[
                    TripNotice(
                      icon: Icons.location_off_outlined,
                      title: 'Location Not Shared',
                      text: '$_locError Tap to try again.',
                      color: Nx.red,
                      background: Nx.redSoft,
                      onTap: _startSharing,
                    ),
                    const SizedBox(height: 12),
                  ],
                  _headCard(me),
                  ..._proximity(me),
                  const SizedBox(height: 12),
                  _passengerCard(),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _mapView(Position? me) {
    final purple = BitmapDescriptor.defaultMarkerWithHue(MapsConfig.purpleHue);
    final car = me == null ? null : LatLng(me.latitude, me.longitude);
    return GoogleMap(
      initialCameraPosition: CameraPosition(target: car ?? _pickup ?? _ksas, zoom: 15),
      style: MapsConfig.lightStyle,
      myLocationEnabled: false,
      myLocationButtonEnabled: false,
      mapToolbarEnabled: false,
      zoomControlsEnabled: false,
      compassEnabled: false,
      onMapCreated: (c) {
        _map = c;
        _fit();
      },
      polylines: {
        if (_route.length > 1)
          Polyline(
            polylineId: const PolylineId('route'),
            points: _route,
            color: MapsConfig.purple,
            width: 5,
          ),
      },
      markers: {
        if (_pickup != null)
          Marker(
            markerId: const MarkerId('pickup'),
            position: _pickup!,
            icon: purple,
            alpha: 0.8,
            infoWindow: InfoWindow(title: 'Pickup', snippet: _pickupName),
          ),
        if (_dest != null)
          Marker(
            markerId: const MarkerId('destination'),
            position: _dest!,
            icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed),
            alpha: 0.8,
            infoWindow: InfoWindow(title: 'Destination', snippet: _destName),
          ),
        if (car != null)
          Marker(
            markerId: const MarkerId('car'),
            position: car,
            rotation: me!.heading,
            flat: true,
            anchor: const Offset(0.5, 0.5),
            zIndexInt: 2,
            icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueViolet),
            infoWindow: const InfoWindow(title: 'You'),
          ),
      },
    );
  }

  Widget _headCard(Position? me) {
    final target = _toPickup ? _pickup : _dest;
    double? metres;
    if (me != null && target != null) {
      metres = _eta?.metres ??
          metresBetween(me.latitude, me.longitude, target.latitude, target.longitude);
    }
    final (title, sub) = switch (_stage) {
      TripStage.arrived => (
        'Waiting at Pickup',
        _carWrong
            ? 'A Passenger said this is not the right car. The trip can\'t start. NexRide Admin was alerted.'
            : 'Start when everyone is in the car and has tapped Correct Car. '
                  '${_carChecks.values.where((v) => v == 'correct').length} of ${_carChecks.length} checked.\n'
                  'Mark No-show opens 5 min after the Pickup Time ($_pickupTimeLabel), even if you arrived early.',
      ),
      TripStage.started => (
        _eta == null ? 'Heading to $_destName' : 'Destination in ${_eta!.minutes} min',
        metres == null ? 'Drop-off at $_destName' : '${distanceLabel(metres)} to $_destName',
      ),
      TripStage.scheduled => (
        'Ready to Go',
        'You can leave early (from 60 min before Pickup). Passengers get a push when you start driving.',
      ),
      _ => (
        _eta == null ? 'Heading to Pickup' : 'Pickup in ${_eta!.minutes} min',
        metres == null ? 'Pickup at $_pickupName' : '${distanceLabel(metres)} to $_pickupName',
      ),
    };
    return TripCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        title,
                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: Nx.ink),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(sub, style: const TextStyle(fontSize: 13.5, color: Nx.subtle)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                onPressed: _openMaps,
                style: TextButton.styleFrom(
                  foregroundColor: Nx.purple,
                  backgroundColor: Nx.purpleSoft,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                icon: const Icon(Icons.navigation_outlined, size: 18),
                label: const Text('Open in Maps', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          TripTimeline(stage: _stage),
        ],
      ),
    );
  }

  /// Suggestion only: the driver always taps the button themselves.
  List<Widget> _proximity(Position? me) {
    if (me == null) return const [];
    if (_stage == TripStage.onTheWay && _pickup != null &&
        metresBetween(me.latitude, me.longitude, _pickup!.latitude, _pickup!.longitude) <= 100) {
      return [
        const SizedBox(height: 12),
        TripNotice(
          icon: Icons.place_outlined,
          title: "You're at $_pickupName",
          text: "Tap I've Arrived?",
          color: Nx.green,
          background: Nx.greenSoft,
        ),
      ];
    }
    if (_stage == TripStage.started && _dest != null &&
        metresBetween(me.latitude, me.longitude, _dest!.latitude, _dest!.longitude) <= 150) {
      return [
        const SizedBox(height: 12),
        TripNotice(
          icon: Icons.flag_outlined,
          title: "You're at $_destName",
          text: 'Tap End Trip?',
          color: Nx.green,
          background: Nx.greenSoft,
        ),
      ];
    }
    return const [];
  }

  Widget _passengerCard() {
    return TripCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TripLabel('Passengers · ${_people.length}'),
          if (_people.isEmpty)
            const Text('No passengers on this trip.', style: TextStyle(color: Nx.muted)),
          for (final p in _people) _passengerRow(p),
        ],
      ),
    );
  }

  /// Time left before "Mark No-show": after Arrived AND 5 min after the
  /// Pickup Time, even if the Driver arrived early.
  Duration get _noShowWait {
    final at = DateTime.tryParse(_ride['arrived_at']?.toString() ?? '')?.toLocal();
    if (at == null) return const Duration(minutes: 5);
    final dep = DateTime.tryParse(_ride['departure_time']?.toString() ?? '')?.toLocal();
    final from = dep != null && dep.isAfter(at) ? dep : at;
    final left = from.add(const Duration(minutes: 5)).difference(DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }

  String get _pickupTimeLabel {
    final dep = DateTime.tryParse(_ride['departure_time']?.toString() ?? '')?.toLocal();
    if (dep == null) return 'the Pickup Time';
    final h = dep.hour % 12 == 0 ? 12 : dep.hour % 12;
    return '$h:${dep.minute.toString().padLeft(2, '0')} ${dep.hour < 12 ? 'AM' : 'PM'}';
  }

  /// Check the Car: booking id → 'correct' / 'wrong' (null = not yet).
  Map<String, String?> _carChecks = {};

  Future<void> _loadCarChecks() async {
    try {
      final rows = await Supabase.instance.client
          .from('bookings')
          .select('id, car_check')
          .eq('ride_id', widget.rideId)
          .eq('status', 'accepted');
      if (!mounted) return;
      setState(() => _carChecks = {
            for (final r in List<Map<String, dynamic>>.from(rows))
              r['id'].toString(): r['car_check']?.toString(),
          });
    } catch (e) {
      debugPrint('Car checks: $e');
    }
  }

  /// Every Passenger who is not a No-show tapped Correct Car.
  bool get _allCarsChecked =>
      _carChecks.isNotEmpty && _carChecks.values.every((v) => v == 'correct');
  bool get _carWrong => _carChecks.values.any((v) => v == 'wrong');

  Future<void> _markNoShow(Map<String, dynamic> p) async {
    final id = p['booking_id'].toString();
    final name = p['name']?.toString() ?? 'Passenger';
    final first = name.split(' ').first;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Mark $first as No-show?'),
        content: Text(
          "$first won't pay for this trip and gets a No-show on their record. "
          'Use this only if they did not come after you waited 5 minutes.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Keep Waiting')),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: Nx.red),
            child: const Text('Mark No-show'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _marking.add(id));
    try {
      await _trip.markNoShow(id);
      _people = await _trip.passengers(widget.rideId);
      if (mounted) nxSuccess(context, '$first Marked as No-show. No fare for this seat.');
    } catch (e) {
      if (mounted) nxError(context, tripErrorText(e, fallback: 'Could not mark the No-show. Please try again.'));
    } finally {
      if (mounted) setState(() => _marking.remove(id));
    }
  }

  Widget _passengerRow(Map<String, dynamic> p) {
    final row = _passengerMain(p);
    final uid = p['passenger_id'].toString();
    final noShow = p['booking_status']?.toString() == 'no_show';
    if (noShow) {
      return Opacity(opacity: 0.55, child: row);
    }
    if (_stage != TripStage.arrived || _here.contains(uid)) return row;
    final wait = _noShowWait;
    final busy = _marking.contains(p['booking_id'].toString());
    final mm = wait.inMinutes;
    final ss = (wait.inSeconds % 60).toString().padLeft(2, '0');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row,
        Padding(
          padding: const EdgeInsets.only(left: 50, bottom: 4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: wait > Duration.zero || busy ? null : () => _markNoShow(p),
              icon: busy
                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.person_off_outlined, size: 18),
              label: Text(wait > Duration.zero ? 'Mark No-show in $mm:$ss' : 'Mark No-show'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Nx.red,
                side: BorderSide(color: wait > Duration.zero ? Nx.border : Nx.red),
                visualDensity: VisualDensity.compact,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _passengerMain(Map<String, dynamic> p) {
    final uid = p['passenger_id'].toString();
    final name = p['name']?.toString() ?? 'Passenger';
    final noShow = p['booking_status']?.toString() == 'no_show';
    final (chip, fg, bg) = noShow ? ('No-show', Nx.red, Nx.redSoft) : switch (_stage) {
      TripStage.started || TripStage.completed => ('On Board', Nx.green, Nx.greenSoft),
      TripStage.arrived => _here.contains(uid)
          ? ('Here', Nx.green, Nx.greenSoft)
          : ('Coming', Nx.amber, Nx.amberSoft),
      _ => ('Pickup', Nx.purple, Nx.purpleSoft),
    };
    final chipWidget = NxPill(chip, color: fg, background: bg);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          NxAvatar(name: name, size: 40, photoUrl: p['avatar_url']?.toString()),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Nx.ink),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        _pickupName,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: Nx.muted),
                      ),
                    ),
                    const SizedBox(width: 6),
                    PayChip(p['payment_status']?.toString()),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          _stage == TripStage.arrived && !noShow
              ? Semantics(
                  button: true,
                  label: 'Mark $name as ${_here.contains(uid) ? 'coming' : 'here'}',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => setState(() {
                      _here.contains(uid) ? _here.remove(uid) : _here.add(uid);
                    }),
                    child: chipWidget,
                  ),
                )
              : chipWidget,
          IconButton(
            tooltip: 'Chat with $name',
            icon: const Icon(Icons.chat_bubble_outline_rounded, color: Nx.pink, size: 20),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => ChatScreen(
                  bookingId: p['booking_id'].toString(),
                  otherUserName: name,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _bigButton() {
    final (label, icon) = switch (_stage) {
      TripStage.scheduled => ('Start Trip', Icons.play_arrow_rounded),
      TripStage.onTheWay => ("I've Arrived", Icons.place_rounded),
      TripStage.arrived => ('Start Trip', Icons.play_arrow_rounded),
      TripStage.started => ('End Trip', Icons.flag_rounded),
      _ => ('Trip Ended', Icons.check_rounded),
    };
    return NxBottomBar(
      child: ElevatedButton.icon(
        style: nxPrimaryButton(),
        onPressed: _busy ||
                _stage.isOver ||
                (_stage == TripStage.arrived && (!_allCarsChecked || _carWrong))
            ? null
            : _next,
        icon: _busy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
              )
            : Icon(icon, size: 22),
        label: Text(label),
      ),
    );
  }
}
