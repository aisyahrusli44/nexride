import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/maps_config.dart';
import '../../core/utils/place_search.dart';
import '../../core/utils/text_format.dart';
import '../services/admin_session.dart';
import '../theme/admin_theme.dart';
import '../widgets/admin_layout.dart';
import '../widgets/common.dart';
import '../widgets/maps/admin_map_box.dart';

/// (value in campus_locations.campus, short label, full name)
const _areas = [
  ('KSAS', 'KSAS', 'Kampus Sultan Azlan Shah'),
  ('KSAJS', 'KSAJS', 'Kampus Sultan Abdul Jalil Shah'),
  ('OTHER', 'Town', 'Around Tanjong Malim'),
];

String _areaOf(Map<String, dynamic> l) {
  final c = l['campus']?.toString();
  return (c == 'KSAS' || c == 'KSAJS') ? c! : 'OTHER';
}

Widget _areaBadge(String area) => switch (area) {
  'KSAS' => const WBadge('KSAS', Tone.plum, dot: false),
  'KSAJS' => const WBadge('KSAJS', Tone.info, dot: false),
  _ => const WBadge('Town', Tone.neutral, dot: false),
};

const _pageSize = 10;

class PlacesPage extends StatefulWidget {
  const PlacesPage({super.key});

  @override
  State<PlacesPage> createState() => _PlacesPageState();
}

class _PlacesPageState extends State<PlacesPage> {
  final _session = AdminSession.instance;
  final _search = TextEditingController();
  final _formKey = GlobalKey<_PlaceFormState>();
  List<Map<String, dynamic>> _all = [];
  bool _loading = true;
  bool _refreshing = false;
  int _tab = 0; // 0 = all, then _areas
  int _page = 0;
  Map<String, dynamic>? _editing;

  String get _filter =>
      _tab == 0 || _tab > _areas.length ? 'ALL' : _areas[_tab - 1].$1;

  // ------------------------------------------------ Suggested from Google
  /// Tab index of "Suggested from Google" (after All + the areas).
  static final _suggestTab = _areas.length + 1;
  bool get _onSuggested => _tab == _suggestTab;

  /// Tab index of "Hidden Google Places" (Admin Hide; Unhide here).
  static final _hiddenTab = _areas.length + 2;
  bool get _onHidden => _tab == _hiddenTab;
  List<Map<String, dynamic>>? _hiddenGoogle;
  List<Map<String, dynamic>>? _suggested;
  String? _suggestError;

  /// The suggestion being added (marked 'added' when the form saves).
  String? _addingSuggestion;

  Future<void> _loadSuggested() async {
    try {
      final rows = await Supabase.instance.client
          .from('suggested_places')
          .select()
          .eq('status', 'pending')
          .eq('is_hidden', false)
          .order('times_seen', ascending: false)
          .limit(200);
      final hidden = await Supabase.instance.client
          .from('suggested_places')
          .select()
          .eq('is_hidden', true)
          .order('name')
          .limit(500);
      if (!mounted) return;
      setState(() {
        _suggested = List<Map<String, dynamic>>.from(rows);
        _hiddenGoogle = List<Map<String, dynamic>>.from(hidden);
        _suggestError = null;
      });
    } catch (e) {
      debugPrint('suggested_places: $e');
      if (mounted) {
        setState(() {
          _suggested = const [];
          _hiddenGoogle = const [];
          _suggestError =
              "Couldn't load Suggested Places. Run the Item 56 and Item 57 SQL, then try again.";
        });
      }
    }
  }

  Future<void> _setSuggested(Map<String, dynamic> s, String status) async {
    try {
      await Supabase.instance.client.rpc(
        'admin_set_suggested_place',
        params: {'p_id': s['id'].toString(), 'p_status': status},
      );
      if (!mounted) return;
      setState(() => _suggested?.removeWhere((x) => x['id'] == s['id']));
      if (status == 'ignored') wSuccess(context, '"${s['name']}" Ignored.');
    } catch (e) {
      if (mounted) {
        wError(context, 'Could not update the suggestion. ${wErrorText(e)}');
      }
    }
  }

