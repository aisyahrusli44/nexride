import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../theme/admin_theme.dart';
import '../widgets/maps/admin_map_box.dart';

/// Public SOS live location: `nexride-admin.web.app/sos/<token>`.
/// Opened by the Emergency Contact from the SOS SMS link, no sign-in.
/// Shows only the map + last update. When the SOS ends the token stops
/// working and the page says so.
class SosLivePage extends StatefulWidget {
  const SosLivePage({super.key, required this.token});

  final String token;

  /// The link token: 32 hex characters (never a UUID with dashes, so it
  /// can't clash with the admin's `/sos/<alert id>` page).
  static bool isToken(String s) => RegExp(r'^[0-9a-f]{32}$').hasMatch(s);

  @override
  State<SosLivePage> createState() => _SosLivePageState();
}

class _SosLivePageState extends State<SosLivePage> {
  Map<String, dynamic>? _data;
  bool _error = false;
  Timer? _poll;
  Timer? _clock;
  GoogleMapController? _map;

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(const Duration(seconds: 5), (_) => _load());
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _clock?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await Supabase.instance.client.rpc(
        'public_sos_location',
        params: {'p_token': widget.token},
      );
      final m = Map<String, dynamic>.from(r as Map);
      if (!mounted) return;
      setState(() {
        _data = m;
        _error = false;
      });
      if (m['status'] != 'active') _poll?.cancel();
      final p = _pos;
      if (p != null) _map?.animateCamera(CameraUpdate.newLatLng(p));
    } catch (e) {
      debugPrint('public_sos_location: $e');
      if (mounted) setState(() => _error = true);
    }
  }

  LatLng? get _pos {
    final lat = (_data?['lat'] as num?)?.toDouble();
    final lng = (_data?['lng'] as num?)?.toDouble();
    return lat == null || lng == null ? null : LatLng(lat, lng);
  }

  String get _ago {
    final t = DateTime.tryParse('${_data?['updated_at'] ?? ''}');
    if (t == null) return 'No location yet';
    final s = DateTime.now().difference(t.toLocal()).inSeconds;
    if (s < 60) return 'Updated ${s < 0 ? 0 : s} s ago';
    if (s < 3600) return 'Updated ${s ~/ 60} min ago';
    return 'Updated ${s ~/ 3600} h ago';
  }

  @override
  Widget build(BuildContext context) {
    final status = _data?['status'];
    final name = (_data?['name'] ?? 'NexRide student').toString();
    Widget body;
    if (_data == null && !_error) {
      body = const Center(child: CircularProgressIndicator(color: W.plum));
    } else if (_data == null || status == 'not_found') {
      body = _message(
        Icons.link_off_rounded,
        'Link Not Found',
        'This SOS link is not valid. Check the link in the message.',
      );
    } else if (status == 'ended') {
      body = _message(
        Icons.verified_user_rounded,
        'SOS Ended',
        '$name has stopped the SOS or NexRide Admin has handled it. Live location is no longer shared.',
        color: const Color(0xFF15803D),
      );
    } else {
      final p = _pos;
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFFEECEC),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                const Icon(Icons.sos_rounded, color: Color(0xFFDC2626), size: 28),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$name Needs Help',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFFB91C1C),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$_ago · Live location, refreshed every 5 seconds',
                        style: const TextStyle(fontSize: 13, color: Color(0xFF7F1D1D)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (_error)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'Connection lost. Trying again…',
                style: TextStyle(color: Color(0xFFDC2626), fontSize: 12.5),
              ),
            ),
          const SizedBox(height: 12),
          if (p == null)
            _message(Icons.location_off_rounded, 'No Location Yet',
                'Waiting for the phone to share its location.')
          else
            AdminMapBox(
              height: 460,
              map: (_) => GoogleMap(
                initialCameraPosition: CameraPosition(target: p, zoom: 16),
                onMapCreated: (c) => _map = c,
                mapToolbarEnabled: false,
                streetViewControlEnabled: false,
                markers: {
                  Marker(
                    markerId: const MarkerId('sos'),
                    position: p,
                    infoWindow: InfoWindow(title: name, snippet: _ago),
                    icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed),
                  ),
                },
              ),
            ),
          const SizedBox(height: 12),
          const Text(
            'If they are in danger, call 999 now.',
            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Color(0xFFB91C1C)),
          ),
        ],
      );
    }
    return Scaffold(
      backgroundColor: W.page,
      appBar: AppBar(
        backgroundColor: W.plum,
        foregroundColor: Colors.white,
        automaticallyImplyLeading: false,
        title: const Text('NexRide SOS · Live Location',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: body,
          ),
        ),
      ),
    );
  }

  Widget _message(IconData icon, String title, String text, {Color color = W.plum}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 60),
        child: Column(
          children: [
            Icon(icon, size: 48, color: color),
            const SizedBox(height: 12),
            Text(title, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: color)),
            const SizedBox(height: 6),
            Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, color: W.text2)),
          ],
        ),
      );
}
