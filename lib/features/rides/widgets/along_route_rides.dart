import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/utils/fare.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../../drivers/screens/driver_profile_screen.dart';
import '../../sustainability/widgets/eco_verified_badge.dart';

/// "Rides Passing By" on Available Rides: rides going somewhere else whose
/// route passes within 500 m of my Pickup AND Drop (Drop after Pickup along
/// the route). Matched by the Find Ride search (Gender Safety Rules already
/// checked). "Request to Join" sends a Join Request; the Driver has 10 min.
class AlongRouteRides extends StatefulWidget {
  const AlongRouteRides({
    super.key,
    required this.rides,
    required this.pickupId,
    required this.destinationId,
    required this.pickupName,
    required this.destinationName,
    this.labels = const {},
  });

  /// Safe Ride labels per ride id (Item 67), e.g. "Male Passengers Only (1 Seat)".
  final Map<String, String> labels;

  /// Already filtered and sorted by the Available Rides page.
  final List<Map<String, dynamic>> rides;
  final String pickupId;
  final String destinationId;
  final String pickupName;
  final String destinationName;

  @override
  State<AlongRouteRides> createState() => _AlongRouteRidesState();
}

class _AlongRouteRidesState extends State<AlongRouteRides> {
  final _db = Supabase.instance.client;
  final Set<String> _sent = {};
  final Set<String> _full = {};
  String? _sending;

  static const _sendColor = Color(0xFF6B2D6F);