  /// Hide / Unhide a place. Hidden places never show in the app again,
  /// even when Google returns them. [kind] = 'nexride' or 'google'.
  Future<void> _setHidden(
    String kind,
    String id,
    String name,
    bool hide,
  ) async {
    if (hide) {
      final ok = await wConfirm(
        context,
        title: 'Hide place?',
        message:
            '"$name" will never show in the app again (pickers, search and '
            'Places Around The Route), even if Google Maps returns it. You can Unhide it later.',
        confirm: 'Hide Place',
        danger: true,
      );
      if (!ok || !mounted) return;
    }
    try {
      await Supabase.instance.client.rpc(
        'admin_set_place_hidden',
        params: {'p_kind': kind, 'p_id': id, 'p_hidden': hide},
      );
      if (!mounted) return;
      wSuccess(
        context,
        hide
            ? '"$name" Hidden. It won\'t show in the app again.'
            : '"$name" Shown Again.',
      );
      if (kind == 'nexride') {
        await _load();
      } else {
        await _loadSuggested();
      }
    } catch (e) {
      if (mounted) {
        wError(context, 'Could not update the place. ${wErrorText(e)}');
      }
    }
  }

  /// "Add to Places": the Add Place form, filled with Google's name + pin.
  void _addSuggested(Map<String, dynamic> s) {
    setState(() {
      _editing = null;
      _addingSuggestion = s['id'].toString();
    });
    _formKey.currentState?.open(
      null,
      area: 'OTHER',
      prefill: {
        'location_name': s['name'],
        'latitude': s['lat'],
        'longitude': s['lng'],
      },
    );
  }

  static const _tabTitle = 'NexRide admin · Locations';

  void _setTabTitle(String title) {
    SystemChrome.setApplicationSwitcherDescription(
      ApplicationSwitcherDescription(label: title, primaryColor: 0xFF3B1852),
    );
  }

  @override
  void initState() {
    super.initState();
    _setTabTitle(_tabTitle);
    final c = _session.cache['places'];
    if (c is List<Map<String, dynamic>>) {
      _all = c;
      _loading = false;
      _refreshing = true;
    }
    _load();
    _loadSuggested();
  }

