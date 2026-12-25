import 'package:flutter/material.dart';
import '../widgets/along_route_rides.dart';

import '../../../core/widgets/women_only_icon.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../sustainability/widgets/eco_verified_badge.dart';
import 'post_ride_request_screen.dart';
import 'ride_details_screen.dart';
import '../../drivers/screens/driver_profile_screen.dart';

enum _Sort { match, earliest, fare }

class RideResultsScreen extends StatefulWidget {
  const RideResultsScreen({
    super.key,
    required this.rides,
    required this.wantedTime,
    required this.pickupName,
    required this.destinationName,
    this.canFilterWomen = false,
    this.womenOnlyFirst = false,
    this.pickupId,
    this.destinationId,
  });

  /// For "Rides Passing Your Way" (Join Requests along the route).
  final String? pickupId;
  final String? destinationId;

  final List<Map<String, dynamic>> rides;
  final DateTime wantedTime;
  final String pickupName;
  final String destinationName;

  /// Only female students see the "Women drivers only" filter.
  final bool canFilterWomen;
  final bool womenOnlyFirst;

  @override
  State<RideResultsScreen> createState() => _RideResultsScreenState();
}

class _RideResultsScreenState extends State<RideResultsScreen> {
  @override
  void dispose() {
    // Eco medal levels are cached only while this screen is open.
    EcoMedalAvatar.clearCache();
    super.dispose();
  }

  _Sort _sort = _Sort.match;
  late bool _womenDrivers = widget.womenOnlyFirst;

  bool _isFemaleDriver(Map<String, dynamic> r) =>
      r['driver_gender'] == 'female';

  List<Map<String, dynamic>> get _visible {
    var list = widget.rides
        .where((r) => !_womenDrivers || _isFemaleDriver(r))
        .toList();
    final open = list.where((r) => r['booking_closed'] != true).toList();
    final closed = list.where((r) => r['booking_closed'] == true).toList();

    int byTime(Map<String, dynamic> a, Map<String, dynamic> b) =>
        (a['departure_time']?.toString() ?? '').compareTo(
          b['departure_time']?.toString() ?? '',
        );

    switch (_sort) {
      case _Sort.match:
        open.sort(
          (a, b) => ((a['minutes_from_wanted'] as num?) ?? 999).abs().compareTo(
            ((b['minutes_from_wanted'] as num?) ?? 999).abs(),
          ),
        );
        break;
      case _Sort.earliest:
        open.sort(byTime);
        break;
      case _Sort.fare:
        open.sort(
          (a, b) => ((a['fare'] as num?) ?? 999).compareTo(
            (b['fare'] as num?) ?? 999,
          ),
        );
        break;
    }
    list = [...open, ...closed];
    return list;
  }

