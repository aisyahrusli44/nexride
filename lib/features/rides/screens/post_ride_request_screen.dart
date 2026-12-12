import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/nexride_ui.dart';
import '../widgets/location_picker.dart';
import 'find_ride_screen.dart';
import '../../../core/widgets/nx_snackbar.dart';

/// Rider posts "I need a ride around this time". Drivers see it, and it
/// counts toward the Smart demand alert for that pickup place.
class PostRideRequestScreen extends StatefulWidget {
  const PostRideRequestScreen({super.key, this.destination, this.wanted});

  /// Optional: prefilled destination place and wanted time.
  final Map<String, dynamic>? destination;
  final DateTime? wanted;

  @override
  State<PostRideRequestScreen> createState() => _PostRideRequestScreenState();
}

class _PostRideRequestScreenState extends State<PostRideRequestScreen> {
  final _supabase = Supabase.instance.client;
  final _noteController = TextEditingController();

  Map<String, dynamic>? _pickup;
  Map<String, dynamic>? _destination;
  late DateTime _date;
  late TimeOfDay _time;
  int _seats = 1;

  bool _submitting = false;
  String? _postedId;

  @override
  void initState() {
    super.initState();
    final soon = DateTime.now().add(const Duration(minutes: 30));
    final w = widget.wanted != null && widget.wanted!.isAfter(DateTime.now())
        ? widget.wanted!
        : null;
    _date = DateTime((w ?? soon).year, (w ?? soon).month, (w ?? soon).day);
    _time = w != null
        ? TimeOfDay(hour: w.hour, minute: w.minute)
        : TimeOfDay(hour: soon.hour, minute: (soon.minute ~/ 15) * 15);
    _destination = widget.destination;
  }

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  DateTime get _wanted =>
      DateTime(_date.year, _date.month, _date.day, _time.hour, _time.minute);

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
      ).add(const Duration(days: 14)),
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  Future<void> _chooseTime() async {
    final picked = await showTimePicker(context: context, initialTime: _time);
    if (picked != null && mounted) setState(() => _time = picked);
  }

  Future<void> _submit() async {
    final user = _supabase.auth.currentUser;
    if (user == null) return _showMessage('Please sign in again.');
    if (_pickup == null || _destination == null) {
      return _showMessage('Choose pickup and destination.');
    }
    if (_pickup!['id'].toString() == _destination!['id'].toString()) {
      return _showMessage('Pickup and destination must be different places.');
    }

    if (!_wanted.isAfter(DateTime.now())) {
      return _showMessage('Choose a time later than now.');
    }

    setState(() => _submitting = true);
    try {
      final d = _date;
      final row = await _supabase
          .from('ride_requests')
          .insert({
            'passenger_id': user.id,
            'pickup_location_id': _pickup!['id'],
            'destination_location_id': _destination!['id'],
            'travel_date':
                '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}',
            'departure_time':
                '${_time.hour.toString().padLeft(2, '0')}:${_time.minute.toString().padLeft(2, '0')}:00',
            'passenger_count': _seats,
            'status': 'open',
            if (_noteController.text.trim().isNotEmpty)
              'note': _noteController.text.trim(),
          })
          .select('id')
          .single();
      if (!mounted) return;
      setState(() => _postedId = row['id'].toString());
      _showMessage('Ride request posted successfully.', success: true);
    } on PostgrestException catch (e) {
      debugPrint('Post ride request failed: ${e.message}');
      _showMessage('Could not post your request. Please try again.');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _cancel() async {
    final id = _postedId;
    if (id == null) return;
    try {
      await _supabase
          .from('ride_requests')
          .update({'status': 'cancelled'})
          .eq('id', id);
      if (!mounted) return;
      setState(() => _postedId = null);
      _showMessage('Request cancelled.', success: true);
    } catch (e) {
      debugPrint('Cancel ride request failed: $e');
      _showMessage('Could not cancel. Please try again.');
    }
  }

  void _showMessage(String message, {bool success = false}) {
    if (!mounted) return;
    showAppSnack(context, message, success: success);
  }

  @override
  Widget build(BuildContext context) {
    final posted = _postedId != null;

    return Scaffold(
      backgroundColor: Nx.page,
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          const NxFormHeader(
            title: 'Request a Ride',
            subtitle: 'No ride at your time? Tell drivers you need one.',
          ),
          Transform.translate(
            offset: const Offset(0, -24),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: posted ? _postedView() : _formView(),
            ),
          ),
        ],
      ),
      bottomNavigationBar: posted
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
                      onPressed: _submitting ? null : _submit,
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
                      child: _submitting
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Text('Post request'),
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  Widget _formView() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: Nx.cardBox(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Where to?',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF3F3F46),
                ),
              ),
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
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: NxFieldButton(
                      label: 'Date',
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
                      label: 'Leave around',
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
            ],
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: Nx.cardBox(),
          child: Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Seats needed',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF3F3F46),
                      ),
                    ),
                    Text(
                      'Book for friends too (max 4)',
                      style: TextStyle(fontSize: 12, color: Nx.muted),
                    ),
                  ],
                ),
              ),
              NxStepper(
                value: '$_seats',
                minusLabel: 'Fewer seats',
                plusLabel: 'More seats',
                onMinus: _seats > 1 ? () => setState(() => _seats--) : null,
                onPlus: _seats < 4 ? () => setState(() => _seats++) : null,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: Nx.cardBox(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Note to drivers (optional)',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF3F3F46),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _noteController,
                maxLines: 2,
                maxLength: 150,
                decoration: InputDecoration(
                  hintText: 'e.g. I have a big bag',
                  counterText: '',
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: Nx.border, width: 1.5),
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Nx.orangeSoft,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.trending_up_rounded, size: 18, color: Nx.orange),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Verified drivers can see your request and offer you a seat. It also counts toward the demand alert'
                  '${_pickup != null ? ' for ${_pickup!['location_name']}' : ''}.',
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: Color(0xFF7C2D12),
                    height: 1.5,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _postedView() {
    final closesAt = _wanted.add(const Duration(minutes: 30));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(18, 24, 18, 18),
          decoration: Nx.cardBox(),
          child: Column(
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: const BoxDecoration(
                  color: Nx.greenSoft,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.check_rounded,
                  size: 32,
                  color: Nx.green,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Request posted',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: Nx.ink,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                "We'll notify you when a driver offers a seat. Your request closes automatically at "
                '${nxTimeLabel(TimeOfDay(hour: closesAt.hour, minute: closesAt.minute))}.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13.5,
                  color: Nx.subtle,
                  height: 1.5,
                ),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Divider(height: 1, color: Nx.line),
              ),
              _row(
                'Route',
                '${_pickup?['location_name']} → ${_destination?['location_name']}',
              ),
              _row(
                'Time',
                '${nxDateLabel(_date)} · around ${nxTimeLabel(_time)}',
              ),
              _row('Seats', '$_seats'),
            ],
          ),
        ),
        const SizedBox(height: 14),
        OutlinedButton(
          onPressed: () => Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => const FindRideScreen()),
          ),
          style: OutlinedButton.styleFrom(
            foregroundColor: Nx.purple,
            minimumSize: const Size.fromHeight(50),
            side: const BorderSide(color: Nx.purpleBorder, width: 1.5),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          child: const Text(
            'See rides available now',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        TextButton(
          onPressed: _cancel,
          style: TextButton.styleFrom(
            foregroundColor: Nx.red,
            minimumSize: const Size.fromHeight(44),
          ),
          child: const Text(
            'Cancel request',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }

  Widget _row(String k, String v) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      children: [
        Text(k, style: const TextStyle(fontSize: 13.5, color: Nx.muted)),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            v,
            textAlign: TextAlign.right,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: Nx.ink,
            ),
          ),
        ),
      ],
    ),
  );
}
