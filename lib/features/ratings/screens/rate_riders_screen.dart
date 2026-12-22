import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/nexride_ui.dart';
import '../services/rating_service.dart';
import '../widgets/rating_widgets.dart';
import '../../../core/widgets/nx_snackbar.dart';

/// Driver rates each rider after completing a ride.
/// [ride] is one of my ride rows (needs id, fare, pickup_location, destination, departure_time).
class RateRidersScreen extends StatefulWidget {
  const RateRidersScreen({super.key, required this.ride});

  final Map<String, dynamic> ride;

  @override
  State<RateRidersScreen> createState() => _RateRidersScreenState();
}

class _RateRidersScreenState extends State<RateRidersScreen> {
  final _service = RatingService();

  bool _loading = true;
  bool _sending = false;
  bool _done = false;
  List<Map<String, dynamic>> _riders = [];
  Set<String> _rated = {};
  final Map<String, int> _stars = {};
  final Map<String, Set<String>> _tags = {};

  String get _rideId => widget.ride['id'].toString();
  List<Map<String, dynamic>> get _toRate =>
      _riders.where((r) => !_rated.contains(r['id'].toString())).toList();
  bool get _ready =>
      _toRate.isNotEmpty &&
      _toRate.every((r) => (_stars[r['id'].toString()] ?? 0) > 0);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final riders = await _service.ridersOf(_rideId);
      final rated = await _service.alreadyRated(_rideId);
      if (!mounted) return;
      setState(() {
        _riders = riders;
        _rated = rated;
        _done =
            riders.isNotEmpty &&
            riders.every((r) => rated.contains(r['id'].toString()));
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      debugPrint('Could not load passengers: $e');
      _toast('Could not load passengers. Please try again.');
    }
  }

  Future<void> _submit() async {
    if (!_ready || _sending) return;
    setState(() => _sending = true);
    try {
      for (final r in _toRate) {
        final id = r['id'].toString();
        await _service.rate(
          rideId: _rideId,
          rateeId: id,
          stars: _stars[id]!,
          tags: (_tags[id] ?? {}).toList(),
        );
      }
      if (mounted) setState(() => _done = true);
      ratingsChanged.value++; // Activity shows "Rated" straight away
      _toast('Ratings sent successfully.', success: true);
    } on PostgrestException catch (e) {
      debugPrint('Rate passengers failed: ${e.message}');
      _toast(
        e.code == '42501'
            ? 'Ratings close 7 days after the ride.'
            : 'Could not send ratings. Please try again.',
      );
      await _load();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _toast(String m, {bool success = false}) {
    if (!mounted) return;
    showAppSnack(context, m, success: success);
  }

  @override
  Widget build(BuildContext context) {
    final t = DateTime.tryParse(
      widget.ride['departure_time']?.toString() ?? '',
    )?.toLocal();
    final fare = (widget.ride['fare'] as num?)?.toDouble() ?? 0;
    final n = _riders.length;
    final left = _toRate.length;

    return Scaffold(
      backgroundColor: Nx.page,
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          const NxPageHeader(
            title: 'Rate Your Passengers',
            subtitle: 'Your ride is complete. How were your passengers?',
          ),
          Transform.translate(
            offset: const Offset(0, -24),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: Nx.cardBox(),
                    child: Column(
                      children: [
                        _kv(
                          'Ride',
                          '${widget.ride['pickup_location'] ?? '-'} → ${widget.ride['destination'] ?? '-'}',
                        ),
                        if (t != null) _kv('Date', nxFriendlyDateTime(t)),
                        _kv(
                          'Fuel shared',
                          'RM ${(fare * n).toStringAsFixed(2)} from $n passenger${n == 1 ? '' : 's'}',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (_loading)
                    const Padding(
                      padding: EdgeInsets.all(30),
                      child: Center(
                        child: CircularProgressIndicator(color: Nx.purple),
                      ),
                    )
                  else if (_riders.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: Nx.cardBox(),
                      child: const Text(
                        'No passengers on this ride.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Nx.muted),
                      ),
                    )
                  else ...[
                    ..._riders.map(_riderCard),
                    if (_done)
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Nx.greenSoft,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Text(
                          'Ratings sent. Thanks for driving!',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: Nx.green,
                          ),
                        ),
                      ),
                  ],
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: _loading || _riders.isEmpty
          ? null
          : NxBottomBar(
              child: ElevatedButton(
                onPressed: _done
                    ? () => Navigator.of(context).maybePop()
                    : (_ready && !_sending ? _submit : null),
                style: nxPrimaryButton(),
                child: _sending
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        _done
                            ? 'Done'
                            : _ready
                            ? 'Submit ratings'
                            : left == 1
                            ? 'Rate your passenger to submit'
                            : left == 2
                            ? 'Rate both passengers to submit'
                            : 'Rate all $left passengers to submit',
                      ),
              ),
            ),
    );
  }

  Widget _riderCard(Map<String, dynamic> r) {
    final id = r['id'].toString();
    final name = r['full_name']?.toString() ?? 'Passenger';
    final female = r['gender'] == 'female';
    final rated = _rated.contains(id);
    final tags = _tags.putIfAbsent(id, () => <String>{});

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: Nx.cardBox(),
      child: Column(
        children: [
          Row(
            children: [
              NxAvatar(
                name: name,
                color: female ? Nx.pink : Nx.blue,
                background: female ? Nx.pinkSoft : Nx.blueSoft,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  name,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Nx.ink,
                  ),
                ),
              ),
              if (rated)
                const NxPill(
                  'Rated',
                  color: Nx.green,
                  background: Nx.greenSoft,
                ),
            ],
          ),
          if (!rated) ...[
            const SizedBox(height: 10),
            StarPicker(
              value: _stars[id] ?? 0,
              size: 34,
              onChanged: _done ? (_) {} : (n) => setState(() => _stars[id] = n),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: RatingService.riderTags
                  .map(
                    (t) => TagChip(
                      label: t,
                      small: true,
                      selected: tags.contains(t),
                      onTap: () => setState(
                        () => tags.contains(t) ? tags.remove(t) : tags.add(t),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _kv(String k, String v) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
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
