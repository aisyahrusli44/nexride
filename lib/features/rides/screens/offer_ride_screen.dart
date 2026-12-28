import 'package:flutter/material.dart';
import '../../../core/services/time_rules.dart';
import '../../help/faq_rules.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/route_distance_service.dart';
import '../../../core/services/route_service.dart';
import '../../../core/utils/fare.dart';
import '../../../core/utils/route_geo.dart';
import '../../../core/widgets/women_only_icon.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../../core/utils/text_format.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../../drivers/screens/add_edit_vehicle_screen.dart';
import '../../drivers/vehicle_service.dart';
import '../../payments/screens/payment_methods_screen.dart';
import '../services/ride_service.dart';
import 'add_place_screen.dart';
import '../widgets/location_picker.dart';

class OfferRideScreen extends StatefulWidget {
  const OfferRideScreen({
    super.key,
    this.initialPickupId,
    this.initialHour,
    this.initialDestinationId,
  });

  /// Pre-filled pickup place and departure hour (from Smart Demand Alert).
  final String? initialPickupId;
  final int? initialHour;

  /// Pre-filled destination (from the "High Demand Near You" push).
  final String? initialDestinationId;

  @override
  State<OfferRideScreen> createState() => _OfferRideScreenState();
}

class _OfferRideScreenState extends State<OfferRideScreen> {
  final _supabase = Supabase.instance.client;
  final _vehicleService = VehicleService();
  final _rideService = RideService();
  final _distanceService = RouteDistanceService();
  final _routeService = RouteService();

  /// Last "How many Seats to Offer?" choice (this phone).
  final _notesController = TextEditingController();

  bool _loading = true;
  bool _publishing = false;

  List<Map<String, dynamic>> _vehicles = [];
  String? _vehicleId;
  bool _isFemale = false;
  bool _isVerifiedDriver = false;

  /// Only verified Female drivers may offer Women Passengers Only rides.
  bool get _canOfferWomenOnly => _isFemale && _isVerifiedDriver;
  String _paidBy = 'DuitNow QR · Cash';

  Map<String, dynamic>? _pickup;
  Map<String, dynamic>? _destination;
  late DateTime _date;
  late TimeOfDay _time;
  int _wait = 0;
  /// Seats for this ride (1–6). Every new ride starts at 0: the Driver chooses.
  int _seats = 0;

  RouteDistance? _distance;
  bool _calculating = false;
  FareRules _rules = const FareRules();
  bool _womenOnly = false;

  /// Places Along Your Route (admin Locations within 500 m of the route).
  List<({Map<String, dynamic> place, double offM, double alongM})> _along = const [];
  bool _alongLoading = false;
  bool _acceptAlong = true;
  List<List<double>> _routePoints = const [];

  /// Places from Google along the route (null = use NexRide Locations).
  List<RoutePlace>? _googlePlaces;

  @override
  void initState() {
    super.initState();
    final soon = DateTime.now().add(const Duration(hours: 1));
    _date = DateTime(soon.year, soon.month, soon.day);
    _time = TimeOfDay(hour: soon.hour, minute: (soon.minute ~/ 15) * 15);
    final h = widget.initialHour;
    if (h != null && h >= 0 && h < 24) {
      final now = DateTime.now();
      if (DateTime(
        now.year,
        now.month,
        now.day,
        h,
      ).isAfter(now.add(const Duration(minutes: 15)))) {
        _date = DateTime(now.year, now.month, now.day);
        _time = TimeOfDay(hour: h, minute: 0);
      }
    }
    _load();
    _prefillPickup();
  }

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _prefillPickup() async {
    final id = widget.initialPickupId;
    if (id != null && id.isNotEmpty) {
      try {
        final row = await _supabase
            .from('campus_locations')
            .select()
            .eq('id', id)
            .maybeSingle();
        if (row != null && mounted && _pickup == null) {
          setState(() => _pickup = Map<String, dynamic>.from(row));
        }
      } catch (_) {}
    }
    final dest = widget.initialDestinationId;
    if (dest != null && dest.isNotEmpty) {
      try {
        final row = await _supabase
            .from('campus_locations')
            .select()
            .eq('id', dest)
            .maybeSingle();
        if (row != null && mounted && _destination == null) {
          setState(() => _destination = Map<String, dynamic>.from(row));
        }
      } catch (_) {}
    }
    if (mounted && (_pickup != null || _destination != null)) _calculate();
  }

