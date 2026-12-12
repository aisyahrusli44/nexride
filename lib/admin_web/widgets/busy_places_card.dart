import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../core/config/maps_config.dart';
import '../../features/intelligent_features/demand_alerts/demand_alert_service.dart';
import '../services/admin_session.dart';
import '../theme/admin_theme.dart';
import 'common.dart';
import 'maps/admin_map_box.dart';

/// One pickup place with today's ride requests.
class _Hotspot {
  _Hotspot(this.name, this.campus);

  final String name;
  final String campus;
  LatLng? point;
  int requests = 0;
  final Map<int, int> bySlot = {}; // slot start hour -> requests

  String get area => switch (campus) {
    'KSAS' => 'KSAS',
    'KSAJS' => 'KSAJS',
    _ => 'Town',
  };

  int get busiestSlot =>
      bySlot.entries.reduce((a, b) => b.value > a.value ? b : a).key;
}

/// Dashboard card: today's ride requests per pickup place, on a map and as
/// a top-5 table. Uses the same data as the student Smart demand alert.
class BusyPlacesCard extends StatefulWidget {
  const BusyPlacesCard({super.key});

  @override
  State<BusyPlacesCard> createState() => _BusyPlacesCardState();
}

class _BusyPlacesCardState extends State<BusyPlacesCard> {
  bool _loading = true;
  String? _error;
  List<_Hotspot> _spots = [];
  _Hotspot? _picked; // circle the admin clicked

  int get _total => _spots.fold(0, (a, s) => a + s.requests);

  @override
  void initState() {
    super.initState();
    final c = AdminSession.instance.cache['busyPlaces'];
    if (c is List<_Hotspot>) {
      _spots = c;
      _loading = false;
    }
    _load();
  }

  Future<void> _load() async {
    try {
      final slots = await DemandAlertService().today();
      final places = await AdminSession.instance.service.locations();
      final coords = {
        for (final p in places)
          p['id'].toString(): (p['latitude'] as num?, p['longitude'] as num?),
      };
      final byPlace = <String, _Hotspot>{};
      for (final s in slots) {
        if (s.waiting <= 0) continue;
        final h = byPlace.putIfAbsent(
          s.locationId.isEmpty ? s.place : s.locationId,
          () => _Hotspot(s.place, s.campus),
        );
        h.requests += s.waiting;
        h.bySlot[s.slot] = (h.bySlot[s.slot] ?? 0) + s.waiting;
        final c = coords[s.locationId];
        if (c != null && c.$1 != null && c.$2 != null) {
          h.point = LatLng(c.$1!.toDouble(), c.$2!.toDouble());
        }
      }
      _spots = byPlace.values.toList()
        ..sort((a, b) => b.requests.compareTo(a.requests));
      _error = null;
      AdminSession.instance.cache['busyPlaces'] = _spots;
    } catch (e) {
      _error = 'Could not load busy places. ${wErrorText(e)}';
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (_loading) {
      body = const WLoading(height: 230);
    } else if (_error != null) {
      body = Padding(
        padding: const EdgeInsets.all(18),
        child: WResultBox(_error!, success: false),
      );
    } else {
      body = LayoutBuilder(
        builder: (context, c) {
          final map = Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 0, 14),
            child: _map(),
          );
          final table = _spots.isEmpty
              ? const WEmpty(
                  'No ride requests yet today',
                  icon: Icons.location_searching_rounded,
                )
              : _table();
          if (c.maxWidth < 760) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
                  child: _map(),
                ),
                table,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 100, child: map),
              const SizedBox(width: 14),
              Expanded(flex: 125, child: table),
            ],
          );
        },
      );
    }
    return WCard(
      title: 'Busy places today',
      subtitle:
          'Pickup places with the most ride requests · bigger circle = busier',
      trailing: _loading || _error != null
          ? null
          : WBadge(
              '$_total request${_total == 1 ? '' : 's'} today',
              Tone.plum,
              dot: false,
            ),
      padding: EdgeInsets.zero,
      child: body,
    );
  }

  // -------------------------------------------------------------------- map
  Widget _map() {
    final pts = _spots.where((s) => s.point != null).toList();
    final max = pts.isEmpty ? 1 : pts.first.requests;
    // Circle radius in metres: bigger = busier.
    double radius(_Hotspot s) => 70 + 230 * math.sqrt(s.requests / max);
    final label = _picked == null
        ? 'Tanjong Malim · KSAS · KSAJS · click a circle'
        : '${_picked!.name} · ${_picked!.requests} '
              'request${_picked!.requests == 1 ? '' : 's'}';

    return AdminMapBox(
      height: 240,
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
          final fit = MapsConfig.fit([for (final s in pts) s.point!]);
          if (pts.length >= 2 && fit != null) c.moveCamera(fit);
        },
        circles: {
          for (final (i, s) in pts.indexed)
            Circle(
              circleId: CircleId('spot$i'),
              center: s.point!,
              radius: radius(s),
              fillColor: MapsConfig.purple.withValues(alpha: 0.55),
              strokeColor: Colors.white,
              strokeWidth: 2,
              consumeTapEvents: true,
              onTap: () => setState(() => _picked = s),
            ),
        },
      ),
      overlay: Positioned(
        left: 8,
        bottom: 8,
        child: IgnorePointer(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: W.border),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: _picked == null ? FontWeight.w400 : FontWeight.w600,
                color: _picked == null ? W.text2 : W.ink,
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------------ table
  Widget _table() {
    final top = _spots.take(5).toList();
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
                  '${i + 1}',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: i == 0 ? W.plum : W.muted,
                  ),
                ),
                WTwoLine(
                  top[i].name,
                  '${top[i].area} · peak ${slotLabel(top[i].busiestSlot)}',
                ),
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
                          color: _level(max == 0 ? 0 : top[i].requests / max),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ),
                ),
                Text(
                  '${top[i].requests}',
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

/// Bar colour by how busy a place is (share of the busiest place):
/// red very busy, orange busy, amber moderate, green quiet.
Color _level(double share) {
  if (share >= 0.8) return const Color(0xFFEF4444);
  if (share >= 0.55) return const Color(0xFFF97316);
  if (share >= 0.35) return const Color(0xFFF59E0B);
  return const Color(0xFF22C55E);
}
