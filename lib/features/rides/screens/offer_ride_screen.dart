import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/route_distance_service.dart';
import '../../../core/widgets/women_only_icon.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../../core/utils/text_format.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../../drivers/screens/add_edit_vehicle_screen.dart';
import '../../drivers/vehicle_service.dart';
import '../../payments/screens/payment_methods_screen.dart';
import '../services/ride_service.dart';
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
  static const double farePerKm = 1.00; // RM 1 per km, whole trip

  final _supabase = Supabase.instance.client;
  final _vehicleService = VehicleService();
  final _rideService = RideService();
  final _distanceService = RouteDistanceService();
  final _notesController = TextEditingController();
  final _fareController = TextEditingController();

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
  int _seats = 3;

  RouteDistance? _distance;
  bool _calculating = false;
  double? _fare;
  bool _womenOnly = false;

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
    _fareController.dispose();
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
        _vehicles = vehicles;
        _vehicleId = vehicles.isNotEmpty
            ? vehicles.first['id'].toString()
            : null;
        _seats = _seats.clamp(1, _capacity);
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

  int get _capacity {
    final v = _vehicles.where((v) => v['id'].toString() == _vehicleId).toList();
    if (v.isEmpty) return 4;
    return ((v.first['seat_capacity'] as num?)?.toInt() ?? 4).clamp(1, 8);
  }

  /// km × RM 1.00, to 2 decimals, between RM 1 and RM 50 (same as the fare box).
  double? get _suggested => _distance == null
      ? null
      : ((_distance!.km * farePerKm * 100).round() / 100)
            .clamp(1.0, 50.0)
            .toDouble();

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
    final d = await _distanceService.between(_pickup!, _destination!);
    if (!mounted || seq != _calcSeq) return;
    setState(() {
      _distance = d;
      _calculating = false;
    });
    _setFare(_suggested!);
  }

  /// Sets the fare and shows it in the fare box.
  void _setFare(double value) {
    final v = value.clamp(1.0, 50.0).toDouble();
    setState(() => _fare = v);
    _fareController.text = v.toStringAsFixed(2);
  }

  /// What the driver types in the fare box.
  void _onFareTyped(String text) {
    final v = double.tryParse(text.trim());
    setState(() => _fare = v);
  }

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

    if (_fare == null || _fare! <= 0) return _showMessage('Set a fare first.');
    if (_fare! < 1 || _fare! > 50) {
      return _showMessage('Fare must be between RM 1 and RM 50.');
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
        fare: _fare!,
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
            'distance_km': _distance?.km,
            'suggested_fare': _suggested,
          })
          .eq('id', ride['id']);

      if (!mounted) return;
      nxSuccess(context, 'Ride published! Students can now book it.');
      Navigator.of(context).pop(true);
    } on PostgrestException catch (e) {
      debugPrint('Publish ride failed: ${e.message} | ${e.code} | ${e.details}');
      _showMessage(
        e.message.contains('Only verified Female drivers')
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
                        if (_canOfferWomenOnly) ...[
                          const SizedBox(height: 14),
                          _whoCanBookCard(),
                        ],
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
                              'Publish ride · $_seats seat${_seats == 1 ? '' : 's'}',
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
            Expanded(child: _label('Choose your vehicle')),
            const NxPill(
              'Verified driver',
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
            child: Material(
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
                onTap: () => setState(() {
                  _vehicleId = v['id'].toString();
                  _seats = _seats.clamp(1, _capacity);
                }),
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
                              '${v['registration_number']} · ${v['seat_capacity']} passenger seats',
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
          );
        }),
      ],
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
    return 'Passengers see: $leaves · Booking closes at ${hm(dep.subtract(const Duration(minutes: 10)))}';
  }

  Widget _seatsAndFareCard() {
    final suggested = _suggested;
    final changed =
        suggested != null &&
        _fare != null &&
        (_fare! - suggested).abs() > 0.001;

    return _card(
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _label('Available passenger seats'),
                  Text(
                    'Max $_capacity for this vehicle',
                    style: const TextStyle(fontSize: 12, color: Nx.muted),
                  ),
                ],
              ),
            ),
            NxStepper(
              value: '$_seats',
              minusLabel: 'Fewer seats',
              plusLabel: 'More seats',
              onMinus: _seats > 1 ? () => setState(() => _seats--) : null,
              onPlus: _seats < _capacity
                  ? () => setState(() => _seats++)
                  : null,
            ),
          ],
        ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 14),
          child: Divider(height: 1, color: Nx.line),
        ),
        _label('Smart fare suggestion'),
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
                          'Suggested',
                          style: TextStyle(fontSize: 11.5, color: Nx.subtle),
                        ),
                        Text(
                          'RM ${suggested!.toStringAsFixed(2)}',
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
        if (_distance != null && !_calculating) ...[
          const SizedBox(height: 6),
          Text(
            'Formula: ${_distance!.km.toStringAsFixed(1)} KM × RM 1.00 per KM = RM ${suggested!.toStringAsFixed(2)} for the whole trip',
            style: const TextStyle(fontSize: 12, color: Nx.muted),
          ),
        ],
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(child: _label('Your trip fare')),
            const Text(
              'Tap to type · RM 1 to RM 50',
              style: TextStyle(fontSize: 12, color: Nx.muted),
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _fareController,
          onChanged: _onFareTyped,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'^\d{0,2}(\.\d{0,2})?')),
          ],
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            color: Nx.ink,
          ),
          decoration: InputDecoration(
            hintText: '0.00',
            prefixIcon: const Padding(
              padding: EdgeInsets.only(left: 14, right: 8),
              child: Text(
                'RM',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: Nx.muted,
                ),
              ),
            ),
            prefixIconConstraints: const BoxConstraints(minWidth: 0),
            suffixIcon: const Icon(
              Icons.edit_outlined,
              size: 18,
              color: Nx.faint,
            ),
            contentPadding: const EdgeInsets.symmetric(vertical: 14),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Nx.purple, width: 1.5),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Nx.purple, width: 2),
            ),
          ),
        ),
        if (suggested != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              for (final (i, c) in _fareChips(suggested).indexed) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(flex: i == 0 ? 16 : 10, child: _fareChip(c.$1, c.$2)),
              ],
            ],
          ),
        ],
        if (suggested != null && _fare != null) ...[
          const SizedBox(height: 8),
          Text(
            !changed
                ? 'Same as suggested fare.'
                : _fare! > suggested
                ? 'RM ${(_fare! - suggested).toStringAsFixed(2)} above suggested. Passengers see your fare, not the suggestion.'
                : 'RM ${(suggested - _fare!).toStringAsFixed(2)} below suggested. Lower fares fill seats faster.',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: !changed
                  ? Nx.muted
                  : (_fare! > suggested ? Nx.amber : Nx.green),
            ),
          ),
        ],
      ],
    );
  }

  /// Suggested fare, then the whole ringgit below and above it (easier for cash).
  List<(double, String)> _fareChips(double suggested) {
    var lo = suggested.floorToDouble();
    var hi = suggested.ceilToDouble();
    if (lo == hi) {
      lo = suggested - 1;
      hi = suggested + 1;
    }
    lo = lo.clamp(1.0, 50.0).toDouble();
    hi = hi.clamp(1.0, 50.0).toDouble();
    return [
      (suggested, 'Suggested RM ${suggested.toStringAsFixed(2)}'),
      if (lo != suggested) (lo, 'RM ${lo.toStringAsFixed(0)}'),
      if (hi != suggested && hi != lo) (hi, 'RM ${hi.toStringAsFixed(0)}'),
    ];
  }

  Widget _fareChip(double value, String label) {
    final on = _fare != null && (_fare! - value).abs() < 0.001;
    return Material(
      color: on ? Nx.tealSoft : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: on ? Nx.teal : Nx.border, width: 1.5),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () {
          FocusScope.of(context).unfocus();
          _setFare(value);
        },
        child: SizedBox(
          height: 38,
          child: Center(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: on ? Nx.teal : const Color(0xFF3F3F46),
              ),
            ),
          ),
        ),
      ),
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
      ],
    );
  }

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
