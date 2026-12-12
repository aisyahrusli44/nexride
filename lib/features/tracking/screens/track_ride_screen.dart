import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/config/maps_config.dart';
import '../../../core/services/route_distance_service.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../chat/screens/chat_screen.dart';
import '../../chat/services/chat_service.dart';
import '../../safety/emergency_contact.dart';
import '../services/tracking_service.dart';
import '../../../core/widgets/nx_snackbar.dart';

/// Rider: see where the driver is, chat, call, share trip, SOS.
class TrackRideScreen extends StatefulWidget {
  const TrackRideScreen({super.key, required this.bookingId});

  final String bookingId;

  @override
  State<TrackRideScreen> createState() => _TrackRideScreenState();
}

class _TrackRideScreenState extends State<TrackRideScreen> {
  static const _ksas = LatLng(3.7090, 101.5320);
  static final Set<String> _autoAsked =
      {}; // auto share asked once per booking per app run

  final _service = TrackingService();
  GoogleMapController? _map;

  Map<String, dynamic> _info = {};
  bool _loading = true;
  String? _error;
  Map<String, dynamic>? _driver;
  Position? _me;
  String? _sharedWith;
  bool _mapReady = false;
  bool _fitted = false;

  // Ride route from Google Routes (cached once per place pair).
  List<LatLng> _route = const [];
  LatLng? _pickupPoint;
  LatLng? _destPoint;

  StreamSubscription<Map<String, dynamic>?>? _sub;
  Timer? _ticker;
  Timer? _meTimer;
  Timer? _pollTimer; // backup when live updates do not arrive

  String get _first =>
      (_info['driver_name']?.toString() ?? 'Your driver').split(' ').first;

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

  @override
  void dispose() {
    _sub?.cancel();
    _ticker?.cancel();
    _meTimer?.cancel();
    _pollTimer?.cancel();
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
      final rideId = info['ride_id']?.toString();
      if (rideId != null) {
        _loadRoute(rideId);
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

  /// Shows the driver's position unless we already have a newer one.
  void _applyDriver(Map<String, dynamic>? d) {
    if (!mounted) return;
    final old = _driver?['updated_at']?.toString() ?? '';
    final now = d?['updated_at']?.toString() ?? '';
    if (d != null && now.isNotEmpty && now.compareTo(old) < 0) return;
    setState(() => _driver = d);
    _fit();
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

  LatLng? get _driverPoint {
    final d = _driver;
    if (d == null) return null;
    final lat = (d['lat'] as num?)?.toDouble();
    final lng = (d['lng'] as num?)?.toDouble();
    return lat == null || lng == null ? null : LatLng(lat, lng);
  }

  LatLng? get _mePoint =>
      _me == null ? null : LatLng(_me!.latitude, _me!.longitude);

  void _fit({bool force = false}) {
    final map = _map;
    if (!_mapReady || map == null || (_fitted && !force)) return;
    final a = _driverPoint;
    final b = _mePoint;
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

  Future<void> _call() async {
    final phone = _info['driver_phone']?.toString().trim() ?? '';
    if (phone.isEmpty) {
      _toast('$_first has not added a phone number. Use Chat instead.');
      return;
    }
    if (!await launchUrl(Uri(scheme: 'tel', path: phone))) {
      _toast('Could not open the phone app.');
    }
  }

  String _shareText() {
    final dep = DateTime.tryParse(_info['departure_time']?.toString() ?? '');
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
                auto ? 'Auto share is on' : 'Share trip',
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
                        child: Material(
                          color: Colors.white,
                          shape: const CircleBorder(),
                          elevation: 3,
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: () => Navigator.of(context).maybePop(),
                            child: const SizedBox(
                              width: 44,
                              height: 44,
                              child: Icon(
                                Icons.arrow_back_rounded,
                                color: Nx.ink,
                                size: 20,
                                semanticLabel: 'Back',
                              ),
                            ),
                          ),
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
                        _driverCard(),
                        const SizedBox(height: 12),
                        _rideCard(),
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
        if (_route.length > 1)
          Polyline(
            polylineId: const PolylineId('route'),
            points: _route,
            color: MapsConfig.purple,
            width: 5,
          ),
        if (d != null && me != null)
          Polyline(
            polylineId: const PolylineId('driver_me'),
            points: [d, me],
            color: MapsConfig.purple.withValues(alpha: 0.55),
            width: 3,
            patterns: [PatternItem.dash(14), PatternItem.gap(10)],
          ),
      },
      markers: {
        if (_pickupPoint != null)
          Marker(
            markerId: const MarkerId('pickup'),
            position: _pickupPoint!,
            icon: purple,
            alpha: 0.75,
            infoWindow: InfoWindow(
              title: 'Pickup',
              snippet: chatPlace(_info['pickup']?.toString()),
            ),
          ),
        if (_destPoint != null)
          Marker(
            markerId: const MarkerId('destination'),
            position: _destPoint!,
            icon: BitmapDescriptor.defaultMarkerWithHue(
              BitmapDescriptor.hueRed,
            ),
            alpha: 0.75,
            infoWindow: const InfoWindow(title: 'Destination'),
          ),
        if (d != null)
          Marker(
            markerId: const MarkerId('driver'),
            position: d,
            icon: purple,
            zIndexInt: 2,
            infoWindow: InfoWindow(title: _first, snippet: 'Driver'),
          ),
      },
    );
  }

  Widget _statusCard() {
    final completed = _info['completed_at'] != null;
    final started = _info['started_at'] != null;
    final dep = DateTime.tryParse(_info['departure_time']?.toString() ?? '');
    final pickup = chatPlace(_info['pickup']?.toString());

    (String, Color, Color) look;
    String title;
    String sub;

    if (completed) {
      look = ('Ride ended', const Color(0xFF3F3F46), const Color(0xFFF4F4F5));
      title = 'Ride completed';
      sub = 'Location sharing has stopped. Remember to pay and rate $_first.';
    } else if (!started) {
      look = ('Not started', Nx.amber, Nx.amberSoft);
      title = "$_first hasn't left yet";
      sub =
          'Leaves ${dep != null ? nxFriendlyDateTime(dep) : 'soon'} from $pickup. Tracking starts when $_first taps "I\'m on my way".';
    } else if (_driverPoint == null) {
      look = ('Waiting for location', Nx.amber, Nx.amberSoft);
      title = '$_first is on the way';
      sub = "Their location shows here once $_first's phone shares it.";
    } else {
      final updated = DateTime.tryParse(
        _driver?['updated_at']?.toString() ?? '',
      )?.toLocal();
      final age = updated == null ? null : DateTime.now().difference(updated);
      if (age == null || age.inMinutes >= 2) {
        look = (
          'Last seen ${age == null ? '' : '${age.inMinutes} min ago'}',
          Nx.amber,
          Nx.amberSoft,
        );
      } else {
        look = (
          'Live · updated ${age.inSeconds < 1 ? 1 : age.inSeconds}s ago',
          Nx.green,
          Nx.greenSoft,
        );
      }
      final me = _mePoint;
      if (me == null) {
        title = '$_first is on the way';
        sub = 'Turn on location to see how far away $_first is.';
      } else {
        final d = _driverPoint!;
        final m = metresBetween(
          d.latitude,
          d.longitude,
          me.latitude,
          me.longitude,
        );
        if (m < 80) {
          title = '$_first has arrived';
          sub = 'Look for the car at $pickup.';
        } else {
          final eta = etaMinutes(m);
          title = '$_first is $eta min away';
          sub =
              '${distanceLabel(m)} from you · arriving ~${chatTime(DateTime.now().add(Duration(minutes: eta)))}';
        }
      }
    }

    final (pill, pillFg, pillBg) = look;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: Nx.cardBox(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: pillBg,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: pillFg,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  pill,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: pillFg,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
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
        ],
      ),
    );
  }

