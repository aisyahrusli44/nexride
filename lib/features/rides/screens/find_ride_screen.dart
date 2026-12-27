import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:geolocator/geolocator.dart';

import '../../../core/services/campus_detector.dart';
import '../../../core/widgets/women_only_icon.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../intelligent_features/smart_matching/smart_matching_service.dart';
import '../widgets/location_picker.dart';
import 'ride_results_screen.dart';
import '../../../core/widgets/nx_snackbar.dart';

class FindRideScreen extends StatefulWidget {
  const FindRideScreen({
    super.key,
    this.pickupLocation,
    this.destination,
    this.fromHome = false,
  });

  /// Opened from Home "Where Are You Going?": Pickup = nearest place to the
  /// phone, Date & Time = now (all editable).
  final bool fromHome;

  // Kept for older screens that open Find a ride with these values.
  final String? pickupLocation;
  final String? destination;

  @override
  State<FindRideScreen> createState() => _FindRideScreenState();
}

class _FindRideScreenState extends State<FindRideScreen> {
  final _supabase = Supabase.instance.client;
  final _matchingService = SmartMatchingService();

  Map<String, dynamic>? _pickup;
  Map<String, dynamic>? _destination;

  late DateTime _date;
  late TimeOfDay _time;

  bool _isFemale = false;
  bool _womenOnly = false;
  bool _searching = false;

  List<Map<String, dynamic>> _spots = []; // saved campus spots

  @override
  void initState() {
    super.initState();
    final soon = widget.fromHome
        ? DateTime.now()
        : DateTime.now().add(const Duration(minutes: 30));
    final rounded = DateTime(
      soon.year,
      soon.month,
      soon.day,
      soon.hour,
      (soon.minute ~/ 15) * 15,
    );
    _date = DateTime(rounded.year, rounded.month, rounded.day);
    _time = TimeOfDay(hour: rounded.hour, minute: rounded.minute);
    _loadMe();
    _loadSpots();
    if (widget.fromHome) _prefillNearestPickup();
  }

  /// Pickup = the nearest NexRide place to where the phone is now.
  Future<void> _prefillNearestPickup() async {
    final pos = await CampusDetector.currentPosition();
    if (pos == null || !mounted || _pickup != null) return;
    try {
      final rows = List<Map<String, dynamic>>.from(
        await _supabase.from('campus_locations').select(),
      );
      Map<String, dynamic>? best;
      var bestM = double.infinity;
      for (final r in rows) {
        if (r['is_active'] == false || r['is_hidden'] == true) continue;
        final lat = (r['latitude'] as num?)?.toDouble();
        final lng = (r['longitude'] as num?)?.toDouble();
        if (lat == null || lng == null) continue;
        final m = Geolocator.distanceBetween(pos.latitude, pos.longitude, lat, lng);
        if (m < bestM) {
          bestM = m;
          best = r;
        }
      }
      debugPrint('Nearest pickup: ${best?['location_name']} (${bestM.round()} m)');
      if (best != null && mounted && _pickup == null) {
        setState(() => _pickup = best);
      }
    } catch (e) {
      debugPrint('Nearest pickup: $e');
    }
  }

  // ------------------------------------------------------------- loading

  Future<void> _loadMe() async {
    try {
      final id = _supabase.auth.currentUser?.id;
      if (id == null) return;
      final me = await _supabase
          .from('profiles')
          .select()
          .eq('id', id)
          .maybeSingle();
      if (!mounted) return;
      setState(() {
        _isFemale = me?['gender'] == 'female';
        _womenOnly = _isFemale && me?['prefer_women_only'] == true;
      });
    } catch (_) {}
  }

  Future<void> _loadSpots() async {
    try {
      final id = _supabase.auth.currentUser?.id;
      if (id == null) return;
      final rows = await _supabase
          .from('saved_spots')
          .select(
            'id, label, campus_locations(id, campus, location_name, location_code)',
          )
          .eq('user_id', id)
          .order('created_at');
      if (!mounted) return;
      setState(() => _spots = List<Map<String, dynamic>>.from(rows));
    } catch (_) {
      // Saved spots are optional.
    }
  }

  // ------------------------------------------------------------- pickers

  String _locationLabel(Map<String, dynamic>? l) =>
      l == null ? 'Choose location' : locationLabel(l);

  Future<void> _choosePickup() async {
    final l = await pickCampusLocation(
      context,
      title: 'Pickup location',
      blockCampus: blockedCampusFor(_destination),
    );
    if (l != null && mounted) setState(() => _pickup = l);
  }

  Future<void> _chooseDestination() async {
    final l = await pickCampusLocation(
      context,
      title: 'Destination',
      blockCampus: blockedCampusFor(_pickup),
    );
    if (l != null && mounted) setState(() => _destination = l);
  }

  void _swap() => setState(() {
    final p = _pickup;
    _pickup = _destination;
    _destination = p;
  });

