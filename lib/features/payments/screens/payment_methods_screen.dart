import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../services/payment_service.dart';
import '../../../core/widgets/nx_snackbar.dart';

/// Driver sets how riders pay them: DuitNow QR image and/or cash.
class PaymentMethodsScreen extends StatefulWidget {
  const PaymentMethodsScreen({super.key});

  @override
  State<PaymentMethodsScreen> createState() => _PaymentMethodsScreenState();
}

class _PaymentMethodsScreenState extends State<PaymentMethodsScreen> {
  final _service = PaymentService();
  final _supabase = Supabase.instance.client;

  bool _loading = true;
  bool _busy = false;
  String? _qrPath;
  String? _qrUrl;
  bool _cash = true;
  String _myName = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final me = _supabase.auth.currentUser?.id;
      final m = await _service.getMyMethods();
      String? url;
      final path = m?['duitnow_qr_path']?.toString();
      if (path != null && path.isNotEmpty) {
        url = await _supabase.storage
            .from('payment-qr')
            .createSignedUrl(path, 60 * 30);
      }
      String name = '';
      if (me != null) {
        final p = await _supabase
            .from('profiles')
            .select('full_name')
            .eq('id', me)
            .maybeSingle();
        name = p?['full_name']?.toString() ?? '';
      }
      if (!mounted) return;
      setState(() {
        _qrPath = path;
        _qrUrl = url;
        _cash = m == null ? true : m['accepts_cash'] != false;
        _myName = name;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      debugPrint('Could not load payment methods: $e');
      _toast('Could not load payment methods. Please try again.', error: true);
    }
  }

