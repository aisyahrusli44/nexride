import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/maps_config.dart';
import '../services/admin_session.dart';
import '../theme/admin_theme.dart';
import 'common.dart';
import 'maps/admin_map_box.dart';

/// Period tabs of the Busy Places card.
enum BusyPeriod {
  today('today', 'Today'),
  week('week', 'This Week'),
  month('month', 'This Month');

  const BusyPeriod(this.db, this.label);
  final String db;
  final String label;
}

/// One row of admin_busy_places().
class BusyPlace {
  BusyPlace.fromRow(Map row)
    : id = row['place_id']?.toString() ?? '',
      name = row['place_name']?.toString() ?? 'Place',
      area = row['area']?.toString() ?? 'Town',
      point = (row['lat'] is num && row['lng'] is num)
          ? LatLng((row['lat'] as num).toDouble(), (row['lng'] as num).toDouble())
          : null,
      requests = (row['requests'] as num?)?.toInt() ?? 0,
      peak = row['peak_label']?.toString() ?? '',
      total = (row['period_total'] as num?)?.toInt() ?? 0;

  final String id;
  final String name;
  final String area;
  final LatLng? point;
  final int requests;
  final String peak;
  final int total;
}

/// "2,486"
String thousands(int n) => n.toString().replaceAllMapped(
  RegExp(r'\B(?=(\d{3})+(?!\d))'),
  (_) => ',',
);

/// "Today", "7–13 Dec", "1–31 Dec" (Malaysia time).
String busyRangeText(BusyPeriod p, {DateTime? now}) {
  final kl = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 8));
  final day = DateTime.utc(kl.year, kl.month, kl.day);
  String m(DateTime d) => wMonths[d.month - 1].substring(0, 3);
  String range(DateTime a, DateTime b) => a.month == b.month
      ? '${a.day}–${b.day} ${m(b)}'
      : '${a.day} ${m(a)}–${b.day} ${m(b)}';
  switch (p) {
    case BusyPeriod.today:
      return 'Today';
    case BusyPeriod.week:
      final mon = day.subtract(Duration(days: day.weekday - 1));
      return range(mon, mon.add(const Duration(days: 6)));
    case BusyPeriod.month:
      final first = DateTime.utc(day.year, day.month, 1);
      final last = DateTime.utc(day.year, day.month + 1, 0);
      return range(first, last);
  }
}

/// Demand bar colour by share of the busiest place.
Color busyBarColor(double share) {
  if (share >= 0.8) return const Color(0xFFEF4444);
  if (share >= 0.6) return const Color(0xFFF97316);
  if (share >= 0.4) return const Color(0xFFF59E0B);
  return const Color(0xFF22C55E);
}

/// Dashboard card: pickup places with the most ride requests (ride requests
/// + booking requests) for Today / This Week / This Month, on a map and as a
/// top-5 table. Data: admin_busy_places() (admins only).
class BusyPlacesCard extends StatefulWidget {
  const BusyPlacesCard({super.key});

  @override
  State<BusyPlacesCard> createState() => _BusyPlacesCardState();
}

class _BusyPlacesCardState extends State<BusyPlacesCard> {
  BusyPeriod _period = BusyPeriod.today;
  bool _loading = true;
  String? _error;
  List<BusyPlace> _places = [];
  final Map<String, BitmapDescriptor> _icons = {};
  GoogleMapController? _map;

  int get _total => _places.isEmpty ? 0 : _places.first.total;

  static String _key(BusyPeriod p) => 'busyPlaces:${p.db}';

  @override
  void initState() {
    super.initState();
    _showCached();
    _load();
  }

  void _showCached() {
    final c = AdminSession.instance.cache[_key(_period)];
    if (c is List<BusyPlace>) {
      _places = c;
      _loading = false;
      _error = null;
    } else {
      _places = [];
      _loading = true;
    }
  }

