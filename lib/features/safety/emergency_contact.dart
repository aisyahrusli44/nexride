import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/push/push_service.dart';
import '../../core/theme/nexride_ui.dart';
import '../../core/widgets/nx_snackbar.dart';
import '../authentication/screens/login_screen.dart';
import '../tracking/services/tracking_service.dart';
import '../../core/utils/text_format.dart';

// ===========================================================================
// Emergency contact: saved number, check, phone format
// ===========================================================================

class EmergencyContact {
  const EmergencyContact(this.name, this.phone);
  final String name;
  final String phone;
}

EmergencyContact? _cached;

/// The student's emergency contact, or null if not added yet.
Future<EmergencyContact?> loadEmergencyContact({bool refresh = false}) async {
  if (_cached != null && !refresh) return _cached;
  final supabase = Supabase.instance.client;
  final uid = supabase.auth.currentUser?.id;
  if (uid == null) return null;
  final p = await supabase
      .from('profiles')
      .select('emergency_contact_name, emergency_contact_phone')
      .eq('id', uid)
      .maybeSingle();
  final phone = p?['emergency_contact_phone']?.toString().trim() ?? '';
  if (phone.isEmpty) return _cached = null;
  final name = p?['emergency_contact_name']?.toString().trim() ?? '';
  return _cached = EmergencyContact(
    name.isEmpty ? 'Emergency contact' : name,
    phone,
  );
}

/// "012-345 6789" → "0123456789". Keeps a leading +.
String cleanPhone(String s) {
  final t = s.trim();
  final digits = t.replaceAll(RegExp(r'[^0-9]'), '');
  return t.startsWith('+') ? '+$digits' : digits;
}

/// Malaysian mobile or landline: 01x / 03-09 / +60.
bool isValidMyPhone(String s) =>
    RegExp(r'^(\+?60|0)\d{8,10}$').hasMatch(cleanPhone(s));

/// Call after sign-in. If the student has no emergency contact yet,
/// opens the setup screen and does not let them continue without it.
Future<void> ensureEmergencyContact(BuildContext context) async {
  EmergencyContact? c;
  try {
    c = await loadEmergencyContact(refresh: true);
  } catch (_) {
    return; // Offline: do not lock the student out. We ask again next time.
  }
  if (c != null || !context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => const EmergencyContactScreen(required: true),
    ),
  );
}

// ===========================================================================
// Setup / edit screen
// ===========================================================================

class EmergencyContactScreen extends StatefulWidget {
  const EmergencyContactScreen({super.key, this.required = false});

  /// true = shown after sign-in; cannot be closed until a number is saved.
  final bool required;

  @override
  State<EmergencyContactScreen> createState() => _EmergencyContactScreenState();
}

class _EmergencyContactScreenState extends State<EmergencyContactScreen> {
  static const _relations = [
    'Mother',
    'Father',
    'Sibling',
    'Guardian',
    'Friend',
  ];

