import 'dart:async';
import '../../../core/services/booking_watch.dart';
import '../../../core/services/time_rules.dart';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/config/maps_config.dart';
import '../../../core/services/route_distance_service.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../chat/screens/chat_screen.dart';
import '../../chat/services/chat_service.dart';
import '../../drivers/screens/driver_profile_screen.dart';
import '../../rides/screens/find_ride_screen.dart';
import '../../safety/emergency_contact.dart';
import '../../sustainability/widgets/eco_verified_badge.dart';
import '../../trip/screens/booking_confirmed_screen.dart';
import '../../trip/screens/trip_arrived_screen.dart';
import '../../trip/trip_service.dart';
import '../../trip/trip_widgets.dart';
import '../services/tracking_service.dart';
import '../trip_trail.dart';
import '../../../core/widgets/nx_snackbar.dart';

/// Passenger Live trip (canvas "Live trip"): the driver's car on the map,
/// trip steps, ETA, chat / call / share trip, SOS.
class TrackRideScreen extends StatefulWidget {
  const TrackRideScreen({super.key, required this.bookingId});

  final String bookingId;

  @override
  State<TrackRideScreen> createState() => _TrackRideScreenState();
}

class _TrackRideScreenState extends State<TrackRideScreen>
    with SingleTickerProviderStateMixin {
  static const _ksas = LatLng(3.7090, 101.5320);
  static final Set<String> _autoAsked =
      {}; // auto share asked once per booking per app run

  /// No location update for this long → "Location Paused".
  static const _pauseAfter = Duration(seconds: 45);

  final _service = TrackingService();
  final _trip = TripService();
  final _filter = LocationFilter();
  final _etaThrottle = EtaThrottle();
  GoogleMapController? _map;

  Map<String, dynamic> _info = {};
  Map<String, dynamic> _ride = {}; // rides row (trip_status)
  Map<String, dynamic>? _profile; // driver public profile (photo, eco)
  String? _paymentStatus;
  bool _loading = true;
  String? _error;
  Map<String, dynamic>? _driver;
  Position? _me;
  String? _sharedWith;
  bool _mapReady = false;
  bool _fitted = false;
  bool _leaving = false;
  TripEta? _eta;

  // Where the driver has been on this trip: faded dashed line + "Started".
  final _trail = TripTrail();
  BitmapDescriptor? _startIcon;
  String _startIconText = '';
  static const _trailColor = Color(0xFF6B2D6F);

  // Ride route from Google Routes (cached once per place pair).
  List<LatLng> _route = const [];
  LatLng? _pickupPoint;
  LatLng? _destPoint;

  // Car marker animation between two accepted points.
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..addListener(_tick);
  LatLng? _from;
  LatLng? _to;
  LatLng? _shown;

  StreamSubscription<Map<String, dynamic>?>? _sub;
  StreamSubscription<Map<String, dynamic>?>? _rideSub;
  Timer? _ticker;
  Timer? _meTimer;
  Timer? _pollTimer; // backup when live updates do not arrive

  String get _first =>
      firstName(_info['driver_name']?.toString(), 'Your Driver');
  TripStage get _stage => tripStageOf(_ride.isEmpty ? _info : _ride);

  // ------------------------------------------------ Item 54: car + late Driver
  String? _carCheck; // 'correct' | 'wrong' | null
  bool _carBusy = false;
  bool _lateBusy = false;

  Future<void> _confirmCar(bool ok) async {
    setState(() => _carBusy = true);
    try {
      await Supabase.instance.client
          .rpc('confirm_car', params: {'p_booking': widget.bookingId, 'p_ok': ok});
      if (!mounted) return;
      setState(() => _carCheck = ok ? 'correct' : 'wrong');
      if (ok) {
        nxSuccess(context, 'Car Checked. $_first can now Start the Trip.');
      } else {
        nxError(context, "Don't get in. NexRide Admin was alerted and the Trip can't start. Press SOS if you feel unsafe.");
      }
    } catch (e) {
      debugPrint('confirm_car: $e');
      if (mounted) nxError(context, tripErrorText(e, fallback: 'Could not save. Please try again.'));
    } finally {
      if (mounted) setState(() => _carBusy = false);
    }
  }

  /// Driver hasn't tapped Arrived 15 min after the Pickup Time.
  bool get _driverLate {
    if (_stage != TripStage.scheduled && _stage != TripStage.onTheWay) return false;
    final dep = DateTime.tryParse((_ride['departure_time'] ?? _info['departure_time'])?.toString() ?? '')?.toLocal();
    return TimeRules.driverLate(dep);
  }

  Future<void> _lateAction(String action) async {
    setState(() => _lateBusy = true);
    try {
      await Supabase.instance.client
          .rpc('driver_late_action', params: {'p_booking': widget.bookingId, 'p_action': action});
      if (!mounted) return;
      nxSuccess(
        context,
        action == 'cancel'
            ? 'Booking Cancelled for Free. We are showing you other rides.'
            : 'Driver No-show Reported. No fare charged. NexRide Admin will review it.',
      );
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => const FindRideScreen()));
    } catch (e) {
      debugPrint('driver_late_action: $e');
      if (mounted) nxError(context, tripErrorText(e, fallback: 'Something went wrong. Please try again.'));
    } finally {
      if (mounted) setState(() => _lateBusy = false);
    }
  }

  Widget? _item54Box() {
    if (_stage == TripStage.arrived && _carCheck != 'correct') {
      final wrong = _carCheck == 'wrong';
      final color = (_info['vehicle_color'] ?? '').toString();
      final model = (_info['vehicle_model'] ?? '').toString();
      final plate = (_info['plate'] ?? '').toString();
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: wrong ? Nx.redSoft : const Color(0xFFFEF6E0),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: wrong ? Nx.red : const Color(0xFFFDE7B0)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              wrong
                  ? "Don't get in. NexRide Admin was alerted and the Trip can't start. Press SOS if you feel unsafe."
                  : 'Check the Car before you get in. Is it a ${'$color $model'.trim()} with plate $plate?',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: wrong ? Nx.red : const Color(0xFFA16207),
                height: 1.35,
              ),
            ),
            if (!wrong) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _carBusy ? null : () => _confirmCar(false),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Nx.red,
                        side: const BorderSide(color: Nx.red),
                      ),
                      child: const Text('Not This Car'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: _carBusy ? null : () => _confirmCar(true),
                      style: ElevatedButton.styleFrom(backgroundColor: Nx.green, foregroundColor: Colors.white),
                      child: const Text('Correct Car'),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      );
    }
    if (_driverLate) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Nx.redSoft,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Nx.red),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              TimeRules.isStrict
                  ? 'Driver is more than 15 min late.'
                  : 'Driver not here yet?',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Nx.red),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _lateBusy ? null : () => _lateAction('cancel'),
                    style: OutlinedButton.styleFrom(foregroundColor: Nx.ink, side: const BorderSide(color: Nx.border)),
                    child: const Text('Cancel for Free'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton(
                    onPressed: _lateBusy ? null : () => _lateAction('report'),
                    style: ElevatedButton.styleFrom(backgroundColor: Nx.red, foregroundColor: Colors.white),
                    child: const Text('Report Driver No-show', textAlign: TextAlign.center),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }
    return null;
  }
  String get _pickupName => chatPlace(_info['pickup']?.toString());
  String get _destName => chatPlace(_info['destination']?.toString());
  bool get _toPickup => _stage != TripStage.started;

  @override
  void initState() {
    super.initState();
    _load();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _driver != null) setState(() {});
    });
    _meTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _updateMe(ask: false),
    );
  }

  late final _watch = BookingWatch(_refreshMine);

  /// My fare / Pickup / Drop changed (someone joined or cancelled).
  Future<void> _refreshMine() async {
    try {
      final info = await _service.trackInfo(widget.bookingId);
      if (!mounted || info.isEmpty) return;
      setState(() => _info = {
            ..._info,
            for (final k in const ['fare', 'pickup', 'destination'])
              if (info[k] != null) k: info[k],
          });
    } catch (_) {}
  }

  @override
  void dispose() {
    _watch.stop();
    _sub?.cancel();
    _rideSub?.cancel();
    _ticker?.cancel();
    _meTimer?.cancel();
    _pollTimer?.cancel();
    _anim.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final info = await _service.trackInfo(widget.bookingId);
      if (!mounted) return;
      if (info.isEmpty) {
        setState(() {
          _error = 'This ride could not be found.';
          _loading = false;
        });
        return;
      }
      setState(() {
        _info = info;
        _loading = false;
      });
      _watch.watch('id', widget.bookingId);
      final rideId = info['ride_id']?.toString();
      if (rideId != null) {
        await _trail.load(rideId);
        _syncTrail();
        _loadRoute(rideId);
        _loadExtras(rideId);
        _rideSub = _trip.watchRide(rideId).listen((row) {
          if (row == null || !mounted) return;
          setState(() => _ride = {..._ride, ...row});
          _syncTrail();
          _checkDone();
        }, onError: (e) => debugPrint('Live ride status: $e'));
        _sub = _service
            .watchDriver(rideId)
            .listen(
              _applyDriver,
              onError: (e) => debugPrint('Live driver location: $e'),
            );
        // Also read the latest position every 10 s, so the marker still
        // moves if the live connection drops.
        _pollTimer = Timer.periodic(const Duration(seconds: 10), (_) async {
          try {
            final d = await _service.latestDriver(rideId);
            if (d != null) _applyDriver(d);
          } catch (_) {}
        });
      }
      await _updateMe(ask: true);
      _maybeAutoShare();
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Could not load this ride. Check your connection.';
          _loading = false;
        });
      }
    }
  }

  /// Trip status, payment status and the driver's photo / eco badge.
  Future<void> _loadExtras(String rideId) async {
    try {
      final r = await _trip.ride(rideId);
      if (r != null && mounted) setState(() => _ride = {...r, ..._ride});
      _syncTrail();
      _checkDone();
    } catch (e) {
      debugPrint('Trip ride: $e');
    }
    try {
      final b = await _trip.myBooking(widget.bookingId);
      if (b != null && mounted) {
        setState(() {
          _paymentStatus = b['payment_status']?.toString();
          _carCheck = b['car_check']?.toString();
        });
      }
    } catch (_) {}
    final driverId = _ride['driver_id']?.toString();
    if (driverId != null) {
      final p = await _trip.driverProfile(driverId);
      if (mounted) setState(() => _profile = p);
    }
  }

  /// Trip ended → "You've arrived".
  void _checkDone() {
    if (_leaving || !mounted || _stage != TripStage.completed) return;
    _leaving = true;
    final rideId = _info['ride_id']?.toString();
    if (rideId != null) TripTrail.clear(rideId); // trail kept only during the trip
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => TripArrivedScreen(bookingId: widget.bookingId),
      ),
    );
  }

  /// New position from ride_locations: drop bad points, animate the car.
  void _applyDriver(Map<String, dynamic>? d) {
    if (!mounted || d == null) return;
    final old = _driver?['updated_at']?.toString() ?? '';
    final now = d['updated_at']?.toString() ?? '';
    if (now.isNotEmpty && now.compareTo(old) <= 0) return;
    if (!_filter.accept(d)) return;
    final p = LatLng(
      (d['lat'] as num).toDouble(),
      (d['lng'] as num).toDouble(),
    );
    setState(() => _driver = d);
    _addTrailPoint(p);
    _from = _shown ?? p;
    _to = p;
    _anim.forward(from: 0);
    _fit();
    _maybeEta(p);
  }

  // ------------------------------------------------------------ trail

  /// Trip started → the trail starts again from the pickup point.
  void _syncTrail() {
    if (!mounted) return;
    final rideId = _info['ride_id']?.toString();
    if (rideId == null) return;
    if (_stage == TripStage.started && _trail.phase != 'trip') {
      final pick = _pickupPoint;
      _trail.restart(
        'trip',
        from: pick == null ? null : TrailPoint(pick.latitude, pick.longitude),
        place: _pickupName,
        at: DateTime.tryParse(_ride['started_at']?.toString() ?? '')?.toLocal(),
      );
      _trail.save(rideId);
      _makeStartIcon();
      setState(() {});
    } else if (_trail.points.isNotEmpty) {
      _makeStartIcon();
    }
  }

  void _addTrailPoint(LatLng p) {
    final rideId = _info['ride_id']?.toString();
    if (rideId == null || !_stage.isLive) return;
    final first = _trail.points.isEmpty;
    if (!_trail.add(TrailPoint(p.latitude, p.longitude))) return;
    if (first) {
      _trail.startPlace ??= _placeNear(p);
      _makeStartIcon();
    }
    _trail.save(rideId);
  }

  /// Pickup / destination name when the point is near one, else null.
  String? _placeNear(LatLng p) {
    final here = TrailPoint(p.latitude, p.longitude);
    final pick = _pickupPoint, dest = _destPoint;
    if (pick != null &&
        trailMetres(here, TrailPoint(pick.latitude, pick.longitude)) < 300) {
      return _pickupName;
    }
    if (dest != null &&
        trailMetres(here, TrailPoint(dest.latitude, dest.longitude)) < 300) {
      return _destName;
    }
    return null;
  }

  String get _startPlaceText => _trail.startPlace ?? 'Start Point';

  String _clock(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  /// "Started · Main Gate, KSAS · 7:02 AM" under a small white dot with a
  /// purple border.
  Future<void> _makeStartIcon() async {
    final at = _trail.startedAt;
    final text = 'Started · $_startPlaceText${at == null ? '' : ' · ${_clock(at)}'}';
    if (text == _startIconText && _startIcon != null) return;
    _startIconText = text;
    try {
      final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
      final icon = await _dotWithLabel(text, dpr);
      if (mounted && text == _startIconText) setState(() => _startIcon = icon);
    } catch (e) {
      debugPrint('Start icon: $e');
    }
  }

  static Future<BitmapDescriptor> _dotWithLabel(String label, double dpr) async {
    final tp = TextPainter(
      text: TextSpan(
        text: label.length > 42 ? '${label.substring(0, 41)}…' : label,
        style: TextStyle(
          fontSize: 11 * dpr,
          fontWeight: FontWeight.w700,
          color: _trailColor,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final dot = 14 * dpr;
    final padH = 7 * dpr, padV = 4 * dpr, gap = 4 * dpr;
    final pillW = tp.width + padH * 2;
    final pillH = tp.height + padV * 2;
    final w = math.max(pillW, dot) + 2;
    final h = dot + gap + pillH + 2;

    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    final cx = w / 2;
    // Dot: white with a purple border.
    c.drawCircle(Offset(cx, dot / 2), dot / 2, Paint()..color = Colors.white);
    c.drawCircle(
      Offset(cx, dot / 2),
      dot / 2 - 1.5 * dpr,
      Paint()
        ..color = _trailColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3 * dpr,
    );
    // Label pill.
    final pill = RRect.fromRectAndRadius(
      Rect.fromLTWH((w - pillW) / 2, dot + gap, pillW, pillH),
      Radius.circular(pillH / 2),
    );
    c.drawRRect(pill, Paint()..color = Colors.white.withValues(alpha: 0.95));
    c.drawRRect(
      pill,
      Paint()
        ..color = _trailColor.withValues(alpha: 0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1 * dpr,
    );
    tp.paint(c, Offset((w - tp.width) / 2, dot + gap + padV));

    final img = await rec.endRecording().toImage(w.ceil(), h.ceil());
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    return BitmapDescriptor.bytes(
      bytes!.buffer.asUint8List(),
      imagePixelRatio: dpr,
    );
  }

  void _tick() {
    final a = _from, b = _to;
    if (a == null || b == null || !mounted) return;
    final t = Curves.easeInOut.transform(_anim.value);
    setState(() {
      _shown = LatLng(
        a.latitude + (b.latitude - a.latitude) * t,
        a.longitude + (b.longitude - a.longitude) * t,
      );
    });
  }

  Future<void> _maybeEta(LatLng car) async {
    final rideId = _info['ride_id']?.toString();
    final target = _toPickup ? _pickupPoint : _destPoint;
    if (rideId == null || !_stage.isLive || _stage == TripStage.arrived) {
      return;
    }
    final key = _toPickup ? 'pickup' : 'dest';
    if (!_etaThrottle.due(car.latitude, car.longitude, key)) return;
    _etaThrottle.mark(car.latitude, car.longitude, key);
    final e = await _trip.eta(
      rideId: rideId,
      toPickup: _toPickup,
      fromLat: car.latitude,
      fromLng: car.longitude,
      toLat: target?.latitude,
      toLng: target?.longitude,
    );
    if (mounted && e != null) setState(() => _eta = e);
  }

  Future<void> _loadRoute(String rideId) async {
    try {
      final r = await _service.ridePlaces(rideId);
      if (r == null) return;
      LatLng? pin(dynamic m) {
        if (m is! Map) return null;
        final lat = (m['latitude'] as num?)?.toDouble();
        final lng = (m['longitude'] as num?)?.toDouble();
        return lat == null || lng == null ? null : LatLng(lat, lng);
      }

      final a = pin(r['pickup']);
      final b = pin(r['destination']);
      final fromId = r['pickup_location_id']?.toString();
      final toId = r['destination_location_id']?.toString();
      RouteDistance? d;
      if (a != null && b != null && fromId != null && toId != null) {
        d = await RouteDistanceService().route(
          fromId,
          toId,
          [a.latitude, a.longitude],
          [b.latitude, b.longitude],
        );
      }
      if (!mounted) return;
      setState(() {
        _pickupPoint = a;
        _destPoint = b;
        final line = d?.polyline;
        _route = line == null || line.isEmpty ? const [] : decodePolyline(line);
      });
    } catch (_) {
      // No route line: the map still shows the driver and you.
    }
  }

  Future<void> _updateMe({required bool ask}) async {
    final p = await currentPosition(ask: ask);
    if (!mounted || p == null) return;
    setState(() => _me = p);
    _fit();
  }

  // ------------------------------------------------------------ map

  /// Car position on the map (animated between accepted points).
  LatLng? get _driverPoint => _shown ?? _to;

  LatLng? get _mePoint =>
      _me == null ? null : LatLng(_me!.latitude, _me!.longitude);

  DateTime? get _updated =>
      DateTime.tryParse(_driver?['updated_at']?.toString() ?? '')?.toLocal();

  bool get _paused {
    final u = _updated;
    return _stage.isLive &&
        (u == null || DateTime.now().difference(u) > _pauseAfter);
  }

  void _fit({bool force = false}) {
    final map = _map;
    if (!_mapReady || map == null || (_fitted && !force)) return;
    final a = _driverPoint;
    final b = _toPickup ? (_mePoint ?? _pickupPoint) : _destPoint;
    if (a != null && b != null) {
      if (metresBetween(a.latitude, a.longitude, b.latitude, b.longitude) <
          60) {
        map.animateCamera(CameraUpdate.newLatLngZoom(a, 17));
      } else {
        map.animateCamera(MapsConfig.fit([a, b], padding: 70)!);
      }
      _fitted = true;
    } else if (a != null || b != null) {
      map.animateCamera(CameraUpdate.newLatLngZoom((a ?? b)!, 16));
      if (a != null) _fitted = true;
    }
  }

  // ------------------------------------------------------------ actions

  String _shareText() {
    final dep = DateTime.tryParse(_info['departure_time']?.toString() ?? '')?.toLocal();
    final car = [_info['vehicle_color'], _info['vehicle_model']]
        .whereType<Object>()
        .map((e) => e.toString())
        .where((e) => e.isNotEmpty)
        .join(' ');
    final plate = _info['plate']?.toString();
    final lines = [
      "I'm on a NexRide carpool (UPSI).",
      'Driver: ${_info['driver_name'] ?? '-'}',
      if (car.isNotEmpty || plate != null)
        'Car: $car${plate != null ? ' ($plate)' : ''}',
      'Ride: ${chatPlace(_info['pickup']?.toString())} → ${chatPlace(_info['destination']?.toString())}'
          '${dep != null ? ', ${nxFriendlyDateTime(dep)}' : ''}',
      if (_me != null)
        'My location now: https://maps.google.com/?q=${_me!.latitude},${_me!.longitude}',
      if (_driverPoint != null)
        'Car location now: https://maps.google.com/?q=${_driverPoint!.latitude},${_driverPoint!.longitude}',
    ];
    return lines.join('\n');
  }

  Future<void> _share({bool auto = false}) async {
    await _updateMe(ask: false);
    if (!mounted) return;
    final name = _info['my_contact_name']?.toString().trim() ?? '';
    final phone = _info['my_contact_phone']?.toString().trim() ?? '';
    final text = _shareText();

    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 22, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                auto ? 'Auto Share Is On' : 'Share Trip',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: Nx.ink,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Sends your driver, car, route and current location.',
                style: TextStyle(fontSize: 13.5, color: Nx.subtle, height: 1.5),
              ),
              const SizedBox(height: 14),
              if (phone.isNotEmpty) ...[
                SizedBox(
                  height: 52,
                  child: ElevatedButton.icon(
                    onPressed: () => Navigator.pop(sheetContext, 'sms'),
                    style: nxPrimaryButton(),
                    icon: const Icon(Icons.sms_outlined, size: 20),
                    label: Text('Send SMS to ${name.isEmpty ? phone : name}'),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              SizedBox(
                height: 52,
                child: OutlinedButton.icon(
                  onPressed: () => Navigator.pop(sheetContext, 'other'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Nx.purple,
                    side: const BorderSide(color: Nx.purple, width: 1.5),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    textStyle: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  icon: const Icon(Icons.share_outlined, size: 20),
                  label: const Text('Share with WhatsApp or other apps'),
                ),
              ),
              if (phone.isEmpty) ...[
                const SizedBox(height: 10),
                const Text(
                  'Tip: add an emergency contact in Profile → Ride preferences to send it in one tap.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: Nx.muted),
                ),
              ],
              TextButton(
                onPressed: () => Navigator.pop(sheetContext),
                style: TextButton.styleFrom(
                  foregroundColor: Nx.subtle,
                  minimumSize: const Size.fromHeight(46),
                ),
                child: const Text(
                  'Cancel',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (choice == 'sms') {
      final ok = await launchUrl(
        Uri.parse('sms:$phone?body=${Uri.encodeComponent(text)}'),
      );
      if (!ok) {
        _toast('Could not open SMS.');
        return;
      }
      if (mounted) setState(() => _sharedWith = name.isEmpty ? phone : name);
    } else if (choice == 'other') {
      final r = await SharePlus.instance.share(
        ShareParams(text: text, subject: 'My NexRide trip'),
      );
      if (mounted && r.status != ShareResultStatus.dismissed) {
        setState(() => _sharedWith = 'your contact');
      }
    }
  }

  void _maybeAutoShare() {
    final live = _info['started_at'] != null && _info['completed_at'] == null;
    if (_info['auto_share'] == true &&
        live &&
        !_autoAsked.contains(widget.bookingId)) {
      _autoAsked.add(widget.bookingId);
      _share(auto: true);
    }
  }

  void _toast(String m) {
    if (!mounted) return;
    showAppSnack(context, m, success: false); // only problems use this
  }

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;

    return Scaffold(
      backgroundColor: Nx.page,
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: Nx.purple))
          : _error != null
          ? _errorView()
          : ListView(
              padding: EdgeInsets.zero,
              children: [
                SizedBox(
                  height: 400,
                  child: Stack(
                    children: [
                      Positioned.fill(child: _mapView()),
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
                        child: SosButton(
                          rideId: _info['ride_id']?.toString(),
                          compact: true,
                        ),
                      ),
                      Positioned(
                        top: top + 58,
                        left: 16,
                        right: 16,
                        child: _liveBar(),
                      ),
                      Positioned(
                        right: 16,
                        bottom: 36,
                        child: Material(
                          color: Colors.white,
                          shape: const CircleBorder(),
                          elevation: 3,
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: () => _fit(force: true),
                            child: const SizedBox(
                              width: 44,
                              height: 44,
                              child: Icon(
                                Icons.my_location_rounded,
                                color: Nx.purple,
                                size: 20,
                                semanticLabel: 'Re-centre map',
                              ),
                            ),
                          ),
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
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(24),
                      ),
                    ),
                    padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _statusCard(),
                        const SizedBox(height: 12),
                        if (_item54Box() case final box?) ...[
                          box,
                          const SizedBox(height: 12),
                        ],
                        _driverCard(),
                        const SizedBox(height: 12),
                        _summaryCard(),
                        const SizedBox(height: 12),
                        const Row(
                          children: [
                            Icon(
                              Icons.lock_outline_rounded,
                              size: 14,
                              color: Nx.faint,
                            ),
                            SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'Location is shared only with passengers on this ride, until it ends.',
                                style: TextStyle(fontSize: 12, color: Nx.muted),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _mapView() {
    final d = _driverPoint;
    final me = _mePoint;
    final purple = BitmapDescriptor.defaultMarkerWithHue(MapsConfig.purpleHue);
    return GoogleMap(
      initialCameraPosition: CameraPosition(target: d ?? me ?? _ksas, zoom: 15),
      style: MapsConfig.lightStyle,
      myLocationEnabled: me != null, // blue dot = you
      myLocationButtonEnabled: false,
      mapToolbarEnabled: false,
      zoomControlsEnabled: false,
      compassEnabled: false,
      onMapCreated: (c) {
        _map = c;
        _mapReady = true;
        _fit();
      },
      polylines: {
        // Already driven: faded dashed purple, under the route ahead.
        if (_trail.points.length > 1)
          Polyline(
            polylineId: const PolylineId('trail'),
            points: [
              for (final t in _trail.points) LatLng(t.lat, t.lng),
              ?d,
            ],
            color: _trailColor.withValues(alpha: 0.45),
            width: 4,
            zIndex: 0,
            patterns: [PatternItem.dash(14), PatternItem.gap(10)],
          ),
        if (_route.length > 1)
          Polyline(
            polylineId: const PolylineId('route'),
            points: _route,
            color: MapsConfig.purple,
            width: 5,
            zIndex: 1,
          ),
      },
      markers: {
        if (_trail.start != null && _startIcon != null)
          Marker(
            markerId: const MarkerId('trail_start'),
            position: LatLng(_trail.start!.lat, _trail.start!.lng),
            icon: _startIcon!,
            anchor: const Offset(0.5, 0.12),
            zIndexInt: 1,
          ),
        if (_pickupPoint != null)
          Marker(
            markerId: const MarkerId('pickup'),
            position: _pickupPoint!,
            icon: purple,
            alpha: 0.75,
            infoWindow: InfoWindow(title: 'Pickup', snippet: _pickupName),
          ),
        if (_destPoint != null)
          Marker(
            markerId: const MarkerId('destination'),
            position: _destPoint!,
            icon: BitmapDescriptor.defaultMarkerWithHue(
              BitmapDescriptor.hueRed,
            ),
            alpha: 0.75,
            infoWindow: InfoWindow(title: 'Destination', snippet: _destName),
          ),
        if (d != null)
          Marker(
            markerId: const MarkerId('driver'),
            position: d,
            icon: BitmapDescriptor.defaultMarkerWithHue(
              BitmapDescriptor.hueViolet,
            ),
            rotation: (_driver?['heading'] as num?)?.toDouble() ?? 0,
            flat: true,
            anchor: const Offset(0.5, 0.5),
            zIndexInt: 2,
            infoWindow: InfoWindow(title: _first, snippet: 'Driver'),
          ),
      },
    );
  }

  Widget _liveBar() {
    final u = _updated;
    if (!_stage.isLive) {
      final over = _stage.isOver;
      return LiveBar(
        dot: over ? Nx.faint : Nx.amber,
        title: over ? 'Trip Ended' : 'Not Started Yet',
        sub: over
            ? 'Location sharing has stopped'
            : 'Tracking starts when $_first taps Start Trip',
      );
    }
    if (_paused) {
      return LiveBar(
        dot: Nx.amber,
        title: 'Location Paused',
        sub: u == null ? 'Waiting for $_first\'s phone' : 'Last seen ${agoLabel(u)}',
      );
    }
    final what = switch (_stage) {
      TripStage.arrived => '$_first is at pickup',
      TripStage.started => _eta == null
          ? 'Heading to $_destName'
          : 'Arriving in ${_eta!.minutes} min',
      _ => _eta == null
          ? '$_first is on the way'
          : '$_first arriving in ${_eta!.minutes} min',
    };
    return LiveBar(
      dot: Nx.green,
      title: 'Live · $what',
      sub: 'Updated ${agoLabel(u!)}',
    );
  }

  Widget _statusCard() {
    final dep = DateTime.tryParse(_info['departure_time']?.toString() ?? '')?.toLocal();
    final car = _driverPoint;
    final target = _toPickup ? _pickupPoint : _destPoint;
    double? metres = _eta?.metres;
    if (metres == null && car != null && target != null) {
      metres = metresBetween(
        car.latitude,
        car.longitude,
        target.latitude,
        target.longitude,
      );
    }
    final mins = _eta?.minutes ?? (metres == null ? null : etaMinutes(metres));

    final (String title, String sub) = switch (_stage) {
      TripStage.scheduled => (
        "$_first Hasn't Left Yet",
        'Leaves ${dep != null ? nxFriendlyDateTime(dep.toLocal()) : 'soon'} from $_pickupName.',
      ),
      TripStage.onTheWay => (
        mins == null ? '$_first Is on the Way' : 'Arriving in $mins min',
        metres == null
            ? 'Pickup at $_pickupName'
            : '${distanceLabel(metres)} away · Pickup at $_pickupName',
      ),
      TripStage.arrived => (
        '$_first Has Arrived',
        'Meet at $_pickupName${_carText().isEmpty ? '' : ' · ${_carText()}'}',
      ),
      TripStage.started => (
        mins == null ? 'On the Way to $_destName' : 'At $_destName in $mins min',
        metres == null ? 'Enjoy the ride.' : '${distanceLabel(metres)} to go',
      ),
      TripStage.completed => ("You've Arrived", 'Thanks for riding with $_first.'),
      _ => ('Trip Cancelled', 'This trip will not go ahead.'),
    };

    final u = _updated;
    return TripCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TripTimeline(stage: _stage),
          const SizedBox(height: 16),
          Semantics(
            liveRegion: true,
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: Nx.ink,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            sub,
            style: const TextStyle(
              fontSize: 13.5,
              color: Nx.subtle,
              height: 1.4,
            ),
          ),
          if (_stage.isLive && _trail.points.isNotEmpty) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                const Icon(Icons.route_rounded, size: 15, color: _trailColor),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'From $_startPlaceText · ${_trail.km.toStringAsFixed(1)} KM driven',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: _trailColor,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (_paused) ...[
            const SizedBox(height: 12),
            TripNotice(
              icon: Icons.pause_circle_outline_rounded,
              title: 'Location Paused',
              text:
                  '${u == null ? 'No location from $_first yet.' : 'Last seen ${agoLabel(u)}.'} '
                  'Trip status still updates. Use Chat if you need $_first.',
              color: Nx.amber,
              background: Nx.amberSoft,
            ),
          ],
        ],
      ),
    );
  }

  String _carText() {
    final car = [_info['vehicle_color'], _info['vehicle_model']]
        .whereType<Object>()
        .map((e) => e.toString())
        .where((e) => e.isNotEmpty)
        .join(' ');
    final plate = _info['plate']?.toString() ?? '';
    return [car, plate].where((e) => e.isNotEmpty).join(' ');
  }

  Widget _driverCard() {
    final name = _info['driver_name']?.toString() ?? 'Driver';
    final tint = chatTint(name);
    final driverId = _ride['driver_id']?.toString();
    final stars = (_info['avg_stars'] as num?)?.toDouble();
    final count = (_info['rating_count'] as num?)?.toInt() ?? 0;
    final details =
        [
              _info['vehicle_model'],
              _info['vehicle_color'],
              count >= 3 && stars != null
                  ? '★ ${stars.toStringAsFixed(1)}'
                  : 'New Driver',
            ]
            .whereType<Object>()
            .map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .join(' · ');
    final plate = _info['plate']?.toString();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: Nx.cardBox(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: driverId == null
                ? null
                : () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => DriverProfileScreen(driverId: driverId),
                    ),
                  ),
            child: Row(
              children: [
                NxAvatar(
                  name: name,
                  size: 48,
                  background: tint.$1,
                  color: tint.$2,
                  photoUrl: _profile?['avatar_url']?.toString(),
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
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: Nx.ink,
                              ),
                            ),
                          ),
                          if (driverId != null) ...[
                            const SizedBox(width: 6),
                            EcoVerifiedBadge(driverId: driverId),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        details,
                        style: const TextStyle(fontSize: 12.5, color: Nx.muted),
                      ),
                    ],
                  ),
                ),
                if (plate != null && plate.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: Nx.ink, width: 1.5),
                    ),
                    child: Text(
                      plate,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.8,
                        color: Nx.ink,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TripAction(
                  icon: Icons.chat_bubble_outline_rounded,
                  label: 'Chat',
                  color: Nx.pink,
                  background: Nx.pinkSoft,
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => ChatScreen(
                          bookingId: widget.bookingId,
                          otherUserName: name,
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TripAction(
                  icon: Icons.share_outlined,
                  label: 'Share Trip',
                  color: Nx.purple,
                  background: Nx.purpleSoft,
                  onTap: _share,
                ),
              ),
            ],
          ),
          if (_sharedWith != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Nx.greenSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Icon(Icons.check_rounded, size: 16, color: Nx.green),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Color(0xFF14532D),
                        ),
                        children: [
                          const TextSpan(text: 'Trip details sent to '),
                          TextSpan(
                            text: _sharedWith,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const TextSpan(
                            text:
                                '. Share again later to send a newer location.',
                          ),
                        ],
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

  /// Route + fare + paid status + Details → Booking confirmed.
  Widget _summaryCard() {
    final dep = DateTime.tryParse(_info['departure_time']?.toString() ?? '')?.toLocal();
    final fare = (_info['fare'] as num?)?.toDouble();
    return TripCard(
      padding: 14,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.route_outlined, size: 18, color: Nx.purple),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '$_pickupName → $_destName'
                  '${dep != null ? ' · ${chatTime(dep.toLocal())}' : ''}',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Nx.ink,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              if (fare != null)
                Text(
                  'RM ${fare.toStringAsFixed(2)}',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: Nx.teal,
                  ),
                ),
              const SizedBox(width: 8),
              PayChip(_paymentStatus),
              const Spacer(),
              TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        BookingConfirmedScreen(bookingId: widget.bookingId),
                  ),
                ),
                style: TextButton.styleFrom(foregroundColor: Nx.purple),
                child: const Text(
                  'Details',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _errorView() => SafeArea(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const NxTint(
            icon: Icons.wifi_off_rounded,
            color: Nx.purple,
            background: Nx.purpleSoft,
            size: 52,
            iconSize: 26,
            radius: 16,
          ),
          const SizedBox(height: 12),
          Text(
            _error!,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 15, color: Nx.ink),
          ),
          const SizedBox(height: 16),
          TextButton(
            onPressed: () => Navigator.of(context).maybePop(),
            child: const Text('Go Back'),
          ),
        ],
      ),
    ),
  );
}
