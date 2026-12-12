import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/route_distance_service.dart';
import '../../../core/theme/nexride_ui.dart';
import '../services/campus_location_service.dart';
import '../services/ride_service.dart';
import '../widgets/location_picker.dart';
import '../../../core/widgets/nx_snackbar.dart';

/// Edit a ride you offered (only while it is still "available").
/// Same layout as Offer a Ride.
class EditRideScreen extends StatefulWidget {
  const EditRideScreen({super.key, required this.ride});

  final Map<String, dynamic> ride;

  @override
  State<EditRideScreen> createState() => _EditRideScreenState();
}

class _EditRideScreenState extends State<EditRideScreen> {
  static const double farePerKm = 1.00;

  final _supabase = Supabase.instance.client;
  final _rideService = RideService();
  final _distanceService = RouteDistanceService();
  final _notesController = TextEditingController();

  bool _loading = true;
  bool _saving = false;

  Map<String, dynamic>? _pickup;
  Map<String, dynamic>? _destination;
  late DateTime _date;
  late TimeOfDay _time;
  int _seats = 1;
  int _capacity = 4;
  int _wait = 0;

  RouteDistance? _distance;
  bool _calculating = false;
  double? _fare;

  @override
  void initState() {
    super.initState();
    final dep =
        DateTime.tryParse(
          widget.ride['departure_time']?.toString() ?? '',
        )?.toLocal() ??
        DateTime.now().add(const Duration(hours: 1));
    _date = DateTime(dep.year, dep.month, dep.day);
    _time = TimeOfDay(hour: dep.hour, minute: dep.minute);
    _seats = (widget.ride['available_seats'] as num?)?.toInt() ?? 1;
    _fare = (widget.ride['fare'] as num?)?.toDouble();
    _wait = (widget.ride['wait_minutes'] as num?)?.toInt() ?? 0;
    _notesController.text = widget.ride['notes']?.toString() ?? '';
    _load();
  }

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final all = await CampusLocationService().getAllCampusLocations();
      Map<String, dynamic>? find(dynamic id) {
        for (final l in all) {
          if (l['id'].toString() == id?.toString()) {
            return Map<String, dynamic>.from(l);
          }
        }
        return null;
      }

      // Extra columns (wait, distance) and seat capacity of the car.
      final extra = await _supabase
          .from('rides')
          .select('wait_minutes, distance_km, vehicle_id')
          .eq('id', widget.ride['id'])
          .maybeSingle();
      int capacity = 4;
      final vehicleId = extra?['vehicle_id'] ?? widget.ride['vehicle_id'];
      if (vehicleId != null) {
        final v = await _supabase
            .from('vehicles')
            .select('seat_capacity')
            .eq('id', vehicleId)
            .maybeSingle();
        capacity = ((v?['seat_capacity'] as num?)?.toInt() ?? 4).clamp(1, 8);
      }

      if (!mounted) return;
      setState(() {
        _pickup = find(widget.ride['pickup_location_id']);
        _destination = find(widget.ride['destination_location_id']);
        _wait = (extra?['wait_minutes'] as num?)?.toInt() ?? _wait;
        final km = (extra?['distance_km'] as num?)?.toDouble();
        if (km != null) {
          _distance = RouteDistance(
            km: km,
            minutes: (km / 40 * 60).round(),
            fromGoogle: true,
          );
        }
        _capacity = capacity;
        _seats = _seats.clamp(1, _capacity);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      debugPrint('Edit ride load failed: $e');
      _toast('Could not load this ride. Please try again.', error: true);
    }
  }

  /// km × RM 1.00, to 2 decimals, between RM 1 and RM 50.
  double? get _suggested => _distance == null
      ? null
      : ((_distance!.km * farePerKm * 100).round() / 100)
            .clamp(1.0, 50.0)
            .toDouble();

