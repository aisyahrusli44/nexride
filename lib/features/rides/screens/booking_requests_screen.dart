import 'package:flutter/material.dart';
import '../../../core/utils/fare.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../chat/screens/chat_screen.dart';
import '../../chat/services/chat_service.dart';
import '../services/booking_request_count.dart';
import '../../../core/widgets/nx_snackbar.dart';

/// Driver: passenger requests for my rides, grouped by ride. Accept or reject.
class BookingRequestsScreen extends StatefulWidget {
  const BookingRequestsScreen({super.key, this.rideId});

  /// Show only this ride's requests. Null = all my upcoming rides.
  final String? rideId;

  @override
  State<BookingRequestsScreen> createState() => _BookingRequestsScreenState();
}

class _BookingRequestsScreenState extends State<BookingRequestsScreen> {
  final _supabase = Supabase.instance.client;

  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _rides = [];
  final Map<String, List<Map<String, dynamic>>> _requests =
      {}; // ride id → requests
  final Map<String, int> _booked = {}; // ride id → accepted count
  final Map<String, String> _decided = {}; // booking id → accepted | rejected
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final me = _supabase.auth.currentUser?.id;
    if (me == null) {
      _loading = false;
      _error = 'Please log in again.';
      return;
    }
    try {
      var q = _supabase
          .from('rides')
          .select(
            'id, pickup_location, destination, departure_time, available_seats, status',
          )
          .eq('driver_id', me)
          .eq('status', 'available')
          .gte(
            'departure_time',
            DateTime.now()
                .subtract(const Duration(hours: 1))
                .toUtc()
                .toIso8601String(),
          );
      if (widget.rideId != null) q = q.eq('id', widget.rideId!);
      final rides = List<Map<String, dynamic>>.from(
        await q.order('departure_time'),
      );

      _requests.clear();
      _booked.clear();
      if (rides.isNotEmpty) {
        final ids = rides.map((r) => r['id'].toString()).toList();
        final bookings = List<Map<String, dynamic>>.from(
          await _supabase
              .from('bookings')
              .select('*')
              .inFilter('ride_id', ids)
              .inFilter('status', ['pending', 'accepted', 'rejected'])
              .order('created_at'),
        );

        final pIds = bookings
            .map((b) => b['passenger_id']?.toString())
            .whereType<String>()
            .toSet()
            .toList();
        final names = <String, String>{};
        if (pIds.isNotEmpty) {
          final profiles = await _supabase
              .from('profiles')
              .select('id, full_name')
              .inFilter('id', pIds);
          for (final p in profiles) {
            names[p['id'].toString()] = p['full_name']?.toString() ?? 'Student';
          }
        }

        for (final b in bookings) {
          final rid = b['ride_id'].toString();
          final item = {
            ...b,
            'passenger_name': names[b['passenger_id']?.toString()] ?? 'Student',
          };
          final decided = _decided[b['id'].toString()];
          if (b['status'] == 'accepted') {
            _booked[rid] = (_booked[rid] ?? 0) + 1;
            if (decided == 'accepted') (_requests[rid] ??= []).add(item);
          } else if (b['status'] == 'rejected') {
            if (decided == 'rejected') (_requests[rid] ??= []).add(item);
          } else {
            // Pending request on a ride that already left: expired.
            final dep = DateTime.tryParse(
              rides
                      .firstWhere(
                        (r) => r['id'].toString() == rid,
                      )['departure_time']
                      ?.toString() ??
                  '',
            );
            if (dep != null && dep.isBefore(DateTime.now())) continue;
            (_requests[rid] ??= []).add(item);
          }
        }
      }

      if (!mounted) return;
      setState(() {
        _rides = rides
            .where(
              (r) => (_requests[r['id'].toString()] ?? const []).isNotEmpty,
            )
            .toList();
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load booking requests. Pull down to try again.';
        _loading = false;
      });
    }
  }

  Future<void> _decide(Map<String, dynamic> b, bool accept) async {
    final id = b['id'].toString();
    if (_busy.contains(id)) return;
    setState(() => _busy.add(id));
    try {
      if (accept) {
        // Database function locks the ride, checks seats and takes one seat.
        await _supabase.rpc(
          'accept_ride_booking',
          params: {'p_booking_id': id},
        );
      } else {
        final rows = await _supabase
            .from('bookings')
            .update({
              'status': 'rejected',
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            })
            .eq('id', id)
            .eq('status', 'pending')
            .select('id');
        if (rows.isEmpty) throw Exception('This request was already handled.');
      }
      _decided[id] = accept ? 'accepted' : 'rejected';
      await _load();
      BookingRequestCount.instance.refresh();
      _toast(
        accept ? 'Booking accepted successfully.' : 'Booking declined.',
        success: true,
      );
    } on PostgrestException catch (e) {
      debugPrint('Booking decision failed: ${e.message}');
      _toast(e.message);
      await _load();
    } catch (e) {
      debugPrint('Booking decision failed: $e');
      _toast(e.toString().replaceFirst('Exception: ', ''));
      await _load();
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  void _toast(String m, {bool success = false}) {
    if (!mounted) return;
    showAppSnack(context, m, success: success);
  }

  @override
  Widget build(BuildContext context) {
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
              title: 'Booking Requests',
              subtitle: 'Passenger requests for your rides.',
            ),
            Transform.translate(
              offset: const Offset(0, -24),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_loading)
                      Container(
                        height: 160,
                        decoration: Nx.cardBox(),
                        alignment: Alignment.center,
                        child: const CircularProgressIndicator(
                          color: Nx.purple,
                        ),
                      )
                    else if (_error != null)
                      _empty(
                        Icons.wifi_off_rounded,
                        'Something went wrong',
                        _error!,
                      )
                    else if (_rides.isEmpty)
                      _empty(
                        Icons.inbox_outlined,
                        'No requests right now',
                        'When a student asks to join one of your rides, it will show here.',
                      )
                    else
                      for (final r in _rides) ...[
                        _rideHeader(r),
                        const SizedBox(height: 12),
                        for (
                          var i = 0;
                          i < _requests[r['id'].toString()]!.length;
                          i++
                        ) ...[
                          _request(_requests[r['id'].toString()]![i], r),
                          const SizedBox(height: 12),
                        ],
                        const SizedBox(height: 8),
                      ],
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _rideHeader(Map<String, dynamic> r) {
    final dep = DateTime.tryParse(r['departure_time']?.toString() ?? '')?.toLocal();
    final booked = _booked[r['id'].toString()] ?? 0;
    final total = booked + ((r['available_seats'] as num?)?.toInt() ?? 0);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: Nx.cardBox(),
      child: Row(
        children: [
          const NxIconTile(NxIcons.car, background: Nx.purpleSoft),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${chatPlace(r['pickup_location']?.toString())} → ${chatPlace(r['destination']?.toString())}',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Nx.ink,
                  ),
                ),
                Text(
                  '${dep != null ? '${nxFriendlyDateTime(dep)} · ' : ''}$booked of $total seat${total == 1 ? '' : 's'} booked',
                  style: const TextStyle(fontSize: 12.5, color: Nx.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _request(Map<String, dynamic> b, Map<String, dynamic> ride) {
    final id = b['id'].toString();
    final name = b['passenger_name']?.toString() ?? 'Student';
    final tint = chatTint(name);
    final decided = _decided[id];
    final busy = _busy.contains(id);
    final created = DateTime.tryParse(
      b['created_at']?.toString() ?? '',
    )?.toLocal();
    final ago = created == null ? '' : ' · ${_ago(created)}';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: Nx.cardBox(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              NxAvatar(name: name, background: tint.$1, color: tint.$2),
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
                    const SizedBox(height: 2),
                    Text(
                      'Booking ID #${id.substring(0, 6).toUpperCase()}$ago',
                      style: const TextStyle(fontSize: 12.5, color: Nx.muted),
                    ),
                  ],
                ),
              ),
              Material(
                color: Nx.pinkSoft,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          ChatScreen(bookingId: id, otherUserName: name),
                    ),
                  ),
                  child: const SizedBox(
                    width: 40,
                    height: 40,
                    child: Center(child: Nx3d(NxIcons.chat, size: 22)),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Nx.page,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                const Nx3d(NxIcons.pin, size: 18),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Pickup: ${chatPlace(bookingPickup(b, ride))}',
                    style: const TextStyle(
                      fontSize: 13,
                      color: Color(0xFF3F3F46),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (decided != null)
            Container(
              height: 42,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: decided == 'accepted'
                    ? Nx.greenSoft
                    : const Color(0xFFF4F4F5),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                decided == 'accepted'
                    ? 'Booking accepted successfully.'
                    : 'Booking rejected.',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: decided == 'accepted' ? Nx.green : Nx.subtle,
                ),
              ),
            )
          else ...[
            if (b['safe_ride_hold'] == true) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: Nx.pinkSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.shield_outlined, color: Nx.pink, size: 18),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Waiting For A 2nd Female Passenger',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Nx.pink),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: busy ? null : () => _decide(b, false),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Nx.red,
                      minimumSize: const Size.fromHeight(46),
                      side: const BorderSide(
                        color: Color(0xFFFBD5D5),
                        width: 1.5,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    child: const Text('Reject'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton(
                    // Safe Ride Rule: can't accept a lone Female Passenger yet.
                    onPressed: busy || b['safe_ride_hold'] == true
                        ? null
                        : () => _decide(b, true),
                    style: nxPrimaryButton().copyWith(
                      minimumSize: const WidgetStatePropertyAll(
                        Size.fromHeight(46),
                      ),
                      shape: WidgetStatePropertyAll(
                        RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      textStyle: const WidgetStatePropertyAll(
                        TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                    ),
                    child: busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('Accept'),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return '${d.inHours} hr ago';
    return '${d.inDays} day${d.inDays == 1 ? '' : 's'} ago';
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