  final _supabase = Supabase.instance.client;
  final _name = TextEditingController();
  final _phone = TextEditingController();
  String? _phoneError;
  String? _nameError;
  String? _myPhone;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _prefill();
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _prefill() async {
    final uid = _supabase.auth.currentUser?.id;
    if (uid == null) return;
    try {
      final p = await _supabase
          .from('profiles')
          .select('phone, emergency_contact_name, emergency_contact_phone')
          .eq('id', uid)
          .maybeSingle();
      if (!mounted) return;
      _myPhone = p?['phone']?.toString();
      if (_name.text.isEmpty) {
        _name.text = p?['emergency_contact_name']?.toString() ?? '';
      }
      if (_phone.text.isEmpty) {
        _phone.text = p?['emergency_contact_phone']?.toString() ?? '';
      }
      setState(() {});
    } catch (_) {}
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final phone = cleanPhone(_phone.text);
    setState(() {
      _nameError = name.isEmpty ? 'Enter a name or pick one above.' : null;
      _phoneError = !isValidMyPhone(phone)
          ? 'Enter a valid Malaysian number, e.g. 012-345 6789.'
          : (_myPhone != null && cleanPhone(_myPhone!) == phone)
          ? 'This is your own number. Use someone who can help you.'
          : null;
    });
    if (_nameError != null || _phoneError != null) return;

    final uid = _supabase.auth.currentUser?.id;
    if (uid == null) return;
    setState(() => _saving = true);
    try {
      await _supabase
          .from('profiles')
          .update({
            'emergency_contact_name': name,
            'emergency_contact_phone': phone,
          })
          .eq('id', uid);
      _cached = EmergencyContact(name, phone);
      if (mounted) {
        showAppSnack(context, 'Emergency contact saved successfully.');
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        debugPrint('Save emergency contact failed: $e');
        showAppSnack(
          context,
          'Could not save. Check your connection and try again.',
          success: false,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _logout() async {
    await PushService.instance.unregister();
    await _supabase.auth.signOut();
    _cached = null;
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !widget.required,
      child: Scaffold(
        backgroundColor: Nx.page,
        body: ListView(
          padding: EdgeInsets.zero,
          children: [
            NxPageHeader(
              title: 'Emergency Contact',
              showBack: !widget.required,
              subtitle: widget.required
                  ? 'Required before you use NexRide.'
                  : 'Who gets your live location from SOS.',
            ),
            Transform.translate(
              offset: const Offset(0, -24),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: Nx.cardBox(),
                      child: const Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          NxTint(
                            icon: Icons.sos,
                            color: Nx.red,
                            background: Nx.redSoft,
                            size: 44,
                            iconSize: 22,
                            radius: 12,
                          ),
                          SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Why we need this',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: Nx.ink,
                                  ),
                                ),
                                SizedBox(height: 4),
                                Text(
                                  'When you press SOS during a ride, you can send this person your live location. '
                                  'It is also used when you share your trip.',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: Nx.subtle,
                                    height: 1.45,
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
                            'Who is it?',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: Nx.ink,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final r in _relations)
                                ChoiceChip(
                                  label: Text(r),
                                  selected: _name.text.trim() == r,
                                  onSelected: (_) => setState(() {
                                    _name.text = r;
                                    _nameError = null;
                                  }),
                                  selectedColor: Nx.purpleSoft,
                                  labelStyle: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: _name.text.trim() == r
                                        ? Nx.purple
                                        : Nx.subtle,
                                  ),
                                  side: BorderSide(
                                    color: _name.text.trim() == r
                                        ? Nx.purple
                                        : Nx.border,
                                  ),
                                  showCheckmark: false,
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _name,
                            textCapitalization: TextCapitalization.words,
                            onChanged: (_) => setState(() => _nameError = null),
                            decoration: _input(
                              'Name or relationship',
                              'e.g. Mama, Abang Hafiz',
                              _nameError,
                            ),
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'Phone number',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: Nx.ink,
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _phone,
                            keyboardType: TextInputType.phone,
                            onChanged: (_) =>
                                setState(() => _phoneError = null),
                            onSubmitted: (_) => _save(),
                            decoration: _input(
                              'Phone number',
                              'e.g. 012-345 6789',
                              _phoneError,
                              icon: Icons.call_outlined,
                            ),
                          ),
                          const SizedBox(height: 10),
                          const Text(
                            'Use someone who will answer quickly, like a parent or close friend.',
                            style: TextStyle(fontSize: 12, color: Nx.muted),
                          ),
                        ],
                      ),
                    ),
                    if (widget.required) ...[
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: _saving ? null : _logout,
                        style: TextButton.styleFrom(foregroundColor: Nx.subtle),
                        child: const Text('Log out'),
                      ),
                    ],
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
          ],
        ),
        bottomNavigationBar: NxBottomBar(
          child: ElevatedButton(
            onPressed: _saving ? null : _save,
            style: nxPrimaryButton(),
            child: _saving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Text(widget.required ? 'Save and continue' : 'Save'),
          ),
        ),
      ),
    );
  }

  InputDecoration _input(
    String label,
    String hint,
    String? error, {
    IconData? icon,
  }) => InputDecoration(
    labelText: label,
    hintText: hint,
    errorText: error,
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

// ===========================================================================
// SOS: one round red button → "Emergency help" sheet. Nothing is sent
// until the student picks an option.
// ===========================================================================

/// UPSI campus security office.
const String kUpsiSecurityPhone = '+6054506810';
const String kUpsiSecurityLabel = '05-450 6810 · Campus security office';

/// Opens the "Emergency help" sheet for this ride.
Future<void> startSos(BuildContext context, {String? rideId}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetContext) => _SosSheet(rideId: rideId, parent: context),
  );
}

class _SosSheet extends StatefulWidget {
  const _SosSheet({required this.rideId, required this.parent});

  final String? rideId;
  final BuildContext parent;

  @override
  State<_SosSheet> createState() => _SosSheetState();
}

class _SosSheetState extends State<_SosSheet> {
  bool _sending = false;
  bool _sent = false;
  bool _sharing = false;

