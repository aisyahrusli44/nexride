import 'package:flutter/material.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../rides/screens/offer_ride_screen.dart';
import '../services/verification_service.dart';
import 'verify_flow_screens.dart';

/// Shows my latest verification: Pending review, Verified (done) or Not approved.
class VerifyStatusScreen extends StatefulWidget {
  const VerifyStatusScreen({super.key});

  @override
  State<VerifyStatusScreen> createState() => _VerifyStatusScreenState();
}

class _VerifyStatusScreenState extends State<VerifyStatusScreen> {
  final _service = VerificationService();

  bool _loading = true;
  Map<String, dynamic>? _v;
  bool _verified = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final v = await _service.latest();
      final verified = await _service.isVerifiedDriver();
      if (!mounted) return;
      setState(() {
        _v = v;
        _verified = verified;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  String _when(dynamic v) {
    final t = DateTime.tryParse(v?.toString() ?? '')?.toLocal();
    if (t == null) return '-';
    const m = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final time =
        '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
    final now = DateTime.now();
    if (t.year == now.year && t.month == now.month && t.day == now.day) {
      return 'Today, $time';
    }
    return '${t.day} ${m[t.month - 1]}, $time';
  }

  @override
  Widget build(BuildContext context) {
    final status = _verified
        ? 'approved'
        : (_v?['status']?.toString() ?? 'none');

    return Scaffold(
      backgroundColor: Nx.page,
      body: RefreshIndicator(
        color: Nx.purple,
        onRefresh: _load,
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            const NxPageHeader(title: 'Verification Status'),
            Transform.translate(
              offset: const Offset(0, -24),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: _loading
                    ? Container(
                        height: 200,
                        decoration: Nx.cardBox(),
                        alignment: Alignment.center,
                        child: const CircularProgressIndicator(
                          color: Nx.purple,
                        ),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: switch (status) {
                          'approved' => _approved(),
                          'rejected' => _rejected(),
                          'pending' => _pending(),
                          _ => _none(),
                        },
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ----------------------------------------------------------------- pieces

  Widget _hero({
    required String icon,
    required Color color,
    required Color bg,
    required String pill,
    required String title,
    required String body,
  }) => Container(
    padding: const EdgeInsets.all(20),
    decoration: Nx.cardBox(),
    child: Column(
      children: [
        Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
          alignment: Alignment.center,
          child: Nx3d(icon, size: 48),
        ),
        const SizedBox(height: 10),
        NxPill(pill, color: color, background: bg),
        const SizedBox(height: 10),
        Text(
          title,
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: Nx.ink,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          body,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13.5, color: Nx.subtle, height: 1.5),
        ),
      ],
    ),
  );

  Widget _details() {
    final vehicle = _v?['vehicles'] is Map ? _v!['vehicles'] as Map : const {};
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: Nx.cardBox(),
      child: Column(
        children: [
          _kv('Licence', 'Class ${_v?['licence_class'] ?? '-'}'),
          _kv(
            'Vehicle',
            '${vehicle['registration_number'] ?? '-'} · ${vehicle['vehicle_model'] ?? '-'}',
          ),
        ],
      ),
    );
  }

  Widget _kv(String k, String v) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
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

  Widget _homeButton() => OutlinedButton(
    onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst),
    style: OutlinedButton.styleFrom(
      foregroundColor: Nx.ink,
      minimumSize: const Size.fromHeight(52),
      side: const BorderSide(color: Nx.border, width: 1.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
    ),
    child: const Text('Back to Home'),
  );

  Widget _timelineStep(
    String title,
    String sub, {
    required Color dot,
    required bool done,
    Color? line,
    bool last = false,
  }) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Column(
          children: [
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
              child: done
                  ? const Icon(
                      Icons.check_rounded,
                      size: 14,
                      color: Colors.white,
                    )
                  : null,
            ),
            if (!last)
              Expanded(child: Container(width: 2, color: line ?? Nx.border)),
          ],
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: dot == const Color(0xFFD4D4D8) ? Nx.muted : Nx.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  sub,
                  style: const TextStyle(fontSize: 12.5, color: Nx.muted),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  // ----------------------------------------------------------------- states

  List<Widget> _pending() => [
    _hero(
      icon: NxIcons.clockAmber,
      color: Nx.amber,
      bg: Nx.amberSoft,
      pill: 'Pending review',
      title: 'Documents submitted',
      body:
          "The NexRide admin is checking your licence and vehicle. This usually takes 1–2 working days. We'll notify you when it's done.",
    ),
    const SizedBox(height: 14),
    Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 2),
      decoration: Nx.cardBox(),
      child: Column(
        children: [
          _timelineStep(
            'Submitted',
            _when(_v?['created_at']),
            dot: Nx.green,
            done: true,
            line: Nx.green,
          ),
          _timelineStep(
            'Under review',
            'By NexRide admin',
            dot: Nx.amber,
            done: false,
          ),
          _timelineStep(
            'Verified driver',
            'You can start offering rides',
            dot: const Color(0xFFD4D4D8),
            done: false,
            last: true,
          ),
        ],
      ),
    ),
    const SizedBox(height: 14),
    _details(),
    const SizedBox(height: 14),
    _homeButton(),
    const SizedBox(height: 24),
  ];

  List<Widget> _approved() => [
    _hero(
      icon: NxIcons.shield,
      color: Nx.green,
      bg: Nx.greenSoft,
      pill: 'Verified driver',
      title: "You're verified!",
      body:
          'You now have the Verified Driver badge. Students will see it on every ride you offer.',
    ),
    const SizedBox(height: 14),
    if (_v != null) ...[_details(), const SizedBox(height: 14)],
    SizedBox(
      height: 52,
      child: ElevatedButton(
        onPressed: () => Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const OfferRideScreen()),
        ),
        style: nxPrimaryButton(),
        child: const Text('Offer your first ride'),
      ),
    ),
    const SizedBox(height: 10),
    _homeButton(),
    const SizedBox(height: 24),
  ];

