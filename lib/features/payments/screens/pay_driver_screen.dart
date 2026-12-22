import 'package:gal/gal.dart';
import 'package:http/http.dart' as http;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../services/payment_service.dart';

/// Rider pays the driver directly: DuitNow QR or cash, then taps "I've paid".
/// [booking] is a booking from BookingService.getMyBookings().
class PayDriverScreen extends StatefulWidget {
  const PayDriverScreen({super.key, required this.booking, this.onRate});

  final Map<String, dynamic> booking;

  /// Opens "Rate your ride" (shown after paying, once the ride is completed).
  final VoidCallback? onRate;

  @override
  State<PayDriverScreen> createState() => _PayDriverScreenState();
}

class _PayDriverScreenState extends State<PayDriverScreen> {
  final _service = PaymentService();

  bool _loading = true;
  String? _qrUrl;
  bool _acceptsCash = true;

  String _method = 'duitnow_qr';
  Uint8List? _shot;
  bool _sending = false;
  late bool _done;

  Map<String, dynamic> get _ride => widget.booking['ride_details'] is Map
      ? Map<String, dynamic>.from(widget.booking['ride_details'] as Map)
      : {};

  String get _driverName =>
      widget.booking['driver_name']?.toString() ?? 'Driver';
  String get _firstName => _driverName.split(' ').first;
  double get _fare => (_ride['fare'] as num?)?.toDouble() ?? 0;
  String get _fareText => 'RM ${_fare.toStringAsFixed(2)}';
  bool get _hasQr => _qrUrl != null;

  @override
  void initState() {
    super.initState();
    final status = widget.booking['payment_status']?.toString();
    _done = status == 'rider_marked_paid' || status == 'confirmed';
    if (widget.booking['payment_method'] == 'cash') _method = 'cash';
    _load();
  }

