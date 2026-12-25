import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../features/admin/services/admin_service.dart';
import '../../features/verification/services/verification_service.dart'
    show vehicleOwnerAdminLabel;
import '../services/admin_session.dart';
import '../theme/admin_theme.dart';
import '../widgets/admin_layout.dart';
import '../widgets/canvas.dart';
import '../widgets/common.dart';

const _statuses = ['pending', 'approved', 'rejected'];
const _pageSize = 10;

class DriversPage extends StatefulWidget {
  const DriversPage({super.key, this.query});

  /// Search text passed from the top bar search.
  final String? query;

  @override
  State<DriversPage> createState() => _DriversPageState();
}

class _DriversPageState extends State<DriversPage> {
  final _session = AdminSession.instance;
  late final _search = TextEditingController(text: widget.query ?? '');
  final Map<String, List<Map<String, dynamic>>> _data = {};
  bool _loading = true;
  bool _refreshing = false;
  // Tabs: All, Pending, Approved, Rejected (Pending first by default).
  int _tab = 1;
  int _page = 0;

  /// null = All.
  String? get _status => _tab == 0 ? null : _statuses[_tab - 1];

  @override
  void initState() {
    super.initState();
    final c = _session.cache['drivers'];
    if (c is Map<String, List<Map<String, dynamic>>> && widget.query == null) {
      _data.addAll(c);
      _loading = false;
      _refreshing = true;
    }
    _load(selectFirst: true);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool selectFirst = false}) async {
    try {
      final r = await Future.wait(
        _statuses.map(_session.service.verifications),
      );
      for (var i = 0; i < _statuses.length; i++) {
        _data[_statuses[i]] = r[i];
      }
      _session.cache['drivers'] = Map.of(_data);
      // With a search from the top bar, open the tab that has a match.
      if (selectFirst && _search.text.isNotEmpty && _rows().isEmpty) {
        for (var i = 0; i < _statuses.length; i++) {
          if (_filter(_data[_statuses[i]]!).isNotEmpty) {
            _tab = i + 1;
            break;
          }
        }
      }
    } catch (e) {
      if (mounted) {
        wError(context, 'Could not load verifications. ${wErrorText(e)}');
      }
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _refreshing = false;
    });
  }

  List<Map<String, dynamic>> _filter(List<Map<String, dynamic>> rows) {
    final q = _search.text.trim().toLowerCase();
    var list = rows;
    if (q.isNotEmpty) {
      list = rows.where((v) {
        final hay = [
          v['full_name'],
          v['email'],
          matricFromEmail(v['email']?.toString()),
          v['registration_number'],
          v['vehicle_model'],
        ].map((x) => x?.toString().toLowerCase() ?? '').join(' ');
        final plate = (v['registration_number']?.toString() ?? '')
            .replaceAll(' ', '')
            .toLowerCase();
        return hay.contains(q) || plate.contains(q.replaceAll(' ', ''));
      }).toList();
    }
    int t(Map<String, dynamic> v) =>
        wParse(v['created_at'])?.millisecondsSinceEpoch ?? 0;
    list = [...list]..sort((a, b) => t(b) - t(a)); // newest first
    return list;
  }

  List<Map<String, dynamic>> _rows() => _filter(
        _status == null
            ? [for (final st in _statuses) ...?_data[st]]
            : (_data[_status] ?? const []),
      );

  Future<void> _open(Map<String, dynamic> v, int index) async {
    await wOpen<void>(
      context,
      AdminRoutes.driver(v['id'].toString()),
      arguments: {...v, '_index': index},
    );
    if (!mounted) return;
    await _load(); // a decision moves the application to another tab
    await _session.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows();
    final pageRows = wPage(rows, _page, _pageSize);
    return AdminPage(
      route: AdminRoutes.drivers,
      refreshing: _refreshing,
      crumbs: const [Crumb('Manage'), Crumb('Driver verifications')],
      children: [
        WPageHeader(
          title: 'Driver verifications',
          description:
              "Check each student's licence and vehicle before they can offer rides.",
        ),
        Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: C.border),
            boxShadow: C.shadow,
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CTabs(
                labels: const ['All', 'Pending', 'Approved', 'Rejected'],
                counts: [
                  _loading && _data.isEmpty
                      ? null
                      : _statuses.fold<int>(0, (a, st) => a + (_data[st]?.length ?? 0)),
                  for (final s in _statuses) _data[s]?.length,
                ],
                index: _tab,
                onChanged: (i) => setState(() {
                  _tab = i;
                  _page = 0;
                }),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.divider))),
                alignment: Alignment.centerLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: CSearch(
                    hint: 'Search name, matric or plate',
                    controller: _search,
                    onChanged: (_) => setState(() => _page = 0),
                  ),
                ),
              ),
              if (_loading)
                const WLoading()
              else
                CTable(
                  rowVPad: 10,
                  empty: _search.text.isEmpty
                      ? (_status == null ? 'No applications yet.' : 'No $_status applications.')
                      : 'No match for "${_search.text}".',
                  columns: const [
                    CCol('Student', flex: 2, minWidth: 190),
                    CCol('Class', width: 70),
                    CCol('Vehicle', flex: 1.8, minWidth: 170),
                    CCol('Submitted', flex: 1, minWidth: 100),
                    CCol('Status', width: 100),
                    CCol('', width: 116, alignEnd: true),
                  ],
                  rows: [
                    for (var i = 0; i < pageRows.length; i++)
                      _row(pageRows[i], _page * _pageSize + i),
                  ],
                ),
              if (!_loading)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.divider))),
                  child: WPager(
                    total: rows.length,
                    page: _page,
                    pageSize: _pageSize,
                    onPage: (p) => setState(() => _page = p),
                    text: 'Showing ${pageRows.length} application${pageRows.length == 1 ? '' : 's'}'
                        '${rows.length > pageRows.length ? ' of ${rows.length}' : ''}',
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  WTableRow _row(Map<String, dynamic> v, int index) {
    final name = v['full_name']?.toString() ?? 'Student';
    return WTableRow(
      onTap: () => _open(v, index),
      cells: [
        CPerson(name, matricFromEmail(v['email']?.toString()), size: 30, onTap: () => _open(v, index)),
        CText(v['licence_class'] == null ? '-' : 'Class ${v['licence_class']}'),
        CText(
          [
            v['vehicle_model'],
            v['registration_number'],
          ].where((x) => x != null && '$x'.isNotEmpty).join(' · '),
        ),
        CText(formatSubmitted(v['submitted_at'] ?? v['created_at']), color: C.muted),
        CChip.verification(v['status']?.toString()),
        CViewDetails(onPressed: () => _open(v, index)),
      ],
    );
  }
}