  Widget _driverCard() {
    final name = _info['driver_name']?.toString() ?? 'Driver';
    final tint = chatTint(name);
    final stars = (_info['avg_stars'] as num?)?.toDouble();
    final count = (_info['rating_count'] as num?)?.toInt() ?? 0;
    final details =
        [
              _info['vehicle_model'],
              _info['vehicle_color'],
              count >= 3 && stars != null
                  ? '★ ${stars.toStringAsFixed(1)}'
                  : 'New driver',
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
          Row(
            children: [
              NxAvatar(
                name: name,
                size: 48,
                background: tint.$1,
                color: tint.$2,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Nx.ink,
                      ),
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
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _action(
                  Icons.chat_bubble_outline_rounded,
                  'Chat',
                  Nx.pink,
                  Nx.pinkSoft,
                  () {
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
                child: _action(
                  Icons.call_outlined,
                  'Call',
                  Nx.teal,
                  Nx.tealSoft,
                  _call,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _action(
                  Icons.share_outlined,
                  'Share trip',
                  Nx.purple,
                  Nx.purpleSoft,
                  _share,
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

  Widget _action(
    IconData icon,
    String label,
    Color fg,
    Color bg,
    VoidCallback onTap,
  ) => Material(
    color: bg,
    borderRadius: BorderRadius.circular(12),
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: SizedBox(
        height: 48,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 18, color: fg),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: fg,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _rideCard() {
    final dep = DateTime.tryParse(_info['departure_time']?.toString() ?? '');
    final fare = (_info['fare'] as num?)?.toDouble();
    final wait = (_info['wait_minutes'] as num?)?.toInt() ?? 0;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: Nx.cardBox(),
      child: Column(
        children: [
          _kv(
            'Ride',
            '${chatPlace(_info['pickup']?.toString())} → ${chatPlace(_info['destination']?.toString())}'
                '${dep != null ? ' · ${chatTime(dep)}' : ''}',
          ),
          const SizedBox(height: 8),
          _kv('Driver waits', wait == 0 ? 'Leaves on time' : 'Up to $wait min'),
          if (fare != null) ...[
            const SizedBox(height: 8),
            _kv(
              'Trip fare',
              'RM ${fare.toStringAsFixed(2)}',
              valueColor: Nx.teal,
              bold: true,
            ),
          ],
        ],
      ),
    );
  }

  Widget _kv(
    String k,
    String v, {
    Color valueColor = Nx.ink,
    bool bold = false,
  }) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(k, style: const TextStyle(fontSize: 13.5, color: Nx.muted)),
      const SizedBox(width: 12),
      Expanded(
        child: Text(
          v,
          textAlign: TextAlign.right,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
            color: valueColor,
          ),
        ),
      ),
    ],
  );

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
            child: const Text('Go back'),
          ),
        ],
      ),
    ),
  );
}