  List<Widget> _rejected() {
    final title = _v?['reject_title']?.toString().trim();
    final reason = _v?['reject_reason']?.toString().trim();
    return [
      _hero(
        icon: NxIcons.shieldX,
        color: Nx.red,
        bg: Nx.redSoft,
        pill: 'Not approved',
        title: 'Please fix and resubmit',
        body:
            "The admin could not verify your documents. Don't worry, you can fix the issue and submit again.",
      ),
      const SizedBox(height: 14),
      Container(
        padding: const EdgeInsets.all(16),
        decoration: Nx.cardBox().copyWith(
          border: Border.all(color: const Color(0xFFFBD5D5), width: 2),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const NxIconTile(NxIcons.doc, background: Nx.redSoft),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'REASON FROM ADMIN',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Nx.red,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    (title == null || title.isEmpty)
                        ? 'Documents not accepted'
                        : title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: Nx.ink,
                    ),
                  ),
                  if (reason != null && reason.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      reason,
                      style: const TextStyle(
                        fontSize: 13,
                        color: Nx.subtle,
                        height: 1.5,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      Container(
        padding: const EdgeInsets.all(14),
        decoration: Nx.cardBox(),
        child: Column(
          children: [
            _kv('Submitted', _when(_v?['created_at'])),
            _kv('Reviewed', _when(_v?['reviewed_at'])),
          ],
        ),
      ),
      const SizedBox(height: 14),
      SizedBox(
        height: 52,
        child: ElevatedButton(
          onPressed: () => Navigator.of(context).pushReplacement(
            MaterialPageRoute(
              builder: (_) => VerifyLicenceScreen(draft: VerificationDraft()),
            ),
          ),
          style: nxPrimaryButton(),
          child: const Text('Fix and resubmit'),
        ),
      ),
      const SizedBox(height: 10),
      _homeButton(),
      const SizedBox(height: 24),
    ];
  }

  List<Widget> _none() => [
    _hero(
      icon: NxIcons.lock,
      color: Nx.purple,
      bg: Nx.purpleSoft,
      pill: 'Not verified',
      title: 'Become a verified driver',
      body: 'Upload your licence and vehicle details to start offering rides.',
    ),
    const SizedBox(height: 14),
    SizedBox(
      height: 52,
      child: ElevatedButton(
        onPressed: () => Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const VerifyIntroScreen()),
        ),
        style: nxPrimaryButton(),
        child: const Text('Start verification'),
      ),
    ),
    const SizedBox(height: 24),
  ];
}
