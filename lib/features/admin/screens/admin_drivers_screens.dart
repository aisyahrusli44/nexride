import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../verification/services/verification_service.dart'
    show vehicleOwnerAdminLabel;
import '../services/admin_service.dart';
import '../widgets/admin_widgets.dart';
import '../../../core/widgets/nx_snackbar.dart';

// ===========================================================================
// Driver verifications list
// ===========================================================================

class AdminDriversScreen extends StatefulWidget {
  const AdminDriversScreen({super.key});

  @override
  State<AdminDriversScreen> createState() => _AdminDriversScreenState();
}

class _AdminDriversScreenState extends State<AdminDriversScreen> {
  static const _statuses = ['pending', 'approved', 'rejected'];

  final _service = AdminService();
  int _tab = 0;
  bool _loading = true;
  final Map<String, List<Map<String, dynamic>>> _data = {};
  String _q = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool force = false}) async {
    final status = _statuses[_tab];
    if (!force && _data.containsKey(status)) return;
    setState(() => _loading = true);
    try {
      _data[status] = await _service.verifications(status);
      if (status != 'pending' && !_data.containsKey('pending')) {
        _data['pending'] = await _service.verifications('pending');
      }
    } catch (e) {
      if (mounted) {
        debugPrint('Could not load: $e');
        showAppSnack(
          context,
          'Could not load. Please try again.',
          success: false,
        );
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _open(Map<String, dynamic> v) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => AdminReviewScreen(verification: v)),
    );
    _data.clear();
    await _load(force: true);
  }

  @override
  Widget build(BuildContext context) {
    final status = _statuses[_tab];
    final q = _q.toLowerCase();
    final rows = (_data[status] ?? const [])
        .where(
          (r) =>
              q.isEmpty ||
              '${r['full_name']} ${r['email']}'.toLowerCase().contains(q),
        )
        .toList();
    final pendingCount = _data['pending']?.length;

    final look = {
      'pending': ('Pending', Nx.amber, Nx.amberSoft),
      'approved': ('Approved', Nx.green, Nx.greenSoft),
      'rejected': ('Rejected', Nx.red, Nx.redSoft),
    }[status]!;

    return RefreshIndicator(
      color: Nx.purple,
      onRefresh: () async {
        _data.clear();
        await _load(force: true);
      },
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          AdminHeader(
            title: 'Driver Verifications',
            bottomPadding: 24,
            bottom: AdminTabs(
              labels: [
                pendingCount == null ? 'Pending' : 'Pending ($pendingCount)',
                'Approved',
                'Rejected',
              ],
              index: _tab,
              onChanged: (i) {
                setState(() => _tab = i);
                _load();
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: AdminDesktop.of(context)
                          ? 460
                          : double.infinity,
                    ),
                    child: Container(
                      height: 46,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFECECEE)),
                      ),
                      child: TextField(
                        onChanged: (v) => setState(() => _q = v),
                        decoration: const InputDecoration(
                          hintText: 'Search by name or matric number',
                          prefixIcon: Icon(
                            Icons.search_rounded,
                            size: 18,
                            color: Nx.muted,
                          ),
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.symmetric(vertical: 13),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.all(30),
                    child: Center(
                      child: CircularProgressIndicator(color: Nx.purple),
                    ),
                  )
                else if (rows.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: Nx.cardBox(),
                    child: Text(
                      status == 'pending'
                          ? 'No requests waiting. All caught up!'
                          : 'Nothing here yet.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Nx.muted),
                    ),
                  )
                else
                  AdminGrid(
                    gap: 10,
                    children: [
                      for (var i = 0; i < rows.length; i++)
                        _row(rows[i], i, look),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(Map<String, dynamic> r, int i, (String, Color, Color) look) {
    final name = r['full_name']?.toString() ?? 'Student';
    final tint = adminTints[i % adminTints.length];
    final status = r['status']?.toString();
    final when = status == 'pending'
        ? 'Submitted ${adminAgo(r['created_at'])}'
        : status == 'approved'
        ? 'Approved ${adminDate(r['reviewed_at'])}'
        : 'Rejected ${adminDate(r['reviewed_at'])}${r['reject_title'] != null ? ' · ${r['reject_title']}' : ''}';
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _open(r),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            boxShadow: Nx.shadow,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  NxAvatar(name: name, background: tint.$1, color: tint.$2),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: Nx.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          matricFromEmail(r['email']?.toString()),
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Nx.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  NxPill(look.$1, color: look.$2, background: look.$3),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  AdminChip('Class ${r['licence_class'] ?? '-'}'),
                  AdminChip(
                    '${r['vehicle_model'] ?? '-'} · ${r['registration_number'] ?? '-'}',
                  ),
                  AdminChip(when),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ===========================================================================
// Review one driver
// ===========================================================================

class AdminReviewScreen extends StatefulWidget {
  const AdminReviewScreen({super.key, required this.verification});

  final Map<String, dynamic> verification;

  @override
  State<AdminReviewScreen> createState() => _AdminReviewScreenState();
}

class _AdminReviewScreenState extends State<AdminReviewScreen> {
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

  static const _checkCount = 6;

  final _service = AdminService();
  final Set<String> _checked = {'name', 'valid'};
  bool _rejecting = false;
  String? _reason;
  bool _busy = false;
  String? _decided; // approved | rejected
  final Map<String, String?> _urls = {};
  Map<String, dynamic>? _own; // geran path + car owner details

  Map<String, dynamic> get v => widget.verification;
  bool get _pending => v['status'] == 'pending' && _decided == null;
  bool get _allChecked => _checked.length == _checkCount;
  String get _first =>
      (v['full_name']?.toString() ?? 'Student').split(' ').first;

  /// A field from the verification, or from the ownership details.
  String? _face; // face photo URL

  String? _field(String k) {
    if (k == 'face_photo_url') return _face;
    final s = (v[k] ?? _own?[k])?.toString().trim();
    return s == null || s.isEmpty ? null : s;
  }

  @override
  void initState() {
    super.initState();
    _loadUrls();
  }

  Future<void> _loadUrls() async {
    _own = await _service.vehicleOwnership(v['id'].toString());
    _face = await _service.facePhotoUrl(v);
    _urls['face_photo_url'] = _face;
    for (final k in [
      'licence_front_path',
      'licence_back_path',
      'vehicle_doc_path',
      'vehicle_photo_path',
    ]) {
      _urls[k] = await _service.docUrl(_field(k));
    }
    if (mounted) setState(() {});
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

  /// "012-345 6789" -> "60123456789" for a wa.me link.
  String _waNumber(String phone) {
    final digits = phone.replaceAll(RegExp(r'\D'), '');
    return digits.startsWith('0') ? '6$digits' : digits;
  }

  Future<void> _approve() async {
    if (!_allChecked || _busy || !_pending) return;
    setState(() => _busy = true);
    try {
      await _service.reviewVerification(
        v['id'].toString(),
        approve: true,
        who: v['full_name']?.toString(),
      );
      if (mounted) setState(() => _decided = 'approved');
    } catch (e) {
      debugPrint('Could not approve: $e');
      _toast('Could not approve. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reject() async {
    if (!_pending || _busy) return;
    if (!_rejecting) {
      setState(() => _rejecting = true);
      return;
    }
    if (_reason == null) {
      _toast('Choose a reason first.');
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
      if (mounted) setState(() => _decided = 'rejected');
    } catch (e) {
      debugPrint('Could not reject: $e');
      _toast('Could not reject. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toast(String m) {
    if (!mounted) return;
    showAppSnack(context, m, success: false); // only problems use this
  }

  bool _isPdf(String key) => (_field(key) ?? '').toLowerCase().endsWith('.pdf');

  void _zoom(String title, String? url) {
    if (url == null) return;
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: InteractiveViewer(
                  maxScale: 5,
                  child: Image.network(url, fit: BoxFit.contain),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _expiry() {
    final t = DateTime.tryParse(v['licence_expiry']?.toString() ?? '');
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
    return '${t.day} ${m[t.month - 1]} ${t.year}';
  }

  @override
  Widget build(BuildContext context) {
    final name = v['full_name']?.toString() ?? 'Student';
    final email = v['email']?.toString() ?? '';
    final note = v['driver_note']?.toString().trim() ?? '';
    final relation = _field('owner_relation') ?? 'self';
    // Self / Parent / Sibling / Other family (older requests: owner_relation).
    final ownerLabel = vehicleOwnerAdminLabel(
      _field('vehicle_owner'),
      _field('owner_relation'),
    );
    final ownerName = _field('owner_name');
    final ownerPhone = _field('owner_phone');
    final checks = [
      ('name', 'Name matches UPSI profile', '$name on licence and profile'),
      (
        'valid',
        'Licence is valid',
        'Class ${v['licence_class'] ?? '-'} · expires ${_expiry()}',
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
            : relation == 'self'
            ? 'Owner on geran is $name'
            : ownerName == null
            ? 'Owner on geran is the ${ownerLabel.toLowerCase()}'
            : 'Owner on geran is $ownerName (${ownerLabel.toLowerCase()})',
      ),
    ];
    final docs = [
      ('face_photo_url', 'Face photo'),
      ('licence_front_path', 'Licence front'),
      ('licence_back_path', 'Licence back'),
      ('vehicle_doc_path', 'Geran / MyJPJ'),
      ('vehicle_photo_path', 'Car photo'),
    ].where((d) => _field(d.$1) != null).toList();

    return Scaffold(
      backgroundColor: Nx.page,
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          const AdminHeader(title: 'Review Driver', showBack: true),
          Transform.translate(
            offset: const Offset(0, -24),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (AdminDesktop.of(context))
                    AdminColumns(
                      leftFlex: 3,
                      rightFlex: 2,
                      left: [
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: Nx.cardBox(),
                          child: Row(
                            children: [
                              NxAvatar(name: name, size: 48),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      name,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700,
                                        color: Nx.ink,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${matricFromEmail(email)} · $email',
                                      maxLines: 2,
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
                        ),
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: Nx.cardBox(),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const Text(
                                'Documents',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: Nx.ink,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  for (var i = 0; i < docs.length; i++) ...[
                                    if (i > 0) const SizedBox(width: 10),
                                    Expanded(
                                      child: _doc(
                                        docs[i].$2,
                                        _urls[docs[i].$1],
                                        pdf: _isPdf(docs[i].$1),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        _ownerCard(
                          name,
                          relation,
                          ownerLabel,
                          ownerName,
                          ownerPhone,
                        ),
                        if (note.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: Nx.cardBox(),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Note from applicant',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: Nx.muted,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  note,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    color: Color(0xFF3F3F46),
                                    height: 1.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                      right: [
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: Nx.cardBox(),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const Text(
                                'Admin checklist',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: Nx.ink,
                                ),
                              ),
                              const SizedBox(height: 6),
                              for (final c in checks)
                                InkWell(
                                  onTap: _pending
                                      ? () => setState(
                                          () => _checked.contains(c.$1)
                                              ? _checked.remove(c.$1)
                                              : _checked.add(c.$1),
                                        )
                                      : null,
                                  child: Container(
                                    constraints: const BoxConstraints(
                                      minHeight: 48,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 6,
                                    ),
                                    child: Row(
                                      children: [
                                        Container(
                                          width: 24,
                                          height: 24,
                                          decoration: BoxDecoration(
                                            color: _checked.contains(c.$1)
                                                ? Nx.green
                                                : Colors.white,
                                            borderRadius: BorderRadius.circular(
                                              7,
                                            ),
                                            border: _checked.contains(c.$1)
                                                ? null
                                                : Border.all(
                                                    color: Nx.faint,
                                                    width: 2,
                                                  ),
                                          ),
                                          child: _checked.contains(c.$1)
                                              ? const Icon(
                                                  Icons.check_rounded,
                                                  size: 15,
                                                  color: Colors.white,
                                                )
                                              : null,
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                c.$2,
                                                style: const TextStyle(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.w600,
                                                  color: Nx.ink,
                                                ),
                                              ),
                                              Text(
                                                c.$3,
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  color: Nx.muted,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (_rejecting && _pending) ...[
                          const SizedBox(height: 14),
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: Nx.cardBox().copyWith(
                              border: Border.all(
                                color: const Color(0xFFFBD5D5),
                                width: 2,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Text(
                                  'Reason for rejection',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: Nx.red,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: _reasons.keys.map((r) {
                                    final on = _reason == r;
                                    return Material(
                                      color: on ? Nx.redSoft : Colors.white,
                                      shape: StadiumBorder(
                                        side: BorderSide(
                                          color: on ? Nx.red : Nx.border,
                                          width: 1.5,
                                        ),
                                      ),
                                      child: InkWell(
                                        customBorder: const StadiumBorder(),
                                        onTap: () =>
                                            setState(() => _reason = r),
                                        child: Container(
                                          height: 38,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                          ),
                                          alignment: Alignment.center,
                                          child: Text(
                                            r,
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                              color: on
                                                  ? Nx.red
                                                  : const Color(0xFF3F3F46),
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                ),
                                const SizedBox(height: 10),
                                const Text(
                                  'The student will see this reason and can fix and resubmit.',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Nx.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (_decided != null || v['status'] != 'pending') ...[
                          const SizedBox(height: 14),
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: (_decided ?? v['status']) == 'approved'
                                  ? Nx.greenSoft
                                  : Nx.redSoft,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Text(
                              (_decided ?? v['status']) == 'approved'
                                  ? 'Driver approved. $_first can now offer rides.'
                                  : 'Rejected: ${_reason ?? v['reject_title'] ?? '-'}. $_first has been notified.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: (_decided ?? v['status']) == 'approved'
                                    ? Nx.green
                                    : Nx.red,
                              ),
                            ),
                          ),
                        ],
                      ],
                    )
                  else ...[
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: Nx.cardBox(),
                      child: Row(
                        children: [
                          NxAvatar(name: name, size: 48),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  name,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    color: Nx.ink,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${matricFromEmail(email)} · $email',
                                  maxLines: 2,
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
                    ),
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: Nx.cardBox(),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'Documents',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: Nx.ink,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (var i = 0; i < docs.length; i++) ...[
                                if (i > 0) const SizedBox(width: 10),
                                Expanded(
                                  child: _doc(
                                    docs[i].$2,
                                    _urls[docs[i].$1],
                                    pdf: _isPdf(docs[i].$1),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: Nx.cardBox(),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'Admin checklist',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: Nx.ink,
                            ),
                          ),
                          const SizedBox(height: 6),
                          for (final c in checks)
                            InkWell(
                              onTap: _pending
                                  ? () => setState(
                                      () => _checked.contains(c.$1)
                                          ? _checked.remove(c.$1)
                                          : _checked.add(c.$1),
                                    )
                                  : null,
                              child: Container(
                                constraints: const BoxConstraints(
                                  minHeight: 48,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  vertical: 6,
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 24,
                                      height: 24,
                                      decoration: BoxDecoration(
                                        color: _checked.contains(c.$1)
                                            ? Nx.green
                                            : Colors.white,
                                        borderRadius: BorderRadius.circular(7),
                                        border: _checked.contains(c.$1)
                                            ? null
                                            : Border.all(
                                                color: Nx.faint,
                                                width: 2,
                                              ),
                                      ),
                                      child: _checked.contains(c.$1)
                                          ? const Icon(
                                              Icons.check_rounded,
                                              size: 15,
                                              color: Colors.white,
                                            )
                                          : null,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            c.$2,
                                            style: const TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w600,
                                              color: Nx.ink,
                                            ),
                                          ),
                                          Text(
                                            c.$3,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: Nx.muted,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    _ownerCard(
                      name,
                      relation,
                      ownerLabel,
                      ownerName,
                      ownerPhone,
                    ),
                    if (note.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: Nx.cardBox(),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Note from applicant',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: Nx.muted,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              note,
                              style: const TextStyle(
                                fontSize: 13.5,
                                color: Color(0xFF3F3F46),
                                height: 1.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (_rejecting && _pending) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: Nx.cardBox().copyWith(
                          border: Border.all(
                            color: const Color(0xFFFBD5D5),
                            width: 2,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Text(
                              'Reason for rejection',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: Nx.red,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: _reasons.keys.map((r) {
                                final on = _reason == r;
                                return Material(
                                  color: on ? Nx.redSoft : Colors.white,
                                  shape: StadiumBorder(
                                    side: BorderSide(
                                      color: on ? Nx.red : Nx.border,
                                      width: 1.5,
                                    ),
                                  ),
                                  child: InkWell(
                                    customBorder: const StadiumBorder(),
                                    onTap: () => setState(() => _reason = r),
                                    child: Container(
                                      height: 38,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                      ),
                                      alignment: Alignment.center,
                                      child: Text(
                                        r,
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: on
                                              ? Nx.red
                                              : const Color(0xFF3F3F46),
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                            const SizedBox(height: 10),
                            const Text(
                              'The student will see this reason and can fix and resubmit.',
                              style: TextStyle(fontSize: 12, color: Nx.muted),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (_decided != null || v['status'] != 'pending') ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: (_decided ?? v['status']) == 'approved'
                              ? Nx.greenSoft
                              : Nx.redSoft,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          (_decided ?? v['status']) == 'approved'
                              ? 'Driver approved. $_first can now offer rides.'
                              : 'Rejected: ${_reason ?? v['reject_title'] ?? '-'}. $_first has been notified.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: (_decided ?? v['status']) == 'approved'
                                ? Nx.green
                                : Nx.red,
                          ),
                        ),
                      ),
                    ],
                  ],
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: Color(0xFFECECEE))),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: _pending
                ? Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _busy ? null : _reject,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Nx.red,
                            minimumSize: const Size.fromHeight(52),
                            side: const BorderSide(
                              color: Color(0xFFFBD5D5),
                              width: 1.5,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            textStyle: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          child: Text(_rejecting ? 'Confirm reject' : 'Reject'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton(
                          onPressed: _allChecked && !_busy ? _approve : null,
                          style: nxPrimaryButton(background: Nx.green),
                          child: _busy
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text('Approve driver'),
                        ),
                      ),
                    ],
                  )
                : SizedBox(
                    height: 52,
                    child: ElevatedButton(
                      onPressed: () =>
                          Navigator.of(context).pop(_decided != null),
                      style: nxPrimaryButton(background: Nx.purpleDark),
                      child: const Text('Done'),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  /// Who owns the car, with Call / WhatsApp when it is a family member's car.
  Widget _ownerCard(
    String student,
    String relation,
    String ownerLabel,
    String? ownerName,
    String? ownerPhone,
  ) {
    final hasGeran = _field('vehicle_doc_path') != null;
    final self = relation == 'self';
    final fatherMatch =
        relation == 'father' &&
        ownerName != null &&
        _fatherNameMatches(student, ownerName);

    Widget row(String k, String val) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(
              k,
              style: const TextStyle(fontSize: 13, color: Nx.muted),
            ),
          ),
          Expanded(
            child: Text(
              val,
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

    Widget hint(IconData icon, Color color, Color bg, String text) => Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 12.5, color: color, height: 1.4),
            ),
          ),
        ],
      ),
    );

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: Nx.cardBox(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Car owner',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: Nx.ink,
            ),
          ),
          row(
            'Owner',
            self ? '$student (applicant)' : (ownerName ?? ownerLabel),
          ),
          if (!self && ownerName != null) row('Relation', ownerLabel),
          if (!self && ownerPhone != null) row('Phone', ownerPhone),
          if (!hasGeran)
            hint(
              Icons.error_outline,
              Nx.red,
              Nx.redSoft,
              'No geran or MyJPJ screenshot. This request was sent before ownership proof was required. Ask the student to submit again.',
            )
          else if (self)
            hint(
              Icons.info_outline,
              Nx.blue,
              Nx.blueSoft,
              'Check that the owner name on the geran matches the licence, and the plate is ${v['registration_number'] ?? '-'}.',
            )
          else if (fatherMatch)
            hint(
              Icons.check_circle_outline,
              Nx.green,
              Nx.greenSoft,
              "The father's name appears in the applicant's name. Check that the geran shows $ownerName and plate ${v['registration_number'] ?? '-'}.",
            )
          else if (ownerName == null)
            hint(
              Icons.info_outline,
              Nx.blue,
              Nx.blueSoft,
              "The car belongs to the student's ${ownerLabel.toLowerCase()}. Check that the plate on the grant is ${v['registration_number'] ?? '-'} and the model matches.",
            )
          else
            hint(
              Icons.phone_in_talk_outlined,
              Nx.amber,
              Nx.amberSoft,
              'Check that the geran shows $ownerName and plate ${v['registration_number'] ?? '-'}. The student said the owner allows them to use the car. If unsure, call or WhatsApp the owner to confirm.',
            ),
          if (!self && ownerPhone != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () =>
                        launchUrl(Uri(scheme: 'tel', path: ownerPhone)),
                    icon: const Icon(Icons.call_outlined, size: 18),
                    label: const Text('Call'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => launchUrl(
                      Uri.parse('https://wa.me/${_waNumber(ownerPhone)}'),
                      mode: LaunchMode.externalApplication,
                    ),
                    icon: const Icon(Icons.chat_outlined, size: 18),
                    label: const Text('WhatsApp'),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// [pdf]: the grant was uploaded as a PDF, opened in another app.
  Widget _doc(String label, String? url, {bool pdf = false}) => GestureDetector(
    onTap: () => pdf && url != null
        ? launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication)
        : _zoom(label, url),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          height: 96,
          width: double.infinity,
          decoration: BoxDecoration(
            color: const Color(0xFFF4F4F5),
            borderRadius: BorderRadius.circular(12),
          ),
          clipBehavior: Clip.antiAlias,
          child: url == null
              ? const Center(child: Nx3d(NxIcons.doc, size: 40))
              : pdf
              ? const Center(
                  child: Icon(
                    Icons.picture_as_pdf_outlined,
                    size: 40,
                    color: Nx.red,
                  ),
                )
              : Image.network(
                  url,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) =>
                      const Icon(Icons.broken_image_outlined),
                ),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: Nx.ink,
          ),
        ),
        Text(
          pdf ? 'Tap to open' : 'Tap to zoom',
          style: const TextStyle(fontSize: 11, color: Nx.muted),
        ),
      ],
    ),
  );
}
