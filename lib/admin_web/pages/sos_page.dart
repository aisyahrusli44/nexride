import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../features/admin/screens/admin_sos_screen.dart' show sosCar;
import '../constants/upsi_contacts.dart';
import '../services/admin_session.dart';
import '../services/ride_record_service.dart';
import '../theme/admin_theme.dart';
import '../widgets/admin_layout.dart';
import '../widgets/common.dart';

String _s(dynamic v) => v?.toString().trim() ?? '';

String _tel(String phone) => 'tel:${phone.replaceAll(RegExp(r'[^\d+]'), '')}';

class SosPage extends StatefulWidget {
  const SosPage({super.key, required this.id});

  final String id;

  @override
  State<SosPage> createState() => _SosPageState();
}

class _SosPageState extends State<SosPage> {
  final _session = AdminSession.instance;
  final _note = TextEditingController();
  Map<String, dynamic>? _a;
  RideRecord? _record;
  String? _recordError;
  bool _loading = true;
  bool _busy = false;
  Map<String, dynamic>? _alerted; // admin_sos_deliveries (item 52 · Part 5)

  bool get _active => _a?['status'] == 'active';
  String get _studentId => _s(_a?['student_id']);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      for (final status in ['active', 'handled']) {
        final list = await _session.service.listSos(status: status);
        final hit = list.where((a) => a['id'].toString() == widget.id);
        if (hit.isNotEmpty) {
          _a = hit.first;
          break;
        }
      }
    } catch (e) {
      if (mounted) {
        wError(context, 'Could not load the alert. ${wErrorText(e)}');
      }
    }
    final rideId = _s(_a?['ride_id']);
    if (rideId.isNotEmpty) {
      try {
        _record = await RideRecordService().load(rideId);
      } catch (e) {
        _recordError = 'Could not load the ride record. ${wErrorText(e)}';
      }
    }
    try {
      final r = await Supabase.instance.client.rpc(
        'admin_sos_deliveries',
        params: {'p_sos': widget.id},
      );
      _alerted = Map<String, dynamic>.from(r as Map);
    } catch (e) {
      debugPrint('admin_sos_deliveries: $e');
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _open(String uri) async {
    if (uri == 'tel:') {
      wError(context, 'No phone number saved.');
      return;
    }
    final ok = await launchUrl(Uri.parse(uri));
    if (!ok && mounted) wError(context, 'Could not open $uri.');
  }

  Future<void> _handle() async {
    final note = _note.text.trim();
    if (note.isEmpty) {
      wError(context, 'Write a short handling note first.');
      return;
    }
    setState(() => _busy = true);
    try {
      await _session.service.handleSos(widget.id, note, who: _name);
      await _session.refresh();
      if (!mounted) return;
      wSuccess(context, 'SOS alert marked as handled.');
      wGo(context, AdminRoutes.sosList);
    } catch (e) {
      if (mounted) wError(context, 'Could not save. ${wErrorText(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The person who pressed SOS, from the ride record (has the email).
  RecordPerson? get _presser {
    final r = _record;
    if (r == null) return null;
    if (r.driver?.id == _studentId) return r.driver;
    for (final p in r.riders) {
      if (p.id == _studentId) return p;
    }
    return null;
  }

  bool get _presserIsDriver =>
      _a?['driver_id'] != null && _s(_a?['driver_id']) == _studentId;

  String get _name =>
      _s(_a?['student_name']).isEmpty ? 'Student' : _s(_a?['student_name']);

  @override
  Widget build(BuildContext context) {
    final a = _a;
    final sent = wParse(a?['created_at']);
    return AdminPage(
      route: AdminRoutes.sos(widget.id),
      crumbs: [
        const Crumb('SOS alerts', AdminRoutes.sosList),
        Crumb(_a == null ? 'SOS alert' : _name),
      ],
      children: [
        WPageHeader(
          title: 'SOS alert',
          titleTrailing: a == null
              ? null
              : _active
              ? WBadge('Active · ${_minutes(a['created_at'])}', Tone.danger)
              : const WBadge('Handled', Tone.success),
          description: a == null
              ? 'Someone pressed SOS during a ride.'
              : '$_name pressed SOS during a ride on '
                    '${sent == null ? '-' : wShortDate(sent)} at ${wTime(sent)}.',
          actions: [
            WButton(
              'Back',
              icon: Icons.arrow_back_rounded,
              kind: WButtonKind.secondary,
              onPressed: () => wGo(context, AdminRoutes.sosList),
            ),
          ],
        ),
        if (_loading)
          const WCard(child: WLoading())
        else if (a == null)
          const WCard(
            child: WEmpty(
              'This SOS alert was not found.',
              icon: Icons.search_off_rounded,
            ),
          )
        else
          WSplit(
            minSide: 330,
            main: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: W.gap,
              children: [_person(a), _rideRecord(a)],
            ),
            side: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: W.gap,
              children: [_contactAlerted(), _calls(a), _security(), _noteCard(a)],
            ),
          ),
      ],
    );
  }

  /// "4 min", "2 h", "3 days"
  String _minutes(dynamic v) {
    final t = wParse(v);
    if (t == null) return '';
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 60) return '${d.inMinutes < 1 ? 1 : d.inMinutes} min';
    if (d.inHours < 24) return '${d.inHours} h';
    return '${d.inDays} days';
  }

  // ----------------------------------------------------------------- person
  Widget _person(Map<String, dynamic> a) {
    final phone = _s(a['student_phone']);
    final matric = _presser?.matric ?? '';
    final sent = wParse(a['created_at']);
    final contact = [
      _s(a['contact_name']),
      _s(a['contact_relationship']),
      _s(a['contact_phone']),
    ].where((x) => x.isNotEmpty).join(' · ');
    final details = <(String, String)>[
      ('SOS sent', sent == null ? '-' : '${wShortDate(sent)} · ${wTime(sent)}'),
      ('Contact told', contact.isEmpty ? 'No contact saved' : contact),
      (
        'Ride status',
        _record?.status ?? (_s(a['ride_id']).isEmpty ? 'No ride' : '-'),
      ),
    ];
    return WCard(
      header: Row(
        children: [
          WAvatar(_name, size: 44, tint: (W.dangerBg, W.danger), ring: true),
          const SizedBox(width: 14),
          Expanded(
            child: WTwoLine(
              _name,
              [
                _presserIsDriver ? 'Driver' : 'Passenger',
                if (matric.isNotEmpty) matric,
                phone.isEmpty ? 'No phone saved' : phone,
              ].join(' · '),
              titleSize: 15,
              weight: FontWeight.w600,
            ),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, c) {
          final cols = c.maxWidth < 520 ? 2 : 4;
          final w = (c.maxWidth - 16 * (cols - 1)) / cols;
          return Wrap(
            spacing: 16,
            runSpacing: 14,
            children: [
              for (final d in details)
                SizedBox(
                  width: w,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(d.$1, style: W.tiny),
                      const SizedBox(height: 3),
                      Text(
                        d.$2,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: W.ink,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  // ------------------------------------------------------------ ride record
  Widget _rideRecord(Map<String, dynamic> a) {
    final r = _record;
    final rideId = _s(a['ride_id']);

    if (r == null) {
      return WCard(
        title: 'Ride record',
        subtitle: rideId.isEmpty
            ? 'No ride linked to this SOS'
            : 'Saved for safety',
        child: _recordError != null
            ? WResultBox(_recordError!, success: false)
            : WEmpty(
                rideId.isEmpty
                    ? 'The student pressed SOS outside a ride.'
                    : 'Ride details not found.',
                icon: Icons.directions_car_outlined,
              ),
      );
    }

    final sent = wParse(a['created_at']);
    final driver = r.driver;
    final v = r.vehicle;
    final carLine = v != null
        ? [v.model, v.colour].where((x) => x.isNotEmpty).join(' · ')
        : sosCar(a);
    final driverName =
        driver?.name ??
        (_s(a['driver_name']).isEmpty ? '-' : _s(a['driver_name']));
    final driverPhone = driver?.phone.isNotEmpty == true
        ? driver!.phone
        : _s(a['driver_phone']);

    return WCard(
      title: 'Ride record',
      subtitle: 'Saved for safety',
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // DATE · RIDE STARTED · SOS PRESSED
          Container(
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: W.divider)),
            ),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _cell(
                    'Date',
                    wShortDate(
                      r.startedAt ?? r.departure ?? sent ?? DateTime.now(),
                    ),
                  ),
                  const VerticalDivider(width: 1, color: W.divider),
                  _cell(
                    'Ride started',
                    r.startedAt != null
                        ? wTime(r.startedAt)
                        : 'Not started (${wTime(r.departure)})',
                  ),
                  const VerticalDivider(width: 1, color: W.divider),
                  _cell('SOS pressed', wTime(sent), color: W.danger),
                ],
              ),
            ),
          ),

          // Route | driver + car
          Padding(
            padding: const EdgeInsets.all(18),
            child: LayoutBuilder(
              builder: (context, c) {
                final route = _route(r.pickup, r.destination);
                final people = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 14,
                  children: [
                    Row(
                      children: [
                        WAvatar(driverName, index: 1, size: 34),
                        const SizedBox(width: 10),
                        Expanded(
                          child: WTwoLine(
                            '$driverName · Driver'
                            '${_presserIsDriver ? ' · pressed SOS' : ''}',
                            [
                              driver?.matric ?? '',
                              driverPhone,
                            ].where((x) => x.isNotEmpty).join(' · '),
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        const WIconSquare(Icons.directions_car_outlined),
                        const SizedBox(width: 10),
                        Expanded(
                          child: WTwoLine(
                            carLine.isEmpty ? '-' : carLine,
                            (v?.plate ?? '').isEmpty ? '' : v!.plate,
                          ),
                        ),
                      ],
                    ),
                  ],
                );
                if (c.maxWidth < 480) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [route, const SizedBox(height: 18), people],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: route),
                    const SizedBox(width: 20),
                    Expanded(child: people),
                  ],
                );
              },
            ),
          ),

          // Riders
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
            child: WCaption('Passengers in this car (${r.riders.length})'),
          ),
          Container(
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: W.divider)),
            ),
            child: WTable(
              minWidth: 480,
              empty: 'No accepted passengers on this ride.',
              columns: const [
                WColumn('Passenger', flex: 5),
                WColumn('Phone', flex: 3),
                WColumn('Picked up at', flex: 4),
              ],
              rows: [
                for (var i = 0; i < r.riders.length; i++)
                  _riderRow(r.riders[i], i, r.pickup),
              ],
            ),
          ),
          if (!r.complete)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
              child: WInfoBox(
                icon: Icons.info_outline_rounded,
                child: const Text(
                  'Matric numbers need supabase/admin_ride_record.sql. '
                  'Showing what the tables allow for now.',
                ),
              ),
            ),
          Container(
            margin: const EdgeInsets.only(top: 12),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            decoration: const BoxDecoration(
              color: W.tableHead,
              border: Border(top: BorderSide(color: W.divider)),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.lock_outline_rounded, size: 14, color: W.muted),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Students agreed at sign-up that ride details (who, car, '
                    'pickup, destination, date and time) are recorded for '
                    'safety.',
                    style: TextStyle(fontSize: 12, color: W.muted, height: 1.4),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _cell(String label, String value, {Color color = W.ink}) => Expanded(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          WCaption(label),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _route(String pickup, String destination) {
    Widget dot({required bool solid}) => Container(
      width: 12,
      height: 12,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: solid ? W.plum : Colors.white,
        border: Border.all(color: W.plum, width: 2.5),
      ),
    );
    Widget stop(String caption, String name, bool solid) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: dot(solid: solid),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(caption, style: W.tiny),
              const SizedBox(height: 1),
              Text(name, style: W.strong),
            ],
          ),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        stop('Pickup', pickup, false),
        Padding(
          padding: const EdgeInsets.only(left: 5),
          child: Container(width: 2, height: 16, color: W.border),
        ),
        stop('Destination', destination, true),
      ],
    );
  }

  WTableRow _riderRow(RecordPerson p, int i, String pickup) {
    final pressed = p.id == _studentId;
    return WTableRow(
      color: pressed ? W.dangerRow : null,
      cells: [
        Row(
          children: [
            pressed
                ? WAvatar(p.name, tint: (W.dangerBg, W.danger))
                : WAvatar(p.name, index: i),
            const SizedBox(width: 10),
            Flexible(child: WTwoLine(p.name, p.matric)),
            if (pressed) ...[
              const SizedBox(width: 8),
              const WBadge('Pressed SOS', Tone.danger),
            ],
          ],
        ),
        WCell(p.phone.isEmpty ? '-' : p.phone),
        WCell(pickup),
      ],
    );
  }

  // -------------------------------------------------------- emergency calls
  Widget _calls(Map<String, dynamic> a) {
    final student = _s(a['student_phone']);
    final driver = _record?.driver?.phone.isNotEmpty == true
        ? _record!.driver!.phone
        : _s(a['driver_phone']);
    return WCard(
      title: 'Emergency calls',
      subtitle: 'Call the student or driver first',
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          _callRow(
            'Student · $_name',
            student.isEmpty ? 'No phone saved' : student,
            () => _open(_tel(student)),
            first: true,
          ),
          if (!_presserIsDriver)
            _callRow(
              'Driver · ${_s(a['driver_name']).isEmpty ? '-' : _s(a['driver_name'])}',
              driver.isEmpty ? 'No phone saved' : driver,
              () => _open(_tel(driver)),
            ),
          _callRow(
            'Police / ambulance',
            '999',
            () => _open(UpsiSecurity.emergency.uri),
            red: true,
          ),
        ],
      ),
    );
  }

  Widget _callRow(
    String title,
    String number,
    VoidCallback onCall, {
    bool red = false,
    bool first = false,
  }) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
    decoration: BoxDecoration(
      border: first ? null : const Border(top: BorderSide(color: W.divider)),
    ),
    child: Row(
      children: [
        Expanded(child: WTwoLine(title, number)),
        const SizedBox(width: 10),
        WButton(
          'Call',
          icon: Icons.phone_outlined,
          height: 32,
          kind: red ? WButtonKind.red : WButtonKind.secondary,
          onPressed: onCall,
        ),
      ],
    ),
  );

  // ----------------------------------------------------------- UPSI security
  Widget _security() => WCard(
    title: 'UPSI Security',
    subtitle: 'Bahagian Keselamatan · call the campus nearest the student',
    padding: EdgeInsets.zero,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _callRow(
          UpsiSecurity.hotlineKsajs.label,
          UpsiSecurity.hotlineKsajs.display,
          () => _open(UpsiSecurity.hotlineKsajs.uri),
          red: true,
          first: true,
        ),
        _callRow(
          UpsiSecurity.hotlineKsas.label,
          UpsiSecurity.hotlineKsas.display,
          () => _open(UpsiSecurity.hotlineKsas.uri),
          red: true,
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: W.divider)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              for (final c in [
                UpsiSecurity.officeKsajs,
                UpsiSecurity.officeKsas,
                UpsiSecurity.email,
              ])
                Row(
                  children: [
                    SizedBox(width: 100, child: Text(c.label, style: W.small)),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: WLink(c.display, onTap: () => _open(c.uri)),
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 4),
              const WInfoBox(
                icon: Icons.warning_amber_rounded,
                warning: true,
                child: Text(
                  'NexRide admin is not an emergency service. If the student '
                  'is in danger, call 999 or UPSI Security first.',
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  // ----------------------------------------------------------- handling note
  // ------------------------------------------------ Emergency Contact Alerted
  Widget _contactAlerted() {
    final d = _alerted;
    if (d == null) return const SizedBox.shrink();
    final c = Map<String, dynamic>.from((d['contact'] as Map?) ?? const {});
    final list = ((d['deliveries'] as List?) ?? const [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final alert = Map<String, dynamic>.from((d['alert'] as Map?) ?? const {});
    final rel = _s(c['relationship']);
    final who = [_s(c['name']), if (rel.isNotEmpty) rel].where((e) => e.isNotEmpty).join(' · ');
    final safe = wParse(alert['safe_at']);
    return WCard(
      title: 'Emergency Contact Alerted',
      subtitle: who.isEmpty ? 'No Emergency Contact saved' : '$who · by SMS',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!list.any((x) => _s(x['channel']) != 'admin'))
            const Text('No SMS recorded yet.', style: TextStyle(color: W.muted, fontSize: 13))
          else
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final x in list.where((x) => _s(x['channel']) != 'admin'))
                  Tooltip(
                    message: _s(x['detail']),
                    child: WBadge(
                      '${x['kind'] == 'safe' ? "I'm Safe · " : ''}SMS · ${switch (_s(x['status'])) {
                        'sent' => 'Sent ${wAgoShort(x['created_at'])}',
                        'opened' => 'SMS App Opened ${wAgoShort(x['created_at'])}',
                        _ => 'Failed',
                      }}',
                      switch (_s(x['status'])) {
                        'sent' => Tone.success,
                        'opened' => Tone.warning,
                        _ => Tone.danger,
                      },
                    ),
                  ),
              ],
            ),
          if (safe != null) ...[
            const SizedBox(height: 10),
            Text("Student tapped I'm Safe ${wAgoShort(alert['safe_at'])}.",
                style: const TextStyle(color: W.success, fontSize: 13, fontWeight: FontWeight.w600)),
          ] else if (_active && wParse(alert['live_at']) != null) ...[
            const SizedBox(height: 10),
            Text('Live location updated ${wAgoShort(alert['live_at'])}.',
                style: const TextStyle(color: W.text2, fontSize: 13)),
          ],
        ],
      ),
    );
  }

  Widget _noteCard(Map<String, dynamic> a) => WCard(
    title: 'Handling note',
    subtitle: _active
        ? 'What happened and what you did'
        : 'Handled ${wAgoShort(a['handled_at']).toLowerCase()}',
    child: _active
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              TextField(
                controller: _note,
                minLines: 3,
                maxLines: 3,
                maxLength: 500,
                style: const TextStyle(fontSize: 13.5, color: W.ink),
                decoration: wInputDecoration(
                  hint:
                      'e.g. Called student, she is safe. Driver stopped for petrol.',
                ),
              ),
              WButton(
                'Mark as handled',
                icon: Icons.check_rounded,
                kind: WButtonKind.success,
                expand: true,
                busy: _busy,
                onPressed: _handle,
              ),
            ],
          )
        : WResultBox(
            _s(a['admin_note']).isEmpty
                ? 'Handled. No note was written.'
                : _s(a['admin_note']),
          ),
  );
}
