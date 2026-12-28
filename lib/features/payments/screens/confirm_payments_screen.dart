import '../../../core/utils/fare.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../services/payment_service.dart';

/// Driver side: see each rider's payment and tap Received / Not received yet.
/// [ride] is a ride row (needs id, fare, pickup_location, destination, departure_time).
class ConfirmPaymentsScreen extends StatefulWidget {
  const ConfirmPaymentsScreen({super.key, required this.ride});

  final Map<String, dynamic> ride;

  @override
  State<ConfirmPaymentsScreen> createState() => _ConfirmPaymentsScreenState();
}

class _ConfirmPaymentsScreenState extends State<ConfirmPaymentsScreen> {
  final _service = PaymentService();

  bool _loading = true;
  List<Map<String, dynamic>> _riders = [];
  final Set<String> _busy = {};

  /// Each Passenger's own fare (bookings.fare_locked), else the ride fare.
  double _fareOf(Map<String, dynamic> r) => bookingShare(r, widget.ride);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await _service.getRidePayments(widget.ride['id'].toString());
      if (!mounted) return;
      setState(() {
        _riders = rows;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      debugPrint('Could not load payments: $e');
      _toast('Could not load payments. Please try again.', error: true);
    }
  }

  Future<void> _confirm(Map<String, dynamic> r, bool received) async {
    final id = r['id'].toString();
    setState(() => _busy.add(id));
    try {
      await _service.confirmPayment(id, received: received);
      await _load();
      _toast(
        received
            ? 'Payment confirmed successfully.'
            : 'Marked as not received.',
      );
    } catch (e) {
      debugPrint('Could not update: $e');
      _toast('Could not update. Please try again.', error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _viewProof(Map<String, dynamic> r) async {
    final url = await _service.proofUrl(r['payment_proof_path']?.toString());
    if (!mounted) return;
    if (url == null) {
      _toast('Screenshot could not be opened.', error: true);
      return;
    }
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${r['rider_name']} · payment screenshot',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Nx.ink,
                ),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: InteractiveViewer(
                  child: Image.network(url, fit: BoxFit.contain),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _report(Map<String, dynamic> r) async {
    final controller = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Report payment issue'),
        content: TextField(
          controller: controller,
          maxLines: 3,
          decoration: const InputDecoration(
            hintText: 'What happened? (optional)',
          ),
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
      await _service.reportIssue(
        category: 'payment',
        reportedUserId: r['passenger_id']?.toString(),
        rideId: widget.ride['id']?.toString(),
        bookingId: r['id']?.toString(),
        details: details,
      );
      _toast('Report sent. An admin will look into it.');
    } catch (e) {
      debugPrint('Could not send report: $e');
      _toast('Could not send report. Please try again.', error: true);
    }
  }

  void _toast(String m, {bool error = false}) {
    if (!mounted) return;
    showAppSnack(context, m, success: !error);
  }

  @override
  Widget build(BuildContext context) {
    final t = DateTime.tryParse(
      widget.ride['departure_time']?.toString() ?? '',
    )?.toLocal();
    final received =
        _riders
        .where((r) => r['payment_status'] == 'confirmed')
        .fold<double>(0, (a, r) => a + _fareOf(r));

    return Scaffold(
      backgroundColor: Nx.page,
      body: RefreshIndicator(
        color: Nx.purple,
        onRefresh: _load,
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            const NxPageHeader(title: 'Payments'),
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
                            'Expected',
                            'RM ${_riders.fold<double>(0, (a, r) => a + _fareOf(r)).toStringAsFixed(2)} from ${_riders.length} passenger${_riders.length == 1 ? '' : 's'}',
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
                        margin: const EdgeInsets.only(bottom: 14),
                        decoration: Nx.cardBox(),
                        child: const Text(
                          'No accepted passengers on this ride.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Nx.muted),
                        ),
                      )
                    else
                      ..._riders.map(_riderCard),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: Nx.cardBox(),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Received so far',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: Nx.ink,
                              ),
                            ),
                          ),
                          Text(
                            'RM ${received.toStringAsFixed(2)}',
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: Nx.teal,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _riderCard(Map<String, dynamic> r) {
    final status = r['payment_status']?.toString() ?? 'unpaid';
    final name = r['rider_name']?.toString() ?? 'Passenger';
    final first = name.split(' ').first;
    final female = r['rider_gender'] == 'female';
    final method = r['payment_method'] == 'cash'
        ? 'Cash'
        : r['payment_method'] == 'duitnow_qr'
        ? 'DuitNow QR'
        : 'Not paid yet';
    final busy = _busy.contains(r['id'].toString());

    final (String label, Color fg, Color bg) = switch (status) {
      'rider_marked_paid' => ('Marked as paid', Nx.amber, Nx.amberSoft),
      'confirmed' => ('Paid', Nx.green, Nx.greenSoft),
      'disputed' => ('Not received', Nx.red, Nx.redSoft),
      _ => ('Not paid yet', Nx.subtle, const Color(0xFFF4F4F5)),
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: Nx.cardBox(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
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
                      'RM ${_fareOf(r).toStringAsFixed(2)} · $method',
                      style: const TextStyle(fontSize: 12.5, color: Nx.muted),
                    ),
                  ],
                ),
              ),
              NxPill(label, color: fg, background: bg),
            ],
          ),
          if (status == 'rider_marked_paid' &&
              r['payment_proof_path'] != null) ...[
            const SizedBox(height: 12),
            Material(
              color: Nx.page,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => _viewProof(r),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Row(
                    children: [
                      Nx3d(NxIcons.doc, size: 22),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'View payment screenshot',
                          style: TextStyle(
                            fontSize: 13,
                            color: Color(0xFF3F3F46),
                          ),
                        ),
                      ),
                      Icon(Icons.chevron_right, size: 16, color: Nx.faint),
                    ],
                  ),
                ),
              ),
            ),
          ],
          if (status == 'rider_marked_paid') ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: busy ? null : () => _confirm(r, false),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Nx.ink,
                      minimumSize: const Size.fromHeight(46),
                      side: const BorderSide(color: Nx.border, width: 1.5),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    child: const Text('Not received yet'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton(
                    onPressed: busy ? null : () => _confirm(r, true),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Nx.green,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      minimumSize: const Size.fromHeight(46),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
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
                        : const Text('Received'),
                  ),
                ),
              ],
            ),
          ],
          if (status == 'disputed') ...[
            const SizedBox(height: 12),
            Text(
              "We've reminded $first. If it's not sorted in 24 hours, you can report it.",
              style: const TextStyle(
                fontSize: 12.5,
                color: Nx.subtle,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => _report(r),
              style: OutlinedButton.styleFrom(
                foregroundColor: Nx.red,
                minimumSize: const Size.fromHeight(44),
                side: const BorderSide(color: Color(0xFFFBD5D5), width: 1.5),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                textStyle: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: const Text('Report payment issue'),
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
