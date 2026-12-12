import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/utils/text_format.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../services/admin_service.dart';
import '../widgets/admin_widgets.dart';

/// (id, short label, full name)
const _areas = [
  ('KSAS', 'KSAS', 'Kampus Sultan Azlan Shah'),
  ('KSAJS', 'KSAJS', 'Kampus Sultan Abdul Jalil Shah'),
  ('OTHER', 'Around Tanjong Malim', 'Around Tanjong Malim'),
];

String _areaOf(Map<String, dynamic> l) {
  final c = l['campus']?.toString();
  return (c == 'KSAS' || c == 'KSAJS') ? c! : 'OTHER';
}

// ===========================================================================
// Pickup locations: grouped by area, add / edit / delete
// ===========================================================================

class AdminLocationsScreen extends StatefulWidget {
  const AdminLocationsScreen({super.key});

  @override
  State<AdminLocationsScreen> createState() => _AdminLocationsScreenState();
}

class _AdminLocationsScreenState extends State<AdminLocationsScreen> {
  final _service = AdminService();
  final _myId = Supabase.instance.client.auth.currentUser?.id;
  bool _loading = true;
  List<Map<String, dynamic>> _all = [];
  String _q = '';
  String _f = 'ALL';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await _service.locations();
      if (mounted) setState(() => _all = rows);
    } catch (e) {
      if (mounted) {
        debugPrint('Could not load places: $e');
        showAppSnack(
          context,
          'Could not load places. Please try again.',
          success: false,
        );
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _edit([Map<String, dynamic>? place]) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _PlaceSheet(
        place: place,
        area: place != null ? _areaOf(place) : (_f == 'ALL' ? 'KSAS' : _f),
        existing: _all,
      ),
    );
    if (saved != true || !mounted) return;
    nxSuccess(context, place == null ? 'Place added.' : 'Place saved.');
    await _load();
  }

  Future<void> _delete(Map<String, dynamic> l) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Delete "${l['location_name']}"?'),
        content: const Text(
          'Rides already using this place keep their saved name.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: Nx.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _service.deleteLocation(l['id'].toString());
      if (mounted) nxSuccess(context, 'Place deleted.');
      await _load();
    } catch (e) {
      if (mounted) {
        debugPrint(
          'Could not delete. It may be used by rides or saved spots: $e',
        );
        showAppSnack(
          context,
          'Could not delete. It may be used by rides or saved spots. Please try again.',
          success: false,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    bool match(Map<String, dynamic> l) =>
        q.isEmpty ||
        '${l['location_name']} ${l['location_code'] ?? ''}'
            .toLowerCase()
            .contains(q);

    final groups = [
      for (final a in _areas)
        if (_f == 'ALL' || _f == a.$1)
          (a, _all.where((l) => _areaOf(l) == a.$1 && match(l)).toList()),
    ].where((g) => g.$2.isNotEmpty).toList();

    final chosen = _areas.where((a) => a.$1 == _f).toList();
    final hint = chosen.isEmpty
        ? 'Search places'
        : 'Search in ${chosen.first.$2}';

    return Scaffold(
      backgroundColor: Nx.page,
      body: RefreshIndicator(
        color: Nx.purple,
        onRefresh: _load,
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            const AdminHeader(
              title: 'Pickup Locations',
              showBack: true,
              subtitle: 'Add, edit or delete pickup places.',
            ),
            Transform.translate(
              offset: const Offset(0, -24),
              child: Padding(
                padding: AdminDesktop.pagePadding(context),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      decoration: Nx.cardBox(),
                      child: TextField(
                        onChanged: (v) => setState(() => _q = v),
                        decoration: InputDecoration(
                          hintText: hint,
                          prefixIcon: const Icon(Icons.search_rounded),
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 14,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 48,
                      child: ElevatedButton.icon(
                        onPressed: () => _edit(),
                        style: nxPrimaryButton(background: Nx.purpleDark),
                        icon: const Icon(Icons.add_rounded, size: 20),
                        label: const Text('Add place'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _chip('ALL', 'All', _all.length),
                          for (final a in _areas)
                            _chip(
                              a.$1,
                              a.$2,
                              _all.where((l) => _areaOf(l) == a.$1).length,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (_loading)
                      const Padding(
                        padding: EdgeInsets.all(30),
                        child: Center(
                          child: CircularProgressIndicator(color: Nx.purple),
                        ),
                      )
                    else if (groups.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(18),
                        decoration: Nx.cardBox(),
                        child: Text(
                          q.isEmpty
                              ? 'No places here yet.'
                              : 'No places found.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Nx.muted),
                        ),
                      )
                    else
                      for (final g in groups) _group(g.$1.$3, g.$2),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(String id, String label, int n) {
    final on = _f == id;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Material(
        color: on ? Nx.purpleDark : Colors.white,
        shape: StadiumBorder(
          side: BorderSide(color: on ? Nx.purpleDark : Nx.border, width: 1.5),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: () => setState(() => _f = id),
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.center,
            child: Text(
              '$label ($n)',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: on ? Colors.white : Nx.subtle,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _group(String title, List<Map<String, dynamic>> list) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            '${title.toUpperCase()} (${list.length})',
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
              color: Nx.muted,
            ),
          ),
        ),
        Container(
          decoration: Nx.cardBox(),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < list.length; i++) ...[
                if (i > 0) const Divider(height: 1, color: Nx.line),
                _row(list[i]),
              ],
            ],
          ),
        ),
      ],
    ),
  );

  Widget _row(Map<String, dynamic> l) {
    final code = (l['location_code'] ?? '').toString();
    final byStudent = l['created_by'] != null && l['created_by'] != _myId;
    final noPin = l['latitude'] == null || l['longitude'] == null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l['location_name'].toString(),
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: Nx.ink,
                  ),
                ),
                if (code.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    code,
                    style: const TextStyle(fontSize: 12, color: Nx.muted),
                  ),
                ],
                if (byStudent || noPin) ...[
                  const SizedBox(height: 5),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      if (byStudent)
                        const NxPill(
                          'Added by student',
                          color: Nx.amber,
                          background: Nx.amberSoft,
                        ),
                      if (noPin)
                        const NxPill(
                          'No map pin',
                          color: Nx.red,
                          background: Nx.redSoft,
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            tooltip: 'Edit',
            icon: const Icon(Icons.edit_outlined, color: Nx.purple, size: 20),
            onPressed: () => _edit(l),
          ),
          IconButton(
            tooltip: 'Delete',
            icon: const Icon(
              Icons.delete_outline_rounded,
              color: Nx.red,
              size: 20,
            ),
            onPressed: () => _delete(l),
          ),
        ],
      ),
    );
  }
}

// ===========================================================================
// Add / edit place sheet
// ===========================================================================

class _PlaceSheet extends StatefulWidget {
  const _PlaceSheet({this.place, required this.area, required this.existing});

  final Map<String, dynamic>? place;
  final String area;
  final List<Map<String, dynamic>> existing;

  @override
  State<_PlaceSheet> createState() => _PlaceSheetState();
}

class _PlaceSheetState extends State<_PlaceSheet> {
  late final _name = TextEditingController(
    text: widget.place?['location_name']?.toString() ?? '',
  );
  late final _code = TextEditingController(
    text: widget.place?['location_code']?.toString() ?? '',
  );
  late final _coords = TextEditingController(text: _initCoords());
  late String _area = widget.area;
  String? _nameError;
  String? _coordsError;
  String? _error;
  bool _saving = false;

  bool get _isEdit => widget.place != null;

  String _initCoords() {
    final lat = widget.place?['latitude'];
    final lng = widget.place?['longitude'];
    if (lat == null || lng == null) return '';
    return '$lat, $lng';
  }

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    _coords.dispose();
    super.dispose();
  }

  Future<void> _openMaps() async {
    final n = _name.text.trim();
    final q = n.isEmpty ? 'UPSI Tanjong Malim' : '$n Tanjong Malim';
    await launchUrl(
      Uri.https('www.google.com', '/maps/search/', {'api': '1', 'query': q}),
      mode: LaunchMode.externalApplication,
    );
  }

  Future<void> _save() async {
    final name = nxTitleCase(_name.text.trim());
    final code = _code.text.trim().toUpperCase();
    final m = RegExp(
      r'^\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*$',
    ).firstMatch(_coords.text);
    final lat = m == null ? null : double.tryParse(m.group(1)!);
    final lng = m == null ? null : double.tryParse(m.group(2)!);
    final dup = widget.existing.any(
      (l) =>
          l['id'] != widget.place?['id'] &&
          _areaOf(l) == _area &&
          l['location_name'].toString().toLowerCase() == name.toLowerCase(),
    );

    setState(() {
      _error = null;
      _nameError = name.isEmpty
          ? 'Enter the place name.'
          : dup
          ? 'This place is already in the list.'
          : null;
      _coordsError = (lat == null || lng == null)
          ? 'Paste the numbers from Google Maps, e.g. 3.6843, 101.5236.'
          : (lat < 0.5 || lat > 7.5 || lng < 99 || lng > 120)
          ? 'These numbers are not in Malaysia. Check them again.'
          : null;
    });
    if (_nameError != null || _coordsError != null) return;

    setState(() => _saving = true);
    try {
      await AdminService().saveLocation(
        id: widget.place?['id']?.toString(),
        campus: _area,
        name: name,
        code: code,
        lat: lat!,
        lng: lng!,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e.toString().contains('duplicate')
              ? 'This place is already in the list.'
              : 'Could not save. ($e)';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Nx.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  const NxIconTile(
                    NxIcons.pin,
                    background: Nx.purpleSoft,
                    size: 44,
                    iconSize: 30,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _isEdit ? 'Edit place' : 'Add place',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: Nx.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _isEdit
                              ? 'Changes show for everyone straight away.'
                              : 'Students can pick it when they find or offer a ride.',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Nx.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _label('Place name'),
              TextField(
                controller: _name,
                maxLength: 60,
                textCapitalization: TextCapitalization.words,
                onChanged: (_) => setState(() => _nameError = null),
                decoration: _input('e.g. Cafe KHAR', _nameError),
              ),
              const SizedBox(height: 10),
              _label('Area'),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [for (final a in _areas) _areaChip(a.$1, a.$2)],
              ),
              const SizedBox(height: 14),
              _label('Short code (optional)'),
              TextField(
                controller: _code,
                maxLength: 12,
                textCapitalization: TextCapitalization.characters,
                decoration: _input('e.g. KHAR', null),
              ),
              const SizedBox(height: 10),
              _label('Location on map'),
              TextField(
                controller: _coords,
                onChanged: (_) => setState(() => _coordsError = null),
                decoration: _input(
                  'e.g. 3.6843, 101.5236',
                  _coordsError,
                  icon: Icons.place_outlined,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'In Google Maps, press and hold the exact spot, then copy the numbers at the top and paste them here. They are used to work out distance and fare.',
                style: TextStyle(fontSize: 12, color: Nx.muted, height: 1.45),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _openMaps,
                  style: TextButton.styleFrom(foregroundColor: Nx.purple),
                  icon: const Icon(Icons.map_outlined, size: 18),
                  label: const Text('Find it on Google Maps'),
                ),
              ),
              if (_error != null) ...[
                Text(
                  _error!,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Nx.red,
                  ),
                ),
                const SizedBox(height: 8),
              ],
              const SizedBox(height: 6),
              SizedBox(
                height: 52,
                child: ElevatedButton(
                  onPressed: _saving ? null : _save,
                  style: nxPrimaryButton(background: Nx.purpleDark),
                  child: _saving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Text(_isEdit ? 'Save changes' : 'Add place'),
                ),
              ),
              TextButton(
                onPressed: _saving ? null : () => Navigator.pop(context, false),
                style: TextButton.styleFrom(
                  foregroundColor: Nx.subtle,
                  minimumSize: const Size.fromHeight(44),
                ),
                child: const Text(
                  'Cancel',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _label(String t) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      t,
      style: const TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: Color(0xFF3F3F46),
      ),
    ),
  );

  Widget _areaChip(String id, String label) {
    final on = _area == id;
    return Material(
      color: on ? Nx.purpleDark : Colors.white,
      shape: StadiumBorder(
        side: BorderSide(color: on ? Nx.purpleDark : Nx.border, width: 1.5),
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: () => setState(() => _area = id),
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: on ? Colors.white : Nx.subtle,
            ),
          ),
        ),
      ),
    );
  }

  InputDecoration _input(String hint, String? error, {IconData? icon}) =>
      InputDecoration(
        hintText: hint,
        errorText: error,
        errorMaxLines: 2,
        counterText: '',
        prefixIcon: icon == null ? null : Icon(icon, size: 20),
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Nx.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Nx.purple, width: 1.5),
        ),
      );
}