// ===========================================================================
// Review card
// ===========================================================================

class _ReviewPanel extends StatefulWidget {
  const _ReviewPanel({
    super.key,
    required this.v,
    required this.index,
    required this.onDecided,
    required this.back,
  });

  final Widget back;
  final Map<String, dynamic> v;
  final int index;
  final Future<void> Function() onDecided;

  @override
  State<_ReviewPanel> createState() => _ReviewPanelState();
}

class _ReviewPanelState extends State<_ReviewPanel> {
  /// Same reasons and messages as the mobile admin.
  static const _reasons = {
    'Photo is blurry':
        'Your licence number is hard to read. Retake the photo in good lighting, or use a screenshot from the MyJPJ app.',
    'Licence expired':
        'Your driving licence has expired. Renew it, then submit again with the new expiry date.',
    'Name does not match':
        'The name on your licence does not match your UPSI profile. Check your profile name or upload the correct licence.',
    'Vehicle details wrong':
        'The plate number or model does not match the vehicle document. Check the details and upload the grant again.',
    'Ownership proof missing':
        'We could not confirm who owns the car. Upload a clear photo of the geran or a MyJPJ screenshot showing the plate and owner name.',
    'Could not confirm with car owner':
        'We could not confirm with the car owner that you may use the car. Check the owner\'s phone number and let them know the admin may contact them, then submit again.',
    'Face photo not clear':
        'Your face photo is not clear. Upload a front-facing photo with your whole face visible, good lighting and no mask, sunglasses or cap.',
  };