  Future<void> _chooseDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(
        now.year,
        now.month,
        now.day,
      ).add(const Duration(days: 30)),
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  Future<void> _chooseTime() async {
    final picked = await showTimePicker(context: context, initialTime: _time);
    if (picked != null && mounted) setState(() => _time = picked);
  }

  void _useSpot(Map<String, dynamic> spot) {
    final l = spot['campus_locations'];
    if (l is! Map) return;
    final loc = Map<String, dynamic>.from(l);
    setState(() => _pickup = loc);
  }

  Future<void> _addSpot() async {
    final l = await pickCampusLocation(context, title: 'Choose a spot to save');
    if (l == null || !mounted) return;

    final labelController = TextEditingController(
      text: l['location_name']?.toString(),
    );
    final label = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Name this spot'),
        content: TextField(
          controller: labelController,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'e.g. My kolej, My faculty',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () =>
                Navigator.pop(dialogContext, labelController.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    // Wait for the dialog's close animation before disposing.
    Future.delayed(const Duration(milliseconds: 400), labelController.dispose);
    if (label == null || label.isEmpty) return;

    try {
      await _supabase.from('saved_spots').insert({
        'user_id': _supabase.auth.currentUser!.id,
        'label': label,
        'campus_location_id': l['id'],
      });
      await _loadSpots();
    } on PostgrestException catch (e) {
      _showMessage(
        e.code == '23505'
            ? 'You already have a spot with that name.'
            : 'Could not save spot.',
      );
    }
  }

  Future<void> _removeSpot(Map<String, dynamic> spot) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Remove "${spot['label']}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _supabase.from('saved_spots').delete().eq('id', spot['id']);
      await _loadSpots();
    } catch (_) {}
  }

  // -------------------------------------------------------------- search

