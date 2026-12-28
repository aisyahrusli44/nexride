import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/admin/services/admin_service.dart' show adminAgo;
import '../services/admin_session.dart';
import '../theme/admin_theme.dart';
import '../widgets/admin_layout.dart';
import '../widgets/common.dart';

String _rm(dynamic v) => 'RM ${((v as num?) ?? 0).toStringAsFixed(2)}';

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

/// Manage → Wallet top-ups: drivers' receipts, Approve or Reject.
/// Data: admin_wallet_topups / admin_wallet_kpis / decide_topup
/// (2026_12_24_e_p3_wallet_commission.sql).
class WalletTopupsPage extends StatefulWidget {
  const WalletTopupsPage({super.key});

  @override
  State<WalletTopupsPage> createState() => _WalletTopupsPageState();
}

class _WalletTopupsPageState extends State<WalletTopupsPage> {
  static const _tabs = ['pending', 'approved', 'rejected', 'refunds'];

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

  /// Details view (list → details page, Back keeps the tab).
  bool _detail = false;

  /// Refund Requests tab (2026_12_24_k_item53_refunds.sql).
  List<Map<String, dynamic>> _refunds = [];
  bool _transferred = false;
  String? _qrUrl;

  bool get _refundTab => _tabs[_tab] == 'refunds';
  int get _pendingRefunds => _refunds.where((r) => r['status'] == 'pending').length;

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
        _refundTab
            ? Future<dynamic>.value(const [])
            : _db.rpc('admin_wallet_topups', params: {'p_status': _tabs[_tab]}),
        _db.rpc('admin_wallet_kpis'),
        // Refunds: always loaded, for the tab count. Empty until the SQL runs.
        _db.rpc('admin_wallet_refunds', params: {'p_status': 'all'}).catchError((Object e) {
          debugPrint('Wallet refunds load failed: $e');
          return const <dynamic>[];
        }),
      ]);
      List<Map<String, dynamic>> maps(dynamic l) => List<Map<String, dynamic>>.from(
        ((l as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)),
      );
      _refunds = maps(r[2]);
      final rows = _refundTab ? _refunds : maps(r[0]);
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
    final qr = _sel?['duitnow_qr_path']?.toString();
    setState(() {
      _receiptUrl = null;
      _qrUrl = null;
    });
    if (qr != null && qr.isNotEmpty) {
      try {
        final url = await _db.storage.from('payment-qr').createSignedUrl(qr, 60 * 30);
        if (mounted) setState(() => _qrUrl = url);
      } catch (e) {
        debugPrint('DuitNow QR link failed: $e');
      }
    }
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
      _detail = true;
      _rejecting = false;
      _transferred = false;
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
      _detail = false;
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

  Future<void> _markRefunded() async {
    final f = _sel;
    if (f == null || _busy || !_transferred) return;
    setState(() => _busy = true);
    try {
      await _db.rpc('mark_wallet_refunded', params: {'p_refund_id': f['id']});
      if (!mounted) return;
      wSuccess(
        context,
        "Refund Done. ${f['driver_name'] ?? 'The driver'}'s Wallet is now RM 0.00 and the Driver was notified.",
      );
      _transferred = false;
      _sel = null;
      _detail = false;
      await _load();
    } on PostgrestException catch (e) {
      debugPrint('Mark refunded failed: ${e.message}');
      if (mounted) {
        wError(context, e.hint == 'nexride_user' ? e.message : 'Could not save the refund. Try again.');
      }
    } catch (e) {
      debugPrint('Mark refunded failed: $e');
      if (mounted) wError(context, 'Could not save the refund. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ------------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    final sel = _sel;
    final showDetail = _detail && sel != null;
    return AdminPage(
      route: AdminRoutes.walletTopups,
      refreshing: _refreshing,
      crumbs: showDetail
          ? [
              const Crumb('Manage'),
              const Crumb('Wallet top-ups', AdminRoutes.walletTopups),
              Crumb(_refundTab ? 'Refund Details' : 'Top-up Details'),
            ]
          : const [Crumb('Manage'), Crumb('Wallet top-ups')],
      children: showDetail ? _details(sel) : _list(),
    );
  }

  void _backToList() => setState(() {
    _detail = false;
    _rejecting = false;
    _transferred = false;
    _reason.clear();
  });

  List<Widget> _list() => [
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
            '${_kpi['commission_pending_count'] ?? 0} Pending (${_rm(_kpi['commission_pending_amount'])}) · '
            '${_kpi['commission_auto_week'] ?? 0} Auto Paid', Icons.percent_rounded, Tone.plum),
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
      WCard(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: WTabs(
                labels: const ['Pending', 'Approved', 'Rejected', 'Refund Requests'],
                counts: [(_kpi['pending_count'] as num?)?.toInt(), null, null, _pendingRefunds],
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
            else if (_refundTab)
              _refundTable()
            else
              WTable(
                minWidth: 760,
                empty: _tab == 0 ? 'No top-ups waiting. All caught up.' : 'Nothing here yet.',
                columns: const [
                  WColumn('Driver', flex: 3),
                  WColumn('Amount', flex: 1),
                  WColumn('Submitted', flex: 2),
                  WColumn('Reference', flex: 2),
                  WColumn('Status', flex: 2),
                  WColumn('', flex: 2, alignEnd: true),
                ],
                rows: [
                  for (final r in _rows)
                    WTableRow(
                      onTap: () => _select(r),
                      cells: [
                        _driverCell(r),
                        Text(_rm(r['amount']), style: W.strong),
                        WCell(formatSubmitted(r['created_at'])),
                        WCell(r['reference']?.toString() ?? '-'),
                        _statusBadge(r['status']?.toString()),
                        WViewDetails(onPressed: () => _select(r)),
                      ],
                    ),
                ],
              ),
          ],
        ),
      ),
  ];

  Widget _driverCell(Map<String, dynamic> r) => Row(
    children: [
      WAvatar(r['driver_name']?.toString() ?? 'Driver', size: 28),
      const SizedBox(width: 10),
      Expanded(
        child: WLinkTwoLine(
          r['driver_name']?.toString() ?? 'Driver',
          'Wallet ${_rm(r['balance'])}',
          onTap: () => _select(r),
        ),
      ),
    ],
  );

  Widget _refundTable() => WTable(
    minWidth: 760,
    empty: 'No refund requests yet.',
    columns: const [
      WColumn('Driver', flex: 3),
      WColumn('Amount', flex: 1),
      WColumn('Requested', flex: 2),
      WColumn('Bank', flex: 2),
      WColumn('Status', flex: 2),
      WColumn('', flex: 2, alignEnd: true),
    ],
    rows: [
      for (final r in _rows)
        WTableRow(
          onTap: () => _select(r),
          cells: [
            _driverCell(r),
            Text(_rm(r['amount']), style: W.strong),
            WCell(formatSubmitted(r['requested_at'])),
            WCell(_bankLine(r)),
            _refundBadge(r),
            WViewDetails(onPressed: () => _select(r)),
          ],
        ),
    ],
  );

  Widget _refundBadge(Map<String, dynamic> r) => r['status'] == 'refunded'
      ? const WBadge('Refunded', Tone.success)
      : const WBadge('Refund Pending', Tone.warning);

  String _bankLine(Map<String, dynamic> r) {
    final bank = r['bank_name']?.toString();
    final last4 = r['account_last4']?.toString();
    return [
      if (bank != null && bank.isNotEmpty) bank,
      if (last4 != null && last4.isNotEmpty) '•••• $last4',
    ].join(' · ').ifEmpty('-');
  }

  // ------------------------------------------------------------- Details

  List<Widget> _details(Map<String, dynamic> t) {
    final refund = _refundTab;
    final name = t['driver_name']?.toString() ?? 'Driver';
    final date = refund ? t['requested_at'] : t['created_at'];
    final header = WDetailsHeader(
      leading: WAvatar(name, size: 56),
      title: name,
      status: refund ? _refundBadge(t) : _statusBadge(t['status']?.toString()),
      pills: [
        if (!refund) 'Reference ${t['reference'] ?? '-'}',
        if (refund) _bankLine(t),
        wDateTime(date),
        'Verified Driver',
        'Wallet ${_rm(t['balance'])}',
      ],
      trailing: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            _rm(t['amount']),
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: W.ink),
          ),
          Text(refund ? 'Refund Amount' : 'Top-up Amount', style: W.small),
        ],
      ),
    );
    return [
      WDetailsColumn(children: [
        WBackButton('Back to Wallet Top-ups', onPressed: _backToList),
      ]),
      WDetailsLayout(
        header: header,
        main: refund ? _refundInfo(t) : _receiptCard(t),
        side: refund ? _refundReview(t) : _review(t),
      ),
    ];
  }

  Widget _receiptCard(Map<String, dynamic> t) => WCard(
    title: 'Receipt',
    subtitle: 'Sent ${adminAgo(t['created_at']).toLowerCase()}',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(W.rControl),
          child: Container(
            height: 420,
            color: W.page,
            alignment: Alignment.center,
            child: t['receipt_path'] == null
                ? const Text('No receipt uploaded.', style: TextStyle(color: W.muted))
                : _receiptUrl == null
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
        _line('Amount', _rm(t['amount'])),
        _line('Reference', t['reference']?.toString() ?? '-'),
        _line('Wallet now', _rm(t['balance'])),
        if (t['status'] == 'rejected') _line('Reason', t['reason']?.toString() ?? '-'),
        if (t['status'] != 'pending' && t['decided_by_name'] != null)
          _line('Decided by', '${t['decided_by_name']} · ${adminAgo(t['decided_at'])}'),
      ],
    ),
  );

  Widget _review(Map<String, dynamic> t) {
    final pending = t['status'] == 'pending';
    return WCard(
      title: 'Review',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!pending)
            WResultBox(
              t['status'] == 'approved'
                  ? 'Approved · ${_rm(t['amount'])} added to the Wallet.'
                  : 'Rejected · ${t['reason'] ?? 'No reason given'}',
              success: t['status'] == 'approved',
            )
          else ...[
            const WInfoBox(
              icon: Icons.info_outline_rounded,
              child: Text(
                'Check that the receipt shows the same amount and the Reference in the transfer note. '
                'Approve adds the amount to the Wallet.',
              ),
            ),
            const SizedBox(height: 12),
            if (_rejecting) ...[
              WField(
                label: 'Reason (sent to the driver)',
                controller: _reason,
                hint: 'e.g. Amount does not match receipt',
                maxLength: 200,
              ),
              const SizedBox(height: 8),
            ],
            WButton(
              'Approve · Add ${_rm(t['amount'])}',
              kind: WButtonKind.success,
              icon: Icons.check_rounded,
              expand: true,
              busy: _busy && !_rejecting,
              onPressed: _busy ? null : () => _decide(true),
            ),
            const SizedBox(height: 8),
            WButton(
              _rejecting ? 'Confirm Reject' : 'Reject',
              kind: WButtonKind.danger,
              expand: true,
              busy: _busy && _rejecting,
              onPressed: _busy
                  ? null
                  : () => _rejecting ? _decide(false) : setState(() => _rejecting = true),
            ),
          ],
        ],
      ),
    );
  }

  Widget _refundInfo(Map<String, dynamic> f) {
    final pending = f['status'] == 'pending';
    final name = f['driver_name']?.toString() ?? 'The driver';
    final bank = f['bank_name']?.toString();
    final last4 = f['account_last4']?.toString();
    return WCard(
      title: 'Balance Refund Request',
      subtitle: 'Requested ${adminAgo(f['requested_at']).toLowerCase()}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: W.infoBg,
              borderRadius: BorderRadius.circular(W.rControl),
              border: Border.all(color: const Color(0xFFBFDBFE)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.info_outline_rounded, size: 16, color: W.info),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$name stopped driving and asked for the Wallet balance back.',
                        style: const TextStyle(fontSize: 13, color: W.info, height: 1.5),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Transfer to: ${bank == null || bank.isEmpty ? 'Bank not given' : bank}'
                        '${last4 == null || last4.isEmpty ? '' : ' · Account ending $last4'}',
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: W.info),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _line('Phone', f['phone']?.toString() ?? '-'),
          _line('Amount', _rm(f['amount'])),
          _line('Wallet now', _rm(f['balance'])),
          if (!pending && f['handled_by_name'] != null)
            _line('Refunded by', '${f['handled_by_name']} · ${adminAgo(f['handled_at'])}'),
          if (pending) ...[
            const SizedBox(height: 10),
            Text("Driver's DuitNow QR", style: W.strong),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(W.rControl),
              child: Container(
                height: 240,
                color: W.page,
                alignment: Alignment.center,
                child: f['duitnow_qr_path'] == null
                    ? const Text('No DuitNow QR saved. Call the driver for their bank account.',
                        textAlign: TextAlign.center, style: TextStyle(color: W.muted))
                    : _qrUrl == null
                    ? const Text('Loading QR…', style: TextStyle(color: W.muted))
                    : Image.network(
                        _qrUrl!,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) =>
                            const Text("Couldn't open the QR.", style: TextStyle(color: W.danger)),
                      ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _refundReview(Map<String, dynamic> f) {
    final pending = f['status'] == 'pending';
    final amount = _rm(f['amount']);
    return WCard(
      title: 'Review',
      child: !pending
          ? WResultBox('Refunded · $amount sent to the Driver. Wallet is RM 0.00.')
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InkWell(
                  borderRadius: BorderRadius.circular(W.rControl),
                  onTap: () => setState(() => _transferred = !_transferred),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Checkbox(
                          value: _transferred,
                          activeColor: W.plum,
                          onChanged: (v) => setState(() => _transferred = v ?? false),
                        ),
                        Expanded(
                          child: Text(
                            "I have transferred $amount to the Driver's bank.",
                            style: W.body,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                WButton(
                  'Mark as Refunded · Wallet becomes RM 0.00',
                  kind: WButtonKind.success,
                  icon: Icons.check_rounded,
                  expand: true,
                  busy: _busy,
                  onPressed: _transferred && !_busy ? _markRefunded : null,
                ),
              ],
            ),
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