  final _service = AdminSession.instance.service;
  final Set<String> _checked = {};
  final Map<String, String?> _urls = {};
  Map<String, dynamic>? _own;
  bool _docsLoading = true;
  bool _rejecting = false;
  String? _reason;
  bool _busy = false;
  String? _decided; // approved | rejected

  Map<String, dynamic> get v => widget.v;
  bool get _pending => v['status'] == 'pending' && _decided == null;
  String get _name => v['full_name']?.toString() ?? 'Student';
  String get _first => _name.split(' ').first;
  String get _relation => _field('owner_relation') ?? 'self';

  String? _face; // face photo URL

  String? _field(String k) {
    if (k == 'face_photo_url') return _face;
    final s = (v[k] ?? _own?[k])?.toString().trim();
    return s == null || s.isEmpty ? null : s;
  }

  @override
  void initState() {
    super.initState();
    _loadDocs();
    _loadRoadTax();
  }

  /// Road Tax Expiry (Item 54) is read straight from the row.
  dynamic _roadTax;

  Future<void> _loadRoadTax() async {
    try {
      final r = await Supabase.instance.client
          .from('driver_verifications')
          .select('road_tax_expiry')
          .eq('id', v['id'].toString())
          .maybeSingle();
      if (mounted) setState(() => _roadTax = r?['road_tax_expiry']);
    } catch (e) {
      debugPrint('road_tax_expiry: $e');
    }
  }

  Future<void> _loadDocs() async {
    _own = await _service.vehicleOwnership(v['id'].toString());
    _face = await _service.facePhotoUrl(v);
    _urls['face_photo_url'] = _face;
    final keys = [
      'licence_front_path',
      'licence_back_path',
      'vehicle_doc_path',
      'vehicle_photo_path',
    ];
    final urls = await Future.wait(keys.map((k) => _service.docUrl(_field(k))));
    for (var i = 0; i < keys.length; i++) {
      _urls[keys[i]] = urls[i];
    }
    if (mounted) setState(() => _docsLoading = false);
  }

  String _expiry() {
    final t = DateTime.tryParse(v['licence_expiry']?.toString() ?? '');
    if (t == null) return '-';
    return '${wDayMonth(t)} ${t.year}';
  }

  bool get _expired {
    final t = DateTime.tryParse(v['licence_expiry']?.toString() ?? '');
    return t != null && t.isBefore(DateTime.now());
  }

  /// "Aisyah binti Ahmad" + owner "Ahmad bin Ismail" -> true.
  bool _fatherNameMatches(String student, String owner) {
    final given = owner
        .split(RegExp(r'\s+(bin|binti|a/l|a/p)\s+', caseSensitive: false))
        .first
        .trim()
        .toLowerCase();
    if (given.isEmpty) return false;
    return RegExp(
      r'\b(bin|binti|a/l|a/p)\s+' + RegExp.escape(given) + r'\b',
      caseSensitive: false,
    ).hasMatch(student);
  }