  String _hm(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  Future<void> _send(Map<String, dynamic> r) async {
    final id = r['ride_id'].toString();
    final seats = (r['available_seats'] as num?)?.toInt() ?? 0;
    if (seats <= 0 || _full.contains(id)) {
      nxError(context, 'This Ride Is Full');
      return;
    }
    final driver = (r['driver_name']?.toString() ?? 'The Driver').split(' ').first;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Send Join Request?'),
        content: Text(
          '$driver drives ${r['pickup_location']} → ${r['destination']} and passes your Pickup and Drop. '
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
      if (!mounted) return;
      if (e.message.toLowerCase().contains('full')) {
        setState(() => _full.add(id));
        nxError(context, 'This Ride Is Full');
      } else {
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
    if (widget.rides.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(2, 8, 2, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Rides Passing By',
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: Nx.ink),
              ),
              SizedBox(height: 2),
              Text(
                'Going somewhere else, but passes within 500 m of your Pickup and Drop (Google Maps). '
                'The Driver Accepts or Declines within 10 min.',
                style: TextStyle(fontSize: 12, color: Nx.subtle, height: 1.4),
              ),
            ],
          ),
        ),
        for (final r in widget.rides) _card(r),
      ],
    );
  }

  Widget _card(Map<String, dynamic> r) {
    final id = r['ride_id'].toString();
    final dep = DateTime.tryParse(r['departure_time']?.toString() ?? '')?.toLocal();
    final at = DateTime.tryParse(r['join_at']?.toString() ?? '')?.toLocal();
    final km = (r['own_km'] as num?)?.toDouble() ?? 0;
    final fare = (r['join_fare'] as num?) ?? 0;
    final sent = _sent.contains(id);
    final sending = _sending == id;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(color: Color(0x0F111114), blurRadius: 12, offset: Offset(0, 2)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Time + Passes By · Your Fare
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          dep == null ? '--' : _hm(dep),
                          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: Nx.ink),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: Nx.tealSoft,
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: const Text(
                            'Passes By',
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Nx.teal),
                          ),
                        ),
                      ],
                    ),
                    if (at != null)
                      Text(
                        'at your Pickup ~${_hm(at)}',
                        style: const TextStyle(fontSize: 12, color: Nx.muted),
                      ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    rm(fare),
                    style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: Nx.teal),
                  ),
                  Text(
                    'Your Fare · ${km.toStringAsFixed(1)} KM',
                    style: const TextStyle(fontSize: 11.5, color: Nx.muted),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          // 2. Driver's Route
          Text.rich(
            TextSpan(
              style: const TextStyle(fontSize: 12.5, color: Nx.subtle),
              children: [
                const TextSpan(text: "Driver's Route: "),
                TextSpan(
                  text: '${r['pickup_location'] ?? '-'} → ${r['destination'] ?? '-'}',
                  style: const TextStyle(fontWeight: FontWeight.w700, color: Nx.ink),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          // 3. Pickup / Drop distance from the route
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Nx.page,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              children: [
                _stopRow(false, 'Pickup: ${widget.pickupName}', (r['pickup_off_m'] as num?)?.round()),
                const SizedBox(height: 6),
                _stopRow(true, 'Drop: ${widget.destinationName}', (r['dropoff_off_m'] as num?)?.round()),
              ],
            ),
          ),
          const SizedBox(height: 10),
          // 4. Divider
          const Divider(height: 1, thickness: 1, color: Nx.line),
          const SizedBox(height: 10),
          // 5. Driver row
          _driverRow(r),
          const SizedBox(height: 10),
          if (widget.labels[r['id']?.toString()] case final label?) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: _chip(label, Nx.red, Nx.redSoft),
            ),
            const SizedBox(height: 8),
          ],
          // 6. Request to Join
          SizedBox(
            height: 44,
            child: ElevatedButton(
              onPressed: sent || sending ? null : () => _send(r),
              style: ElevatedButton.styleFrom(
                backgroundColor: _sendColor,
                foregroundColor: Colors.white,
                disabledBackgroundColor: const Color(0xFFE4E4E7),
                disabledForegroundColor: Nx.muted,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
              ),
              child: sending
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : Text(sent ? 'Request Sent' : 'Request to Join'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _stopRow(bool drop, String label, int? offM) {
    return Row(
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(
            color: Nx.purple,
            shape: drop ? BoxShape.rectangle : BoxShape.circle,
            borderRadius: drop ? BorderRadius.circular(2) : null,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5, color: Nx.ink),
          ),
        ),
        if (offM != null)
          Text(
            '$offM m from Route',
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Nx.teal),
          ),
      ],
    );
  }

  Widget _chip(String text, Color color, Color bg) => Container(
        margin: const EdgeInsets.only(right: 6),
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(7)),
        child: Text(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color)),
      );

  Widget _driverRow(Map<String, dynamic> r) {
    final driverId = r['driver_id']?.toString();
    final name = r['driver_name']?.toString() ?? 'Driver';
    final initials = name
        .split(' ')
        .where((p) => p.isNotEmpty)
        .take(2)
        .map((p) => p[0].toUpperCase())
        .join();
    final female = r['driver_gender'] == 'female';
    final verified = r['driver_verified'] == true;
    final count = (r['driver_rating_count'] as num?)?.toInt() ?? 0;
    final avg = (r['driver_avg'] as num?)?.toDouble();
    final vehicle = r['vehicle'] is Map ? r['vehicle'] as Map : null;
    final model = vehicle?['vehicle_model']?.toString();
    final seats = (r['available_seats'] as num?)?.toInt() ?? 0;
    final capacity = (r['seats_offered'] as num?)?.toInt();
    final rating = count >= 3 && avg != null ? '★ ${avg.toStringAsFixed(1)}' : 'New Driver';

    return Row(
      children: [
        GestureDetector(
          onTap: () => openDriverProfile(context, driverId),
          child: CircleAvatar(
            radius: 19,
            backgroundColor: female ? Nx.pinkSoft : Nx.purpleSoft,
            child: Text(
              initials.isEmpty ? 'D' : initials,
              style: TextStyle(
                color: female ? Nx.pink : Nx.purple,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: GestureDetector(
                      onTap: () => openDriverProfile(context, driverId),
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Nx.ink),
                      ),
                    ),
                  ),
                  EcoVerifiedBadge(driverId: driverId, size: 16),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                model == null ? rating : '$rating · $model',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Nx.muted),
              ),
              if (verified || female) ...[
                const SizedBox(height: 4),
                Row(
                  children: [
                    if (verified) _chip('Verified', Nx.green, Nx.greenSoft),
                    if (female) _chip('Female Driver', Nx.pink, Nx.pinkSoft),
                  ],
                ),
              ],
            ],
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (capacity != null && capacity > 0)
              Row(
                children: List.generate(capacity, (i) {
                  final taken = i < capacity - seats;
                  return Container(
                    width: 9,
                    height: 9,
                    margin: const EdgeInsets.only(left: 3),
                    decoration: BoxDecoration(
                      color: taken ? Nx.border : Nx.green,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  );
                }),
              ),
            const SizedBox(height: 4),
            Text(
              capacity != null ? '$seats of $capacity left' : '$seats Seat${seats == 1 ? '' : 's'} Left',
              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF3F3F46)),
            ),
          ],
        ),
      ],
    );
  }
}
