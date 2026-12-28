import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../services/admin_service.dart';
import '../widgets/admin_widgets.dart';

/// UPSI Security Division (Bahagian Keselamatan) office line.
const upsiSecurityPhone = '+6054506810';

String _s(dynamic v) => v?.toString().trim() ?? '';

String sosRoute(Map<String, dynamic> a) {
  final p = _s(a['pickup']);
  final d = _s(a['destination']);
  if (p.isEmpty && d.isEmpty) {
    return a['ride_id'] == null ? 'No ride linked' : 'Ride details not found';
  }
  return '${p.isEmpty ? '-' : p} → ${d.isEmpty ? '-' : d}';
}

String sosCar(Map<String, dynamic> a) {
  final v = a['vehicle'];
  if (v is! Map) return '';
  String pick(List<String> keys) {
    for (final k in keys) {
      final x = _s(v[k]);
      if (x.isNotEmpty) return x;
    }
    return '';
  }

  final model = pick(['model', 'vehicle_model', 'make_model', 'brand']);
  final colour = pick(['colour', 'color', 'vehicle_colour', 'vehicle_color']);
  final plate = pick([
    'plate_number',
    'registration_number',
    'plate',
    'car_plate',
    'vehicle_plate',
  ]);
  return [model, colour, plate].where((x) => x.isNotEmpty).join(' · ');
}

// ===========================================================================
// Red banner on the Dashboard
// ===========================================================================

class AdminSosBanner extends StatelessWidget {
  const AdminSosBanner({super.key, required this.alert, required this.onTap});

  final Map<String, dynamic> alert;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final name = _s(alert['student_name']).isEmpty
        ? 'Student'
        : _s(alert['student_name']);
    final route = sosRoute(alert);
    final ago = adminAgo(alert['created_at']).toLowerCase();
    final sub = route == 'No ride linked' ? 'Sent $ago' : '$route · Sent $ago';

