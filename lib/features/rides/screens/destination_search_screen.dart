import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/widgets/women_only_icon.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../intelligent_features/smart_matching/smart_matching_service.dart';
import '../../sustainability/widgets/eco_verified_badge.dart';
import '../services/campus_location_service.dart';
import '../widgets/location_picker.dart';
import 'post_ride_request_screen.dart';
import 'ride_details_screen.dart';
import '../../drivers/screens/driver_profile_screen.dart';

/// Home "Where are you going?": every ride to one destination, from any
/// pickup, leaving up to 2 hours before or after the chosen time.
class DestinationSearchScreen extends StatefulWidget {
  const DestinationSearchScreen({super.key});

  @override
  State<DestinationSearchScreen> createState() =>
      _DestinationSearchScreenState();
}

class _DestinationSearchScreenState extends State<DestinationSearchScreen> {
  static const _window = 120; // minutes before / after

  final _service = SmartMatchingService();
  final _focus = FocusNode();

  List<Map<String, dynamic>> _places = [];
  Map<String, dynamic>? _destination;
  DateTime _wanted = DateTime.now();

  bool _loading = false;
  String? _error;
  List<Map<String, dynamic>> _rides = [];
  int _searchSeq = 0;

  bool _isFemale = false;
  bool _womenDrivers = false;

  // Admin edits to Locations show straight away.
  RealtimeChannel? _placesChannel;

  @override
  void initState() {
    super.initState();
    _loadPlaces();
    _placesChannel = CampusLocationService().watchPlaces(_loadPlaces);
    _loadMe();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  @override
  void dispose() {
    _placesChannel?.unsubscribe();
    _focus.dispose();
    _textController.dispose();
    EcoMedalAvatar.clearCache();
    super.dispose();
  }

  Future<void> _loadPlaces() async {
    try {
      final all = await CampusLocationService().getAllCampusLocations();
      if (mounted) setState(() => _places = all);
    } catch (_) {}
  }

  Future<void> _loadMe() async {
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null) return;
    try {
      final me = await Supabase.instance.client
          .from('profiles')
          .select('gender, prefer_women_only')
          .eq('id', uid)
          .maybeSingle();
      if (!mounted) return;
      setState(() {
        _isFemale = me?['gender'] == 'female';
        _womenDrivers = _isFemale && me?['prefer_women_only'] == true;
      });
    } catch (_) {}
  }