  /// Same alert as before: sos_alerts row with the live location + ride.
  Future<void> _alertAdmin() async {
    if (_sending || _sent) return;
    final parent = widget.parent;
    setState(() => _sending = true);
    try {
      final p = await currentPosition(ask: true);
      await TrackingService().sendSos(rideId: widget.rideId, position: p);
      if (mounted) setState(() => _sent = true);
      if (parent.mounted) nxSuccess(parent, 'Admin has been alerted.');
    } catch (_) {
      if (parent.mounted) {
        nxError(parent, 'Alert not sent. Call 999 if you are in danger.');
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _dial(String number) async {
    final ok = await launchUrl(Uri(scheme: 'tel', path: number));
    if (!ok && widget.parent.mounted) {
      nxError(widget.parent, 'Could not open the phone app. Dial $number.');
    }
  }

  /// Sends a Google Maps link of where I am now (plus the ride) to my
  /// emergency contact: WhatsApp chat with them, else SMS, else share sheet.
  Future<void> _shareLocation() async {
    if (_sharing) return;
    final parent = widget.parent;
    setState(() => _sharing = true);
    try {
      EmergencyContact? c;
      try {
        c = await loadEmergencyContact();
      } catch (_) {}
      if (c == null) {
        if (parent.mounted) {
          nxError(parent, 'Add an emergency contact in Profile first.');
        }
        return;
      }
      final p = await currentPosition(ask: true);
      final text = await _tripText(p);
      final digits = cleanPhone(c.phone).replaceAll('+', '');
      final intl = digits.startsWith('0') ? '6$digits' : digits;

      var opened = await launchUrl(
        Uri.parse('https://wa.me/$intl?text=${Uri.encodeComponent(text)}'),
        mode: LaunchMode.externalApplication,
      ).catchError((_) => false);
      if (!opened) {
        opened = await launchUrl(
          Uri(
            scheme: 'sms',
            path: cleanPhone(c.phone),
            queryParameters: {'body': text},
          ),
        ).catchError((_) => false);
      }
      if (!opened) {
        await SharePlus.instance.share(ShareParams(text: text));
      }
    } catch (_) {
      if (parent.mounted) {
        nxError(parent, 'Could not share your location. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  Future<String> _tripText(Position? p) async {
    final lines = <String>['NexRide SOS: I need help during my ride (UPSI).'];
    if (p != null) {
      lines.add(
        'My live location: https://maps.google.com/?q=${p.latitude},${p.longitude}',
      );
    }
    final rideId = widget.rideId;
    if (rideId != null) {
      try {
        final r = await Supabase.instance.client
            .from('rides')
            .select('pickup_location, destination, vehicle_id')
            .eq('id', rideId)
            .maybeSingle();
        if (r != null) {
          lines.add('Ride: ${r['pickup_location']} → ${r['destination']}');
          final vid = r['vehicle_id']?.toString();
          if (vid != null) {
            final v = await Supabase.instance.client
                .from('vehicles')
                .select('vehicle_model, color, registration_number')
                .eq('id', vid)
                .maybeSingle();
            if (v != null) {
              lines.add(
                'Car: ${[v['color'], v['vehicle_model']].whereType<Object>().map((e) => nxCar(e.toString())).join(' ')}'
                ' (${v['registration_number'] == null ? '-' : nxPlate(v['registration_number'].toString())})',
              );
            }
          }
        }
      } catch (_) {
        // Location is enough if the ride cannot load.
      }
    }
    return lines.join('\n');
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 22, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Emergency help',
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: Nx.red,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Choose what you need. Your ride details are attached automatically.',
              style: TextStyle(fontSize: 13.5, color: Nx.subtle, height: 1.5),
            ),
            const SizedBox(height: 14),
            _SosOption(
              icon: Icons.campaign_rounded,
              title: _sent ? 'Admin alerted' : 'Alert NexRide admin',
              subtitle: 'Sends your live location and ride details to admin.',
              busy: _sending,
              done: _sent,
              onTap: _alertAdmin,
            ),
            _SosOption(
              icon: Icons.local_police_outlined,
              title: 'Call UPSI security',
              subtitle: kUpsiSecurityLabel,
              onTap: () => _dial(kUpsiSecurityPhone),
            ),
            _SosOption(
              icon: Icons.call_rounded,
              title: 'Call 999',
              subtitle: 'Police, ambulance and fire',
              onTap: () => _dial('999'),
            ),
            _SosOption(
              icon: Icons.share_location_rounded,
              title: 'Share live location',
              subtitle: 'Send your live trip link to your emergency contact.',
              busy: _sharing,
              onTap: _shareLocation,
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: () => Navigator.pop(context),
              style: TextButton.styleFrom(
                foregroundColor: Nx.subtle,
                minimumSize: const Size.fromHeight(46),
              ),
              child: const Text(
                'Cancel',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SosOption extends StatelessWidget {
  const _SosOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.busy = false,
    this.done = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool busy;
  final bool done;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: Color(0xFFFBD5D5), width: 1.5),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: busy || done ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: const BoxDecoration(
                    color: Nx.redSoft,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    done ? Icons.check_rounded : icon,
                    color: done ? Nx.green : Nx.red,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: Nx.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Nx.subtle,
                        ),
                      ),
                    ],
                  ),
                ),
                if (busy)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Nx.red,
                    ),
                  )
                else
                  const Icon(Icons.chevron_right_rounded, color: Nx.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The one SOS control: round red 56×56 button with "SOS", white 3px border.
/// Tapping opens the "Emergency help" sheet (nothing is sent until an
/// option is chosen). [compact] is kept so older code still compiles.
class SosButton extends StatelessWidget {
  const SosButton({super.key, this.rideId, this.compact = false});

  final String? rideId;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Semantics(
        button: true,
        label: 'SOS. Emergency help',
        excludeSemantics: true,
        child: Material(
          color: const Color(0xFFDC2626),
          shape: const CircleBorder(
            side: BorderSide(color: Colors.white, width: 3),
          ),
          elevation: 4,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => startSos(context, rideId: rideId),
            child: const SizedBox(
              width: 56,
              height: 56,
              child: Center(
                child: Text(
                  'SOS',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