    return Semantics(
      button: true,
      label: 'Active SOS from $name. Open',
      excludeSemantics: true,
      child: Material(
        color: Nx.red,
        borderRadius: BorderRadius.circular(16),
        elevation: 4,
        shadowColor: Nx.red.withValues(alpha: 0.4),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text(
                    'SOS',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.5,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Active SOS · $name',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Color(0xFFFEE2E2),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Text(
                    'Open',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Nx.red,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ===========================================================================
// SOS alert details: who, where, call, mark as handled
// ===========================================================================

class AdminSosScreen extends StatefulWidget {
  const AdminSosScreen({super.key, required this.alert});

  final Map<String, dynamic> alert;

  @override
  State<AdminSosScreen> createState() => _AdminSosScreenState();
}

class _AdminSosScreenState extends State<AdminSosScreen> {
  final _service = AdminService();
  final _note = TextEditingController();
  bool _busy = false;

  Map<String, dynamic> get a => widget.alert;
  bool get _active => a['status'] == 'active';

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _call(String phone) async {
    final p = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    if (p.isEmpty) return;
    await launchUrl(Uri(scheme: 'tel', path: p));
  }

  Future<void> _openMap(double lat, double lng) async {
    await launchUrl(
      Uri.https('www.google.com', '/maps/search/', {
        'api': '1',
        'query': '$lat,$lng',
      }),
      mode: LaunchMode.externalApplication,
    );
  }

  Future<void> _handle() async {
    final note = _note.text.trim();
    if (note.isEmpty) {
      showAppSnack(context, 'Write a short note first.', success: false);
      return;
    }
    setState(() => _busy = true);
    try {
      await _service.handleSos(
        a['id'].toString(),
        note,
        who: a['student_name']?.toString(),
      );
      if (!mounted) return;
      nxSuccess(context, 'SOS marked as handled.');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        debugPrint('Could not save: $e');
        showAppSnack(
          context,
          'Could not save. Please try again.',
          success: false,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = _s(a['student_name']).isEmpty
        ? 'Student'
        : _s(a['student_name']);
    final phone = _s(a['student_phone']);
    final isDriver =
        a['driver_id'] != null &&
        a['driver_id'].toString() == a['student_id']?.toString();
    final driverName = _s(a['driver_name']);
    final driverPhone = isDriver ? '' : _s(a['driver_phone']);
    final car = sosCar(a);
    final contact = [
      _s(a['contact_name']),
      _s(a['contact_relationship']),
      _s(a['contact_phone']),
    ].where((x) => x.isNotEmpty).join(' · ');
    final sent = DateTime.tryParse(_s(a['created_at']))?.toLocal();
    final lat = (a['lat'] as num?)?.toDouble();
    final lng = (a['lng'] as num?)?.toDouble();

    final rows = <(String, String)>[
      (
        'Sent',
        sent == null
            ? '-'
            : '${nxFriendlyDateTime(sent)} · ${adminAgo(a['created_at'])}',
      ),
      ('Ride', sosRoute(a)),
      if (!isDriver && driverName.isNotEmpty)
        (
          'Driver',
          driverPhone.isEmpty ? driverName : '$driverName · $driverPhone',
        ),
      if (car.isNotEmpty) ('Car', car),
      ('Emergency Contact', contact.isEmpty ? 'None saved' : contact),
      (
        'Location',
        lat == null || lng == null
            ? 'Not shared'
            : '${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}',
      ),
    ];

    return Scaffold(
      backgroundColor: Nx.page,
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          AdminHeader(
            title: 'SOS Alert',
            showBack: true,
            subtitle: _active
                ? 'Someone pressed SOS during a ride.'
                : 'This alert has been handled.',
          ),
          Transform.translate(
            offset: const Offset(0, -24),
            child: Padding(
              padding: AdminDesktop.pagePadding(context),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: Nx.cardBox().copyWith(
                      border: Border.all(
                        color: _active
                            ? const Color(0xFFFECACA)
                            : const Color(0xFFBBF7D0),
                        width: 2,
                      ),
                    ),
                    child: Row(
                      children: [
                        NxAvatar(
                          name: name,
                          size: 48,
                          color: Nx.red,
                          background: Nx.redSoft,
                        ),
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
                                '${isDriver ? 'Driver' : 'Passenger'} · ${phone.isEmpty ? 'No phone saved' : phone}',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: Nx.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        _active
                            ? const NxPill(
                                'Active',
                                color: Nx.red,
                                background: Nx.redSoft,
                              )
                            : const NxPill(
                                'Handled',
                                color: Nx.green,
                                background: Nx.greenSoft,
                              ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    decoration: Nx.cardBox(),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        for (var i = 0; i < rows.length; i++) ...[
                          if (i > 0) const Divider(height: 1, color: Nx.line),
                          _kv(rows[i].$1, rows[i].$2),
                        ],
                      ],
                    ),
                  ),
                  if (lat != null && lng != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => _openMap(lat, lng),
                        style: TextButton.styleFrom(foregroundColor: Nx.purple),
                        icon: const Icon(Icons.map_outlined, size: 18),
                        label: const Text('Open location in Google Maps'),
                      ),
                    ),
                  if (_active) ...[
                    const SizedBox(height: 8),
                    const NxSectionTitle('Act now'),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 52,
                      child: ElevatedButton.icon(
                        onPressed: phone.isEmpty ? null : () => _call(phone),
                        style: nxPrimaryButton(background: Nx.purple),
                        icon: const Icon(Icons.call_rounded, size: 20),
                        label: const Text('Call Passenger'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 52,
                      child: ElevatedButton.icon(
                        onPressed: _s(a['contact_phone']).isEmpty
                            ? null
                            : () => _call(_s(a['contact_phone'])),
                        style: nxPrimaryButton(background: Nx.red),
                        icon: const Icon(Icons.contact_phone_rounded, size: 20),
                        label: Text(_s(a['contact_name']).isEmpty
                            ? 'Call Emergency Contact'
                            : 'Call Emergency Contact · ${_s(a['contact_name'])}',
                            overflow: TextOverflow.ellipsis),
                      ),
                    ),
                    if (a['safe_at'] != null) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Nx.greenSoft,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          'Passenger Marked Safe ${adminAgo(a['safe_at']).toLowerCase()}. Write a note and Mark as Handled.',
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Nx.green),
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: _outline(
                            'Call driver',
                            Icons.directions_car_outlined,
                            driverPhone,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _outline(
                            'UPSI security',
                            Icons.shield_outlined,
                            upsiSecurityPhone,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _outline(
                      'Call 999 (police / ambulance)',
                      Icons.local_police_outlined,
                      '999',
                      color: Nx.red,
                      border: const Color(0xFFFECACA),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Nx.amberSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Text(
                        'NexRide admin is not an emergency service. If the student is in danger, call 999 or UPSI security first.',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: Color(0xFF713F12),
                          height: 1.45,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const NxSectionTitle('After it is safe'),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: Nx.cardBox(),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'Note (what happened, what you did)',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF3F3F46),
                            ),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _note,
                            minLines: 3,
                            maxLines: 4,
                            maxLength: 300,
                            textCapitalization: TextCapitalization.sentences,
                            decoration: InputDecoration(
                              hintText:
                                  'e.g. Called student, she is safe. Driver stopped for petrol.',
                              counterText: '',
                              filled: true,
                              fillColor: Colors.white,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(color: Nx.border),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(
                                  color: Nx.purple,
                                  width: 1.5,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 52,
                      child: ElevatedButton(
                        onPressed: _busy ? null : _handle,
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
                            : const Text('Mark as handled'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'If the driver did something wrong, also go to Reports to warn or suspend them.',
                      style: TextStyle(fontSize: 12, color: Nx.muted),
                    ),
                  ] else ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Nx.greenSoft,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        '${a['safe_at'] != null ? 'Passenger Marked Safe · ' : ''}'
                        '${_s(a['admin_note']).isEmpty ? 'Handled ${adminAgo(a['handled_at']).toLowerCase()}.' : 'Handled ${adminAgo(a['handled_at']).toLowerCase()} · ${_s(a['admin_note'])}'}',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: Nx.green,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _kv(String k, String v) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 104,
          child: Text(k, style: const TextStyle(fontSize: 13, color: Nx.muted)),
        ),
        Expanded(
          child: Text(
            v,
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

  Widget _outline(
    String label,
    IconData icon,
    String phone, {
    Color color = Nx.ink,
    Color border = Nx.border,
  }) => SizedBox(
    height: 50,
    child: OutlinedButton.icon(
      onPressed: phone.isEmpty ? null : () => _call(phone),
      style: OutlinedButton.styleFrom(
        foregroundColor: color,
        backgroundColor: Colors.white,
        side: BorderSide(color: border, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      ),
      icon: Icon(icon, size: 18),
      label: Text(label),
    ),
  );
}