  @override
  void dispose() {
    _setTabTitle('NexRide Admin');
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      _all = await _session.service.locations();
      _session.cache['places'] = _all;
    } catch (e) {
      if (mounted) wError(context, 'Could not load places. ${wErrorText(e)}');
    }
    if (mounted) {
      setState(() {
        _loading = false;
        _refreshing = false;
      });
    }
  }

  void _edit(Map<String, dynamic>? place) {
    setState(() {
      _editing = place;
      _addingSuggestion = null;
    });
    _formKey.currentState?.open(
      place,
      area: place == null ? (_filter == 'ALL' ? 'KSAS' : _filter) : null,
    );
  }

  Future<void> _delete(Map<String, dynamic> l) async {
    final ok = await wConfirm(
      context,
      title: 'Delete place?',
      message:
          '"${l['location_name']}" will be removed from the list for every '
          'student. This cannot be undone.',
      confirm: 'Delete',
      danger: true,
    );
    if (!ok || !mounted) return;
    try {
      await _session.service.deleteLocation(
        l['id'].toString(),
        name: l['location_name']?.toString(),
      );
      if (!mounted) return;
      wSuccess(context, 'Place deleted.');
      if (_editing?['id'] == l['id']) _edit(null);
      await _load();
    } catch (e) {
      if (!mounted) return;
      final s = e.toString();
      wError(
        context,
        s.contains('foreign key') || s.contains('23503')
            ? 'This place is used by rides, so it cannot be deleted. Edit it instead.'
            : 'Could not delete. ${wErrorText(e)}',
      );
    }
  }

  /// Show the saved place straight away, then reload the list.
  Future<void> _saved(Map<String, dynamic> row) async {
    final suggestion = _addingSuggestion;
    if (suggestion != null) {
      _addingSuggestion = null;
      final s = _suggested
          ?.where((x) => x['id'].toString() == suggestion)
          .firstOrNull;
      if (s != null) await _setSuggested(s, 'added');
      if (!mounted) return;
    }
    wSuccess(
      context,
      'Changes Saved. The app shows the new Name, Code and Also Known As right away.',
    );
    setState(() {
      final i = _all.indexWhere(
        (l) => l['id'].toString() == row['id'].toString(),
      );
      _all = [..._all];
      if (i >= 0) {
        _all[i] = row;
      } else {
        _all.add(row);
      }
      _all.sort(
        (a, b) => a['location_name'].toString().toLowerCase().compareTo(
          b['location_name'].toString().toLowerCase(),
        ),
      );
      _session.cache['places'] = _all;
      _editing = null;
      _page = 0;
    });
    await _load();
  }

  int _count(String area) => area == 'ALL'
      ? _all.length
      : _all.where((l) => _areaOf(l) == area).length;

  @override
  Widget build(BuildContext context) {
    final q = _search.text.trim();
    final shown = _all.where((l) {
      if (_filter != 'ALL' && _areaOf(l) != _filter) return false;
      return placeMatches(l, q);
    }).toList();
    // Never stay on a page past the end (e.g. after an edit or a reload).
    final lastPage = shown.isEmpty ? 0 : (shown.length - 1) ~/ _pageSize;
    if (_page > lastPage) _page = lastPage;
    final pageRows = wPage(shown, _page, _pageSize);

    return AdminPage(
      route: AdminRoutes.places,
      refreshing: _refreshing,
      crumbs: const [Crumb('Settings'), Crumb('Locations')],
      children: [
        WPageHeader(
          title: 'Locations',
          description:
              'Places students can choose as pickup points and destinations.',
          actions: [
            WButton(
              'Add place',
              icon: Icons.add_rounded,
              onPressed: () => _edit(null),
            ),
          ],
        ),
        WSplit(
          minSide: 340,
          main: WCard(
            padding: EdgeInsets.zero,
            footer: _loading || _onSuggested || _onHidden
                ? null
                : WPager(
                    total: shown.length,
                    page: _page,
                    pageSize: _pageSize,
                    onPage: (p) => setState(() => _page = p),
                    text:
                        'Showing ${pageRows.length} of ${shown.length} place${shown.length == 1 ? '' : 's'}',
                  ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                WTabs(
                  labels: [
                    'All',
                    for (final a in _areas) a.$2,
                    'Suggested from Google',
                    'Hidden Google Places',
                  ],
                  counts: _loading
                      ? null
                      : [
                          _count('ALL'),
                          for (final a in _areas) _count(a.$1),
                          _suggested?.length,
                          _hiddenGoogle?.length,
                        ],
                  index: _tab,
                  onChanged: (i) => setState(() {
                    _tab = i;
                    _page = 0;
                  }),
                ),
                if (_onSuggested)
                  ..._suggestedTable()
                else if (_onHidden)
                  ..._hiddenTable()
                else ...[
                  WTableSearch(
                    hint: 'Search by Place Name, Short Code or Also Known As',
                    controller: _search,
                    onChanged: (_) => setState(() => _page = 0),
                  ),
                  if (_loading)
                    const WLoading()
                  else
                    WTable(
                      minWidth: 620,
                      emptyIcon: Icons.location_off_outlined,
                      empty: q.isNotEmpty
                          ? 'No place matches "${_search.text}".'
                          : 'No places here yet.',
                      columns: const [
                        WColumn('Place', flex: 10),
                        WColumn('Area', flex: 4),
                        WColumn('Code', flex: 3),
                        WColumn('Coordinates', flex: 6),
                        WColumn('In App', flex: 5),
                        WColumn('Actions', flex: 3, alignEnd: true),
                      ],
                      rows: [for (final l in pageRows) _row(l)],
                    ),
                ],
              ],
            ),
          ),
          side: _PlaceForm(
            key: _formKey,
            existing: _all,
            onSaved: _saved,
            onCancel: () => _edit(null),
          ),
        ),
      ],
    );
  }

  List<Widget> _suggestedTable() {
    final list = _suggested;
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
        child: Text(
          'Places Google Maps found along Drivers\' routes. Add the useful ones to NexRide Locations.',
          style: W.small,
        ),
      ),
      if (_suggestError != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
          child: WResultBox(_suggestError!, success: false),
        )
      else if (list == null)
        const WLoading()
      else
        WTable(
          minWidth: 620,
          emptyIcon: Icons.travel_explore_rounded,
          empty: 'No suggested places yet.',
          columns: const [
            WColumn('Name', flex: 6),
            WColumn('Address', flex: 8),
            WColumn('Times Seen', flex: 3),
            WColumn('Action', flex: 6, alignEnd: true),
          ],
          rows: [
            for (final s in list)
              WTableRow(
                selected: _addingSuggestion == s['id'].toString(),
                cells: [
                  WCell(s['name']?.toString() ?? '-', color: W.ink),
                  WCell(s['address']?.toString() ?? '-', color: W.muted),
                  WCell('${s['times_seen'] ?? 1}'),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      WButton(
                        'Add to Places',
                        height: 30,
                        onPressed: () => _addSuggested(s),
                      ),
                      const SizedBox(width: 6),
                      WButton(
                        'Hide',
                        kind: WButtonKind.secondary,
                        height: 30,
                        onPressed: () => _setHidden(
                          'google',
                          s['id'].toString(),
                          s['name']?.toString() ?? 'Place',
                          true,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
          ],
        ),
    ];
  }

  List<Widget> _hiddenTable() {
    final list = _hiddenGoogle;
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
        child: Text(
          'Google places you hid. They never show in the app, even when Google Maps returns them.',
          style: W.small,
        ),
      ),
      if (_suggestError != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
          child: WResultBox(_suggestError!, success: false),
        )
      else if (list == null)
        const WLoading()
      else
        WTable(
          minWidth: 620,
          emptyIcon: Icons.visibility_off_outlined,
          empty: 'No hidden Google places.',
          columns: const [
            WColumn('Name', flex: 6),
            WColumn('Address', flex: 9),
            WColumn('Action', flex: 3, alignEnd: true),
          ],
          rows: [
            for (final s in list)
              WTableRow(
                cells: [
                  WCell(s['name']?.toString() ?? '-', color: W.ink),
                  WCell(s['address']?.toString() ?? '-', color: W.muted),
                  WButton(
                    'Unhide',
                    kind: WButtonKind.secondary,
                    height: 30,
                    onPressed: () => _setHidden(
                      'google',
                      s['id'].toString(),
                      s['name']?.toString() ?? 'Place',
                      false,
                    ),
                  ),
                ],
              ),
          ],
        ),
    ];
  }

  WTableRow _row(Map<String, dynamic> l) {
    final myId = _session.user?.id;
    final lat = (l['latitude'] as num?)?.toDouble();
    final lng = (l['longitude'] as num?)?.toDouble();
    final code = l['location_code']?.toString() ?? '';
    final byStudent = l['created_by'] != null && l['created_by'] != myId;
    final aka = placeAliases(l['aliases']);
    final hidden = l['is_hidden'] == true;
    final shown =
        !hidden && l['is_active'] != false && lat != null && lng != null;
    return WTableRow(
      selected: _editing?['id'] == l['id'],
      onTap: () => _edit(l),
      cells: [
        WTwoLine(
          l['location_name'].toString(),
          [
            if (aka.isNotEmpty) 'Also: ${aka.join(', ')}',
            if (byStudent) 'Added by student',
          ].join(' · '),
        ),
        _areaBadge(_areaOf(l)),
        Text(
          code.isEmpty ? '-' : code,
          style: const TextStyle(
            fontFamily: 'monospace',
            fontSize: 12.5,
            color: W.text2,
          ),
        ),
        lat == null || lng == null
            ? const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.warning_amber_rounded, size: 14, color: W.warn),
                  SizedBox(width: 5),
                  Text(
                    'No pin yet',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: W.warn,
                    ),
                  ),
                ],
              )
            : Text(
                '${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)}',
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12,
                  color: W.muted,
                ),
              ),
        Align(
          alignment: Alignment.centerLeft,
          child: WBadge(
            shown
                ? 'Shown'
                : hidden
                ? 'Hidden by Admin'
                : (lat == null || lng == null ? 'Hidden · No Pin' : 'Hidden'),
            shown ? Tone.success : (hidden ? Tone.danger : Tone.neutral),
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            WIconButton(
              icon: Icons.edit_outlined,
              tooltip: 'Edit',
              onPressed: () => _edit(l),
            ),
            const SizedBox(width: 6),
            WIconButton(
              icon: hidden
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
              tooltip: hidden ? 'Unhide' : 'Hide',
              onPressed: () => _setHidden(
                'nexride',
                l['id'].toString(),
                l['location_name'].toString(),
                !hidden,
              ),
            ),
            const SizedBox(width: 6),
            WIconButton(
              icon: Icons.delete_outline_rounded,
              tooltip: 'Delete',
              fg: W.danger,
              onPressed: () => _delete(l),
            ),
          ],
        ),
      ],
    );
  }
}

