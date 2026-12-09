import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/nexride_ui.dart';
import '../authentication/screens/login_screen.dart';
import '../tracking/services/tracking_service.dart';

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
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not save. Check your connection and try again.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _logout() async {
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
                  : 'Who the SOS button calls.',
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
                                  'When you press SOS during a ride, NexRide opens your phone with this number ready to call. '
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
// SOS: one big button that calls the emergency contact
// ===========================================================================

/// Opens the phone app with the emergency contact's number ready,
/// then offers "Alert NexRide admin" and "Call 999".
Future<void> startSos(BuildContext context, {String? rideId}) async {
  EmergencyContact? c;
  try {
    c = await loadEmergencyContact();
  } catch (_) {}
  if (!context.mounted) return;

  var dialled = false;
  if (c != null) {
    dialled = await launchUrl(Uri(scheme: 'tel', path: c.phone));
    if (!context.mounted) return;
  }

  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetContext) => _SosSheet(
      contact: c,
      dialled: dialled,
      rideId: rideId,
      parent: context,
    ),
  );
}

class _SosSheet extends StatefulWidget {
  const _SosSheet({
    required this.contact,
    required this.dialled,
    required this.rideId,
    required this.parent,
  });

  final EmergencyContact? contact;
  final bool dialled;
  final String? rideId;
  final BuildContext parent;

  @override
  State<_SosSheet> createState() => _SosSheetState();
}

class _SosSheetState extends State<_SosSheet> {
  bool _sending = false;
  bool _sent = false;

  Future<void> _alertAdmin() async {
    final messenger = ScaffoldMessenger.of(widget.parent);
    setState(() => _sending = true);
    try {
      final p = await currentPosition(ask: true);
      await TrackingService().sendSos(rideId: widget.rideId, position: p);
      if (mounted) setState(() => _sent = true);
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Alert not sent. Call 999 if you are in danger.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.contact;
    final title = c == null
        ? 'No emergency contact'
        : widget.dialled
        ? 'Calling ${c.name}'
        : 'Could not open the phone app';
    final sub = c == null
        ? 'Add one in Profile → Ride preferences. For now, call 999 or alert the admin.'
        : widget.dialled
        ? 'Your phone app is open with ${c.phone}. Press the call button there.'
        : 'Dial ${c.phone} yourself, or use the options below.';

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 22, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: Nx.ink,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              sub,
              style: const TextStyle(
                fontSize: 13.5,
                color: Nx.subtle,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 14),
            if (c != null) ...[
              SizedBox(
                height: 54,
                child: ElevatedButton.icon(
                  onPressed: () => launchUrl(Uri(scheme: 'tel', path: c.phone)),
                  style: nxPrimaryButton(background: Nx.red),
                  icon: const Icon(Icons.call_rounded, size: 20),
                  label: Text(
                    'Call ${c.name} again',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ],
            SizedBox(
              height: 54,
              child: OutlinedButton(
                onPressed: _sending || _sent ? null : _alertAdmin,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Nx.red,
                  side: const BorderSide(color: Color(0xFFFBD5D5), width: 1.5),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                child: _sending
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Nx.red,
                        ),
                      )
                    : Text(
                        _sent
                            ? 'Admin alerted with your location ✓'
                            : 'Also alert NexRide admin & UPSI security',
                      ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 54,
              child: OutlinedButton.icon(
                onPressed: () => launchUrl(Uri(scheme: 'tel', path: '999')),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Nx.ink,
                  side: const BorderSide(color: Nx.border, width: 1.5),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                icon: const Icon(Icons.local_police_outlined, size: 20),
                label: const Text('Call 999 (police / ambulance)'),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              style: TextButton.styleFrom(
                foregroundColor: Nx.subtle,
                minimumSize: const Size.fromHeight(46),
              ),
              child: const Text(
                'Close',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Big red SOS button.
/// [compact] = small pill for the map; otherwise a full-width button for ride cards.
class SosButton extends StatelessWidget {
  const SosButton({super.key, this.rideId, this.compact = false});

  final String? rideId;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return Semantics(
        button: true,
        label: 'SOS. Call my emergency contact',
        excludeSemantics: true,
        child: Material(
          color: Nx.red,
          shape: const StadiumBorder(),
          elevation: 3,
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: () => startSos(context, rideId: rideId),
            child: const SizedBox(
              height: 48,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 18),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.sos, color: Colors.white, size: 22),
                    SizedBox(width: 6),
                    Text(
                      'SOS',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.8,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Semantics(
      button: true,
      label: 'SOS. Call my emergency contact',
      excludeSemantics: true,
      child: Material(
        color: Nx.red,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => startSos(context, rideId: rideId),
          child: const SizedBox(
            height: 52,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.sos, color: Colors.white, size: 22),
                SizedBox(width: 8),
                Text(
                  'SOS · Call emergency contact',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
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
