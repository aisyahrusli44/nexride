import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/admin/services/admin_service.dart' show adminAgo;
import '../theme/admin_theme.dart';
import '../widgets/admin_layout.dart';
import '../widgets/common.dart';

String _rm(dynamic v) => 'RM ${((v as num?) ?? 0).toStringAsFixed(2)}';

/// Settings → Fare & commission. One row in app_settings; every save is
/// logged by the database (trigger) and shown in Change History.
class FareSettingsPage extends StatefulWidget {
  const FareSettingsPage({super.key});

  @override
  State<FareSettingsPage> createState() => _FareSettingsPageState();
}

class _FareSettingsPageState extends State<FareSettingsPage> {
  final _db = Supabase.instance.client;

  final _perKm = TextEditingController();
  final _comm = TextEditingController();
  final _minWallet = TextEditingController();
  final _bank = TextEditingController();
  final _accName = TextEditingController();
  final _accNo = TextEditingController();
  final _qr = TextEditingController();
  final _pvKm = TextEditingController(text: '8.2');
  final _pvPax = TextEditingController(text: '3');

  bool _loading = true;
  bool _saving = false;
  String? _error;
  Map<String, String?> _errors = {};
  Map<String, dynamic>? _preview;
  String? _previewError;
  List<Map<String, dynamic>> _history = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [
      _perKm,
      _comm,
      _minWallet,
      _bank,
      _accName,
      _accNo,
      _qr,
      _pvKm,
      _pvPax,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  String _numText(dynamic v, [int dp = 2]) =>
      ((v as num?) ?? 0).toStringAsFixed(dp);

  Future<void> _load() async {
    try {
      final s = await _db.from('app_settings').select().maybeSingle();
      if (s != null) {
        _perKm.text = _numText(s['fare_per_km']);
        final c = (s['commission_rate'] as num?) ?? 10;
        _comm.text = c == c.roundToDouble()
            ? c.toStringAsFixed(0)
            : c.toString();
        _minWallet.text = _numText(s['min_wallet_balance']);
        _bank.text = s['pay_bank']?.toString() ?? '';
        _accName.text = s['pay_account_name']?.toString() ?? '';
        _accNo.text = s['pay_account_no']?.toString() ?? '';
        _qr.text = s['pay_qr_url']?.toString() ?? '';
      }
      await _loadHistory();
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = null;
      });
      _runPreview();
    } catch (e) {
      debugPrint('Fare settings load failed: $e');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = "Couldn't load Fare & commission. Try again.";
      });
    }
  }

  Future<void> _loadHistory() async {
    try {
      final r = await _db.rpc(
        'admin_activity_log',
        params: {
          'p_types': ['settings'],
          'p_search': null,
          'p_limit': 10,
          'p_offset': 0,
        },
      );
      _history = List<Map<String, dynamic>>.from(
        ((r as List?) ?? const []).map(
          (e) => Map<String, dynamic>.from(e as Map),
        ),
      );
    } catch (e) {
      debugPrint('Settings history failed: $e');
    }
  }

  Future<void> _runPreview() async {
    final km = double.tryParse(_pvKm.text.trim());
    final pax = int.tryParse(_pvPax.text.trim());
    if (km == null || km <= 0 || pax == null || pax < 1 || pax > 8) {
      setState(() {
        _preview = null;
        _previewError = 'Enter KM above 0 and 1 to 8 Passengers.';
      });
      return;
    }
    try {
      final r = await _db.rpc(
        'calc_fare',
        params: {'p_distance_km': km, 'p_passengers': pax},
      );
      final row = r is List && r.isNotEmpty
          ? Map<String, dynamic>.from(r.first as Map)
          : null;
      if (mounted) {
        setState(() {
          _preview = row;
          _previewError = row == null ? 'No result.' : null;
        });
      }
    } catch (e) {
      debugPrint('calc_fare failed: $e');
      if (mounted) {
        setState(() => _previewError = "Couldn't calculate the preview.");
      }
    }
  }

  Future<void> _save() async {
    final perKm = double.tryParse(_perKm.text.trim());
    final comm = double.tryParse(_comm.text.trim());
    final minW = double.tryParse(_minWallet.text.trim());
    final errors = <String, String?>{
      'perKm': perKm == null || perKm <= 0 || perKm > 10
          ? 'Enter RM 0.01 to RM 10.00.'
          : null,
      'comm': comm == null || comm < 0 || comm > 20 ? 'Enter 0 to 20 %.' : null,
      'min': minW == null || minW < 0 || minW > 100
          ? 'Enter RM 0.00 to RM 100.00.'
          : null,
    };
    setState(() => _errors = errors);
    if (errors.values.any((e) => e != null)) {
      return wError(context, 'Check the highlighted fields.');
    }
    setState(() => _saving = true);
    String? t(TextEditingController c) =>
        c.text.trim().isEmpty ? null : c.text.trim();
    try {
      await _db
          .from('app_settings')
          .update({
            'fare_per_km': double.parse(perKm!.toStringAsFixed(2)),
            'commission_rate': comm,
            'min_wallet_balance': double.parse(minW!.toStringAsFixed(2)),
            'pay_bank': t(_bank),
            'pay_account_name': t(_accName),
            'pay_account_no': t(_accNo),
            'pay_qr_url': t(_qr),
          })
          .eq('id', true);
      await _loadHistory();
      if (!mounted) return;
      wSuccess(context, 'Fare & commission saved.');
      setState(() {});
      _runPreview();
    } catch (e) {
      debugPrint('Save settings failed: $e');
      if (mounted) wError(context, 'Could not save. Try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ------------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    return AdminPage(
      route: AdminRoutes.fareSettings,
      crumbs: const [Crumb('Settings'), Crumb('Fare & commission')],
      children: [
        WDetailsColumn(
          children: [
            WPageHeader(
              title: 'Fare & commission',
              description:
                  'NexRide sets every fare: Drivers can’t type or change it. Changes apply to new rides at once.',
              actions: [
                WButton(
                  'Save Changes',
                  icon: Icons.check_rounded,
                  busy: _saving,
                  onPressed: _loading ? null : _save,
                ),
              ],
            ),
          ],
        ),
        if (_loading)
          const WCard(child: WLoading())
        else if (_error != null)
          WCard(
            child: Row(
              children: [
                Expanded(child: WResultBox(_error!, success: false)),
                const SizedBox(width: 12),
                WButton(
                  'Retry',
                  kind: WButtonKind.secondary,
                  onPressed: () {
                    setState(() => _loading = true);
                    _load();
                  },
                ),
              ],
            ),
          )
        else
          WDetailsLayout(
            main: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: W.blockGap,
              children: [_rulesCard(), _accountCard(), _historyCard()],
            ),
            side: _previewCard(),
          ),
      ],
    );
  }

  Widget _rulesCard() => WCard(
    title: 'Pricing Rules',
    subtitle: 'Used by calc_fare() on the server for every ride',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        WField(
          label: 'Fare per KM (RM)',
          controller: _perKm,
          hint: '1.00',
          error: _errors['perKm'],
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => _runPreview(),
        ),
        WField(
          label: 'Commission (%) · 0 to 20',
          controller: _comm,
          hint: '10',
          error: _errors['comm'],
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
        ),
        WField(
          label: 'Minimum Wallet Balance (RM)',
          controller: _minWallet,
          hint: '1.00',
          error: _errors['min'],
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
        ),
        const WInfoBox(
          icon: Icons.info_outline_rounded,
          child: Text(
            'Below the Minimum Wallet Balance a Driver can’t offer new rides and gets a “Wallet Low” reminder. '
            'The Commission is taken from the Driver’s Wallet when the Driver confirms every Payment, or automatically 24 hours after End Trip (no-show Passengers are skipped).',
          ),
        ),
        const WCaption('Rounding Rules'),
        _roundingRules,
      ],
    ),
  );

  Widget _accountCard() => WCard(
    title: 'NexRide Payment Account',
    subtitle: 'Shown to Drivers when they Top Up their Wallet',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        WRow(
          minWidth: 220,
          children: [
            WField(
              label: 'Bank',
              controller: _bank,
              hint: 'e.g. Maybank',
              optional: true,
            ),
            WField(
              label: 'Account Name',
              controller: _accName,
              hint: 'e.g. NexRide',
              optional: true,
            ),
          ],
        ),
        WRow(
          minWidth: 220,
          children: [
            WField(
              label: 'Account No. / DuitNow ID',
              controller: _accNo,
              optional: true,
            ),
            WField(
              label: 'DuitNow QR Image Link',
              controller: _qr,
              hint: 'https://…',
              optional: true,
            ),
          ],
        ),
      ],
    ),
  );

  Widget _historyCard() => WCard(
    title: 'Change History',
    subtitle: 'Last 10 changes to these settings',
    padding: EdgeInsets.zero,
    child: _history.isEmpty
        ? const WEmpty('No changes yet.', icon: Icons.history_rounded)
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, h) in _history.indexed)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    border: i == 0
                        ? null
                        : const Border(top: BorderSide(color: W.divider)),
                  ),
                  child: WTwoLine(
                    h['action']?.toString() ?? '',
                    '${h['actor_name'] ?? 'System'} · ${adminAgo(h['created_at'])}',
                    subMaxLines: 2,
                  ),
                ),
            ],
          ),
  );

  Widget _previewCard() {
    final p = _preview;
    Widget row(String k, String v, {bool strong = false, Color? color}) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: Text(k, style: W.body.copyWith(color: W.text2)),
              ),
              Text(
                v,
                style: (strong ? W.strong : W.body).copyWith(color: color),
              ),
            ],
          ),
        );
    return WCard(
      title: 'Fare Preview',
      subtitle: 'Uses the saved rules (calc_fare)',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: WField(
                  label: 'Route KM',
                  controller: _pvKm,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (_) => _runPreview(),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: WField(
                  label: 'Passengers',
                  controller: _pvPax,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => _runPreview(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_previewError != null)
            WResultBox(_previewError!, success: false)
          else if (p != null) ...[
            row('KM (rounded)', '${p['km_rounded']} KM'),
            row('Trip Fare', _rm(p['trip_fare'])),
            row(
              'Each Passenger Pays',
              _rm(p['each_pays']),
              strong: true,
              color: W.plum,
            ),
            row('Driver Collects', _rm(p['driver_collects'])),
            row('Commission', '− ${_rm(p['commission'])}', color: W.danger),
            const Divider(height: 18, color: W.divider),
            row(
              'Driver Earns',
              _rm(p['driver_earns']),
              strong: true,
              color: W.success,
            ),
            const SizedBox(height: 6),
            Text(
              'Preview uses the saved rules. Save first to preview new values.',
              style: W.small.copyWith(color: W.muted),
            ),
          ],
        ],
      ),
    );
  }

  static const Widget _roundingRules = Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      Text(
        '• KM: normal rounding (4.6 → 5, 5.4 → 5, 5.5 → 6). The Trip Fare is always a whole Ringgit.',
      ),
      Text('• Trip Fare = KM × Fare per KM.'),
      Text(
        '• Everyone on the whole route: Each Pays = Trip Fare ÷ Passengers + RM 1 Shared Ride Fee (2 or more Passengers), Rounded Up to RM 0.50, and never more than riding alone.',
      ),
      Text(
        '• Example: 9 KM trip · 1 Passenger RM 9.00 · 2 Passengers RM 5.50 each (Driver RM 11.00) · 4 Passengers RM 3.50 each (Driver RM 14.00).',
      ),
      Text(
        '• Fare by Route Segment: the route is cut where each Passenger gets on or off (whole KM). Each part costs part KM × Fare per KM, split equally among the Passengers in it, plus the RM 1 Shared Ride Fee, then each fare is Rounded Up to RM 0.50. Example: 8 KM trip, A and B to the end, C gets off at 3 KM: A RM 4.50, B RM 4.50, C RM 2.00, Driver RM 11.00.',
      ),
      Text(
        '• No Surge Pricing: the fare never changes with time, rain or demand.',
      ),
      Text(
        '• A share is recalculated when Passengers join or leave (it can go back up after a cancel), but never goes above the share shown when booking.',
      ),
      Text('• The share is locked when booking closes.'),
    ],
  );
}