  Future<void> _load() async {
    final period = _period;
    final List<BusyPlace> list;
    try {
      final rows = await Supabase.instance.client.rpc(
        'admin_busy_places',
        params: {'p_period': period.db},
      );
      // No requests in the period = empty list (shows the empty message).
      list = (rows is List ? rows : const [])
          .whereType<Map>()
          .map(BusyPlace.fromRow)
          .toList();
    } on PostgrestException catch (e) {
      debugPrint(
        'admin_busy_places(${period.db}) failed: '
        'message=${e.message} | code=${e.code} | '
        'details=${e.details} | hint=${e.hint}',
      );
      _fail(period);
      return;
    } catch (e, st) {
      debugPrint('admin_busy_places(${period.db}) failed: $e\n$st');
      _fail(period);
      return;
    }

    AdminSession.instance.cache[_key(period)] = list;
    if (!mounted || period != _period) return;
    setState(() {
      _places = list;
      _error = null;
      _loading = false;
    });
    // Map markers: a problem here never turns the card into an error.
    try {
      await _makeIcons();
      _fit();
    } catch (e) {
      debugPrint('Busy Places map: $e');
    }
  }

  void _fail(BusyPeriod period) {
    if (!mounted || period != _period) return;
    setState(() {
      _error = "Couldn't load Busy Places. Try again.";
      _loading = false;
    });
  }