  Future<void> _load() async {
    try {
      final me = _supabase.auth.currentUser?.id;
      final vehicles = await _vehicleService.getMyVehicles();
      final rules = await FareRules.load();
      Map<String, dynamic>? profile;
      Map<String, dynamic>? pay;
      if (me != null) {
        profile = await _supabase
            .from('profiles')
            .select()
            .eq('id', me)
            .maybeSingle();
        try {
          pay = await _supabase
              .from('driver_payment_methods')
              .select('duitnow_qr_path, accepts_cash')
              .eq('driver_id', me)
              .maybeSingle();
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _rules = rules;
        _vehicles = vehicles;
        _vehicleId = vehicles.isNotEmpty
            ? vehicles.first['id'].toString()
            : null;
        _isFemale = profile?['gender'] == 'female';
        _isVerifiedDriver = profile?['is_verified_driver'] == true;
        _womenOnly = _canOfferWomenOnly && profile?['offer_women_only'] == true;
        if (pay != null) {
          final qr = pay['duitnow_qr_path'] != null;
          final cash = pay['accepts_cash'] != false;
          _paidBy = [if (qr) 'DuitNow QR', if (cash) 'Cash'].join(' · ');
          if (_paidBy.isEmpty) _paidBy = 'Not set yet';
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      debugPrint('Load vehicles failed: $e');
      _showMessage('Could not load your vehicles. Please try again.');
    }
  }

  /// Seats a ride can offer (chosen for each ride, not saved with the car).
  static const _maxSeats = 6;

  void _setSeats(int n) => setState(() => _seats = n.clamp(0, _maxSeats));

  /// Bumped on every new calculation so an older, slower answer is ignored.
  int _calcSeq = 0;

  // ------------------------------------------------------------- actions

  Future<void> _choosePickup() async {
    final l = await pickCampusLocation(
      context,
      title: 'Pickup location',
      blockCampus: blockedCampusFor(_destination),
    );
    if (l != null && mounted) {
      setState(() => _pickup = l);
      _calculate();
    }
  }

  Future<void> _chooseDestination() async {
    final l = await pickCampusLocation(
      context,
      title: 'Destination',
      blockCampus: blockedCampusFor(_pickup),
    );
    if (l != null && mounted) {
      setState(() => _destination = l);
      _calculate();
    }
  }

  Future<void> _calculate() async {
    if (_pickup == null || _destination == null) return;
    final seq = ++_calcSeq;
    setState(() {
      _calculating = true;
      _distance = null; // never show the old route's km for the new places
    });
    final a = LatLngPoint.of(_pickup);
    final b = LatLngPoint.of(_destination);
    // Google route via the route-engine Edge Function; places without a pin
    // fall back to the older estimate.
    final d = a != null && b != null
        ? await _routeService.compute(a, b)
        : await _distanceService.between(_pickup!, _destination!);
    if (!mounted || seq != _calcSeq) return;
    setState(() {
      _distance = d;
      _calculating = false;
    });
    _loadAlong(d, seq);
  }

  /// Lists the admin Locations within 500 m of the route, in route order.
  Future<void> _loadAlong(RouteDistance d, int seq) async {
    final line = d.polyline;
    if (line == null || line.isEmpty) {
      setState(() {
        _along = const [];
        _routePoints = const [];
        _googlePlaces = null;
      });
      return;
    }
    setState(() {
      _alongLoading = true;
      _googlePlaces = null;
    });
    final google = await _routeService.placesOnRoute(line);
    if (!mounted || seq != _calcSeq) return;
    if (google != null) {
      setState(() {
        _googlePlaces = google;
        _routePoints = simplifyRoute(decodeRoute(line));
        _alongLoading = false;
      });
      return;
    }
    try {
      final route = decodeRoute(line);
      final rows = await _supabase
          .from('campus_locations')
          .select('id, location_name, campus, latitude, longitude');
      final hits = <({Map<String, dynamic> place, double offM, double alongM})>[];
      for (final r in List<Map<String, dynamic>>.from(rows)) {
        final lat = (r['latitude'] as num?)?.toDouble();
        final lng = (r['longitude'] as num?)?.toDouble();
        if (lat == null || lng == null) continue;
        final h = hitRoute(route, GeoPoint(lat, lng));
        if (h.meters <= 500) hits.add((place: r, offM: h.meters, alongM: h.alongMeters));
      }
      hits.sort((a, b) => a.alongM.compareTo(b.alongM));
      if (!mounted || seq != _calcSeq) return;
      setState(() {
        _along = hits;
        _routePoints = simplifyRoute(route);
      });
    } catch (e) {
      debugPrint('Places along route: $e');
    } finally {
      if (mounted) setState(() => _alongLoading = false);
    }
  }

  Widget _alongRouteCard() {
    if (_distance == null || _calculating) return const SizedBox.shrink();
    final pickId = _pickup?['id']?.toString();
    final destId = _destination?['id']?.toString();
    final google = _googlePlaces;
    return _card(
      children: [
        Row(
          children: [
            Expanded(child: _label('Places Around The Route')),
            if (google != null) const NxPill('Google Maps', color: Nx.teal, background: Nx.tealSoft),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          google != null
              ? 'Places within 500 m of your route, in route order.'
              : 'NexRide Locations within 500 m of your route, in route order.',
          style: const TextStyle(fontSize: 12, color: Nx.muted),
        ),
        const SizedBox(height: 10),
        if (_alongLoading)
          const LinearProgressIndicator(minHeight: 3, color: Nx.purple)
        else if (google != null) ...[
          _stopRow(_pickup?['location_name']?.toString() ?? 'Pickup', 'Start', end: true),
          for (final g in google)
            if (!(g.isNexRide && (g.id == pickId || g.id == destId)))
              _stopRow(g.name, g.tag, sub: g.address),
          _stopRow(_destination?['location_name']?.toString() ?? 'Destination', 'End', end: true),
        ] else if (_along.isEmpty)
          const Text(
            'No other Locations found along this route.',
            style: TextStyle(fontSize: 12.5, color: Nx.subtle),
          )
        else
          for (var i = 0; i < _along.length; i++)
            () {
              final a = _along[i];
              final id = a.place['id'].toString();
              final tag = id == pickId
                  ? 'Start'
                  : id == destId
                  ? 'End'
                  : a.offM <= 60
                  ? 'On Route'
                  : '${(a.offM / 1000).toStringAsFixed(1)} KM from Route';
              final end = id == pickId || id == destId;
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    Icon(
                      end ? Icons.radio_button_checked_rounded : Icons.circle_outlined,
                      size: 15,
                      color: end ? Nx.purple : Nx.subtle,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        a.place['location_name']?.toString() ?? 'Place',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: end ? FontWeight.w700 : FontWeight.w600,
                          color: Nx.ink,
                        ),
                      ),
                    ),
                    Text(
                      tag,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: end || tag == 'On Route' ? Nx.teal : Nx.subtle,
                      ),
                    ),
                  ],
                ),
              );
            }(),
        if (!_alongLoading)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _addNewPlace,
              icon: const Icon(Icons.add_location_alt_outlined, size: 18, color: Nx.purple),
              label: const Text(
                'Add New Place',
                style: TextStyle(fontWeight: FontWeight.w700, color: Nx.purple),
              ),
            ),
          ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 10),
          child: Divider(height: 1, color: Nx.line),
        ),
        Row(
          children: [
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Accept Requests Along the Route',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Nx.ink),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Passengers going your way can send you a Join Request. You choose Accept or Decline.',
                    style: TextStyle(fontSize: 12, color: Nx.muted),
                  ),
                ],
              ),
            ),
            Switch(
              value: _acceptAlong,
              activeThumbColor: Nx.purple,
              onChanged: (v) => setState(() => _acceptAlong = v),
            ),
          ],
        ),
      ],
    );
  }

  /// Saves the Google places shown in Places Around The Route to NexRide
  /// Locations (once, by Google place id) so Passengers can search them.
  /// Never blocks publishing.
  Future<void> _saveRoutePlaces() async {
    final google = [
      for (final g in _googlePlaces ?? const <RoutePlace>[])
        if (!g.isNexRide && (g.id ?? '').isNotEmpty)
          {'place_id': g.id, 'name': g.name, 'lat': g.lat, 'lng': g.lng},
    ];
    if (google.isEmpty) return;
    try {
      await _supabase.rpc('save_route_places', params: {'p_places': google});
    } catch (e) {
      debugPrint('save_route_places: $e');
    }
  }

  /// "Add New Place": name + pin on the map, saved for everyone. The list
  /// reloads so the new place shows at once.
  Future<void> _addNewPlace() async {
    final pts = decodeRoute(_distance?.polyline ?? '');
    final added = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => AddPlaceScreen(
          route: [for (final p in pts) LatLng(p.lat, p.lng)],
        ),
      ),
    );
    if (added != null && mounted && _distance != null) {
      _loadAlong(_distance!, _calcSeq);
    }
  }

  /// One row of Places Around The Route.
  Widget _stopRow(String name, String tag, {bool end = false, String? sub}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        Icon(
          end ? Icons.radio_button_checked_rounded : Icons.circle_outlined,
          size: 15,
          color: end ? Nx.purple : Nx.subtle,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: end ? FontWeight.w700 : FontWeight.w600,
                  color: Nx.ink,
                ),
              ),
              if (sub != null && sub.isNotEmpty)
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11.5, color: Nx.subtle),
                ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Text(
          tag,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: end || tag == 'On Route' ? Nx.teal : Nx.subtle,
          ),
        ),
      ],
    ),
  );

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

  Future<void> _addVehicle() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const AddEditVehicleScreen()));
    if (mounted) _load();
  }

  Future<void> _publish() async {
    if (_publishing) return;
    if (_vehicleId == null) return _showMessage('Add your vehicle first.');
    if (_pickup == null || _destination == null) {
      return _showMessage('Choose pickup and destination.');
    }
    if (_pickup!['id'].toString() == _destination!['id'].toString()) {
      return _showMessage('Pickup and destination must be different places.');
    }

    if (_distance == null) {
      return _showMessage('Wait for the route distance, then try again.');
    }

    if (_seats < 1 || _seats > _maxSeats) {
      return _showMessage('Choose how many Seats to offer (1 to $_maxSeats).');
    }

    final departure = DateTime(
      _date.year,
      _date.month,
      _date.day,
      _time.hour,
      _time.minute,
    );
    if (!departure.isAfter(DateTime.now().add(const Duration(minutes: 15)))) {
      return _showMessage('Departure must be at least 15 minutes from now.');
    }

    setState(() => _publishing = true);
    try {
      final ride = await _rideService.createRide(
        pickupLocationId: _pickup!['id'].toString(),
        destinationLocationId: _destination!['id'].toString(),
        departureTime: departure,
        availableSeats: _seats,
        fare: Fare.of(_distance!.km, 1, _rules).eachPays,
        distanceKm: _distance!.km,
        vehicleId: _vehicleId!,
        notes: _notesController.text.trim().isEmpty
            ? null
            : nxSentence(_notesController.text),
      );

      // Extra details added by the upgrade.
      await _supabase
          .from('rides')
          .update({
            'women_only': _canOfferWomenOnly && _womenOnly,
            'wait_minutes': _wait,
            'accept_along_route': _acceptAlong,
            // Always save the route points (even if Places Around The Route
            // hasn't finished loading), so Passengers along the way find it.
            if (_routePoints.isNotEmpty)
              'route_points': _routePoints
            else if (_distance!.polyline?.isNotEmpty ?? false)
              'route_points': simplifyRoute(decodeRoute(_distance!.polyline!)),
            'seats_offered': _seats,
            if (_distance!.distanceM != null) 'route_distance_m': _distance!.distanceM,
            if (_distance!.durationS != null) 'route_duration_s': _distance!.durationS,
            if (_distance!.polyline != null) 'route_polyline': _distance!.polyline,
          })
          .eq('id', ride['id']);

      await _saveRoutePlaces();

      if (!mounted) return;
      nxSuccess(context, 'Ride published! Students can now book it.');
      Navigator.of(context).pop(true);
    } on PostgrestException catch (e) {
      debugPrint('Publish ride failed: ${e.message} | ${e.code} | ${e.details}');
      _showMessage(
        e.hint == 'nexride_user'
            ? e.message
            : e.message.contains('Only verified Female drivers')
            ? 'Only verified Female drivers can offer Women Passengers Only rides.'
            : 'Could not publish the ride. Please try again.',
      );
    } catch (e) {
      debugPrint('Publish ride failed: $e');
      _showMessage('Could not publish the ride. Please try again.');
    } finally {
      if (mounted) setState(() => _publishing = false);
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    showAppSnack(context, message, success: false); // only errors use this
  }

  // --------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Nx.page,
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: Nx.purple))
          : ListView(
              padding: EdgeInsets.zero,
              children: [
                const NxFormHeader(
                  title: 'Offer a Ride',
                  subtitle: 'Offer a ride to fellow UPSI students.',
                ),
                Transform.translate(
                  offset: const Offset(0, -24),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _vehicleCard(),
                        const SizedBox(height: 14),
                        _routeCard(),
                        const SizedBox(height: 14),
                        _seatsAndFareCard(),
                        const SizedBox(height: 14),
                        _alongRouteCard(),
                        const SizedBox(height: 14),
                        if (_canOfferWomenOnly)
                          _whoCanBookCard()
                        else
                          _card(children: [
                            _label('Who can book this ride?'),
                            const SizedBox(height: 10),
                            _genderRulesNote,
                          ]),
                        const SizedBox(height: 14),
                        _notesCard(),
                      ],
                    ),
                  ),
                ),
              ],
            ),
      bottomNavigationBar: _loading
          ? null
          : Container(
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: Color(0xFFECECEE))),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: SizedBox(
                    height: 52,
                    child: ElevatedButton(
                      onPressed: _publishing ? null : _publish,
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
                      child: _publishing
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Text(
                              'Publish Ride · $_seats Seat${_seats == 1 ? '' : 's'}',
                            ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  Widget _card({required List<Widget> children}) => Container(
    padding: const EdgeInsets.all(16),
    decoration: Nx.cardBox(),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );

  Widget _label(String text) => Text(
    text,
    style: const TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      color: Color(0xFF3F3F46),
    ),
  );

  Widget _vehicleCard() {
    return _card(
      children: [
        Row(
          children: [
            Expanded(child: _label('Choose Your Vehicle')),
            const NxPill(
              'Verified Driver',
              color: Nx.green,
              background: Nx.greenSoft,
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (_vehicles.isEmpty)
          OutlinedButton.icon(
            onPressed: _addVehicle,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add your vehicle'),
            style: OutlinedButton.styleFrom(
              foregroundColor: Nx.purple,
              minimumSize: const Size.fromHeight(48),
              side: const BorderSide(color: Nx.purpleBorder, width: 1.5),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ..._vehicles.map((v) {
          final selected = v['id'].toString() == _vehicleId;
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Material(
              color: selected ? const Color(0xFFF9F7FB) : Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  color: selected ? Nx.purple : Nx.border,
                  width: selected ? 2 : 1.5,
                ),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => setState(() => _vehicleId = v['id'].toString()),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: Nx.purpleSoft,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        alignment: Alignment.center,
                        child: const Nx3d(NxIcons.car, size: 34),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${v['vehicle_model']} · ${v['color']}',
                              style: const TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                color: Nx.ink,
                              ),
                            ),
                            Text(
                              '${v['registration_number']}',
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: Nx.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (selected)
                        const Icon(Icons.check_rounded, color: Nx.purple),
                    ],
                  ),
                ),
              ),
            ),
                if (selected) ...[
                  const SizedBox(height: 8),
                  _seatsRow(),
                ],
              ],
            ),
          );
        }),
      ],
    );
  }

  /// "How many Seats to Offer?" under the selected vehicle.
  Widget _seatsRow() {
    Widget btn(String t, {required bool plus, VoidCallback? onTap}) => Semantics(
      button: true,
      label: plus ? 'More Seats' : 'Fewer Seats',
      child: Material(
        color: plus ? (onTap == null ? const Color(0xFFC9B5CC) : const Color(0xFF6B2D6F)) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: plus ? BorderSide.none : const BorderSide(color: Color(0xFFE4E4E7)),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Center(
              child: Text(
                t,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: plus ? Colors.white : (onTap == null ? Nx.faint : Nx.ink),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF6F6F7),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'How many Seats to Offer?',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Nx.ink),
                ),
                const SizedBox(height: 2),
                const Text(
                  'For this ride only · 1 to $_maxSeats Seats',
                  style: TextStyle(fontSize: 12, color: Color(0xFF71717A)),
                ),
              ],
            ),
          ),
          btn('−', plus: false, onTap: _seats > 0 ? () => _setSeats(_seats - 1) : null),
          SizedBox(
            width: 40,
            child: Text(
              _seats == 0 ? '–' : '$_seats',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Nx.ink),
            ),
          ),
          btn('+', plus: true, onTap: _seats < _maxSeats ? () => _setSeats(_seats + 1) : null),
        ],
      ),
    );
  }

  Widget _routeCard() {
    return _card(
      children: [
        _label('Route'),
        const SizedBox(height: 10),
        NxFieldButton(
          label: 'Pickup location',
          value: _pickup == null ? 'Choose location' : locationLabel(_pickup!),
          empty: _pickup == null,
          leading: const Nx3d(NxIcons.pin, size: 26),
          onTap: _choosePickup,
        ),
        const SizedBox(height: 8),
        NxFieldButton(
          label: 'Destination',
          value: _destination == null
              ? 'Choose location'
              : locationLabel(_destination!),
          empty: _destination == null,
          leading: const Nx3d(NxIcons.pinRed, size: 26),
          onTap: _chooseDestination,
        ),
        const SizedBox(height: 6),
        const Text(
          'Pickup and destination must be different places.',
          style: TextStyle(fontSize: 12, color: Nx.muted),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: NxFieldButton(
                label: 'Departure date',
                value: nxDateLabel(_date),
                leading: const Nx3d(NxIcons.cal, size: 26),
                onTap: _chooseDate,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: NxFieldButton(
                label: 'Departure time',
                value: nxTimeLabel(_time),
                leading: const Nx3d(NxIcons.clock, size: 26),
                onTap: _chooseTime,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _label('I can wait at pickup'),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: const Color(0xFFF4F4F5),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [0, 10, 15].map((m) {
              final on = _wait == m;
              return Expanded(
                child: GestureDetector(
                  onTap: () => setState(() => _wait = m),
                  child: Semantics(
                    selected: on,
                    button: true,
                    child: Container(
                      height: 40,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: on ? Colors.white : Colors.transparent,
                        borderRadius: BorderRadius.circular(9),
                        boxShadow: on
                            ? const [
                                BoxShadow(
                                  color: Color(0x1F111114),
                                  blurRadius: 4,
                                  offset: Offset(0, 1),
                                ),
                              ]
                            : null,
                      ),
                      child: Text(
                        m == 0 ? 'On time' : 'Up to $m min',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: on ? Nx.purple : Nx.subtle,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          _waitNote(),
          style: const TextStyle(fontSize: 12, color: Nx.muted),
        ),
      ],
    );
  }

  String _waitNote() {
    final dep = DateTime(
      _date.year,
      _date.month,
      _date.day,
      _time.hour,
      _time.minute,
    );
    String hm(DateTime t) =>
        nxTimeLabel(TimeOfDay(hour: t.hour, minute: t.minute));
    final leaves = _wait == 0
        ? 'Leaves ${hm(dep)}'
        : 'Leaves ${hm(dep)} – ${hm(dep.add(Duration(minutes: _wait)))}';
    return TimeRules.isStrict
        ? 'Passengers see: $leaves · Booking closes at ${hm(dep.subtract(const Duration(minutes: 10)))}'
        : 'Passengers see: $leaves · Booking open until you Start the Trip';
  }

  Widget _seatsAndFareCard() {
    final km = _distance?.km;
    final rules = _rules;
    final trip = km == null ? null : Fare.of(km, 1, rules);

    Widget cell(String t, {bool head = false, Color? color, TextAlign align = TextAlign.left, bool bold = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 8),
          child: Text(
            t,
            textAlign: align,
            style: TextStyle(
              fontSize: head ? 11.5 : 13,
              fontWeight: head ? FontWeight.w700 : (bold ? FontWeight.w800 : FontWeight.w500),
              color: color ?? (head ? Nx.subtle : Nx.ink),
            ),
          ),
        );

    return _card(
      children: [
        Row(
          children: [
            Expanded(child: _label('Trip Fare (Set by NexRide)')),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Nx.tealSoft,
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.lock_rounded, size: 12, color: Nx.teal),
                  SizedBox(width: 4),
                  Text(
                    'Fixed',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: Nx.teal,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Nx.tealSoft,
            borderRadius: BorderRadius.circular(12),
          ),
          child: _pickup == null || _destination == null
              ? const Text(
                  'Choose pickup and destination to calculate the fare.',
                  style: TextStyle(
                    fontSize: 13,
                    color: Nx.teal,
                    fontWeight: FontWeight.w600,
                  ),
                )
              : _calculating
              ? const Row(
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Nx.teal,
                      ),
                    ),
                    SizedBox(width: 10),
                    Text(
                      'Getting distance…',
                      style: TextStyle(fontSize: 13, color: Nx.teal),
                    ),
                  ],
                )
              : trip == null
              ? const Text(
                  'Could not get the route distance. Choose the places again.',
                  style: TextStyle(fontSize: 13, color: Nx.red, fontWeight: FontWeight.w600),
                )
              : Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      alignment: Alignment.center,
                      child: const Nx3d(NxIcons.map, size: 30),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${_pickup!['location_name']} → ${_destination!['location_name']}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: Nx.teal,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            '${_distance!.km.toStringAsFixed(1)} KM · about ${_distance!.minutes} min',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: Nx.ink,
                            ),
                          ),
                          Text(
                            _distance!.sourceLabel,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: Nx.subtle,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        const Text(
                          'Trip Fare',
                          style: TextStyle(fontSize: 11.5, color: Nx.subtle),
                        ),
                        Text(
                          rm(trip.tripFare),
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: Nx.teal,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
        ),
        if (trip != null && !_calculating) ...[
          const SizedBox(height: 6),
          const RulesInfo('RM1 / KM · Fixed Price', topic: RuleTopic.fare),
          const SizedBox(height: 14),
          _label('Each Passenger Pays'),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: Nx.line),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Table(
              columnWidths: const {
                0: FlexColumnWidth(1.2),
                1: FlexColumnWidth(1.3),
                2: FlexColumnWidth(1.3),
                3: FlexColumnWidth(1.2),
              },
              children: [
                TableRow(
                  decoration: const BoxDecoration(color: Color(0xFFF9F9FB)),
                  children: [
                    cell('Passengers', head: true),
                    cell('Each Pays', head: true),
                    cell('You Collect', head: true),
                    cell('After ${rules.commissionLabel}', head: true, align: TextAlign.right),
                  ],
                ),
                for (var n = 1; n <= (_seats < 1 ? 1 : _seats); n++)
                  () {
                    final f = Fare.of(km!, n, rules);
                    final on = n == _seats; // the seats chosen for this ride
                    return TableRow(
                      decoration: on ? const BoxDecoration(color: Color(0xFFF9F7FB)) : null,
                      children: [
                        cell('$n', bold: on),
                        cell(rm(f.eachPays), color: Nx.teal, bold: on),
                        cell(rm(f.driverCollects), bold: on),
                        cell(rm(f.driverEarns), align: TextAlign.right, bold: on),
                      ],
                    );
                  }(),
              ],
            ),
          ),
          const SizedBox(height: 8),
          const RulesInfo('Share More, Pay Less: Fare Split Equally (Rounded Up To RM0.50)', topic: RuleTopic.sharedFare),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFF0FDF4),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Row(
              children: [
                Icon(Icons.trending_flat_rounded, size: 16, color: Nx.green),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'No Surge Pricing · The fare never changes with time, rain or demand.',
                    style: TextStyle(fontSize: 12, color: Nx.green, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _whoCanBookCard() {
    Widget option(bool women, String title, String sub) {
      final on = _womenOnly == women;
      final c = women ? Nx.pink : Nx.purple;
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: on
              ? (women ? const Color(0xFFFDF6FA) : const Color(0xFFF9F7FB))
              : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: on ? c : Nx.border, width: 1.5),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _womenOnly = women),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: Nx.ink,
                          ),
                        ),
                        Text(
                          sub,
                          style: const TextStyle(fontSize: 12, color: Nx.muted),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    on
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_off_rounded,
                    color: on ? c : Nx.faint,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return _card(
      children: [
        _label('Who can book this ride?'),
        const SizedBox(height: 10),
        option(false, 'Everyone', 'Any UPSI student can book'),
        option(
          true,
          'Women Passengers Only',
          'Only female students can see and book',
        ),
        const WomenOnlyNote(
          text:
              'Only female students can see and book a Women Passengers Only ride. Shown to verified female drivers.',
        ),
        const SizedBox(height: 10),
        _genderRulesNote,
      ],
    );
  }

  /// Pink "Gender Safety Rules (Automatic)" box (checked on the server).
  static const Widget _genderRulesNote = RulesInfo(
    'Safe Ride Rules Apply',
    topic: RuleTopic.safeRide,
    color: Nx.pink,
    bold: true,
  );

  Widget _notesCard() {
    return _card(
      children: [
        _label('Notes (optional)'),
        const SizedBox(height: 8),
        TextField(
          controller: _notesController,
          textCapitalization: TextCapitalization.sentences,
          maxLines: 2,
          maxLength: 200,
          decoration: InputDecoration(
            hintText: 'Pickup details or other information',
            counterText: '',
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Nx.border, width: 1.5),
            ),
          ),
        ),
        const SizedBox(height: 10),
        const Divider(height: 1, color: Nx.line),
        const SizedBox(height: 10),
        Row(
          children: [
            const Text(
              'Paid by ',
              style: TextStyle(fontSize: 12.5, color: Nx.subtle),
            ),
            Expanded(
              child: Text(
                _paidBy,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: Nx.ink,
                ),
              ),
            ),
            TextButton(
              onPressed: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const PaymentMethodsScreen(),
                  ),
                );
                if (mounted) _load();
              },
              style: TextButton.styleFrom(
                foregroundColor: Nx.purple,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                minimumSize: const Size(0, 36),
              ),
              child: const Text(
                'Change',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