  Future<void> _pickQr() async {
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 90,
      maxWidth: 1400,
    );
    if (file == null) return;
    setState(() => _busy = true);
    try {
      final bytes = await file.readAsBytes();
      final ext = file.name.toLowerCase().endsWith('.png') ? 'png' : 'jpg';
      await _service.uploadMyQr(bytes, extension: ext);
      await _load();
      _toast('QR uploaded successfully.');
    } catch (e) {
      debugPrint('QR upload failed: $e');
      _toast('Upload failed. Please try again.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeQr() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove DuitNow QR?'),
        content: const Text('Passengers will only be able to pay you in cash.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: Nx.red),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await _service.removeMyQr();
      await _load();
      _toast('QR removed successfully.');
    } catch (e) {
      debugPrint('Could not remove QR: $e');
      _toast('Could not remove QR. Please try again.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleCash() async {
    final next = !_cash;
    setState(() => _cash = next);
    try {
      await _service.setAcceptsCash(next);
      _toast('Payment methods saved successfully.');
    } catch (e) {
      if (mounted) setState(() => _cash = !next);
      debugPrint('Could not save: $e');
      _toast('Could not save. Please try again.', error: true);
    }
  }

  void _toast(String m, {bool error = false}) {
    if (!mounted) return;
    showAppSnack(context, m, success: !error);
  }

  String get _accepts {
    final hasQr = _qrPath != null && _qrPath!.isNotEmpty;
    if (hasQr && _cash) return 'DuitNow QR · Cash';
    if (hasQr) return 'DuitNow QR only';
    if (_cash) return 'Cash only';
    return 'Nothing set yet';
  }

  @override
  Widget build(BuildContext context) {
    final hasQr = _qrPath != null && _qrPath!.isNotEmpty;

    return Scaffold(
      backgroundColor: Nx.page,
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          const NxPageHeader(
            title: 'Payment Methods',
            subtitle: 'How passengers pay you after a ride.',
          ),
          Transform.translate(
            offset: const Offset(0, -24),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _loading
                  ? Container(
                      height: 160,
                      decoration: Nx.cardBox(),
                      alignment: Alignment.center,
                      child: const CircularProgressIndicator(color: Nx.purple),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // DuitNow QR card
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: Nx.cardBox(),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  const NxIconTile(
                                    NxIcons.card,
                                    background: Nx.blueSoft,
                                  ),
                                  const SizedBox(width: 12),
                                  const Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'DuitNow QR',
                                          style: TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w700,
                                            color: Nx.ink,
                                          ),
                                        ),
                                        Text(
                                          'Passengers scan this in their banking app',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: Nx.muted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  hasQr
                                      ? const NxPill(
                                          'Added',
                                          color: Nx.green,
                                          background: Nx.greenSoft,
                                        )
                                      : const NxPill(
                                          'Not added',
                                          color: Nx.subtle,
                                          background: Color(0xFFF4F4F5),
                                        ),
                                ],
                              ),
                              const SizedBox(height: 14),
                              if (hasQr)
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(
                                          color: Nx.border,
                                          width: 1.5,
                                        ),
                                      ),
                                      child: _qrUrl == null
                                          ? const SizedBox(
                                              width: 120,
                                              height: 120,
                                            )
                                          : Image.network(
                                              _qrUrl!,
                                              width: 120,
                                              height: 120,
                                              fit: BoxFit.contain,
                                            ),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          const Text(
                                            'Passengers can see it once you accept their booking and the ride starts.',
                                            style: TextStyle(
                                              fontSize: 13,
                                              color: Color(0xFF3F3F46),
                                              height: 1.45,
                                            ),
                                          ),
                                          const SizedBox(height: 8),
                                          _smallButton(
                                            'Replace QR',
                                            Nx.ink,
                                            Nx.border,
                                            _busy ? null : _pickQr,
                                          ),
                                          const SizedBox(height: 8),
                                          _smallButton(
                                            'Remove',
                                            Nx.red,
                                            const Color(0xFFFBD5D5),
                                            _busy ? null : _removeQr,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                )
                              else
                                OutlinedButton.icon(
                                  onPressed: _busy ? null : _pickQr,
                                  icon: _busy
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Nx.purple,
                                          ),
                                        )
                                      : const Icon(Icons.upload_rounded),
                                  label: const Text('Upload your DuitNow QR'),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Nx.purple,
                                    minimumSize: const Size.fromHeight(48),
                                    side: const BorderSide(
                                      color: Nx.purpleBorder,
                                      width: 1.5,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    textStyle: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              const SizedBox(height: 14),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: Nx.amberSoft,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: const Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Nx3d(NxIcons.question, size: 20),
                                    SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Use the QR from your own bank or e-wallet app. Make sure the name on it is yours.',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: Color(0xFF713F12),
                                          height: 1.45,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        // Accept cash switch
                        Material(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: _toggleCash,
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 68),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(16),
                                boxShadow: Nx.shadow,
                              ),
                              child: Row(
                                children: [
                                  const NxIconTile(
                                    NxIcons.cash,
                                    background: Nx.greenSoft,
                                  ),
                                  const SizedBox(width: 12),
                                  const Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Accept cash',
                                          style: TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w700,
                                            color: Nx.ink,
                                          ),
                                        ),
                                        SizedBox(height: 2),
                                        Text(
                                          'Passengers can pay you by hand after the ride',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: Nx.muted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Switch(
                                    value: _cash,
                                    onChanged: (_) => _toggleCash(),
                                    activeThumbColor: Colors.white,
                                    activeTrackColor: Nx.purple,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        const NxSectionTitle('What passengers see'),
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: Nx.cardBox(),
                          child: Row(
                            children: [
                              NxAvatar(
                                name: _myName.isEmpty ? 'You' : _myName,
                                size: 40,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _myName.isEmpty ? 'You' : _myName,
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: Nx.ink,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text.rich(
                                      TextSpan(
                                        style: const TextStyle(
                                          fontSize: 12.5,
                                          color: Nx.subtle,
                                        ),
                                        children: [
                                          const TextSpan(text: 'Accepts: '),
                                          TextSpan(
                                            text: _accepts,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFFECECEE)),
                          ),
                          child: const Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Nx3d(NxIcons.lock, size: 22),
                              SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'NexRide never holds your money. Passengers pay you directly, and you confirm when you receive it.',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: Nx.subtle,
                                    height: 1.5,
                                  ),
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
    );
  }

  Widget _smallButton(
    String label,
    Color fg,
    Color border,
    VoidCallback? onTap,
  ) => OutlinedButton(
    onPressed: onTap,
    style: OutlinedButton.styleFrom(
      foregroundColor: fg,
      minimumSize: const Size.fromHeight(40),
      side: BorderSide(color: border, width: 1.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
    ),
    child: Text(label),
  );
}
