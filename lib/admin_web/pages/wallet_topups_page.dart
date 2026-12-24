import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/admin/services/admin_service.dart' show adminAgo;
import '../services/admin_session.dart';
import '../theme/admin_theme.dart';
import '../widgets/admin_layout.dart';
import '../widgets/common.dart';

String _rm(dynamic v) => 'RM ${((v as num?) ?? 0).toStringAsFixed(2)}';

/// Manage → Wallet top-ups: drivers' receipts, Approve or Reject.
/// Data: admin_wallet_topups / admin_wallet_kpis / decide_topup
/// (2026_12_24_e_p3_wallet_commission.sql).
class WalletTopupsPage extends StatefulWidget {
  const WalletTopupsPage({super.key});

  @override
  State<WalletTopupsPage> createState() => _WalletTopupsPageState();
}

class _WalletTopupsPageState extends State<WalletTopupsPage> {
  static const _tabs = ['pending', 'approved', 'rejected'];

  final _db = Supabase.instance.client;
  final _reason = TextEditingController();

  int _tab = 0;
  bool _loading = true;
  bool _refreshing = false;
  String? _error;
  List<Map<String, dynamic>> _rows = [];
  Map<String, dynamic> _kpi = {};
  Map<String, dynamic>? _sel;
  String? _receiptUrl;
  bool _busy = false;
  bool _rejecting = false;

