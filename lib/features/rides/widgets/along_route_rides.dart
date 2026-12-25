import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/utils/fare.dart';
import '../../../core/widgets/nx_snackbar.dart';

/// "Rides Passing Your Way": rides whose route passes within 500 m of my
/// pickup AND drop-off (in the right order) and whose Driver accepts
/// requests along the route. Tap "Send Join Request"; the Driver has 10 min.
class AlongRouteRides extends StatefulWidget {
  const AlongRouteRides({
    super.key,
    required this.pickupId,
    required this.destinationId,
    required this.wantedTime,
  });

  final String pickupId;
  final String destinationId;
  final DateTime wantedTime;

  @override
  State<AlongRouteRides> createState() => _AlongRouteRidesState();
}

class _AlongRouteRidesState extends State<AlongRouteRides> {
  final _db = Supabase.instance.client;
  List<Map<String, dynamic>> _rides = const [];
  final Set<String> _sent = {};
  String? _sending;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await _db.rpc('search_rides_along', params: {
        'p_pickup': widget.pickupId,
        'p_dropoff': widget.destinationId,
      });
      final w = widget.wantedTime;
      final list = [
        for (final r in List<Map<String, dynamic>>.from(rows as List))
          if (DateTime.tryParse(r['join_at']?.toString() ?? '')?.toLocal() case final t?
              when t.difference(w).inMinutes.abs() <= 120)
            r,
      ];
      if (mounted) setState(() => _rides = list);
    } catch (e) {
      debugPrint('search_rides_along: $e');
    }
  }

  String _hm(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  Future<void> _send(Map<String, dynamic> r) async {
    final id = r['ride_id'].toString();
    final driver = (r['driver_name']?.toString() ?? 'The Driver').split(' ').first;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Send Join Request?'),
        content: Text(
          '$driver drives ${r['pickup_location']} → ${r['destination']} and passes your pickup and drop-off. '
          'Your Fare would be ${rm((r['join_fare'] as num?) ?? 0)}. $driver has 10 min to Accept or Decline.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          ElevatedButton(
            style: nxPrimaryButton(),
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Send Request'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _sending = id);
    try {
      await _db.rpc('send_join_request', params: {
        'p_ride': id,
        'p_pickup': widget.pickupId,
        'p_dropoff': widget.destinationId,
      });
      if (!mounted) return;
      setState(() => _sent.add(id));
      nxSuccess(context, 'Join Request Sent. $driver has 10 min to reply.');
    } on PostgrestException catch (e) {
      debugPrint('send_join_request: ${e.message}');
      if (mounted) {
        nxError(context, e.hint == 'nexride_user' ? e.message : 'Join Request not sent. Please try again.');
      }
    } catch (e) {
      debugPrint('send_join_request: $e');
      if (mounted) nxError(context, 'Join Request not sent. Please try again.');
    } finally {
      if (mounted) setState(() => _sending = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_rides.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(2, 8, 2, 4),
          child: Text(
            'Rides Passing Your Way',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Nx.ink),
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(2, 0, 2, 10),
          child: Text(
            'These rides pass your pickup and drop-off. Send a Join Request and the Driver decides.',
            style: TextStyle(fontSize: 12.5, color: Nx.subtle),
          ),
        ),
        for (final r in _rides) _card(r),
      ],
    );
  }

  Widget _card(Map<String, dynamic> r) {
    final id = r['ride_id'].toString();
    final at = DateTime.tryParse(r['join_at']?.toString() ?? '')?.toLocal();
    final km = (r['own_km'] as num?)?.toDouble() ?? 0;
    final sent = _sent.contains(id);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: Nx.cardBox(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  r['driver_name']?.toString() ?? 'Driver',
                  style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: Nx.ink),
                ),
              ),
              Text(
                rm((r['join_fare'] as num?) ?? 0),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Nx.teal),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${r['pickup_location']} → ${r['destination']}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5, color: Nx.subtle),
          ),
          const SizedBox(height: 4),
          Text(
            '${at == null ? '' : 'Passes your pickup about ${_hm(at)} · '}${km.toStringAsFixed(1)} KM for you · '
            '${r['available_seats']} Seat${r['available_seats'] == 1 ? '' : 's'} Left',
            style: const TextStyle(fontSize: 12.5, color: Nx.ink, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              style: nxPrimaryButton(),
              onPressed: sent || _sending != null ? null : () => _send(r),
              child: Text(
                sent
                    ? 'Join Request Sent'
                    : _sending == id
                    ? 'Sending…'
                    : 'Send Join Request',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
