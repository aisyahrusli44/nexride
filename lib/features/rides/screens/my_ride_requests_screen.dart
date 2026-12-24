import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../navigation/widgets/activity_widgets.dart';
import '../widgets/location_picker.dart';
import 'post_ride_request_screen.dart';
import '../../bookings/screens/ride_offer_screen.dart';
import '../../../core/widgets/nx_snackbar.dart';

/// Rider: ride requests I posted for drivers to see.
class MyRideRequestsScreen extends StatefulWidget {
  const MyRideRequestsScreen({super.key, this.embedded = false});

  /// true = no header/scaffold (shown inside another screen).
  final bool embedded;

  @override
  State<MyRideRequestsScreen> createState() => _MyRideRequestsScreenState();
}

class _MyRideRequestsScreenState extends State<MyRideRequestsScreen> {
  final _supabase = Supabase.instance.client;

  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _rows = [];
  List<Map<String, dynamic>> _offers = []; // ride offers waiting for me
  final Set<String> _cancelling = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final me = _supabase.auth.currentUser?.id;
    if (me == null) {
      _loading = false;
      _error = 'Please log in to see your ride requests.';
      return;
    }
    try {
      final rows = await _supabase
          .from('ride_requests')
          .select(
            'id, travel_date, departure_time, passenger_count, status, created_at, '
            'pickup:campus_locations!pickup_location_id(location_name, location_code, campus), '
            'destination:campus_locations!destination_location_id(location_name, location_code, campus)',
          )
          .eq('passenger_id', me)
          .order('created_at', ascending: false);
      List<Map<String, dynamic>> offers = [];
      try {
        final o = await _supabase.rpc('my_waiting_offers');
        offers = List<Map<String, dynamic>>.from(
          ((o as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)),
        );
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _offers = offers;
        _rows = List<Map<String, dynamic>>.from(rows);
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load your requests. Pull down to try again.';
        _loading = false;
      });
    }
  }

  Future<void> _cancel(Map<String, dynamic> r) async {
    final id = r['id'].toString();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Cancel this request?'),
        content: const Text('Drivers will no longer see it.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: Nx.red),
            child: const Text('Cancel request'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _cancelling.add(id));
    try {
      await _supabase
          .from('ride_requests')
          .update({'status': 'cancelled'})
          .eq('id', id)
          .eq('status', 'open');
      await _load();
      if (mounted) showAppSnack(context, 'Request cancelled.');
    } catch (e) {
      debugPrint('Cancel ride request failed: $e');
      if (mounted) {
        showAppSnack(
          context,
          'Could not cancel. Please try again.',
          success: false,
        );
      }
    } finally {
      if (mounted) setState(() => _cancelling.remove(id));
    }
  }

  Future<void> _post() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const PostRideRequestScreen()));
    await _load();
  }

  // ------------------------------------------------------------ helpers

  String _place(dynamic l) {
    if (l is! Map) return '-';
    final name = l['location_name']?.toString() ?? '-';
    final area =
        kAreaShort[l['campus']?.toString()] ?? l['campus']?.toString() ?? '';
    return area.isEmpty || name.toUpperCase() == area.toUpperCase()
        ? name
        : '$name, $area';
  }

  DateTime? _when(Map<String, dynamic> r) {
    final d = DateTime.tryParse(r['travel_date']?.toString() ?? '');
    if (d == null) return null;
    final p = (r['departure_time']?.toString() ?? '').split(':');
    final h = p.isNotEmpty ? int.tryParse(p[0]) ?? 0 : 0;
    final m = p.length > 1 ? int.tryParse(p[1]) ?? 0 : 0;
    return DateTime(d.year, d.month, d.day, h, m);
  }

  /// Status shown: an open request whose time has passed is expired.
  String _shownStatus(Map<String, dynamic> r) {
    final s = r['status']?.toString().toLowerCase() ?? 'open';
    final when = _when(r);
    if (s == 'open' && when != null && when.isBefore(DateTime.now())) {
      return 'expired';
    }
    return s;
  }

  bool _isPast(Map<String, dynamic> r) => _shownStatus(r) != 'open';

  (String, Color, Color) _status(String s) => switch (s) {
    'open' => ('Open', Nx.green, Nx.greenSoft),
    'matched' => ('Matched', Nx.blue, Nx.blueSoft),
    'booked' => ('Booked', Nx.purple, Nx.purpleSoft),
    'cancelled' => ('Cancelled', Nx.red, Nx.redSoft),
    'expired' => ('Expired', const Color(0xFF3F3F46), const Color(0xFFF4F4F5)),
    _ => (s, Nx.amber, Nx.amberSoft),
  };

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_loading)
          Container(
            height: 160,
            decoration: Nx.cardBox(),
            alignment: Alignment.center,
            child: const CircularProgressIndicator(color: Nx.purple),
          )
        else if (_error != null)
          _empty(Icons.wifi_off_rounded, 'Something went wrong', _error!)
        else if (_rows.isEmpty)
          _empty(
            Icons.near_me_outlined,
            'No requests yet',
            "Can't find a ride? Post a request and drivers going your way will see it.",
          )
        else ...[
          for (final r in _rows.where((r) => !_isPast(r))) ...[
            _card(r),
            const SizedBox(height: 12),
          ],
          if (_rows.any(_isPast)) ...[
            const ActivitySection('Past'),
            for (final r in _rows.where(_isPast)) ...[
              _card(r),
              const SizedBox(height: 12),
            ],
          ],
        ],
        const SizedBox(height: 4),
        SizedBox(
          height: 52,
          child: ElevatedButton.icon(
            onPressed: _post,
            style: nxPrimaryButton(),
            icon: const Icon(Icons.add_rounded, size: 20),
            label: const Text('Post a new request'),
          ),
        ),
        const SizedBox(height: 24),
      ],
    );

    if (widget.embedded) {
      return Padding(padding: const EdgeInsets.all(16), child: content);
    }

    return Scaffold(
      backgroundColor: Nx.page,
      body: RefreshIndicator(
        color: Nx.purple,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          children: [
            const NxPageHeader(
              title: 'My Ride Requests',
              subtitle: 'Requests you posted for drivers to see.',
            ),
            Transform.translate(
              offset: const Offset(0, -24),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final o in _offers) _offerBanner(o),
                    content,
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// A Driver sent me a ride offer: tap to Confirm or Decline.
  Widget _offerBanner(Map<String, dynamic> o) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Material(
      color: Nx.purple,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () async {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => RideOfferScreen(offerId: o['id'].toString())),
          );
          if (mounted) _load();
        },
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              const Icon(Icons.local_taxi_rounded, color: Colors.white),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Ride Offer from ${o['driver_name'] ?? 'a Driver'}',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14.5),
                    ),
                    Text(
                      'Pickup at ${o['pickup'] ?? 'your pickup'}. Tap to Confirm or Decline.',
                      style: const TextStyle(color: Nx.onPurpleMuted, fontSize: 12.5),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: Colors.white),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _card(Map<String, dynamic> r) {
    final id = r['id'].toString();
    final status = _shownStatus(r);
    final (label, fg, bg) = _status(status);
    final when = _when(r);
    final seats = (r['passenger_count'] as num?)?.toInt() ?? 1;
    final busy = _cancelling.contains(id);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: Nx.cardBox(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              NxPill(label, color: fg, background: bg),
              const Spacer(),
              if (when != null)
                Text(
                  nxFriendlyDateTime(when),
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: Nx.subtle,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Column(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: Nx.purple, width: 2.5),
                    ),
                  ),
                  Container(
                    width: 2,
                    height: 18,
                    margin: const EdgeInsets.symmetric(vertical: 3),
                    color: Nx.border,
                  ),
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
                      _place(r['pickup']),
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: Nx.ink,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _place(r['destination']),
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: Nx.ink,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (status == 'expired') ...[
            const SizedBox(height: 8),
            const Text(
              'No driver offered this ride',
              style: TextStyle(fontSize: 12.5, color: Nx.muted),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(
                Icons.person_outline_rounded,
                size: 16,
                color: Nx.muted,
              ),
              const SizedBox(width: 6),
              Text(
                '$seats seat${seats == 1 ? '' : 's'} needed',
                style: const TextStyle(fontSize: 12.5, color: Nx.muted),
              ),
            ],
          ),
          if (status == 'open') ...[
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: busy ? null : () => _cancel(r),
              style: OutlinedButton.styleFrom(
                foregroundColor: Nx.red,
                minimumSize: const Size.fromHeight(40),
                side: const BorderSide(color: Color(0xFFFBD5D5), width: 1.5),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                textStyle: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: Text(busy ? 'Cancelling…' : 'Cancel request'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _empty(IconData icon, String title, String message) => Container(
    padding: const EdgeInsets.all(24),
    decoration: Nx.cardBox(),
    child: Column(
      children: [
        NxTint(
          icon: icon,
          color: Nx.purple,
          background: Nx.purpleSoft,
          size: 52,
          iconSize: 26,
          radius: 16,
        ),
        const SizedBox(height: 12),
        Text(
          title,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: Nx.ink,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13.5, color: Nx.muted, height: 1.45),
        ),
      ],
    ),
  );
}