  Future<void> _search() async {
    if (_searching) return;
    if (_pickup == null || _destination == null) {
      _showMessage('Choose your pickup and destination.');
      return;
    }
    if (_pickup!['id'].toString() == _destination!['id'].toString()) {
      _showMessage('Pickup and destination must be different places.');
      return;
    }

    final wanted = DateTime(
      _date.year,
      _date.month,
      _date.day,
      _time.hour,
      _time.minute,
    );
    if (wanted.isBefore(DateTime.now().subtract(const Duration(minutes: 30)))) {
      _showMessage('That time has already passed. Choose a later time.');
      return;
    }

    setState(() => _searching = true);
    try {
      final rides = await _matchingService.findMatchingRides(
        pickupLocationId: _pickup!['id'].toString(),
        destinationLocationId: _destination!['id'].toString(),
        preferredDeparture: wanted,
      );
      // Rides passing my pickup and destination along their route.
      var along = <Map<String, dynamic>>[];
      try {
        along = await _matchingService.findRidesAlongRoute(
          pickupLocationId: _pickup!['id'].toString(),
          destinationLocationId: _destination!['id'].toString(),
          preferredDeparture: wanted,
          female: _isFemale,
        );
      } catch (e) {
        debugPrint('Along route search error: $e');
      }
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => RideResultsScreen(
            rides: rides,
            wantedTime: wanted,
            pickupName: _pickup!['location_name']?.toString() ?? '',
            destinationName: _destination!['location_name']?.toString() ?? '',
            canFilterWomen: _isFemale,
            womenOnlyFirst: _womenOnly,
            pickupId: _pickup!['id'].toString(),
            destinationId: _destination!['id'].toString(),
            alongRides: along,
            pickup: _pickup,
            destination: _destination,
          ),
        ),
      );
    } catch (e) {
      debugPrint('Find ride error: $e');
      _showMessage('Unable to search rides. Please try again.');
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    showAppSnack(context, message, success: false); // only errors use this
  }

  // --------------------------------------------------------------- build

  String _dateLabel() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final diff = _date.difference(today).inDays;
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
    final d = '${_date.day} ${m[_date.month - 1]}';
    if (diff == 0) return 'Today, $d';
    if (diff == 1) return 'Tomorrow, $d';
    return d;
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;

    return Scaffold(
      backgroundColor: Nx.page,
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          Container(
            color: Nx.purple,
            padding: EdgeInsets.fromLTRB(12, top + 8, 20, 44),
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
                    const Text(
                      'Find a Ride',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
                const Padding(
                  padding: EdgeInsets.only(left: 12),
                  child: Text(
                    'Rides within and between UPSI campuses and around Tanjong Malim.',
                    style: TextStyle(fontSize: 13, color: Nx.onPurpleMuted),
                  ),
                ),
              ],
            ),
          ),
          Transform.translate(
            offset: const Offset(0, -24),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildForm(),
                  if (_isFemale)
                    const SizedBox(height: 0)
                  else
                    const Padding(
                      padding: EdgeInsets.only(top: 10),
                      child: WomenOnlyNote(
                        text:
                            'Women-only rides appear for students who set their gender to Female in Ride preferences.',
                      ),
                    ),
                  const SizedBox(height: 18),
                  _buildSpots(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildForm() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: Nx.cardBox(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  children: [
                    _FieldButton(
                      label: 'Pickup location',
                      value: _locationLabel(_pickup),
                      empty: _pickup == null,
                      leading: Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: Nx.purple, width: 2.5),
                        ),
                      ),
                      onTap: _choosePickup,
                    ),
                    const SizedBox(height: 8),
                    _FieldButton(
                      label: 'Destination',
                      value: _locationLabel(_destination),
                      empty: _destination == null,
                      leading: Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: Nx.purple,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      onTap: _chooseDestination,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Material(
                color: Colors.white,
                shape: const CircleBorder(
                  side: BorderSide(color: Nx.border, width: 1.5),
                ),
                child: IconButton(
                  tooltip: 'Swap pickup and destination',
                  onPressed: _swap,
                  icon: const Icon(Icons.swap_vert_rounded, color: Nx.purple),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _FieldButton(
                  label: 'Date',
                  value: _dateLabel(),
                  leading: const Nx3d(NxIcons.cal, size: 26),
                  onTap: _chooseDate,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _FieldButton(
                  label: 'Leave around',
                  value: _time.format(context),
                  leading: const Nx3d(NxIcons.clock, size: 26),
                  onTap: _chooseTime,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Row(
            children: [
              Icon(Icons.info_outline_rounded, size: 14, color: Nx.muted),
              SizedBox(width: 6),
              Text(
                'Shows rides leaving 30 min before or after',
                style: TextStyle(fontSize: 12, color: Nx.subtle),
              ),
            ],
          ),
          if (_isFemale) ...[
            const SizedBox(height: 12),
            Material(
              color: _womenOnly ? const Color(0xFFFDF6FA) : Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  color: _womenOnly ? Nx.pink : Nx.border,
                  width: 1.5,
                ),
              ),
              child: SwitchListTile(
                value: _womenOnly,
                onChanged: (v) => setState(() => _womenOnly = v),
                activeThumbColor: Colors.white,
                activeTrackColor: Nx.pink,
                secondary: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: Nx.pinkSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  alignment: Alignment.center,
                  child: const Nx3d(NxIcons.woman, size: 30),
                ),
                title: const Text(
                  'Women Drivers Only',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Nx.ink,
                  ),
                ),
                subtitle: const Text(
                  'Only rides by verified female drivers',
                  style: TextStyle(fontSize: 12, color: Nx.muted),
                ),
              ),
            ),
          ],
          const SizedBox(height: 14),
          SizedBox(
            height: 52,
            child: ElevatedButton.icon(
              onPressed: _searching ? null : _search,
              icon: _searching
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.search_rounded),
              label: Text(_searching ? 'Searching…' : 'Search rides'),
              style: ElevatedButton.styleFrom(
                backgroundColor: Nx.purple,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                textStyle: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSpots() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(left: 2, bottom: 8),
          child: Text(
            'My campus spots',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: Nx.ink,
            ),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              ..._spots.map((spot) {
                final l = spot['campus_locations'] is Map
                    ? spot['campus_locations'] as Map
                    : const {};
                final selected =
                    _pickup != null &&
                    l['id']?.toString() == _pickup!['id']?.toString();
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Material(
                    color: selected ? const Color(0xFFF9F7FB) : Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(
                        color: selected ? Nx.purple : const Color(0xFFECECEE),
                        width: 1.5,
                      ),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => _useSpot(spot),
                      onLongPress: () => _removeSpot(spot),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 8, 14, 8),
                        child: Row(
                          children: [
                            Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: selected ? Nx.purple : Nx.purpleSoft,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(
                                Icons.location_on_outlined,
                                size: 16,
                                color: selected ? Colors.white : Nx.purple,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  spot['label'].toString(),
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: Nx.ink,
                                  ),
                                ),
                                Text(
                                  '${l['location_name'] ?? ''}, ${kAreaShort[l['campus']] ?? l['campus'] ?? ''}',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: Nx.muted,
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
              }),
              OutlinedButton(
                onPressed: _addSpot,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Nx.subtle,
                  minimumSize: const Size(0, 50),
                  side: const BorderSide(color: Color(0xFFD4D4D8), width: 1.5),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: const Text(
                  '+ Add spot',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
        if (_spots.isNotEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 8, left: 2),
            child: Text(
              'Tap to use as pickup · press and hold to remove',
              style: TextStyle(fontSize: 12, color: Nx.muted),
            ),
          ),
      ],
    );
  }
}

class _FieldButton extends StatelessWidget {
  const _FieldButton({
    required this.label,
    required this.value,
    required this.leading,
    required this.onTap,
    this.empty = false,
  });

  final String label;
  final String value;
  final Widget leading;
  final VoidCallback onTap;
  final bool empty;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Nx.border, width: 1.5),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            children: [
              SizedBox(width: 18, child: Center(child: leading)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Nx.muted,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: empty ? Nx.faint : Nx.ink,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
