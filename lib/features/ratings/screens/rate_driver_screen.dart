import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../payments/services/payment_service.dart';
import '../services/rating_service.dart';
import '../widgets/rating_widgets.dart';
import '../../../core/widgets/nx_snackbar.dart';

/// Rider rates the driver after a completed ride.
/// [booking] is a booking from BookingService.getMyBookings().
class RateDriverScreen extends StatefulWidget {
  const RateDriverScreen({super.key, required this.booking});

  final Map<String, dynamic> booking;

  @override
  State<RateDriverScreen> createState() => _RateDriverScreenState();
}

class _RateDriverScreenState extends State<RateDriverScreen> {
  final _service = RatingService();
  final _comment = TextEditingController();

  int _stars = 0;
  final Set<String> _tags = {};
  bool _checking = true;
  bool _sending = false;
  bool _done = false;

  Map<String, dynamic> get _ride => widget.booking['ride_details'] is Map
      ? Map<String, dynamic>.from(widget.booking['ride_details'] as Map)
      : {};
  String get _rideId =>
      widget.booking['ride_id']?.toString() ?? _ride['id']?.toString() ?? '';
  String get _driverId =>
      widget.booking['driver_id']?.toString() ??
      _ride['driver_id']?.toString() ??
      '';
  String get _driverName =>
      widget.booking['driver_name']?.toString() ?? 'Driver';
  String get _first => _driverName.split(' ').first;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    try {
      final rated = await _service.alreadyRated(_rideId);
      if (mounted && rated.contains(_driverId)) setState(() => _done = true);
    } catch (_) {}
    if (mounted) setState(() => _checking = false);
  }

  void _setStars(int n) {
    setState(() {
      // Switching between good and bad clears the other set of tags.
      if ((n <= 2) != (_stars <= 2) && _stars != 0) _tags.clear();
      _stars = n;
    });
  }

  Future<void> _submit() async {
    if (_stars == 0 || _sending) return;
    setState(() => _sending = true);
    try {
      await _service.rate(
        rideId: _rideId,
        rateeId: _driverId,
        stars: _stars,
        tags: _tags.toList(),
        comment: _comment.text,
      );
      if (mounted) setState(() => _done = true);
      ratingsChanged.value++; // Activity shows "Rated" straight away
      _toast('Rating sent successfully.', success: true);
    } on PostgrestException catch (e) {
      debugPrint('Rate driver failed: ${e.message}');
      _toast(
        e.code == '23505'
            ? 'You already rated this ride.'
            : e.code == '42501'
            ? 'Ratings close 7 days after the ride.'
            : 'Could not send rating. Please try again.',
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _reportUnsafe() async {
    final controller = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Report to admin'),
        content: TextField(
          controller: controller,
          maxLines: 3,
          decoration: const InputDecoration(hintText: 'What happened?'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: Nx.red),
            child: const Text('Send report'),
          ),
        ],
      ),
    );
    final details = controller.text;
    controller.dispose();
    if (ok != true) return;
    try {
      await PaymentService().reportIssue(
        category: 'safety',
        reportedUserId: _driverId,
        rideId: _rideId,
        bookingId: widget.booking['id']?.toString(),
        details: details,
      );
      _toast(
        'Report sent. An admin will contact you if needed.',
        success: true,
      );
    } catch (e) {
      debugPrint('Could not send report: $e');
      _toast('Could not send report. Please try again.');
    }
  }

  void _toast(String m, {bool success = false}) {
    if (!mounted) return;
    showAppSnack(context, m, success: success);
  }

  @override
  Widget build(BuildContext context) {
    final t = DateTime.tryParse(
      _ride['departure_time']?.toString() ?? '',
    )?.toLocal();
    return Scaffold(
      backgroundColor: Nx.page,
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          const NxPageHeader(
            title: 'Rate Your Ride',
            subtitle: 'How was your trip?',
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
                    child: Row(
                      children: [
                        const NxIconTile(
                          NxIcons.car,
                          background: Nx.purpleSoft,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${_ride['pickup_location'] ?? '-'} → ${_ride['destination'] ?? '-'}',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: Nx.ink,
                                ),
                              ),
                              Text(
                                t == null
                                    ? 'Completed'
                                    : '${nxFriendlyDateTime(t)} · Completed',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: Nx.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const NxPill(
                          'Completed',
                          color: Nx.green,
                          background: Nx.greenSoft,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (_checking)
                    const Padding(
                      padding: EdgeInsets.all(30),
                      child: Center(
                        child: CircularProgressIndicator(color: Nx.purple),
                      ),
                    )
                  else if (_done)
                    _thanks()
                  else
                    ..._form(),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: _checking || _done
          ? null
          : NxBottomBar(
              child: ElevatedButton(
                onPressed: _stars == 0 || _sending ? null : _submit,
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
                    : const Text('Submit rating'),
              ),
            ),
    );
  }

  List<Widget> _form() {
    final good = _stars >= 3;
    final bad = _stars > 0 && _stars <= 2;
    return [
      Container(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
        decoration: Nx.cardBox(),
        child: Column(
          children: [
            NxAvatar(name: _driverName, size: 64),
            const SizedBox(height: 12),
            Text(
              'How was $_first as a driver?',
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: Nx.ink,
              ),
            ),
            const SizedBox(height: 2),
            const Text(
              'Your rating is anonymous',
              style: TextStyle(fontSize: 12.5, color: Nx.muted),
            ),
            const SizedBox(height: 8),
            StarPicker(value: _stars, onChanged: _setStars),
            SizedBox(
              height: 22,
              child: Text(
                ratingWords[_stars],
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Nx.amber,
                ),
              ),
            ),
          ],
        ),
      ),
      if (good) ...[
        const SizedBox(height: 14),
        _tagCard(
          'What went well?',
          RatingService.driverGoodTags,
          danger: false,
        ),
      ],
      if (bad) ...[
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: Nx.cardBox().copyWith(
            border: Border.all(color: const Color(0xFFFBD5D5), width: 2),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'What went wrong?',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: Nx.ink,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: RatingService.driverBadTags
                    .map(
                      (t) => TagChip(
                        label: t,
                        danger: true,
                        selected: _tags.contains(t),
                        onTap: () => setState(
                          () => _tags.contains(t)
                              ? _tags.remove(t)
                              : _tags.add(t),
                        ),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 10),
              Material(
                color: Nx.redSoft,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: _reportUnsafe,
                  child: const Padding(
                    padding: EdgeInsets.all(12),
                    child: Row(
                      children: [
                        Nx3d(NxIcons.shieldX, size: 22),
                        SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Felt unsafe? Report to admin',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: Nx.red,
                            ),
                          ),
                        ),
                        Icon(Icons.chevron_right, size: 16, color: Nx.red),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
      const SizedBox(height: 14),
      Container(
        padding: const EdgeInsets.all(16),
        decoration: Nx.cardBox(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Comment (optional)',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Color(0xFF3F3F46),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _comment,
              maxLines: 2,
              maxLength: 300,
              decoration: InputDecoration(
                hintText: 'Say thanks or share feedback',
                counterText: '',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: Nx.border, width: 1.5),
                ),
              ),
            ),
          ],
        ),
      ),
    ];
  }

  Widget _tagCard(String title, List<String> tags, {required bool danger}) =>
      Container(
        padding: const EdgeInsets.all(16),
        decoration: Nx.cardBox(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: Nx.ink,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: tags
                  .map(
                    (t) => TagChip(
                      label: t,
                      danger: danger,
                      selected: _tags.contains(t),
                      onTap: () => setState(
                        () =>
                            _tags.contains(t) ? _tags.remove(t) : _tags.add(t),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ],
        ),
      );

  Widget _thanks() => Container(
    padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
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
          alignment: Alignment.center,
          child: const Nx3d(NxIcons.check, size: 44),
        ),
        const SizedBox(height: 10),
        const Text(
          'Thanks for your rating!',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: Nx.ink,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'It helps other UPSI students choose safe and friendly rides.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13.5, color: Nx.subtle, height: 1.5),
        ),
        const SizedBox(height: 14),
        OutlinedButton(
          onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst),
          style: OutlinedButton.styleFrom(
            foregroundColor: Nx.ink,
            minimumSize: const Size.fromHeight(52),
            side: const BorderSide(color: Nx.border, width: 1.5),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            textStyle: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          child: const Text('Back to Home'),
        ),
      ],
    ),
  );
}