  Future<void> _approve() async {
    setState(() => _busy = true);
    try {
      await _service.reviewVerification(
        v['id'].toString(),
        approve: true,
        who: v['full_name']?.toString(),
      );
      if (!mounted) return;
      setState(() => _decided = 'approved');
      wSuccess(context, '$_name is now a verified driver.');
      await widget.onDecided();
    } catch (e) {
      if (mounted) wError(context, 'Could not approve. ${wErrorText(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reject() async {
    if (!_rejecting) {
      setState(() => _rejecting = true);
      return;
    }
    if (_reason == null) {
      wError(context, 'Choose a reason first.');
      return;
    }
    setState(() => _busy = true);
    try {
      await _service.reviewVerification(
        v['id'].toString(),
        approve: false,
        who: v['full_name']?.toString(),
        title: _reason,
        reason: _reasons[_reason],
      );
      if (!mounted) return;
      setState(() => _decided = 'rejected');
      wError(context, 'Rejected. $_first has been notified.');
      await widget.onDecided();
    } catch (e) {
      if (mounted) wError(context, 'Could not reject. ${wErrorText(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _zoom(String title, String url) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(40),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000, maxHeight: 800),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(title, style: W.cardTitle)),
                    WIconButton(
                      icon: Icons.close_rounded,
                      tooltip: 'Close',
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Flexible(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: InteractiveViewer(
                      maxScale: 5,
                      child: Image.network(
                        url,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => const WEmpty(
                          'Could not load the image.',
                          icon: Icons.broken_image_outlined,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                const Text(
                  'Scroll to zoom. Drag to move.',
                  textAlign: TextAlign.center,
                  style: W.tiny,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final status = _decided ?? v['status']?.toString();
    final email = v['email']?.toString() ?? '';
    final matric = matricFromEmail(email);
    // Self / Parent / Sibling / Other family (older requests: owner_relation).
    final ownerLabel = vehicleOwnerAdminLabel(
      _field('vehicle_owner'),
      _field('owner_relation'),
    );
    final ownerName = _field('owner_name');
    final checks = [
      ('name', 'Name matches UPSI profile', '$_name on licence and profile'),
      (
        'valid',
        'Licence is valid',
        'Class ${v['licence_class'] ?? '-'} · expires ${_expiry()}${_expired ? ' (expired)' : ''}',
      ),
      (
        'face',
        'Face photo is clear',
        'Front-facing, face fully visible, matches licence',
      ),
      ('photo', 'Documents are clear', 'All text readable'),
      (
        'car',
        'Vehicle details match grant',
        '${v['registration_number'] ?? '-'} · ${v['vehicle_model'] ?? '-'} · Owner: $ownerLabel',
      ),
      (
        'owner',
        'Vehicle ownership confirmed',
        _field('vehicle_doc_path') == null
            ? 'No geran uploaded'
            : _relation == 'self'
            ? 'Owner on geran is $_name'
            : ownerName == null
            ? 'Owner on geran is the ${ownerLabel.toLowerCase()}'
            : 'Owner on geran is $ownerName (${ownerLabel.toLowerCase()})',
      ),
    ];
    final allChecked = _checked.length == checks.length;
    final docs = [
      ('licence_front_path', 'Licence front', Icons.badge_outlined),
      ('licence_back_path', 'Licence back', Icons.credit_card_outlined),
      ('vehicle_doc_path', 'Vehicle grant', Icons.description_outlined),
      ('face_photo_url', 'Face photo', Icons.face_outlined),
      if (_field('vehicle_photo_path') != null)
        ('vehicle_photo_path', 'Car photo', Icons.directions_car_outlined),
    ];
    final note = v['driver_note']?.toString().trim() ?? '';

    final header = CHeader(
      leading: CAvatar(_name, size: 56),
      title: _name,
      status: CChip.verification(status),
      pills: [
        matric,
        email,
        'Submitted ${formatSubmitted(v['submitted_at'] ?? v['created_at'])}',
      ],
      columns: 4,
      narrowColumns: 2,
      tiles: [
        CTile('Licence Class', v['licence_class'] == null ? '-' : 'Class ${v['licence_class']}'),
        CTile(
          'Vehicle',
          [v['vehicle_model'], v['registration_number']]
              .where((x) => x != null && '$x'.isNotEmpty)
              .join(' · '),
        ),
        CTile('Licence Expiry', _expiry(), valueColor: _expired ? C.red : null),
        CTile('Road Tax Expiry', _dateText(v['road_tax_expiry'] ?? _roadTax)),
      ],
    );

    final main = <Widget>[
      CCard(
        title: 'Documents',
        sub: 'Tap a document to zoom',
        child: CTileGrid(
          columns: 3,
          gap: 10,
          minCell: 150,
          children: [for (final d in docs) _docTile(d.$1, d.$2, d.$3)],
        ),
      ),
      CCard(
        title: 'Expiry Dates',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CTileGrid(
              columns: 2,
              minCell: 150,
              children: [
                _expiryTile('Licence Expiry', v['licence_expiry']),
                _expiryTile('Road Tax Expiry', v['road_tax_expiry'] ?? _roadTax),
              ],
            ),
            const SizedBox(height: 10),
            const Text(
              'Drivers get a reminder 30 days before each date. On the expiry date the Driver is '
              'Paused (Document Expired) and can\'t offer rides until new documents are uploaded and approved.',
              style: TextStyle(fontSize: 12, color: C.muted, height: 1.45),
            ),
          ],
        ),
      ),
      CCard(
        title: 'Vehicle & Owner',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _infoLine('Car Owner', ownerName == null ? ownerLabel : '$ownerName ($ownerLabel)'),
            if (note.isNotEmpty) ...[
              const SizedBox(height: 12),
              WInfoBox(
                icon: Icons.chat_bubble_outline_rounded,
                child: Text('Note from $_first: "$note"'),
              ),
            ],
            // Owner name + phone only exist on older requests.
            if (_relation != 'self' && ownerName != null) ...[
              const SizedBox(height: 12),
              _ownerBox(ownerLabel, ownerName),
            ],
          ],
        ),
      ),
    ];

    final action = CCard(
      title: 'Review',
      sub: _pending ? 'Tick every item before you approve' : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Checklist', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: C.muted)),
          const SizedBox(height: 4),
          for (final c in checks) _checkRow(c.$1, c.$2, c.$3),
          if (_pending && _rejecting) ...[
            const SizedBox(height: 12),
            _rejectBox(),
          ],
          const SizedBox(height: 14),
          if (status == 'approved')
            WResultBox(
              _decided != null
                  ? 'Driver approved. $_first can now offer rides.'
                  : 'Approved${v['reviewed_at'] == null ? '' : ' on ${wDateTime(v['reviewed_at'])}'}. $_first can offer rides.',
            )
          else if (status == 'rejected')
            WResultBox(
              'Rejected: ${_reason ?? v['reject_title'] ?? '-'}. $_first has been notified.',
              success: false,
            )
          else
            Row(
              children: [
                Expanded(
                  flex: 10,
                  child: CButton(
                    _rejecting ? 'Confirm Reject' : 'Reject',
                    height: 38,
                    fg: C.red,
                    border: C.redBorder,
                    busy: _busy && _rejecting,
                    onPressed: _busy ? null : _reject,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 13,
                  child: Tooltip(
                    message: allChecked ? '' : 'Tick every checklist item first',
                    child: CButton(
                      'Approve Driver',
                      icon: Icons.check_rounded,
                      height: 38,
                      bg: C.approve,
                      fg: Colors.white,
                      border: C.approve,
                      busy: _busy && !_rejecting,
                      onPressed: allChecked && !_busy ? _approve : null,
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );

    return CDetails(back: widget.back, header: header, main: main, side: action);
  }

  /// Expiry tile: amber within 30 days, red when expired.
  Widget _expiryTile(String label, dynamic raw) {
    final t = DateTime.tryParse(raw?.toString() ?? '');
    final days = t?.difference(DateTime.now()).inDays;
    final value = t == null ? '-' : '${wDayMonth(t)} ${t.year}';
    if (t == null) return CTile(label, '-');
    if (days! < 0) {
      return CTile(label, '$value · Expired',
          bg: C.redBg, borderColor: C.redBorder, labelColor: C.red, valueColor: C.red);
    }
    if (days <= 30) {
      return CTile(label, '$value · In $days Days',
          bg: C.amberBg, borderColor: const Color(0xFFFDE7B0), labelColor: C.amber, valueColor: C.amber);
    }
    return CTile(label, value);
  }

  /// "6 Dec 2027", or "-" when there is no date.
  String _dateText(dynamic raw) {
    final d = wParse(raw);
    if (d == null) return '-';
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${d.day} ${m[d.month - 1]} ${d.year}';
  }

  Widget _infoLine(String k, String v) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 110, child: Text(k, style: W.small.copyWith(color: W.muted))),
        Expanded(child: Text(v.isEmpty ? '-' : v, style: W.body)),
      ],
    ),
  );

  Widget _docTile(String key, String label, IconData icon) {
    final url = _urls[key];
    final has = _field(key) != null;
    return Semantics(
      button: url != null,
      label: '$label${url != null ? ', click to enlarge' : ''}',
      child: Material(
        color: C.tileBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: const BorderSide(color: C.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          // A PDF grant opens in a new tab; photos open in the zoom view.
          onTap: url == null
              ? null
              : (_field(key) ?? '').toLowerCase().endsWith('.pdf')
              ? () => launchUrl(Uri.parse(url), webOnlyWindowName: '_blank')
              : () => _zoom(label, url),
          child: SizedBox(
            height: 180,
            child: url != null && !(_field(key) ?? '').toLowerCase().endsWith('.pdf')
                ? Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.network(
                        url,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            Icon(icon, size: 26, color: W.subtle),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Container(
                          color: const Color(0xB3000000),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  )
                : Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (_docsLoading && has)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: W.plum,
                    ),
                  )
                else
                  Icon(icon, size: 22, color: url != null ? W.plum : W.subtle),
                const SizedBox(height: 6),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: url != null ? W.text2 : W.subtle,
                  ),
                ),
                if (!has && !_docsLoading)
                  const Text(
                    'Not uploaded',
                    style: TextStyle(fontSize: 11, color: W.subtle),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _ownerBox(String ownerLabel, String? ownerName) {
    final phone = _field('owner_phone');
    final matches =
        ownerName != null &&
        _relation == 'father' &&
        _fatherNameMatches(_name, ownerName);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: W.tableHead,
        borderRadius: BorderRadius.circular(W.rControl),
        border: Border.all(color: W.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          Text(
            'Car owner: ${ownerName ?? '-'} ($ownerLabel)',
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: W.ink,
            ),
          ),
          if (_relation == 'father' && ownerName != null)
            Text(
              matches
                  ? 'Student\'s name has "bin/binti ${ownerName.split(RegExp(r'\s+(bin|binti|a/l|a/p)\s+', caseSensitive: false)).first}".'
                  : 'Father\'s name is not in the student\'s name. Check the geran carefully.',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: matches ? W.success : W.warn,
              ),
            ),
          if (phone != null)
            Row(
              children: [
                Expanded(child: Text(phone, style: W.small)),
                WButton(
                  'Call',
                  icon: Icons.phone_outlined,
                  kind: WButtonKind.secondary,
                  height: 28,
                  onPressed: () => launchUrl(
                    Uri(
                      scheme: 'tel',
                      path: phone.replaceAll(RegExp(r'[^\d+]'), ''),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                WButton(
                  'WhatsApp',
                  icon: Icons.chat_outlined,
                  kind: WButtonKind.secondary,
                  height: 28,
                  onPressed: () => launchUrl(
                    Uri.parse('https://wa.me/${_waNumber(phone)}'),
                    mode: LaunchMode.externalApplication,
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  /// "012-345 6789" -> "60123456789" for a wa.me link.
  String _waNumber(String phone) {
    final digits = phone.replaceAll(RegExp(r'\D'), '');
    return digits.startsWith('0') ? '6$digits' : digits;
  }

  Widget _checkRow(String key, String title, String sub) {
    final on = _checked.contains(key) || v['status'] == 'approved';
    return Semantics(
      checked: on,
      label: title,
      child: InkWell(
        borderRadius: BorderRadius.circular(W.rControl),
        onTap: !_pending
            ? null
            : () =>
                  setState(() => on ? _checked.remove(key) : _checked.add(key)),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  color: on ? W.plum : Colors.white,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: on ? W.plum : const Color(0xFFD4D4D8),
                  ),
                ),
                child: on
                    ? const Icon(
                        Icons.check_rounded,
                        size: 14,
                        color: Colors.white,
                      )
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: W.ink,
                      ),
                    ),
                    Text(sub, style: W.tiny),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _rejectBox() => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: W.dangerBg,
      borderRadius: BorderRadius.circular(W.rControl),
      border: Border.all(color: W.dangerBorder),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        const Text(
          'Reason for rejection',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: W.danger,
          ),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final r in _reasons.keys)
              WChip(
                r,
                solidRed: true,
                selected: _reason == r,
                onTap: () => setState(() => _reason = r),
              ),
          ],
        ),
        Text(
          _reason == null
              ? 'The student sees this reason and can fix and resubmit.'
              : '"${_reasons[_reason]}"',
          style: const TextStyle(fontSize: 12, color: W.text2, height: 1.45),
        ),
      ],
    ),
  );
}

// ===========================================================================
// /drivers/:id — one application: documents on the left, checklist on the right
// ===========================================================================

class DriverDetailsPage extends StatefulWidget {
  const DriverDetailsPage({super.key, required this.id, this.initial});

  final String id;

  /// The list row (null when opened from a link).
  final Map<String, dynamic>? initial;

  @override
  State<DriverDetailsPage> createState() => _DriverDetailsPageState();
}

class _DriverDetailsPageState extends State<DriverDetailsPage> {
  final _session = AdminSession.instance;
  late Map<String, dynamic>? _v = widget.initial;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (_v == null) _find();
  }

  /// Opened from a link: look for the application in every tab.
  Future<void> _find() async {
    try {
      final cached = _session.cache['drivers'];
      Iterable<Map<String, dynamic>> all = cached is Map<String, List<Map<String, dynamic>>>
          ? cached.values.expand((x) => x)
          : const [];
      var hit = all.where((v) => v['id']?.toString() == widget.id).firstOrNull;
      if (hit == null) {
        final r = await Future.wait(_statuses.map(_session.service.verifications));
        hit = r.expand((x) => x).where((v) => v['id']?.toString() == widget.id).firstOrNull;
      }
      if (!mounted) return;
      setState(() {
        _v = hit;
        _error = hit == null ? "This application couldn't be found." : null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not load this application. ${wErrorText(e)}');
    }
  }

  void _back() => wBack(context, AdminRoutes.drivers);

  @override
  Widget build(BuildContext context) {
    final v = _v;
    final name = v?['full_name']?.toString() ?? 'Application';
    return AdminPage(
      route: AdminRoutes.drivers,
      crumbs: [
        const Crumb('Manage'),
        const Crumb('Driver verifications', AdminRoutes.drivers),
        Crumb(name),
      ],
      children: [
        if (v == null)
          CMax(
            maxWidth: C.detailsMax,
            gap: 14,
            children: [
              CBackBar(page: 'Driver Verifications', details: 'Application Details', onBack: _back),
              CCard(
                child: _error == null ? const WLoading() : WResultBox(_error!, success: false),
              ),
            ],
          )
        else
          _ReviewPanel(
            key: ValueKey(v['id']),
            v: v,
            index: (v['_index'] as int?) ?? 0,
            back: CBackBar(page: 'Driver Verifications', details: name, onBack: _back),
            // After Approve / Reject: back to the list (the popup stays).
            onDecided: () async => _back(),
          ),
      ],
    );
  }
}