  Future<void> _load() async {
    final driverId = widget.booking['driver_id']?.toString();
    if (driverId != null) {
      final m = await _service.getDriverMethods(driverId);
      if (!mounted) return;
      setState(() {
        _qrUrl = m['qr_url'] as String?;
        _acceptsCash = m['accepts_cash'] == true;
        if (!_hasQr && _acceptsCash) _method = 'cash';
        if (_hasQr && !_acceptsCash) _method = 'duitnow_qr';
      });
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _toggleShot() async {
    if (_shot != null) {
      setState(() => _shot = null);
      return;
    }
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 70,
      maxWidth: 1600,
    );
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (mounted) setState(() => _shot = bytes);
  }

  bool _savingQr = false;

  /// "Save QR": downloads the driver's DuitNow QR and saves it to the
  /// phone's Gallery / Photos in the "NexRide" album.
  Future<void> _saveQr() async {
    final url = _qrUrl;
    if (url == null || _savingQr) return;
    setState(() => _savingQr = true);
    try {
      if (!await Gal.hasPermission(toAlbum: true) &&
          !await Gal.requestPermission(toAlbum: true)) {
        if (mounted) {
          nxError(context, 'Allow NexRide to save photos, then try again.');
        }
        return;
      }
      final res = await http.get(Uri.parse(url));
      if (res.statusCode != 200 || res.bodyBytes.isEmpty) {
        throw Exception('QR download HTTP ${res.statusCode}');
      }
      final stamp = DateTime.now().millisecondsSinceEpoch;
      await Gal.putImageBytes(
        res.bodyBytes,
        album: 'NexRide',
        name: 'NexRide_DuitNow_QR_$stamp',
      );
      if (mounted) nxSuccess(context, 'QR Saved to Gallery');
    } on GalException catch (e) {
      debugPrint('Save QR: ${e.type} ${e.platformException}');
      if (mounted) {
        nxError(
          context,
          e.type == GalExceptionType.permissionDenied
              ? 'Allow NexRide to save photos, then try again.'
              : e.type == GalExceptionType.notEnoughSpace
              ? 'Not enough space on your phone to save the QR.'
              : 'Could not save the QR. Please try again.',
        );
      }
    } catch (e) {
      debugPrint('Save QR: $e');
      if (mounted) nxError(context, 'Could not save the QR. Please try again.');
    } finally {
      if (mounted) setState(() => _savingQr = false);
    }
  }

  void _showQrLarge() {
    if (_qrUrl == null) return;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.network(_qrUrl!, fit: BoxFit.contain),
              const SizedBox(height: 10),
              Text(
                'DuitNow QR · $_driverName',
                style: const TextStyle(fontSize: 13, color: Nx.muted),
              ),
              const SizedBox(height: 4),
              const Text(
                'Tap Save QR to keep it in your Gallery.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: Nx.subtle),
              ),
              const SizedBox(height: 10),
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

  Future<void> _copyAmount() async {
    await Clipboard.setData(ClipboardData(text: _fare.toStringAsFixed(2)));
    _toast('Amount copied: $_fareText');
  }

  Future<void> _paid() async {
    final id = widget.booking['id']?.toString();
    if (id == null || _sending) return;
    setState(() => _sending = true);
    try {
      await _service.markPaid(
        bookingId: id,
        method: _method,
        screenshot: _method == 'duitnow_qr' ? _shot : null,
      );
      if (!mounted) return;
      setState(() => _done = true);
      _toast(
        _method == 'duitnow_qr'
            ? 'Payment screenshot uploaded successfully.'
            : 'Marked as paid successfully.',
      );
    } catch (e) {
      debugPrint('Could not mark as paid: $e');
      _toast(
        _method == 'duitnow_qr'
            ? 'Upload failed. Please try again.'
            : 'Could not mark as paid. Please try again.',
        error: true,
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _toast(String m, {bool error = false}) {
    if (!mounted) return;
    showAppSnack(context, m, success: !error);
  }

  String get _rideLine {
    final t = DateTime.tryParse(
      _ride['departure_time']?.toString() ?? '',
    )?.toLocal();
    final started =
        _ride['started_at'] != null && _ride['completed_at'] == null;
    final parts = [
      '${_shortPlace(_ride['pickup_location'])} → ${_shortPlace(_ride['destination'])}',
      if (t != null) nxFriendlyDateTime(t),
      if (started)
        'On the way'
      else if (_ride['completed_at'] != null)
        'Completed',
    ];
    return parts.join(' · ');
  }

  String _shortPlace(dynamic v) {
    final s = v?.toString() ?? '-';
    final i = s.lastIndexOf(' · ');
    return i > 0 ? s.substring(i + 3) : s;
  }

  // --------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final initials = _driverName
        .split(' ')
        .where((p) => p.isNotEmpty)
        .take(2)
        .map((p) => p[0].toUpperCase())
        .join();

    return Scaffold(
      backgroundColor: Nx.page,
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          const NxPageHeader(title: 'Pay Driver'),
          Transform.translate(
            offset: const Offset(0, -24),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: Nx.cardBox(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            CircleAvatar(
                              radius: 22,
                              backgroundColor: Nx.purpleSoft,
                              child: Text(
                                initials.isEmpty ? 'D' : initials,
                                style: const TextStyle(
                                  color: Nx.purple,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Pay $_driverName',
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: Nx.ink,
                                    ),
                                  ),
                                  Text(
                                    _rideLine,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: Nx.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: Nx.blueSoft,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Row(
                            children: [
                              Nx3d(NxIcons.clock, size: 20),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'You can pay any time during the ride, or up to 24 hours after.',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: Color(0xFF1E3A8A),
                                    height: 1.4,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        const Divider(height: 1, color: Nx.line),
                        const SizedBox(height: 10),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            const Expanded(
                              child: Text(
                                'Trip fare',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: Nx.muted,
                                ),
                              ),
                            ),
                            Text(
                              _fareText,
                              style: const TextStyle(
                                fontSize: 26,
                                fontWeight: FontWeight.w800,
                                color: Nx.teal,
                              ),
                            ),
                          ],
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
                  else if (_done)
                    _waitingView()
                  else
                    _choosingView(),
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: _loading || _done || (!_hasQr && !_acceptsCash)
          ? null
          : NxBottomBar(
              child: ElevatedButton(
                onPressed: _sending ? null : _paid,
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
                    : Text("I've paid $_fareText"),
              ),
            ),
    );
  }

  Widget _choosingView() {
    if (!_hasQr && !_acceptsCash) {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: Nx.cardBox(),
        child: Text(
          "$_firstName hasn't set up a payment method yet. Message $_firstName in chat to agree how to pay.",
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13.5, color: Nx.subtle, height: 1.5),
        ),
      );
    }

    final methods = [
      if (_hasQr) ('duitnow_qr', 'DuitNow QR'),
      if (_acceptsCash) ('cash', 'Cash'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(6),
          decoration: Nx.cardBox(),
          child: Row(
            children: [
              for (var i = 0; i < methods.length; i++) ...[
                if (i > 0) const SizedBox(width: 4),
                Expanded(
                  child: Semantics(
                    selected: _method == methods[i].$1,
                    button: true,
                    child: GestureDetector(
                      onTap: () => setState(() => _method = methods[i].$1),
                      child: Container(
                        height: 44,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: _method == methods[i].$1
                              ? Nx.purple
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: Text(
                          methods[i].$2,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: _method == methods[i].$1
                                ? Colors.white
                                : Nx.subtle,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (_method == 'duitnow_qr') ...[
          Container(
            padding: const EdgeInsets.all(18),
            decoration: Nx.cardBox(),
            child: Column(
              children: [
                const Text(
                  'Scan with your banking or e-wallet app',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF3F3F46),
                  ),
                ),
                const SizedBox(height: 12),
                GestureDetector(
                  onTap: _showQrLarge,
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Nx.border, width: 1.5),
                    ),
                    child: Image.network(
                      _qrUrl!,
                      width: 190,
                      height: 190,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const SizedBox(
                        width: 190,
                        height: 190,
                        child: Center(
                          child: Text(
                            'QR could not load',
                            style: TextStyle(color: Nx.muted),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'DuitNow QR · $_driverName',
                  style: const TextStyle(fontSize: 12.5, color: Nx.muted),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: _outline(_savingQr ? 'Saving…' : 'Save QR', _saveQr)),
                    const SizedBox(width: 8),
                    Expanded(child: _outline('Copy amount', _copyAmount)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Material(
            color: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(
                color: _shot != null ? Nx.green : const Color(0xFFD4D4D8),
                width: 2,
              ),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: _toggleShot,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Nx3d(_shot != null ? NxIcons.check : NxIcons.doc, size: 26),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _shot != null
                                ? 'Screenshot attached · tap to remove'
                                : 'Attach payment screenshot',
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: Nx.ink,
                            ),
                          ),
                          Text(
                            'Optional · only $_firstName and the admin can see it',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Nx.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
        if (_method == 'cash')
          Container(
            padding: const EdgeInsets.all(20),
            decoration: Nx.cardBox(),
            child: Column(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: const BoxDecoration(
                    color: Nx.greenSoft,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: const Nx3d(NxIcons.cash, size: 40),
                ),
                const SizedBox(height: 10),
                Text(
                  'Pay $_fareText in cash',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: Nx.ink,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  "Hand the cash to $_firstName, then tap I've paid. Exact change helps.",
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13,
                    color: Nx.subtle,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _waitingView() {
    final confirmed = widget.booking['payment_status'] == 'confirmed';
    final methodName = _method == 'cash' ? 'Cash' : 'DuitNow QR';
    final completed =
        _ride['completed_at'] != null || _ride['status'] == 'completed';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(18, 22, 18, 18),
          decoration: Nx.cardBox(),
          child: Column(
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: confirmed ? Nx.greenSoft : Nx.amberSoft,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Nx3d(
                  confirmed ? NxIcons.check : NxIcons.clockAmber,
                  size: 44,
                ),
              ),
              const SizedBox(height: 10),
              confirmed
                  ? const NxPill(
                      'Paid',
                      color: Nx.green,
                      background: Nx.greenSoft,
                    )
                  : const NxPill(
                      'Waiting for driver',
                      color: Nx.amber,
                      background: Nx.amberSoft,
                    ),
              const SizedBox(height: 10),
              Text(
                confirmed
                    ? 'Payment confirmed'
                    : 'Marked as paid via $methodName',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: Nx.ink,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                confirmed
                    ? '$_firstName confirmed receiving your payment.'
                    : "$_firstName will confirm once they receive it. You'll get a notification.",
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13,
                  color: Nx.subtle,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 12),
              const Divider(height: 1, color: Nx.line),
              const SizedBox(height: 12),
              _kv('Amount', _fareText),
              _kv('Method', methodName),
              _kv(
                'Proof',
                _method == 'duitnow_qr' &&
                        (_shot != null ||
                            widget.booking['payment_proof_path'] != null)
                    ? 'Screenshot attached'
                    : 'None',
              ),
            ],
          ),
        ),
        if (widget.onRate != null && completed) ...[
          const SizedBox(height: 12),
          SizedBox(
            height: 52,
            child: ElevatedButton(
              onPressed: widget.onRate,
              style: nxPrimaryButton(),
              child: const Text('Rate your ride'),
            ),
          ),
        ],
      ],
    );
  }

  Widget _kv(String k, String v) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      children: [
        Text(k, style: const TextStyle(fontSize: 13.5, color: Nx.muted)),
        const Spacer(),
        Text(
          v,
          style: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: Nx.ink,
          ),
        ),
      ],
    ),
  );

  Widget _outline(String label, VoidCallback onTap) => OutlinedButton(
    onPressed: onTap,
    style: OutlinedButton.styleFrom(
      foregroundColor: Nx.ink,
      minimumSize: const Size.fromHeight(42),
      side: const BorderSide(color: Nx.border, width: 1.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
    ),
    child: Text(label),
  );
}
