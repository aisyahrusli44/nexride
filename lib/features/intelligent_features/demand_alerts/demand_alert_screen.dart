import 'dart:async';

import 'package:flutter/material.dart';

import '../../help/faq_rules.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../rides/screens/pickup_requests_screen.dart';
import '../../rides/screens/find_ride_screen.dart';
import '../../rides/screens/post_ride_request_screen.dart';
import 'demand_alert_service.dart';

/// Smart Demand Alert: open ride requests today, per route and 2-hour slot.
class DemandAlertScreen extends StatefulWidget {
  const DemandAlertScreen({super.key});

  @override
  State<DemandAlertScreen> createState() => _DemandAlertScreenState();
}

class _DemandAlertScreenState extends State<DemandAlertScreen> {
  static const _hiFg = Nx.red;
  // Moderate = yellow: chip text on soft yellow, bars in bright yellow.
  static const _modFg = Color(0xFFA16207);
  static const _modBg = Color(0xFFFEF6E0);
  static const _modBar = Color(0xFFEAB308);
  static const _lowFg = Nx.green;

  final _service = DemandAlertService();
  bool _loading = true;
  String? _error;
  List<DemandSlot> _all = [];
  DateTime? _updated;
  int _tab = 0; // 0 drivers · 1 riders
  bool _tabChosen = false;
  bool _howOpen = false; // "How demand works" dropdown
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _init();
    _timer = Timer.periodic(const Duration(seconds: 60), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _init() async {
    try {
      final driver = await _service.isVerifiedDriver();
      if (mounted && !_tabChosen) setState(() => _tab = driver ? 0 : 1);
    } catch (_) {}
    await _load();
  }

  Future<void> _load() async {
    try {
      final all = await _service.today();
      if (!mounted) return;
      setState(() {
        _all = all;
        _updated = DateTime.now();
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load demand. Pull down to try again.';
        _loading = false;
      });
    }
  }

  // ------------------------------------------------------------ helpers

  List<DemandSlot> get _upcomingWaiting {
    final list = _all.where((d) => d.upcoming && d.requests > 0).toList()
      ..sort((a, b) {
        final c = b.requests.compareTo(a.requests);
        return c != 0 ? c : a.slot.compareTo(b.slot);
      });
    return list;
  }

  (String, Color, Color) _levelLook(int level) => switch (level) {
    3 => ('High', _hiFg, Nx.redSoft),
    2 => ('Moderate', _modFg, _modBg),
    _ => ('Low', _lowFg, Nx.greenSoft),
  };

  String _hhmm(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  /// "Pick Up These Passengers": the open requests on this route + window.
  Future<void> _offer(DemandSlot d) async {
    final c = d.campus.trim().toUpperCase();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => d.destinationId.isEmpty
            ? const PickUpRequestsScreen()
            : PickUpRequestsScreen(
                area: c == 'KSAS' || c == 'KSAJS' ? c : 'OTHER',
                destinationId: d.destinationId,
                date: DateTime.now(),
                slot: d.slot,
              ),
      ),
    );
    await _load();
  }