  /// Bumped on every new calculation so an older, slower answer is ignored.
  int _calcSeq = 0;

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
      _fare = _suggested;
      _calculating = false;
    });
  }

  Future<void> _chooseDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date.isBefore(DateTime(now.year, now.month, now.day))
          ? now
          : _date,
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

  Future<void> _save() async {
    if (_saving) return;
    if (_pickup == null || _destination == null) {
      return _toast('Choose pickup and destination.', error: true);
    }
    if (_pickup!['id'].toString() == _destination!['id'].toString()) {
      return _toast(
        'Pickup and destination must be different places.',
        error: true,
      );
    }

    if (_fare == null || _fare! <= 0) {
      return _toast('Set a fare first.', error: true);
    }

    final departure = DateTime(
      _date.year,
      _date.month,
      _date.day,
      _time.hour,
      _time.minute,
    );
    if (!departure.isAfter(DateTime.now().add(const Duration(minutes: 15)))) {
      return _toast(
        'Departure must be at least 15 minutes from now.',
        error: true,
      );
    }

    setState(() => _saving = true);
    try {
      await _rideService.updateRide(
        rideId: widget.ride['id'].toString(),
        pickupLocationId: _pickup!['id'].toString(),
        destinationLocationId: _destination!['id'].toString(),
        departureTime: departure,
        availableSeats: _seats,
        fare: _fare!,
        notes: _notesController.text.trim().isEmpty
            ? null
            : _notesController.text.trim(),
      );
      await _supabase
          .from('rides')
          .update({
            'wait_minutes': _wait,
            'distance_km': _distance?.km,
            'suggested_fare': _suggested,
          })
          .eq('id', widget.ride['id']);
      if (!mounted) return;
      _toast('Ride updated successfully. Your passengers have been told.');
      Navigator.of(context).pop(true);
    } on PostgrestException catch (e) {
      _toast(e.message, error: true);
    } catch (e) {
      debugPrint('Edit ride save failed: $e');
      _toast('Could not update the ride. Please try again.', error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _toast(String m, {bool error = false}) {
    if (!mounted) return;
    showAppSnack(context, m, success: !error);
  }

  // --------------------------------------------------------------- build

  Widget _card(List<Widget> children) => Container(
    padding: const EdgeInsets.all(16),
    decoration: Nx.cardBox(),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );

  Widget _label(String t) => Text(
    t,
    style: const TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      color: Color(0xFF3F3F46),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Nx.page,
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: Nx.purple))
          : ListView(
              padding: EdgeInsets.zero,
              children: [
                const NxPageHeader(
                  title: 'Edit Ride',
                  subtitle: 'Passengers who booked will be told about changes.',
                ),
                Transform.translate(
                  offset: const Offset(0, -24),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _card([
                          _label('Route'),
                          const SizedBox(height: 10),
                          NxFieldButton(
                            label: 'Pickup location',
                            value: _pickup == null
                                ? 'Choose location'
                                : locationLabel(_pickup!),
                            empty: _pickup == null,
                            leading: const Icon(
                              Icons.location_on_outlined,
                              size: 18,
                              color: Nx.purple,
                            ),
                            onTap: _choosePickup,
                          ),
                          const SizedBox(height: 8),
                          NxFieldButton(
                            label: 'Destination',
                            value: _destination == null
                                ? 'Choose location'
                                : locationLabel(_destination!),
                            empty: _destination == null,
                            leading: const Icon(
                              Icons.location_on_outlined,
                              size: 18,
                              color: Nx.purple,
                            ),
                            onTap: _chooseDestination,
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: NxFieldButton(
                                  label: 'Departure date',
                                  value: nxDateLabel(_date),
                                  leading: const Icon(
                                    Icons.calendar_today_outlined,
                                    size: 18,
                                    color: Nx.purple,
                                  ),
                                  onTap: _chooseDate,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: NxFieldButton(
                                  label: 'Departure time',
                                  value: nxTimeLabel(_time),
                                  leading: const Icon(
                                    Icons.schedule_rounded,
                                    size: 18,
                                    color: Nx.purple,
                                  ),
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
                                    child: Container(
                                      height: 40,
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        color: on
                                            ? Colors.white
                                            : Colors.transparent,
                                        borderRadius: BorderRadius.circular(9),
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
                                );
                              }).toList(),
                            ),
                          ),
                        ]),
                        const SizedBox(height: 14),
                        _card([
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _label('Available passenger seats'),
                                    Text(
                                      'Max $_capacity for this vehicle',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Nx.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              NxStepper(
                                value: '$_seats',
                                onMinus: _seats > 1
                                    ? () => setState(() => _seats--)
                                    : null,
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
                          Row(
                            children: [
                              Expanded(child: _label('Your trip fare')),
                              if (_calculating)
                                const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Nx.teal,
                                  ),
                                )
                              else if (_suggested != null &&
                                  _fare != null &&
                                  (_fare! - _suggested!).abs() > 0.001)
                                TextButton(
                                  onPressed: () =>
                                      setState(() => _fare = _suggested),
                                  style: TextButton.styleFrom(
                                    foregroundColor: Nx.purple,
                                    padding: EdgeInsets.zero,
                                  ),
                                  child: Text(
                                    'Use suggested RM ${_suggested!.toStringAsFixed(2)}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              NxStepper(
                                value: _fare == null
                                    ? 'RM --'
                                    : 'RM ${_fare!.toStringAsFixed(2)}',
                                onMinus: (_fare ?? 0) > 1
                                    ? () => setState(() => _fare = _fare! - 0.5)
                                    : null,
                                onPlus: _fare != null && _fare! < 50
                                    ? () => setState(() => _fare = _fare! + 0.5)
                                    : null,
                              ),
                            ],
                          ),
                          if (_distance != null) ...[
                            const SizedBox(height: 8),
                            Text(
                              '${_distance!.km.toStringAsFixed(1)} km × RM 1.00 per km = RM ${_suggested!.toStringAsFixed(2)} suggested',
                              style: const TextStyle(
                                fontSize: 12,
                                color: Nx.muted,
                              ),
                            ),
                          ],
                        ]),
                        const SizedBox(height: 14),
                        _card([
                          _label('Notes (optional)'),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _notesController,
                            maxLines: 2,
                            maxLength: 200,
                            decoration: InputDecoration(
                              hintText: 'Pickup details or other information',
                              counterText: '',
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(
                                  color: Nx.border,
                                  width: 1.5,
                                ),
                              ),
                            ),
                          ),
                        ]),
                        const SizedBox(height: 24),
                      ],
                    ),
                  ),
                ),
              ],
            ),
      bottomNavigationBar: _loading
          ? null
          : NxBottomBar(
              child: ElevatedButton(
                onPressed: _saving ? null : _save,
                style: nxPrimaryButton(),
                child: _saving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('Save changes'),
              ),
            ),
    );
  }
}