// ===========================================================================
// Add / edit form
// ===========================================================================

class _PlaceForm extends StatefulWidget {
  const _PlaceForm({
    super.key,
    required this.existing,
    required this.onSaved,
    required this.onCancel,
  });

  final List<Map<String, dynamic>> existing;
  final Future<void> Function(Map<String, dynamic> row) onSaved;
  final VoidCallback onCancel;

  @override
  State<_PlaceForm> createState() => _PlaceFormState();
}

class _PlaceFormState extends State<_PlaceForm> {
  final _name = TextEditingController();
  final _code = TextEditingController();
  final _aka = TextEditingController();
  final _coords = TextEditingController();
  bool _show = true;
  GoogleMapController? _map;
  Map<String, dynamic>? _place;
  String _area = 'KSAS';
  LatLng? _pin;
  bool _saving = false;
  String? _nameError;
  String? _pinError;

  bool get _isEdit => _place != null;

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    _aka.dispose();
    _coords.dispose();
    super.dispose();
  }

  /// Load a place into the form (null = empty Add form).
  /// [prefill]: name + pin for a new place (e.g. from Google).
  void open(
    Map<String, dynamic>? place, {
    String? area,
    Map<String, dynamic>? prefill,
  }) {
    final src = place ?? prefill;
    final lat = (src?['latitude'] as num?)?.toDouble();
    final lng = (src?['longitude'] as num?)?.toDouble();
    setState(() {
      _place = place;
      _name.text = src?['location_name']?.toString() ?? '';
      _code.text = place?['location_code']?.toString() ?? '';
      _aka.text = placeAliases(place?['aliases']).join(', ');
      _show = place?['is_active'] != false;
      _area = place != null ? _areaOf(place) : (area ?? 'KSAS');
      _pin = lat == null || lng == null ? null : LatLng(lat, lng);
      _coords.text = _pin == null ? '' : _fmt(_pin!);
      _nameError = null;
      _pinError = null;
    });
    _map?.animateCamera(
      _pin == null
          ? CameraUpdate.newLatLngZoom(MapsConfig.tanjongMalim, MapsConfig.zoom)
          : CameraUpdate.newLatLngZoom(_pin!, 16),
    );
  }

  String _fmt(LatLng p) =>
      '${p.latitude.toStringAsFixed(6)}, ${p.longitude.toStringAsFixed(6)}';

  void _setPin(LatLng p) => setState(() {
    _pin = p;
    _coords.text = _fmt(p);
    _pinError = null;
  });

  /// Typed or pasted "3.6843, 101.5236".
  void _typedCoords(String s) {
    final m = RegExp(
      r'^\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*$',
    ).firstMatch(s);
    final lat = m == null ? null : double.tryParse(m.group(1)!);
    final lng = m == null ? null : double.tryParse(m.group(2)!);
    if (lat == null || lng == null) return;
    setState(() {
      _pin = LatLng(lat, lng);
      _pinError = null;
    });
    _map?.animateCamera(CameraUpdate.newLatLngZoom(_pin!, 16));
  }

  Future<void> _save() async {
    final name = nxTitleCase(_name.text.trim());
    final code = _code.text.trim().toUpperCase();
    final dup = widget.existing.any(
      (l) =>
          l['id'] != _place?['id'] &&
          _areaOf(l) == _area &&
          l['location_name'].toString().toLowerCase() == name.toLowerCase(),
    );
    final p = _pin;
    setState(() {
      _nameError = name.isEmpty
          ? 'Enter the place name.'
          : dup
          ? 'This place is already in the list.'
          : null;
      _pinError = p == null
          ? 'Put the pin on the map.'
          : (p.latitude < 0.5 ||
                p.latitude > 7.5 ||
                p.longitude < 99 ||
                p.longitude > 120)
          ? 'This point is not in Malaysia. Move the pin.'
          : null;
    });
    if (_nameError != null || _pinError != null) {
      wError(context, _nameError ?? _pinError!);
      return;
    }
    setState(() => _saving = true);
    try {
      final row = await AdminSession.instance.service.saveLocation(
        id: _place?['id']?.toString(),
        campus: _area,
        name: name,
        code: code,
        lat: p!.latitude,
        lng: p.longitude,
        aliases: _aka.text.split(','),
        isActive: _show,
      );
      open(null, area: _area);
      await widget.onSaved(row);
    } catch (e) {
      if (mounted) {
        wError(
          context,
          e.toString().contains('duplicate')
              ? 'This place is already in the list.'
              : 'Could not save. ${wErrorText(e)}',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return WCard(
      title: _isEdit ? 'Edit place' : 'Add place',
      subtitle: _isEdit
          ? 'Change the name, area or pin'
          : 'Add a new pickup place for students',
      trailing: const WIconSquare(Icons.location_on_outlined, size: 32),
      footer: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          WButton(
            'Cancel',
            kind: WButtonKind.secondary,
            onPressed: _saving ? null : widget.onCancel,
          ),
          const SizedBox(width: 8),
          WButton(
            _isEdit ? 'Save changes' : 'Add place',
            busy: _saving,
            onPressed: _save,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WField(
            label: 'Place name',
            controller: _name,
            maxLength: 60,
            hint: 'e.g. Kolej Za\'ba',
            error: _nameError,
          ),
          const SizedBox(height: 14),
          const Text('Area', style: W.label),
          const SizedBox(height: 6),
          WSegmented<String>(
            items: [for (final a in _areas) (a.$1, a.$2)],
            value: _area,
            onChanged: (v) => setState(() => _area = v),
          ),
          const SizedBox(height: 14),
          WField(
            label: 'Short code',
            optional: true,
            controller: _code,
            maxLength: 12,
            hint: 'e.g. KZ',
          ),
          const SizedBox(height: 14),
          WField(
            label: 'Also Known As',
            optional: true,
            controller: _aka,
            maxLength: 200,
            hint: 'Other names students type, separated by commas',
          ),
          const SizedBox(height: 10),
          const _BlueNote(
            'Students can search by Place Name, Short Code or Also Known As '
            '(not case sensitive). Saved changes show in the app right away.',
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Show in App', style: W.label),
                    SizedBox(height: 2),
                    Text(
                      'Off = hidden from search, but old rides keep the place name',
                      style: TextStyle(fontSize: 12, color: W.muted),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _show && _pin != null,
                activeThumbColor: Colors.white,
                activeTrackColor: W.plum,
                onChanged: _pin == null
                    ? null
                    : (v) => setState(() => _show = v),
              ),
            ],
          ),
          if (_pin == null)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                'A place without a pin can\'t be shown in the app.',
                style: TextStyle(fontSize: 12, color: W.warn),
              ),
            ),
          const SizedBox(height: 14),
          const Text('Location on Map', style: W.label),
          const SizedBox(height: 6),
          _mapBox(),
          const SizedBox(height: 6),
          Text(
            _pinError ??
                (_pin == null
                    ? 'Click the map to drop the pin.'
                    : 'Drag the pin to move · used for distance and fare.'),
            style: TextStyle(
              fontSize: 12,
              color: _pinError != null ? W.danger : W.muted,
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: W.inputHeight,
            child: TextField(
              controller: _coords,
              onChanged: _typedCoords,
              style: const TextStyle(
                fontSize: 13,
                fontFamily: 'monospace',
                color: W.ink,
              ),
              decoration: wInputDecoration(
                hint: 'Or paste coordinates, e.g. 3.6843, 101.5236',
                prefix: const Icon(
                  Icons.my_location_rounded,
                  size: 16,
                  color: W.subtle,
                ),
              ).copyWith(contentPadding: EdgeInsets.zero),
            ),
          ),
        ],
      ),
    );
  }

  Widget _mapBox() {
    return AdminMapBox(
      height: 150,
      error: _pinError != null,
      map: (_) => GoogleMap(
        initialCameraPosition: CameraPosition(
          target: _pin ?? MapsConfig.tanjongMalim,
          zoom: _pin == null ? MapsConfig.zoom : 16,
        ),
        style: MapsConfig.lightStyle,
        mapToolbarEnabled: false,
        streetViewControlEnabled: false,
        rotateGesturesEnabled: false,
        tiltGesturesEnabled: false,
        onMapCreated: (c) => _map = c,
        onTap: _setPin,
        markers: {
          if (_pin != null)
            Marker(
              markerId: const MarkerId('pin'),
              position: _pin!,
              draggable: true,
              icon: BitmapDescriptor.defaultMarkerWithHue(
                BitmapDescriptor.hueRed,
              ),
              onDragEnd: _setPin,
            ),
        },
      ),
    );
  }
}

/// Blue info box (Locations form).
class _BlueNote extends StatelessWidget {
  const _BlueNote(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: const Color(0xFFEFF6FF),
      borderRadius: BorderRadius.circular(W.rControl),
      border: Border.all(color: const Color(0xFFBFDBFE)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(
          Icons.info_outline_rounded,
          size: 16,
          color: Color(0xFF1D4ED8),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              fontSize: 12.5,
              color: Color(0xFF1E3A8A),
              height: 1.5,
            ),
          ),
        ),
      ],
    ),
  );
}