  void _pick(BusyPeriod p) {
    if (p == _period) return;
    setState(() {
      _period = p;
      _showCached();
    });
    _load();
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (_loading && _places.isEmpty) {
      body = _skeleton();
    } else if (_error != null && _places.isEmpty) {
      body = Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            const Icon(Icons.error_outline_rounded, color: W.danger, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _error!,
                style: const TextStyle(fontSize: 13, color: W.danger, fontWeight: FontWeight.w600),
              ),
            ),
            WButton(
              'Retry',
              icon: Icons.refresh_rounded,
              kind: WButtonKind.secondary,
              onPressed: () {
                setState(() => _loading = true);
                _load();
              },
            ),
          ],
        ),
      );
    } else {
      body = LayoutBuilder(
        builder: (context, c) {
          final table = _places.isEmpty
              ? const WEmpty(
                  'No ride requests yet for this period.',
                  icon: Icons.location_searching_rounded,
                )
              : _table();
          if (c.maxWidth < 760) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
                  child: _mapView(),
                ),
                table,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 100,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 0, 14),
                  child: _mapView(),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(flex: 125, child: table),
            ],
          );
        },
      );
    }

    return WCard(
      title: 'Busy Places',
      subtitle:
          'Pickup places with the most ride requests · ${busyRangeText(_period)}',
      trailing: Wrap(
        spacing: 10,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (!_loading || _places.isNotEmpty)
            WBadge(
              '${thousands(_total)} Request${_total == 1 ? '' : 's'} ${_period.label}',
              Tone.plum,
              dot: false,
            ),
          _tabs(),
        ],
      ),
      padding: EdgeInsets.zero,
      child: body,
    );
  }

  /// Segmented tabs: active = white with dark plum text.
  Widget _tabs() => Container(
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      color: W.neutralBg,
      borderRadius: BorderRadius.circular(9),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final p in BusyPeriod.values)
          Semantics(
            button: true,
            selected: p == _period,
            child: Material(
              color: p == _period ? Colors.white : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
              elevation: p == _period ? 1 : 0,
              child: InkWell(
                borderRadius: BorderRadius.circular(7),
                onTap: () => _pick(p),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  child: Text(
                    p.label,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: p == _period ? FontWeight.w700 : FontWeight.w500,
                      color: p == _period ? const Color(0xFF3B1852) : W.muted,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _skeleton() => Padding(
    padding: const EdgeInsets.all(18),
    child: Column(
      children: [
        for (var i = 0; i < 5; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Row(
              children: [
                _bone(18, 12),
                const SizedBox(width: 12),
                Expanded(flex: 3, child: _bone(double.infinity, 12)),
                const SizedBox(width: 16),
                Expanded(flex: 2, child: _bone(double.infinity, 6)),
                const SizedBox(width: 16),
                _bone(28, 12),
              ],
            ),
          ),
      ],
    ),
  );

  Widget _bone(double w, double h) => Container(
    width: w,
    height: h,
    decoration: BoxDecoration(
      color: W.neutralBg,
      borderRadius: BorderRadius.circular(4),
    ),
  );

  // -------------------------------------------------------------------- map

  /// Marker = purple dot (bigger = more requests) with the name under it.
  Future<void> _makeIcons() async {
    final max = _places.isEmpty ? 1 : _places.first.requests;
    for (final p in _places) {
      final d = 16 + 22 * math.sqrt(max == 0 ? 0 : p.requests / max);
      final key = '${p.name}|${d.round()}';
      if (_icons.containsKey(key)) continue;
      try {
        _icons[key] = await _dotWithLabel(p.name, d);
      } catch (_) {}
    }
    if (mounted) setState(() {});
  }

  String _iconKey(BusyPlace p) {
    final max = _places.isEmpty ? 1 : _places.first.requests;
    final d = 16 + 22 * math.sqrt(max == 0 ? 0 : p.requests / max);
    return '${p.name}|${d.round()}';
  }

  static Future<BitmapDescriptor> _dotWithLabel(String name, double d) async {
    const scale = 2.0;
    final label = name.length > 22 ? '${name.substring(0, 21)}…' : name;
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(
          fontSize: 11 * scale,
          fontWeight: FontWeight.w700,
          color: Color(0xFF3B1852),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final w = math.max(d * scale, tp.width + 10 * scale);
    final h = d * scale + 4 * scale + tp.height + 4 * scale;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    final cx = w / 2, r = d * scale / 2;
    c.drawCircle(Offset(cx, r), r, Paint()..color = MapsConfig.purple.withValues(alpha: 0.85));
    c.drawCircle(
      Offset(cx, r),
      r - scale,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2 * scale,
    );
    final box = RRect.fromRectAndRadius(
      Rect.fromLTWH(cx - tp.width / 2 - 4 * scale, d * scale + 2 * scale, tp.width + 8 * scale, tp.height + 2 * scale),
      const Radius.circular(4 * scale),
    );
    c.drawRRect(box, Paint()..color = Colors.white.withValues(alpha: 0.92));
    tp.paint(c, Offset(cx - tp.width / 2, d * scale + 3 * scale));
    final img = await rec.endRecording().toImage(w.ceil(), h.ceil());
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    return BitmapDescriptor.bytes(
      bytes!.buffer.asUint8List(),
      imagePixelRatio: scale,
    );
  }

  void _fit() {
    final pts = [for (final p in _places) ?p.point];
    if (_map == null || pts.isEmpty) return;
    if (pts.length == 1) {
      _map!.moveCamera(CameraUpdate.newLatLngZoom(pts.first, 15));
    } else {
      final f = MapsConfig.fit(pts);
      if (f != null) _map!.moveCamera(f);
    }
  }

  Widget _mapView() {
    final pts = _places.where((p) => p.point != null).toList();
    return AdminMapBox(
      height: 260,
      map: (_) => GoogleMap(
        initialCameraPosition: const CameraPosition(
          target: MapsConfig.tanjongMalim,
          zoom: MapsConfig.zoom,
        ),
        style: MapsConfig.lightStyle,
        mapToolbarEnabled: false,
        streetViewControlEnabled: false,
        rotateGesturesEnabled: false,
        tiltGesturesEnabled: false,
        onMapCreated: (c) {
          _map = c;
          _fit();
        },
        markers: {
          for (final p in pts)
            Marker(
              markerId: MarkerId('busy_${p.id}'),
              position: p.point!,
              anchor: const Offset(0.5, 0.25),
              icon: _icons[_iconKey(p)] ??
                  BitmapDescriptor.defaultMarkerWithHue(MapsConfig.purpleHue),
              infoWindow: InfoWindow(
                title: p.name,
                snippet: '${thousands(p.requests)} Request${p.requests == 1 ? '' : 's'} · ${p.peak}',
              ),
            ),
        },
      ),
    );
  }

  // ------------------------------------------------------------------ table
  Widget _table() {
    final top = _places.take(5).toList();
    final max = top.first.requests;
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 14, 18, 14),
      child: WTable(
        minWidth: 360,
        columns: const [
          WColumn('#', flex: 3),
          WColumn('Place', flex: 24),
          WColumn('Demand', flex: 14),
          WColumn('Req.', flex: 6, alignEnd: true),
        ],
        rows: [
          for (var i = 0; i < top.length; i++)
            WTableRow(
              cells: [
                Text(
                  '#${i + 1}',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: i == 0 ? W.plum : W.muted,
                  ),
                ),
                WTwoLine(top[i].name, '${top[i].area} · ${top[i].peak}'),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: Container(
                    height: 6,
                    color: W.neutralBg,
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: max == 0 ? 0 : top[i].requests / max,
                      child: Container(
                        decoration: BoxDecoration(
                          color: busyBarColor(max == 0 ? 0 : top[i].requests / max),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ),
                ),
                Text(
                  thousands(top[i].requests),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: W.ink,
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