  void _find() => Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => const FindRideScreen()));

  void _request() => Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => const PostRideRequestScreen()));

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    return Scaffold(
      backgroundColor: Nx.page,
      body: RefreshIndicator(
        color: Nx.purple,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          children: [
            Container(
              color: Nx.purple,
              padding: EdgeInsets.fromLTRB(20, top + 14, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Material(
                        color: Colors.white.withValues(alpha: 0.14),
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => Navigator.of(context).maybePop(),
                          child: const SizedBox(
                            width: 44,
                            height: 44,
                            child: Icon(
                              Icons.arrow_back_rounded,
                              color: Colors.white,
                              size: 20,
                              semanticLabel: 'Back',
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'Smart Demand Alert',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    _updated == null
                        ? 'Live demand today'
                        : 'Live demand today · Updated ${_hhmm(_updated!)}',
                    style: const TextStyle(
                      fontSize: 13,
                      color: Nx.onPurpleMuted,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        for (final (i, label) in const [
                          (0, 'For drivers'),
                          (1, 'For passengers'),
                        ]) ...[
                          if (i == 1) const SizedBox(width: 4),
                          Expanded(
                            child: Semantics(
                              selected: _tab == i,
                              button: true,
                              child: GestureDetector(
                                onTap: () => setState(() {
                                  _tab = i;
                                  _tabChosen = true;
                                }),
                                child: Container(
                                  height: 40,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: _tab == i
                                        ? Colors.white
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(11),
                                  ),
                                  child: Text(
                                    label,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: _tab == i
                                          ? Nx.ink
                                          : Nx.onPurpleMuted,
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
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
              child: _loading
                  ? const Padding(
                      padding: EdgeInsets.only(top: 60),
                      child: Center(
                        child: CircularProgressIndicator(color: Nx.purple),
                      ),
                    )
                  : _error != null
                  ? _plainCard(
                      Icons.wifi_off_rounded,
                      Nx.purple,
                      Nx.purpleSoft,
                      'Something went wrong',
                      _error!,
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_tab == 0) ..._driverView() else ..._riderView(),
                        const SizedBox(height: 16),
                        _sectionTitle('Demand across today'),
                        const SizedBox(height: 10),
                        _chart(),
                        const SizedBox(height: 16),
                        _howToggle(),
                        if (_howOpen) ...[
                          const SizedBox(height: 10),
                          _howCard(),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------ drivers

  List<Widget> _driverView() {
    final list = _upcomingWaiting;
    if (list.isEmpty) {
      return [
        _plainCard(
          Icons.check_circle_outline_rounded,
          Nx.green,
          Nx.greenSoft,
          'No ride requests right now',
          'When passengers post ride requests for today, the busiest routes will show here.',
        ),
      ];
    }
    final top = list.first;
    final rest = list.skip(1).toList();
    return [
      _driverHero(top),
      if (rest.isNotEmpty) ...[
        const SizedBox(height: 16),
        _sectionTitle('Other routes today'),
        const SizedBox(height: 10),
        for (final d in rest) ...[_placeCard(d), const SizedBox(height: 12)],
      ],
    ];
  }

  Widget _driverHero(DemandSlot d) {
    final high = d.level == 3;
    final bg = high ? Nx.orangeSoft : Nx.blueSoft;
    final border = high ? const Color(0xFFFDBA74) : const Color(0xFFBFD0F5);
    final fg = high ? Nx.orange : Nx.blue;
    final dark = high ? const Color(0xFF7C2D12) : const Color(0xFF1E3A8A);
    final mid = high ? const Color(0xFF9A3412) : const Color(0xFF1E40AF);
    final tag = switch (d.level) {
      3 => 'HIGH DEMAND TODAY',
      2 => 'MODERATE DEMAND TODAY',
      _ => 'LOW DEMAND TODAY',
    };

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: border, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              NxIconTile(
                high ? NxIcons.pinOrange : NxIcons.pin,
                background: Colors.white,
                size: 44,
                iconSize: 32,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tag,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.7,
                        color: fg,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      d.route,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: dark,
                      ),
                    ),
                    Text(
                      '${d.areaLabel} · ${slotLabel(d.slot)} today',
                      style: TextStyle(fontSize: 12.5, color: mid),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text.rich(
            TextSpan(
              style: TextStyle(fontSize: 13.5, color: mid, height: 1.45),
              children: [
                TextSpan(
                  text:
                      '${d.requests} ride request${d.requests == 1 ? '' : 's'}',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                const TextSpan(
                  text: ' for this route today. Pick them up in one offer.',
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 48,
            child: ElevatedButton.icon(
              onPressed: () => _offer(d),
              style: nxPrimaryButton().copyWith(
                shape: WidgetStatePropertyAll(
                  RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Pick Up These Passengers'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _placeCard(DemandSlot d) {
    final (label, fg, bg) = _levelLook(d.level);
    final pinBg = switch (d.level) {
      1 => Nx.greenSoft,
      2 => _modBg,
      _ => Nx.orangeSoft,
    };
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: Nx.cardBox(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              NxIconTile(
                d.level == 3
                    ? NxIcons.pinRed
                    : (d.level == 2 ? NxIcons.pinOrange : NxIcons.pinGreen),
                background: pinBg,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      d.route,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: Nx.ink,
                      ),
                    ),
                    Text(
                      '${d.areaLabel} · ${slotLabel(d.slot)} today',
                      style: const TextStyle(fontSize: 12.5, color: Nx.muted),
                    ),
                  ],
                ),
              ),
              NxPill(label, color: fg, background: bg),
            ],
          ),
          const SizedBox(height: 10),
          _count(d),
          if (d.level >= 2) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 40,
              child: ElevatedButton(
                onPressed: () => _offer(d),
                style: nxPrimaryButton().copyWith(
                  minimumSize: const WidgetStatePropertyAll(
                    Size.fromHeight(40),
                  ),
                  shape: WidgetStatePropertyAll(
                    RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  textStyle: const WidgetStatePropertyAll(
                    TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
                child: const Text('Pick Up These Passengers'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Request count line (no seats, no ratio).
  Widget _count(DemandSlot d) => Text(
    '${d.requests} open ride request${d.requests == 1 ? '' : 's'}',
    style: const TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w700,
      color: Nx.subtle,
    ),
  );

  // ------------------------------------------------------------ riders

  List<Widget> _riderView() {
    final filling = _all.where((d) => d.upcoming && d.level == 3).toList()
      ..sort((a, b) => b.requests.compareTo(a.requests));
    final open = _all
        .where((d) => d.upcoming)
        .fold(0, (a, d) => a + d.requests);

    return [
      if (filling.isNotEmpty)
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Nx.redSoft,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFFBD5D5), width: 1.5),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'BUSY ROUTE TODAY',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.7,
                  color: Nx.red,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '${filling.first.route} · ${slotLabel(filling.first.slot)}',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF7F1D1D),
                ),
              ),
              const SizedBox(height: 6),
              Text.rich(
                TextSpan(
                  style: const TextStyle(
                    fontSize: 13.5,
                    color: Color(0xFF991B1B),
                    height: 1.45,
                  ),
                  children: [
                    TextSpan(
                      text: '${filling.first.requests} students',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const TextSpan(
                      text:
                          " asked for this route. Book now so you're not left behind.",
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 48,
                child: ElevatedButton(
                  onPressed: _find,
                  style: nxPrimaryButton().copyWith(
                    shape: WidgetStatePropertyAll(
                      RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                  child: const Text('See available rides'),
                ),
              ),
            ],
          ),
        )
      else
        Container(
          padding: const EdgeInsets.all(16),
          decoration: Nx.cardBox(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const NxIconTile(
                    NxIcons.seat,
                    background: Nx.greenSoft,
                    size: 44,
                    iconSize: 32,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          open > 0
                              ? 'Students are asking for rides today'
                              : 'No ride requests yet today',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: Nx.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          open > 0
                              ? '$open open ride request${open == 1 ? '' : 's'} still to leave today.'
                              : 'Post a ride request so drivers know where you are.',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Nx.subtle,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 46,
                child: ElevatedButton(
                  onPressed: _find,
                  style: nxPrimaryButton().copyWith(
                    shape: WidgetStatePropertyAll(
                      RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                  child: const Text('See available rides'),
                ),
              ),
            ],
          ),
        ),
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.all(16),
        decoration: Nx.cardBox(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Row(
              children: [
                NxIconTile(
                  NxIcons.request,
                  background: Nx.blueSoft,
                  size: 44,
                  iconSize: 30,
                ),
                SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'No ride from your place yet?',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: Nx.ink,
                        ),
                      ),
                      SizedBox(height: 3),
                      Text(
                        'Tell drivers where you need to go. Your request shows up here as demand.',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: Nx.subtle,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 46,
              child: OutlinedButton.icon(
                onPressed: _request,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Post a ride request'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Nx.purple,
                  side: const BorderSide(color: Nx.purple, width: 1.5),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ];
  }

  // ------------------------------------------------------------ chart + info

  Widget _chart() {
    final slots = DemandAlertService.combine(_all);
    final most = slots.fold(0, (a, s) => s.requests > a ? s.requests : a);
    final busy = slots
        .where((s) => s.level == 3)
        .map((s) => slotLabel(s.slot))
        .toList();
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: Nx.cardBox(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            label:
                'Demand across today. ${busy.isEmpty ? 'No high demand slots.' : 'High demand at ${busy.join(', ')}.'}',
            excludeSemantics: true,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < slots.length; i++) ...[
                  if (i > 0) const SizedBox(width: 6),
                  Expanded(child: _chartBar(slots[i], most)),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _legend(_hiFg, 'High'),
              const SizedBox(width: 12),
              _legend(_modBar, 'Moderate'),
              const SizedBox(width: 12),
              _legend(_lowFg, 'Low'),
            ],
          ),
          const SizedBox(height: 4),
          const RulesInfo(
            'Low 1–2 · Moderate 3–5 · High 6+ Requests Today',
            topic: RuleTopic.demand,
            color: Nx.subtle,
            fontSize: 12,
          ),
          const SizedBox(height: 4),
          Text(
            busy.isEmpty
                ? 'Open ride requests per time slot, all routes combined. No busy slot so far.'
                : 'Open ride requests per time slot, all routes combined. Busiest at ${busy.join(' and ')}.',
            style: const TextStyle(fontSize: 12, color: Nx.subtle),
          ),
        ],
      ),
    );
  }

  /// Bar height = request count in this slot (tallest slot = full height).
  Widget _chartBar(DemandSlot s, int most) {
    final (color, opacity) = switch (s.level) {
      3 => (_hiFg, 1.0),
      2 => (_modBar, 1.0),
      1 => (_lowFg, 0.6),
      _ => (Nx.border, 1.0),
    };
    final h = most == 0 || s.requests == 0
        ? 0.08
        : (s.requests / most).clamp(0.12, 1.0);
    return Column(
      children: [
        SizedBox(
          height: 14,
          child: s.isNow
              ? const Text(
                  'NOW',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: Nx.purple,
                  ),
                )
              : (s.requests > 0
                    ? Text(
                        '${s.requests}',
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Nx.subtle,
                        ),
                      )
                    : null),
        ),
        const SizedBox(height: 4),
        SizedBox(
          height: 80,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: FractionallySizedBox(
              heightFactor: h,
              widthFactor: 1,
              child: Container(
                decoration: BoxDecoration(
                  color: color.withValues(alpha: opacity),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(6),
                    bottom: Radius.circular(2),
                  ),
                  border: s.isNow
                      ? Border.all(color: Nx.purple, width: 2)
                      : null,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 5),
        Text(
          slotChartLabel(s.slot),
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: Nx.muted,
          ),
        ),
      ],
    );
  }

  Widget _legend(Color c, String label) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: c,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
      const SizedBox(width: 5),
      Text(label, style: const TextStyle(fontSize: 11.5, color: Nx.subtle)),
    ],
  );

  /// Closed by default, like the eco badge explanation.
  Widget _howToggle() => Material(
    color: Colors.white,
    borderRadius: BorderRadius.circular(16),
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => setState(() => _howOpen = !_howOpen),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          boxShadow: Nx.shadow,
        ),
        child: Row(
          children: [
            const NxIconTile(
              NxIcons.question,
              background: Nx.orangeSoft,
              size: 36,
              iconSize: 26,
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                'How demand works',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: Nx.ink,
                ),
              ),
            ),
            AnimatedRotation(
              turns: _howOpen ? 0.25 : 0,
              duration: const Duration(milliseconds: 200),
              child: const Icon(
                Icons.chevron_right_rounded,
                color: Nx.muted,
                semanticLabel: 'Show or hide',
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _howCard() => Container(
    padding: const EdgeInsets.all(14),
    decoration: Nx.cardBox(),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: Nx.orangeSoft,
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Text(
            'Demand = open ride requests today',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: Color(0xFF7C2D12),
            ),
          ),
        ),
        const SizedBox(height: 10),
        const Text.rich(
          TextSpan(
            style: TextStyle(fontSize: 12.5, color: Nx.subtle, height: 1.5),
            children: [
              TextSpan(
                text:
                    'Counted for each route (pickup → destination) and 2-hour slot, ',
              ),
              TextSpan(
                text: 'today only',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              TextSpan(text: '. Resets at midnight.'),
            ],
          ),
        ),
        const SizedBox(height: 10),
        const Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            NxPill('High', color: _hiFg, background: Nx.redSoft),
            Text('6 or more', style: TextStyle(fontSize: 12, color: Nx.subtle)),
            NxPill('Moderate', color: _modFg, background: _modBg),
            Text('3–5', style: TextStyle(fontSize: 12, color: Nx.subtle)),
            NxPill('Low', color: _lowFg, background: Nx.greenSoft),
            Text('1–2', style: TextStyle(fontSize: 12, color: Nx.subtle)),
          ],
        ),
      ],
    ),
  );

  Widget _sectionTitle(String t) => Text(
    t,
    style: const TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.w700,
      color: Nx.ink,
    ),
  );

  Widget _plainCard(
    IconData icon,
    Color fg,
    Color bg,
    String title,
    String message,
  ) => Container(
    padding: const EdgeInsets.all(20),
    decoration: Nx.cardBox(),
    child: Column(
      children: [
        NxTint(
          icon: icon,
          color: fg,
          background: bg,
          size: 52,
          iconSize: 26,
          radius: 16,
        ),
        const SizedBox(height: 12),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: Nx.ink,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13.5, color: Nx.muted, height: 1.45),
        ),
      ],
    ),
  );
}