  @override
  void initState() {
    super.initState();
    final c = AdminSession.instance.cache['walletTopups'];
    if (c is List && c.length == 2) {
      _rows = c[0] as List<Map<String, dynamic>>;
      _kpi = c[1] as Map<String, dynamic>;
      _loading = false;
      _refreshing = true;
    }
    _load();
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await Future.wait([
        _db.rpc('admin_wallet_topups', params: {'p_status': _tabs[_tab]}),
        _db.rpc('admin_wallet_kpis'),
      ]);
      final rows = List<Map<String, dynamic>>.from(
        ((r[0] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)),
      );
      final kpi = Map<String, dynamic>.from((r[1] as Map?) ?? const {});
      if (_tab == 0) AdminSession.instance.cache['walletTopups'] = [rows, kpi];
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _kpi = kpi;
        _error = null;
        _loading = false;
        _refreshing = false;
        if (_sel != null) {
          final again = rows.where((x) => x['id'] == _sel!['id']).toList();
          _sel = again.isEmpty ? null : again.first;
        }
        _sel ??= rows.isEmpty ? null : rows.first;
      });
      _loadReceipt();
    } catch (e) {
      debugPrint('Wallet top-ups load failed: $e');
      if (!mounted) return;
      setState(() {
        _error = "Couldn't load Wallet top-ups. Try again.";
        _loading = false;
        _refreshing = false;
      });
    }
  }

  Future<void> _loadReceipt() async {
    final path = _sel?['receipt_path']?.toString();
    setState(() => _receiptUrl = null);
    if (path == null || path.isEmpty) return;
    try {
      final url = await _db.storage
          .from('wallet-receipts')
          .createSignedUrl(path, 60 * 30);
      if (mounted) setState(() => _receiptUrl = url);
    } catch (e) {
      debugPrint('Receipt link failed: $e');
    }
  }

  void _select(Map<String, dynamic> r) {
    setState(() {
      _sel = r;
      _rejecting = false;
      _reason.clear();
    });
    _loadReceipt();
  }

  Future<void> _decide(bool approve) async {
    final t = _sel;
    if (t == null || _busy) return;
    if (!approve && _reason.text.trim().isEmpty) {
      return wError(context, 'Write a reason to reject this top-up.');
    }
    setState(() => _busy = true);
    try {
      await _db.rpc(
        'decide_topup',
        params: {
          'p_id': t['id'],
          'p_approve': approve,
          'p_reason': approve ? null : _reason.text.trim(),
        },
      );
      if (!mounted) return;
      wSuccess(
        context,
        approve
            ? 'Top-up Approved. ${_rm(t['amount'])} added to ${t['driver_name'] ?? 'the driver'}\'s Wallet.'
            : 'Top-up Rejected. The driver was told why.',
      );
      _rejecting = false;
      _reason.clear();
      _sel = null;
      await _load();
    } on PostgrestException catch (e) {
      debugPrint('Decide top-up failed: ${e.message}');
      if (mounted) {
        wError(context, e.hint == 'nexride_user' ? e.message : 'Could not save the decision. Try again.');
      }
    } catch (e) {
      debugPrint('Decide top-up failed: $e');
      if (mounted) wError(context, 'Could not save the decision. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ------------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    return AdminPage(
      route: AdminRoutes.walletTopups,
      refreshing: _refreshing,
      crumbs: const [Crumb('Manage'), Crumb('Wallet top-ups')],
      children: [
        const WPageHeader(
          title: 'Wallet top-ups',
          description:
              'Drivers top up their Wallet to pay the NexRide Commission. '
              'Check the amount and reference on each receipt, then Approve or Reject.',
        ),
        WRow(
          minWidth: 200,
          children: [
            _kpiCard('Waiting for review', '${_kpi['pending_count'] ?? 0}',
                _rm(_kpi['pending_amount']), Icons.hourglass_top_rounded, Tone.warning),
            _kpiCard('Approved this week', _rm(_kpi['approved_week']),
                'Added to Wallets', Icons.check_circle_outline_rounded, Tone.success),
            _kpiCard('Commission this week', _rm(_kpi['commission_week']),
                'Taken at End Trip', Icons.percent_rounded, Tone.plum),
            _kpiCard('Low Wallets', '${_kpi['low_wallets'] ?? 0}',
                "Drivers who can't offer rides", Icons.account_balance_wallet_outlined, Tone.danger),
          ],
        ),
        if (_error != null)
          WCard(
            child: Row(
              children: [
                Expanded(child: WResultBox(_error!, success: false)),
                const SizedBox(width: 12),
                WButton('Retry', kind: WButtonKind.secondary, onPressed: () {
                  setState(() => _loading = true);
                  _load();
                }),
              ],
            ),
          )
        else
          WSplit(
            main: WCard(
              padding: EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    child: WTabs(
                      labels: const ['Pending', 'Approved', 'Rejected'],
                      counts: [(_kpi['pending_count'] as num?)?.toInt(), null, null],
                      index: _tab,
                      onChanged: (i) {
                        setState(() {
                          _tab = i;
                          _sel = null;
                          _loading = true;
                        });
                        _load();
                      },
                    ),
                  ),
                  if (_loading)
                    const WLoading()
                  else
                    WTable(
                      minWidth: 560,
                      empty: _tab == 0 ? 'No top-ups waiting. All caught up.' : 'Nothing here yet.',
                      columns: const [
                        WColumn('Driver', flex: 3),
                        WColumn('Reference', flex: 2),
                        WColumn('Amount', flex: 1),
                        WColumn('Sent', flex: 2),
                        WColumn('Status', flex: 2, alignEnd: true),
                      ],
                      rows: [
                        for (final r in _rows)
                          WTableRow(
                            selected: _sel?['id'] == r['id'],
                            onTap: () => _select(r),
                            cells: [
                              Row(
                                children: [
                                  WAvatar(r['driver_name']?.toString() ?? 'Driver', size: 28),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: WTwoLine(
                                      r['driver_name']?.toString() ?? 'Driver',
                                      'Wallet ${_rm(r['balance'])}',
                                    ),
                                  ),
                                ],
                              ),
                              WCell(r['reference']?.toString() ?? '-'),
                              Text(_rm(r['amount']), style: W.strong),
                              WCell(adminAgo(r['created_at'])),
                              _statusBadge(r['status']?.toString()),
                            ],
                          ),
                      ],
                    ),
                ],
              ),
            ),
            side: _panel(),
          ),
      ],
    );
  }

  Widget _statusBadge(String? s) => switch (s) {
    'approved' => const WBadge('Approved', Tone.success),
    'rejected' => const WBadge('Rejected', Tone.danger),
    _ => const WBadge('Pending', Tone.warning),
  };

  Widget _kpiCard(String label, String value, String note, IconData icon, Tone tone) {
    final (bg, fg, _) = toneColors(tone);
    return WCard(
      child: Row(
        children: [
          WIconSquare(icon, bg: bg, fg: fg, size: 38),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: W.caption),
                const SizedBox(height: 2),
                Text(value, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: W.ink)),
                Text(note, style: W.small.copyWith(color: W.muted)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _panel() {
    final t = _sel;
    if (t == null) {
      return const WCard(
        title: 'Receipt',
        child: WEmpty('Choose a top-up to check its receipt.', icon: Icons.receipt_long_outlined),
      );
    }
    final pending = t['status'] == 'pending';
    return WCard(
      title: '${_rm(t['amount'])} · ${t['reference'] ?? ''}',
      subtitle: '${t['driver_name'] ?? 'Driver'} · sent ${adminAgo(t['created_at']).toLowerCase()}',
      trailing: _statusBadge(t['status']?.toString()),
      footer: pending
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_rejecting) ...[
                  WField(
                    label: 'Reason (sent to the driver)',
                    controller: _reason,
                    hint: 'e.g. Amount does not match receipt',
                    maxLength: 200,
                  ),
                  const SizedBox(height: 8),
                ],
                Row(
                  children: [
                    Expanded(
                      child: WButton(
                        _rejecting ? 'Confirm Reject' : 'Reject',
                        kind: WButtonKind.danger,
                        expand: true,
                        busy: _busy && _rejecting,
                        onPressed: _busy
                            ? null
                            : () => _rejecting ? _decide(false) : setState(() => _rejecting = true),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: WButton(
                        'Approve',
                        kind: WButtonKind.success,
                        icon: Icons.check_rounded,
                        expand: true,
                        busy: _busy && !_rejecting,
                        onPressed: _busy ? null : () => _decide(true),
                      ),
                    ),
                  ],
                ),
              ],
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(W.rControl),
            child: Container(
              height: 320,
              color: W.page,
              alignment: Alignment.center,
              child: _receiptUrl == null
                  ? const Text('Loading receipt…', style: TextStyle(color: W.muted))
                  : InteractiveViewer(
                      child: Image.network(
                        _receiptUrl!,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) =>
                            const Text("Couldn't open the receipt.", style: TextStyle(color: W.danger)),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 12),
          _line('Driver', t['driver_name']?.toString() ?? '-'),
          _line('Amount', _rm(t['amount'])),
          _line('Reference', t['reference']?.toString() ?? '-'),
          _line('Wallet now', _rm(t['balance'])),
          if (t['status'] == 'rejected') _line('Reason', t['reason']?.toString() ?? '-'),
          if (!pending && t['decided_by_name'] != null)
            _line('Decided by', '${t['decided_by_name']} · ${adminAgo(t['decided_at'])}'),
          if (pending) ...[
            const SizedBox(height: 8),
            const WInfoBox(
              icon: Icons.info_outline_rounded,
              child: Text(
                'Check that the receipt shows the same amount and the Reference in the transfer note. '
                'Approve adds the amount to the Wallet.',
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _line(String k, String v) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 110, child: Text(k, style: W.small.copyWith(color: W.muted))),
        Expanded(child: Text(v, style: W.body)),
      ],
    ),
  );
}
