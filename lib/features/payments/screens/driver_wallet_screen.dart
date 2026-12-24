
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/utils/fare.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../../core/widgets/nx_snackbar.dart';

/// Profile → Driver Wallet. Pays the NexRide Commission after each trip.
class DriverWalletScreen extends StatefulWidget {
  const DriverWalletScreen({super.key});

  @override
  State<DriverWalletScreen> createState() => _DriverWalletScreenState();
}

class _DriverWalletScreenState extends State<DriverWalletScreen>
    with WidgetsBindingObserver {
  static const _plum = Color(0xFF3D1A3F);
  static const _lowRed = Color(0xFF991B1B);

  final _db = Supabase.instance.client;

  bool _loading = true;
  String? _error;
  Map<String, dynamic> _w = {};

  /// False = not an Approved driver: the page shows a message instead.
  bool _allowed = true;

  /// Latest refund request (pending or refunded), from my_wallet_refund().
  Map<String, dynamic>? _refund;
  bool _refunding = false;

  bool _topOpen = false;
  int _amount = 10;
  String? _reference;
  Uint8List? _receipt;
  bool _submitting = false;

  double _num(dynamic v) => (v as num?)?.toDouble() ?? 0;
  double get _balance => _num(_w['balance']);
  bool get _refundPending => _refund?['status'] == 'pending';
  double get _min => _w['min_balance'] == null ? 1 : _num(_w['min_balance']);
  bool get _low => _balance < _min;
  double get _rate => _w['rate'] == null ? 10 : _num(_w['rate']);
  String get _rateLabel =>
      '${_rate == _rate.roundToDouble() ? _rate.toStringAsFixed(0) : _rate.toStringAsFixed(1)}%';
  Map<String, dynamic> get _pay =>
      Map<String, dynamic>.from((_w['pay'] as Map?) ?? const {});

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load(); // fresh balance every time the page opens
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back to the app (e.g. after a top-up was approved): load again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) _load();
  }

  /// Route guard: only drivers whose verification is Approved.
  Future<bool> _isApprovedDriver() async {
    final me = _db.auth.currentUser?.id;
    if (me == null) return false;
    final p = await _db
        .from('profiles')
        .select('is_verified_driver')
        .eq('id', me)
        .maybeSingle();
    if (p?['is_verified_driver'] != true) return false;
    final d = await _db
        .from('driver_verifications')
        .select('status')
        .eq('user_id', me)
        .order('created_at', ascending: false)
        .limit(1);
    return (d as List).isNotEmpty && d.first['status'] == 'approved';
  }

  Future<void> _load() async {
    try {
      if (!await _isApprovedDriver()) {
        if (!mounted) return;
        setState(() {
          _allowed = false;
          _loading = false;
        });
        return;
      }
      final r = await _db.rpc('my_wallet');
      Map<String, dynamic>? refund;
      try {
        final f = await _db.rpc('my_wallet_refund');
        if (f is Map) refund = Map<String, dynamic>.from(f);
      } catch (e) {
        debugPrint('Load wallet refund failed: $e'); // SQL not run yet
      }
      if (!mounted) return;
      setState(() {
        _w = Map<String, dynamic>.from(r as Map);
        _refund = refund;
        _allowed = true;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      debugPrint('Load wallet failed: $e');
      if (!mounted) return;
      setState(() {
        _error = 'Could not load your Wallet. Pull down to try again.';
        _loading = false;
      });
    }
  }

  Future<void> _toggleTopUp() async {
    if (_topOpen) {
      setState(() => _topOpen = false);
      return;
    }
    setState(() {
      _topOpen = true;
      _receipt = null;
    });
    if (_reference == null) {
      try {
        final ref = await _db.rpc('topup_reference');
        if (mounted) setState(() => _reference = ref?.toString());
      } catch (e) {
        debugPrint('Top-up reference failed: $e');
        if (mounted) {
          showAppSnack(
            context,
            'Could not start a Top Up. Please try again.',
            success: false,
          );
        }
      }
    }
  }

  Future<void> _copy(String label, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) showAppSnack(context, '$label Copied.', success: true);
  }

  Future<void> _pickReceipt() async {
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 70,
      maxWidth: 1600,
    );
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (mounted) setState(() => _receipt = bytes);
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final ref = _reference;
    final me = _db.auth.currentUser?.id;
    if (ref == null || me == null) {
      return showAppSnack(
        context,
        'Could not start a Top Up. Close and open it again.',
        success: false,
      );
    }
    if (_receipt == null) {
      return showAppSnack(
        context,
        'Upload your transfer receipt first.',
        success: false,
      );
    }
    setState(() => _submitting = true);
    try {
      final path = '$me/$ref.jpg';
      await _db.storage
          .from('wallet-receipts')
          .uploadBinary(
            path,
            _receipt!,
            fileOptions: const FileOptions(
              upsert: true,
              contentType: 'image/jpeg',
            ),
          );
      await _db.rpc(
        'submit_topup',
        params: {
          'p_amount': _amount,
          'p_reference': ref,
          'p_receipt_path': path,
        },
      );
      if (!mounted) return;
      showAppSnack(
        context,
        'Top-up Submitted. Waiting for Admin Approval.',
        success: true,
      );
      setState(() {
        _topOpen = false;
        _reference = null;
        _receipt = null;
      });
      await _load();
    } on PostgrestException catch (e) {
      debugPrint('Submit top-up failed: ${e.message}');
      if (mounted) {
        showAppSnack(
          context,
          e.hint == 'nexride_user'
              ? e.message
              : 'Top-up failed. Please try again.',
          success: false,
        );
      }
    } catch (e) {
      debugPrint('Submit top-up failed: $e');
      if (mounted) {
        showAppSnack(
          context,
          'Upload failed. Please try again.',
          success: false,
        );
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  // ------------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Nx.page,
      body: Column(
        children: [
          NxPageHeader(
            title: 'Driver Wallet',
            subtitle:
                'Pays the $_rateLabel NexRide Commission after each completed trip.',
          ),
          Expanded(
            child: Transform.translate(
              offset: const Offset(0, -24),
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(color: Nx.purple),
                    )
                  : RefreshIndicator(
                      color: Nx.purple,
                      onRefresh: _load,
                      child: ListView(
                        // Pull-to-refresh works even when the page is short.
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                        children: !_allowed
                            ? _notAllowed()
                            : _error != null
                            ? [
                                const SizedBox(height: 60),
                                Text(
                                  _error!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(color: Nx.red),
                                ),
                              ]
                            : _content(),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(Widget child, {EdgeInsets? padding}) => Container(
    padding: padding ?? const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      boxShadow: Nx.shadow,
    ),
    child: child,
  );

  List<Widget> _content() {
    final month = Map<String, dynamic>.from((_w['month'] as Map?) ?? const {});
    final trips = (month['trips'] as num?)?.toInt() ?? 0;
    final history = List<Map<String, dynamic>>.from(
      ((_w['history'] as List?) ?? const []).map(
        (e) => Map<String, dynamic>.from(e as Map),
      ),
    );
    final perTrip = trips == 0
        ? 0.0
        : _num(month['commission']) / trips; // average commission per trip
    final tripsLeft = perTrip <= 0
        ? null
        : ((_balance - _min) / perTrip).floor();

    return [
      // Balance card
      Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: _low ? _lowRed : _plum,
          borderRadius: BorderRadius.circular(18),
          boxShadow: const [
            BoxShadow(
              color: Color(0x1F111114),
              blurRadius: 18,
              offset: Offset(0, 6),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'WALLET BALANCE',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1,
                color: _low ? const Color(0xFFFECACA) : const Color(0xFFE9D5EA),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              rm(_balance),
              style: const TextStyle(
                fontSize: 34,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              _low
                  ? "Can't offer new rides until you Top Up"
                  : tripsLeft == null
                  ? 'Enough to keep offering rides'
                  : 'Enough for about ${tripsLeft < 1 ? 1 : tripsLeft} more trips',
              style: TextStyle(
                fontSize: 12.5,
                color: _low ? const Color(0xFFFECACA) : const Color(0xFFE9D5EA),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 46,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: _plum,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                onPressed: _toggleTopUp,
                child: const Text('Top Up'),
              ),
            ),
          ],
        ),
      ),
      if (_low) ...[
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: Nx.redSoft,
            border: Border.all(color: const Color(0xFFFECACA)),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(
            'Your Wallet is below ${rm(_min)}. Top Up to keep offering rides.',
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Nx.red,
              height: 1.45,
            ),
          ),
        ),
      ],
      if ((_w['pending_topups'] as num? ?? 0) > 0) ...[
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: Nx.amberSoft,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(
            '${_w['pending_topups']} Top-up waiting for Admin Approval.',
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Nx.amber,
            ),
          ),
        ),
      ],
      if (_refundPending) ...[
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: Nx.amberSoft,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(
            'Refund of ${rm(_num(_refund!['amount']))} Requested. Admin will transfer it to your bank within 3 working days. You can\'t offer rides until then.',
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Nx.amber,
              height: 1.45,
            ),
          ),
        ),
      ],
      if (_topOpen) ...[const SizedBox(height: 12), _topUpCard()],
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: _stat(
              'EARNED THIS MONTH',
              rm(_num(month['earned'])),
              'From $trips Trip${trips == 1 ? '' : 's'}',
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _stat(
              'COMMISSION PAID',
              rm(_num(month['commission'])),
              '$_rateLabel of ${rm(_num(month['collected']))}',
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      _rulesCard(),
      const SizedBox(height: 18),
      const Padding(
        padding: EdgeInsets.only(left: 2, bottom: 10),
        child: Text(
          'History',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
      ),
      _card(
        history.isEmpty
            ? const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'No Wallet activity yet.',
                  style: TextStyle(color: Nx.muted),
                ),
              )
            : Column(children: [for (final h in history) _historyRow(h)]),
        padding: EdgeInsets.zero,
      ),
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: const Color(0xFFECECEE)),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Nx3d(NxIcons.cash, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Passengers pay you directly (DuitNow QR or Cash). NexRide only takes $_rateLabel of each completed trip from this Wallet. You agreed to this in the Terms & Conditions.',
                style: const TextStyle(
                  fontSize: 12.5,
                  color: Color(0xFF3F3F46),
                  height: 1.5,
                ),
              ),
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _notAllowed() => [
    const SizedBox(height: 40),
    _card(
      const Column(
        children: [
          Icon(Icons.lock_outline_rounded, size: 34, color: Nx.muted),
          SizedBox(height: 10),
          Text(
            'Driver Wallet is for Approved Drivers',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          SizedBox(height: 6),
          Text(
            'It opens once your driver verification is approved.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: Nx.muted, height: 1.45),
          ),
        ],
      ),
    ),
  ];

  Widget _rulesCard() {
    final canRefund = _balance > 0 && !_refundPending && !_refunding;
    Widget rule(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 6, right: 10),
            child: Icon(Icons.circle, size: 6, color: Nx.purple),
          ),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 13,
                color: Color(0xFF3F3F46),
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
    return _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Wallet Rules',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          rule('Your Wallet Balance is only used to pay the NexRide Commission.'),
          rule("It can't be transferred, withdrawn or used to pay other users."),
          rule('Top Up only RM 5, RM 10 or RM 20 at a time.'),
          rule(
            'Stopping as a Driver or closing your account? Request a Refund of your balance. Admin transfers it to your bank.',
          ),
          const SizedBox(height: 4),
          SizedBox(
            height: 46,
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: Nx.purple,
                side: BorderSide(
                  color: canRefund ? Nx.purple : const Color(0xFFE4E4E7),
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                textStyle: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              onPressed: canRefund ? _askRefund : null,
              child: _refunding
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Nx.purple,
                      ),
                    )
                  : Text(
                      _refundPending
                          ? 'Refund Requested'
                          : 'Request Balance Refund',
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _askRefund() async {
    final amount = rm(_balance);
    final bank = TextEditingController();
    final last4 = TextEditingController();
    String? err;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          backgroundColor: const Color(0xFFFFFBEB),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: Color(0xFFFDE68A)),
          ),
          title: Text(
            'Refund $amount to your bank?',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  "You can't offer rides after this, until you Top Up again.",
                  style: TextStyle(
                    fontSize: 13.5,
                    color: Color(0xFF92400E),
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: bank,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Bank Name',
                    hintText: 'e.g. Maybank',
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: last4,
                  keyboardType: TextInputType.number,
                  maxLength: 4,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(
                    labelText: 'Last 4 Digits of Your Account',
                    hintText: 'e.g. 4821',
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(),
                  ),
                ),
                const Text(
                  'Only the last 4 digits are saved. Admin uses your DuitNow QR or contacts you to transfer.',
                  style: TextStyle(fontSize: 12, color: Nx.muted, height: 1.4),
                ),
                if (err != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    err!,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: Nx.red,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFF59E0B),
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                if (bank.text.trim().isEmpty || last4.text.trim().length != 4) {
                  setD(() => err = 'Enter your Bank Name and the last 4 digits.');
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('Request Refund'),
            ),
          ],
        ),
      ),
    );
    final bankName = bank.text.trim();
    final digits = last4.text.trim();
    bank.dispose();
    last4.dispose();
    if (ok != true || !mounted) return;

    setState(() => _refunding = true);
    try {
      final r = await _db.rpc(
        'request_wallet_refund',
        params: {'p_bank_name': bankName, 'p_account_last4': digits},
      );
      final amt = (r is Map ? _num(r['amount']) : _balance);
      if (!mounted) return;
      showAppSnack(
        context,
        'Refund Requested. Admin will transfer ${rm(amt)} to your bank within 3 working days.',
      );
      await _load();
    } on PostgrestException catch (e) {
      debugPrint('Request refund failed: ${e.message}');
      if (mounted) {
        showAppSnack(
          context,
          e.hint == 'nexride_user'
              ? e.message
              : 'Refund request failed. Please try again.',
          success: false,
        );
      }
    } catch (e) {
      debugPrint('Request refund failed: $e');
      if (mounted) {
        showAppSnack(
          context,
          'Refund request failed. Please try again.',
          success: false,
        );
      }
    } finally {
      if (mounted) setState(() => _refunding = false);
    }
  }

  Widget _stat(String label, String value, String sub) => _card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: Nx.subtle,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 2),
        Text(sub, style: const TextStyle(fontSize: 11.5, color: Nx.subtle)),
      ],
    ),
    padding: const EdgeInsets.all(14),
  );

  Widget _payRow(String label, String? value, {bool copy = false}) {
    final v = (value == null || value.trim().isEmpty) ? 'Not set yet' : value;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 9),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0xFFECECEE))),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(fontSize: 11.5, color: Nx.subtle),
                ),
                Text(
                  v,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          if (copy && value != null && value.trim().isNotEmpty)
            SizedBox(
              height: 30,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Nx.purple,
                  side: const BorderSide(color: Nx.border, width: 1.5),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                onPressed: () => _copy(label, value),
                child: const Text('Copy'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _topUpCard() {
    return _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Top Up Wallet',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              for (final (i, a) in [5, 10, 20].indexed) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(child: _amountChip(a)),
              ],
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
            decoration: BoxDecoration(
              color: Nx.page,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 6),
                  child: Text(
                    'Transfer ${rm(_amount)} to NexRide',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                _payRow('Bank', _pay['bank']?.toString()),
                _payRow('Account Name', _pay['name']?.toString()),
                _payRow(
                  'Account No. / DuitNow ID',
                  _pay['account']?.toString(),
                  copy: true,
                ),
                _payRow(
                  'Reference',
                  _reference ?? '…',
                  copy: _reference != null,
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            'Use your own bank or e-wallet app to transfer, then upload the receipt. Put the Reference in the transfer note.',
            style: TextStyle(fontSize: 12, color: Nx.subtle, height: 1.5),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 44,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: _receipt == null
                    ? const Color(0xFF3F3F46)
                    : Nx.green,
                side: BorderSide(
                  color: _receipt == null ? const Color(0xFFC4C4CC) : Nx.green,
                  width: 1.5,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                textStyle: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              onPressed: _pickReceipt,
              icon: Icon(
                _receipt == null
                    ? Icons.upload_file_rounded
                    : Icons.check_circle_rounded,
                size: 18,
              ),
              label: Text(
                _receipt == null ? 'Upload Receipt' : 'Receipt Added · Change',
              ),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 48,
            child: ElevatedButton(
              style: nxPrimaryButton(),
              onPressed: _submitting ? null : _submit,
              child: _submitting
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Text('Submit Top-up'),
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Admin checks your receipt. The amount is added after approval (usually within 1 day).',
            style: TextStyle(fontSize: 12, color: Nx.subtle, height: 1.5),
          ),
        ],
      ),
    );
  }

  Widget _amountChip(int a) {
    final on = _amount == a;
    return Material(
      color: on ? const Color(0xFFF3E8F4) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: on ? Nx.purple : Nx.border, width: 1.5),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() => _amount = a),
        child: SizedBox(
          height: 44,
          child: Center(
            child: Text(
              'RM $a',
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: on ? _plum : const Color(0xFF3F3F46),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _historyRow(Map<String, dynamic> h) {
    final kind = h['kind']?.toString();
    final status = h['status']?.toString();
    final amount = _num(h['amount']);
    final when = DateTime.tryParse(
      h['created_at']?.toString() ?? '',
    )?.toLocal();
    final whenText = when == null ? '' : nxFriendlyDateTime(when);

    late final String icon, title, sub, value;
    late final Color fg, bg;
    if (kind == 'commission') {
      icon = '−';
      title = 'Commission · ${h['route'] ?? 'Trip'}';
      final rate = _num(h['rate']);
      sub =
          '$whenText · ${rate == rate.roundToDouble() ? rate.toStringAsFixed(0) : rate.toStringAsFixed(1)}% of ${rm(_num(h['collected']))}';
      value = '− ${rm(amount)}';
      fg = Nx.red;
      bg = Nx.redSoft;
    } else if (kind == 'refund') {
      icon = '−';
      title = 'Balance Refund';
      sub = '$whenText · Sent to your bank';
      value = '− ${rm(amount)}';
      fg = Nx.red;
      bg = Nx.redSoft;
    } else if (status == 'approved') {
      icon = '+';
      title = 'Top-up Approved';
      sub = '$whenText · ${h['reference'] ?? ''}';
      value = '+ ${rm(amount)}';
      fg = Nx.green;
      bg = Nx.greenSoft;
    } else if (status == 'rejected') {
      icon = '×';
      title = 'Top-up Rejected';
      sub = '$whenText · ${h['reason'] ?? ''}';
      value = rm(amount);
      fg = Nx.subtle;
      bg = const Color(0xFFF4F4F5);
    } else {
      icon = '…';
      title = 'Top-up Pending';
      sub = '$whenText · ${h['reference'] ?? ''}';
      value = rm(amount);
      fg = Nx.amber;
      bg = Nx.amberSoft;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Nx.line)),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: Text(
              icon,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: fg,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  sub,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: Nx.subtle),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            value,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}