  String _hhmm(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  String _dayLabel(DateTime t) {
    final now = DateTime.now();
    final diff = DateTime(
      t.year,
      t.month,
      t.day,
    ).difference(DateTime(now.year, now.month, now.day)).inDays;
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
    return '${t.day} ${m[t.month - 1]}';
  }

  Future<void> _open(Map<String, dynamic> ride) async {
    final booked = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => RideDetailsScreen(ride: ride)),
    );
    if (booked == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    final rides = _visible;
    // Rides near the wanted time, and the rest of that day's rides on this route.
    final best = rides.where((r) => r['in_window'] != false).toList();
    final others = rides.where((r) => r['in_window'] == false).toList();
    final openCount = best.where((r) => r['booking_closed'] != true).length;
    final from = widget.wantedTime.subtract(const Duration(minutes: 30));
    final to = widget.wantedTime.add(const Duration(minutes: 30));

    return Scaffold(
      backgroundColor: Nx.page,
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          Container(
            color: Nx.purple,
            padding: EdgeInsets.fromLTRB(12, top + 8, 20, 48),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    IconButton(
                      tooltip: 'Back',
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(
                        Icons.arrow_back_rounded,
                        color: Colors.white,
                      ),
                    ),
                    const Expanded(
                      child: Text(
                        'Available Rides',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Edit search',
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(
                        Icons.edit_outlined,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 12),
                  child: Text(
                    '${widget.pickupName} → ${widget.destinationName} · ${_dayLabel(widget.wantedTime)} · around ${_hhmm(widget.wantedTime)}',
                    style: const TextStyle(
                      fontSize: 13.5,
                      color: Nx.onPurpleMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Transform.translate(
            offset: const Offset(0, -28),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _SortBar(
                    value: _sort,
                    onChanged: (s) => setState(() => _sort = s),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              openCount == 0
                                  ? 'No rides around this time'
                                  : '$openCount ride${openCount == 1 ? '' : 's'} found',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Nx.subtle,
                              ),
                            ),
                            Text(
                              'Leaving ${_hhmm(from)} – ${_hhmm(to)}',
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: Nx.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (widget.canFilterWomen)
                        FilterChip(
                          selected: _womenDrivers,
                          onSelected: (v) => setState(() => _womenDrivers = v),
                          showCheckmark: false,
                          avatar: Icon(
                            Icons.person_outline_rounded,
                            size: 16,
                            color: _womenDrivers ? Colors.white : Nx.subtle,
                          ),
                          label: const Text('Women Drivers Only'),
                          labelStyle: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: _womenDrivers ? Colors.white : Nx.subtle,
                          ),
                          selectedColor: Nx.pink,
                          backgroundColor: Colors.white,
                          side: BorderSide(
                            color: _womenDrivers ? Nx.pink : Nx.border,
                            width: 1.5,
                          ),
                          shape: const StadiumBorder(),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (best.isEmpty)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(16),
                      decoration: Nx.cardBox(),
                      child: Text(
                        others.isEmpty
                            ? 'No rides on this route yet. Post a request below so drivers know you need one.'
                            : 'No rides within 30 minutes of ${_hhmm(widget.wantedTime)}. Here are other rides on the same day.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 13,
                          color: Nx.subtle,
                          height: 1.45,
                        ),
                      ),
                    ),
                  for (var i = 0; i < best.length; i++)
                    best[i]['booking_closed'] == true
                        ? _ClosedCard(ride: best[i], hhmm: _hhmm)
                        : _RideCard(
                            ride: best[i],
                            best: i == 0 && _sort == _Sort.match,
                            hhmm: _hhmm,
                            onTap: () => _open(best[i]),
                          ),
                  if (widget.pickupId != null && widget.destinationId != null)
                    AlongRouteRides(
                      pickupId: widget.pickupId!,
                      destinationId: widget.destinationId!,
                      wantedTime: widget.wantedTime,
                    ),
                  if (others.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(2, 8, 2, 10),
                      child: Text(
                        'Other rides on ${_dayLabel(widget.wantedTime).toLowerCase() == 'today' || _dayLabel(widget.wantedTime).toLowerCase() == 'tomorrow' ? _dayLabel(widget.wantedTime).toLowerCase() : _dayLabel(widget.wantedTime)}',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: Nx.ink,
                        ),
                      ),
                    ),
                    for (final r in others)
                      r['booking_closed'] == true
                          ? _ClosedCard(ride: r, hhmm: _hhmm)
                          : _RideCard(
                              ride: r,
                              best: false,
                              hhmm: _hhmm,
                              onTap: () => _open(r),
                            ),
                  ],
                  const SizedBox(height: 4),
                  _NotRightTime(
                    onRequest: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const PostRideRequestScreen(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ pieces

class _SortBar extends StatelessWidget {
  const _SortBar({required this.value, required this.onChanged});

  final _Sort value;
  final ValueChanged<_Sort> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget seg(String label, _Sort s) {
      final on = value == s;
      return Expanded(
        child: Semantics(
          selected: on,
          button: true,
          child: GestureDetector(
            onTap: () => onChanged(s),
            child: Container(
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: on ? Nx.purple : Colors.transparent,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: on ? Colors.white : Nx.subtle,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(6),
      decoration: Nx.cardBox(),
      child: Row(
        children: [
          seg('Best match', _Sort.match),
          const SizedBox(width: 4),
          seg('Earliest', _Sort.earliest),
          const SizedBox(width: 4),
          seg('Lowest fare', _Sort.fare),
        ],
      ),
    );
  }
}

String _diffLabel(int? minutes) {
  if (minutes == null) return '';
  if (minutes == 0) return 'Exact time';
  final m = minutes.abs();
  final gap = m < 60
      ? '$m min'
      : '${m ~/ 60} hr${m % 60 == 0 ? '' : ' ${m % 60} min'}';
  return minutes > 0 ? '$gap later' : '$gap earlier';
}

class _RideCard extends StatelessWidget {
  const _RideCard({
    required this.ride,
    required this.best,
    required this.hhmm,
    required this.onTap,
  });

  final Map<String, dynamic> ride;
  final bool best;
  final String Function(DateTime) hhmm;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final time = DateTime.tryParse(
      ride['departure_time']?.toString() ?? '',
    )?.toLocal();
    final diff = (ride['minutes_from_wanted'] as num?)?.toInt();
    final exact = diff == 0;
    final fare = (ride['fare'] as num?)?.toDouble();
    final wait = (ride['wait_minutes'] as num?)?.toInt() ?? 0;
    final seats = (ride['available_seats'] as num?)?.toInt() ?? 0;
    final vehicle = ride['vehicle'] is Map ? ride['vehicle'] as Map : null;
    final capacity = (vehicle?['seat_capacity'] as num?)?.toInt();
    final count = (ride['driver_rating_count'] as num?)?.toInt() ?? 0;
    final avg = (ride['driver_avg'] as num?)?.toDouble();
    final female = ride['driver_gender'] == 'female';
    final womenOnly = ride['women_only'] == true;
    final name = ride['driver_name']?.toString() ?? 'Driver';
    final initials = name
        .split(' ')
        .where((p) => p.isNotEmpty)
        .take(2)
        .map((p) => p[0].toUpperCase())
        .join();

    return Padding(
      padding: EdgeInsets.only(bottom: 12, top: best ? 10 : 0),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: onTap,
              child: Container(
                padding: EdgeInsets.fromLTRB(14, best ? 18 : 14, 14, 14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: Nx.shadow,
                  border: best ? Border.all(color: Nx.purple, width: 2) : null,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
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
                                    time != null ? hhmm(time) : '--',
                                    style: const TextStyle(
                                      fontSize: 19,
                                      fontWeight: FontWeight.w800,
                                      color: Nx.ink,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  NxPill(
                                    _diffLabel(diff),
                                    color: exact
                                        ? Nx.green
                                        : const Color(0xFF3F3F46),
                                    background: exact
                                        ? Nx.greenSoft
                                        : const Color(0xFFF4F4F5),
                                  ),
                                ],
                              ),
                              if (wait > 0)
                                Text(
                                  'Waits up to $wait min',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Nx.muted,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              fare != null
                                  ? 'RM ${fare.toStringAsFixed(2)}'
                                  : '--',
                              style: const TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                                color: Nx.teal,
                              ),
                            ),
                            const Text(
                              'Trip fare',
                              style: TextStyle(fontSize: 11.5, color: Nx.muted),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Nx3d(NxIcons.pin, size: 18),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Pickup: ${ride['pickup_location'] ?? '-'}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: Nx.subtle,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 10),
                      child: Divider(height: 1, color: Nx.line),
                    ),
                    Row(
                      children: [
                        GestureDetector(
                          onTap: () => openDriverProfile(
                            context,
                            ride['driver_id']?.toString(),
                          ),
                          child: EcoMedalAvatar(
                            driverId: ride['driver_id']?.toString(),
                            medalWidth: 18,
                            medalHeight: 22,
                            child: CircleAvatar(
                              radius: 19,
                              backgroundColor: female
                                  ? Nx.pinkSoft
                                  : Nx.purpleSoft,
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
                                      // Name opens the driver's profile (rest of the card: ride details).
                                      onTap: () => openDriverProfile(
                                        context,
                                        ride['driver_id']?.toString(),
                                      ),
                                      child: Text(
                                        name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: Nx.ink,
                                        ),
                                      ),
                                    ),
                                  ),
                                  EcoVerifiedBadge(
                                    driverId: ride['driver_id']?.toString(),
                                    size: 16,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Row(
                                children: [
                                  if (count >= 3 && avg != null) ...[
                                    const Icon(
                                      Icons.star_rounded,
                                      size: 14,
                                      color: Color(0xFFF59E0B),
                                    ),
                                    const SizedBox(width: 2),
                                    Text(
                                      avg.toStringAsFixed(1),
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: Nx.ink,
                                      ),
                                    ),
                                  ] else
                                    const Text(
                                      'New driver',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: Nx.blue,
                                      ),
                                    ),
                                  if (vehicle?['vehicle_model'] != null)
                                    Flexible(
                                      child: Text(
                                        '  ·  ${vehicle!['vehicle_model']}',
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: Nx.muted,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              if (womenOnly || female) ...[
                                const SizedBox(height: 4),
                                womenOnly
                                    ? const WomenOnlyChip('Women Only')
                                    : const NxPill(
                                        'Female driver',
                                        color: Nx.pink,
                                        background: Nx.pinkSoft,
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
                              capacity != null
                                  ? '$seats of $capacity left'
                                  : '$seats seat${seats == 1 ? '' : 's'} left',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF3F3F46),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (best)
            const Positioned(
              top: -10,
              left: 14,
              child: NxPill(
                'Best match',
                color: Nx.purple,
                background: Nx.purpleSoft,
              ),
            ),
        ],
      ),
    );
  }
}

class _ClosedCard extends StatelessWidget {
  const _ClosedCard({required this.ride, required this.hhmm});

  final Map<String, dynamic> ride;
  final String Function(DateTime) hhmm;

  @override
  Widget build(BuildContext context) {
    final time = DateTime.tryParse(
      ride['departure_time']?.toString() ?? '',
    )?.toLocal();
    final fare = (ride['fare'] as num?)?.toDouble();
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFAFAFA),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFD4D4D8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                time != null ? hhmm(time) : '--',
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: Nx.faint,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  ride['driver_name']?.toString() ?? '',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: Nx.muted),
                ),
              ),
              if (fare != null)
                Text(
                  'RM ${fare.toStringAsFixed(2)}',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: Nx.faint,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          const Row(
            children: [
              Icon(Icons.lock_outline_rounded, size: 15, color: Nx.red),
              SizedBox(width: 6),
              Text(
                'Booking closed · closes 10 min before departure',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Nx.red,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _NotRightTime extends StatelessWidget {
  const _NotRightTime({required this.onRequest});

  final VoidCallback onRequest;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: Nx.cardBox(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Not the right time?',
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
              color: Nx.ink,
            ),
          ),
          const SizedBox(height: 3),
          const Text(
            'Post a request so drivers know you need a ride. It also counts toward the demand alert.',
            style: TextStyle(fontSize: 12.5, color: Nx.muted),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Nx.purple,
                    minimumSize: const Size.fromHeight(44),
                    side: const BorderSide(color: Nx.purpleBorder, width: 1.5),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text(
                    'Change time',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton(
                  onPressed: onRequest,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Nx.purple,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    minimumSize: const Size.fromHeight(44),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text(
                    'Post a request',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