  Future<void> _search() async {
    final dest = _destination;
    if (dest == null) return;
    final seq = ++_searchSeq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rides = await _service.findRidesToDestination(
        destinationLocationId: dest['id'].toString(),
        wanted: _wanted,
        windowMinutes: _window,
      );
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _rides = rides;
        _loading = false;
      });
    } catch (e) {
      debugPrint('Destination search: $e');
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _loading = false;
        _error = 'Unable to search rides. Please try again.';
      });
    }
  }

  Future<void> _chooseTime() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _wanted.isBefore(now) ? now : _wanted,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 30)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_wanted),
    );
    if (time == null || !mounted) return;
    setState(
      () => _wanted = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      ),
    );
    _search();
  }

  Future<void> _open(Map<String, dynamic> ride) async {
    final booked = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => RideDetailsScreen(ride: ride)),
    );
    if (booked == true && mounted) _search();
  }

  void _postRequest() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            PostRideRequestScreen(destination: _destination, wanted: _wanted),
      ),
    );
  }

  // --------------------------------------------------------------- labels

  static String hhmm(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  static String dayLabel(DateTime t) {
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

  String get _placeName => _destination?['location_name']?.toString() ?? '';

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    final from = _wanted.subtract(const Duration(minutes: _window));
    final to = _wanted.add(const Duration(minutes: _window));
    final rides = _rides
        .where((r) => !_womenDrivers || r['driver_gender'] == 'female')
        .toList();

    return Scaffold(
      backgroundColor: Nx.page,
      body: ListView(
        padding: EdgeInsets.zero,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          Container(
            color: Nx.purple,
            padding: EdgeInsets.fromLTRB(12, top + 8, 16, 18),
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
                        'Where are you going?',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _destinationField(),
                      const SizedBox(height: 10),
                      _timeChip(),
                      const SizedBox(height: 10),
                      Text(
                        'Showing rides ${hhmm(from)} – ${hhmm(to)}',
                        style: const TextStyle(
                          fontSize: 13,
                          color: Nx.onPurpleMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: _results(rides),
            ),
          ),
        ],
      ),
    );
  }

  Widget _destinationField() {
    return RawAutocomplete<Map<String, dynamic>>(
      focusNode: _focus,
      textEditingController: _textController,
      displayStringForOption: (l) => l['location_name']?.toString() ?? '',
      optionsBuilder: (value) async {
        final q = value.text.trim();
        if (q.isEmpty) return _places.take(30);
        final found = await CampusLocationService()
            .searchPlaces(q, fallback: _places);
        return found.take(30);
      },
      onSelected: (l) {
        FocusScope.of(context).unfocus();
        setState(() => _destination = l);
        _search();
      },
      fieldViewBuilder: (context, controller, focusNode, onSubmit) {
        return Container(
          height: 50,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
          ),
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => onSubmit(),
            style: const TextStyle(fontSize: 15, color: Nx.ink),
            decoration: InputDecoration(
              hintText: 'Search Destination',
              hintStyle: const TextStyle(color: Nx.muted, fontSize: 15),
              prefixIcon: const Icon(
                Icons.search_rounded,
                color: Nx.purple,
                size: 22,
              ),
              suffixIcon: controller.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear',
                      icon: const Icon(Icons.close_rounded, size: 20),
                      color: Nx.muted,
                      onPressed: () {
                        controller.clear();
                        setState(() {
                          _destination = null;
                          _rides = [];
                        });
                        focusNode.requestFocus();
                      },
                    ),
              border: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(vertical: 14),
            ),
            onChanged: (_) => setState(() {}),
          ),
        );
      },
      optionsViewBuilder: (context, onSelected, options) {
        final list = options.toList();
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            color: Colors.white,
            elevation: 6,
            borderRadius: BorderRadius.circular(14),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: 300,
                maxWidth: MediaQuery.of(context).size.width - 44,
              ),
              child: ListView.separated(
                padding: const EdgeInsets.all(8),
                shrinkWrap: true,
                itemCount: list.length,
                separatorBuilder: (_, _) => const SizedBox(height: 6),
                itemBuilder: (_, i) {
                  final l = list[i];
                  // Each place in its own box so the list is easy to read.
                  return Material(
                    color: Colors.white,
                    clipBehavior: Clip.antiAlias,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: const BorderSide(
                        color: Color(0xFFC4C4CC),
                        width: 1.5,
                      ),
                    ),
                    child: ListTile(
                      dense: true,
                      leading: const Nx3d(NxIcons.pin, size: 20),
                      title: Text(
                        l['location_name']?.toString() ?? '',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: Nx.ink,
                        ),
                      ),
                      subtitle: Text(
                        kAreaNames[l['campus']] ?? '',
                        style: const TextStyle(fontSize: 12, color: Nx.muted),
                      ),
                      onTap: () => onSelected(l),
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }

  final _textController = TextEditingController();

  Widget _timeChip() {
    return Material(
      color: Colors.white.withValues(alpha: 0.16),
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: _chooseTime,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.schedule_rounded, size: 16, color: Colors.white),
              const SizedBox(width: 6),
              Text(
                '${dayLabel(_wanted)} · around ${hhmm(_wanted)}',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 4),
              const Icon(
                Icons.expand_more_rounded,
                size: 18,
                color: Colors.white,
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _results(List<Map<String, dynamic>> rides) {
    if (_destination == null) {
      return const [
        Padding(
          padding: EdgeInsets.only(top: 30),
          child: Text(
            'Choose where you are going to see rides around your time.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13.5, color: Nx.subtle, height: 1.45),
          ),
        ),
      ];
    }
    if (_loading) {
      return const [
        Padding(
          padding: EdgeInsets.only(top: 40),
          child: Center(child: CircularProgressIndicator(color: Nx.purple)),
        ),
      ];
    }
    if (_error != null) {
      return [
        Padding(
          padding: const EdgeInsets.only(top: 30),
          child: Text(
            _error!,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13.5, color: Nx.red),
          ),
        ),
      ];
    }
    return [
      Row(
        children: [
          Expanded(
            child: Text(
              '${rides.length} ride${rides.length == 1 ? '' : 's'} to $_placeName · Closest time first',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Nx.subtle,
              ),
            ),
          ),
          if (_isFemale)
            FilterChip(
              selected: _womenDrivers,
              onSelected: (v) => setState(() => _womenDrivers = v),
              showCheckmark: false,
              label: const Text('Women Drivers Only'),
              labelStyle: TextStyle(
                fontSize: 12,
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
      const SizedBox(height: 12),
      for (final r in rides)
        _DestinationRideCard(ride: r, onTap: () => _open(r)),
      _NoTimeCard(onPost: _postRequest),
    ];
  }
}

/// "Exact time" within 5 min, else "30 min earlier", "1 h later",
/// "1 h 45 min earlier".
String destinationGapLabel(int minutes) {
  if (minutes.abs() <= 5) return 'Exact Time';
  final m = minutes.abs();
  final gap = m < 60
      ? '$m min'
      : '${m ~/ 60} h${m % 60 == 0 ? '' : ' ${m % 60} min'}';
  return minutes > 0 ? '$gap later' : '$gap earlier';
}

class _DestinationRideCard extends StatelessWidget {
  const _DestinationRideCard({required this.ride, required this.onTap});

  final Map<String, dynamic> ride;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final hhmm = _DestinationSearchScreenState.hhmm;
    final time = DateTime.tryParse(
      ride['departure_time']?.toString() ?? '',
    )?.toLocal();
    final diff = (ride['minutes_from_wanted'] as num?)?.toInt() ?? 0;
    final exact = diff.abs() <= 5;
    final trip = (ride['trip_minutes'] as num?)?.toInt();
    final arrive = time != null && trip != null
        ? time.add(Duration(minutes: trip))
        : null;
    final fare = (ride['fare'] as num?)?.toDouble();
    final seats = (ride['available_seats'] as num?)?.toInt() ?? 0;
    final vehicle = ride['vehicle'] is Map ? ride['vehicle'] as Map : null;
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
    final car = [
      vehicle?['vehicle_model']?.toString(),
      vehicle?['color']?.toString(),
    ].whereType<String>().where((s) => s.trim().isNotEmpty).join(' · ');

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              boxShadow: Nx.shadow,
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
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                time != null ? hhmm(time) : '--',
                                style: const TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w800,
                                  color: Nx.ink,
                                ),
                              ),
                              NxPill(
                                destinationGapLabel(diff),
                                color: exact
                                    ? Nx.green
                                    : const Color(0xFF3F3F46),
                                background: exact
                                    ? Nx.greenSoft
                                    : const Color(0xFFF4F4F5),
                              ),
                            ],
                          ),
                          if (arrive != null)
                            Text(
                              'Arrive about ${hhmm(arrive)}',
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
                          fare != null ? 'RM ${fare.toStringAsFixed(2)}' : '--',
                          style: const TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: Nx.teal,
                          ),
                        ),
                        const Text(
                          'Your Fare',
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
                                  'New Driver',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: Nx.blue,
                                  ),
                                ),
                              if (car.isNotEmpty)
                                Flexible(
                                  child: Text(
                                    '  ·  $car',
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Nx.muted,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          if (womenOnly) ...[
                            const SizedBox(height: 4),
                            const WomenOnlyChip('Women Only'),
                          ],
                        ],
                      ),
                    ),
                    Text(
                      '$seats seat${seats == 1 ? '' : 's'} left',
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
          ),
        ),
      ),
    );
  }
}

class _NoTimeCard extends StatelessWidget {
  const _NoTimeCard({required this.onPost});

  final VoidCallback onPost;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.all(16),
      decoration: Nx.cardBox(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'No time that suits you?',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: Nx.ink,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'We show rides up to 2 hours before or after your time. Post a ride request and drivers going there will see it.',
            style: TextStyle(fontSize: 13, color: Nx.subtle, height: 1.45),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 46,
            child: ElevatedButton.icon(
              onPressed: onPost,
              style: nxPrimaryButton(),
              icon: const Icon(Icons.campaign_outlined, size: 20),
              label: const Text('Post a Ride Request'),
            ),
          ),
        ],
      ),
    );
  }
}
