import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../help/faq_rules.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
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
// Emergency contact: saved contact, phone format, load + save
// (table emergency_contacts, supabase/migrations/2026_12_24_b_*.sql)
// ===========================================================================

/// SOS alerts reach the Emergency Contact by SMS only (sent from the phone).
const kSosSmsNote =
    'SOS Alerts are sent by SMS from your phone automatically. It works '
    'without internet. Allow SMS permission when asked.';

class EmergencyContact {
  const EmergencyContact(
    this.name,
    this.phone, {
    this.relationship = '',
  });
  final String name;
  final String phone;
  final String relationship;

  /// "Mother · 019-876 5432 · SMS" (Profile row).
  String get summary => [
    if (relationship.trim().isNotEmpty) relationship.trim(),
    nxPhone(phone),
    'SMS',
  ].join(' · ');
}

EmergencyContact? _cached;

/// The student's emergency contact, or null if not added yet.
/// Reads emergency_contacts; falls back to the old profiles columns.
Future<EmergencyContact?> loadEmergencyContact({bool refresh = false}) async {
  if (_cached != null && !refresh) return _cached;
  final supabase = Supabase.instance.client;
  final uid = supabase.auth.currentUser?.id;
  if (uid == null) return null;
  try {
    final r = await supabase
        .from('emergency_contacts')
        .select('name, relationship, phone')
        .eq('user_id', uid)
        .maybeSingle();
    final phone = r?['phone']?.toString().trim() ?? '';
    if (phone.isNotEmpty) {
      final name = r?['name']?.toString().trim() ?? '';
      return _cached = EmergencyContact(
        name.isEmpty ? 'Emergency Contact' : name,
        phone,
        relationship: r?['relationship']?.toString().trim() ?? '',
      );
    }
  } on PostgrestException catch (e) {
    debugPrint('emergency_contacts: ${e.message}'); // table not added yet
  }
  final p = await supabase
      .from('profiles')
      .select('emergency_contact_name, emergency_contact_phone')
      .eq('id', uid)
      .maybeSingle();
  final phone = p?['emergency_contact_phone']?.toString().trim() ?? '';
  if (phone.isEmpty) return _cached = null;
  final name = p?['emergency_contact_name']?.toString().trim() ?? '';
  return _cached = EmergencyContact(
    name.isEmpty ? 'Emergency Contact' : name,
    phone,
  );
}

/// Saves the contact (and copies name + phone to profiles for SOS).
Future<void> saveEmergencyContact(EmergencyContact c) async {
  final supabase = Supabase.instance.client;
  final uid = supabase.auth.currentUser?.id;
  if (uid == null) throw StateError('Not signed in');
  try {
    await supabase.from('emergency_contacts').upsert({
      'user_id': uid,
      'name': c.name,
      'relationship': c.relationship,
      'phone': c.phone,
    });
  } on PostgrestException catch (e) {
    // Table not added yet: keep the old place so SOS still works.
    debugPrint('emergency_contacts save: ${e.message}');
  }
  await supabase
      .from('profiles')
      .update({
        'emergency_contact_name': c.name,
        'emergency_contact_phone': c.phone,
      })
      .eq('id', uid);
  _cached = c;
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
// SMS permission (Android): asked with a clear reason before the system
// dialog. SOS sends the SMS automatically (item 55).
// ===========================================================================

Future<void> askSmsPermissionForSos(BuildContext context) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  try {
    if (await Permission.sms.isGranted) return;
    if (!context.mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        icon: const Icon(Icons.sms_outlined, color: Nx.purple, size: 32),
        title: const Text('Allow SMS for SOS'),
        content: const Text(
          'Used only to alert your Emergency Contact when you press SOS. '
          'NexRide never reads your messages.',
          textAlign: TextAlign.center,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text('Not Now'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Allow'),
          ),
        ],
      ),
    );
    if (ok == true) await Permission.sms.request();
  } catch (e) {
    debugPrint('SMS permission: $e');
  }
}

// ===========================================================================
// The form: Name, Relationship, Phone Number (SOS is sent by SMS)
// Used by Complete Your Profile and Profile → Emergency Contact.
// ===========================================================================

/// Relationship options, in this order. "Other" shows a text field.
const kRelationships = [
  'Father',
  'Mother',
  'Guardian',
  'Sibling',
  'Spouse',
  'Relative',
  'Friend',
  'Roommate',
  'Other',
];

class EmergencyContactDraft extends ChangeNotifier {
  final name = TextEditingController();

  /// The typed relationship when "Other" is chosen (max 30 characters).
  final relationship = TextEditingController();
  final phone = TextEditingController();

  /// The chosen option from [kRelationships], or null.
  String? relationshipChoice;
  String? nameError;
  String? relationshipError;
  String? phoneError;

  /// The student's own number (can't be their emergency contact).
  String? myPhone;

  void fill(EmergencyContact c) {
    name.text = c.name;
    // Old free-text values: a matching option is picked, else "Other" + text.
    final old = c.relationship.trim();
    final match = kRelationships.where(
      (o) => o != 'Other' && o.toLowerCase() == old.toLowerCase(),
    );
    if (old.isEmpty) {
      relationshipChoice = null;
      relationship.text = '';
    } else if (match.isNotEmpty) {
      relationshipChoice = match.first;
      relationship.text = '';
    } else {
      relationshipChoice = 'Other';
      relationship.text = old.length > 30 ? old.substring(0, 30) : old;
    }
    phone.text = nxPhone(c.phone);
    notifyListeners();
  }

  void chooseRelationship(String? v) {
    relationshipChoice = v;
    relationshipError = null;
    notifyListeners();
  }

  /// The red popup text for the first problem, or null.
  String? get popupMessage {
    if (relationshipError != null) return relationshipError;
    if (nameError != null || phoneError != null) {
      return 'Please complete your Emergency Contact.';
    }
    return null;
  }

  void clearError(String field) {
    switch (field) {
      case 'name':
        nameError = null;
      case 'relationship':
        relationshipError = null;
      case 'phone':
        phoneError = null;
    }
    notifyListeners();
  }

  /// Checks the fields; returns the contact, or null (errors shown).
  EmergencyContact? validate() {
    final n = name.text.trim();
    final other = relationship.text.trim();
    final r = relationshipChoice == 'Other' ? other : (relationshipChoice ?? '');
    final p = cleanPhone(phone.text);
    nameError = n.isEmpty ? 'Enter the name of your Emergency Contact.' : null;
    relationshipError = relationshipChoice == null
        ? 'Please choose a Relationship.'
        : relationshipChoice == 'Other' && other.isEmpty
        ? 'Please type the Relationship.'
        : other.length > 30 && relationshipChoice == 'Other'
        ? 'Relationship can be up to 30 characters.'
        : null;
    phoneError = !isValidMyPhone(p)
        ? 'Enter a valid Malaysian number, e.g. 019-876 5432.'
        : (myPhone != null && cleanPhone(myPhone!) == p)
        ? 'This is your own number. Use someone who can help you.'
        : null;
    notifyListeners();
    if (nameError != null || relationshipError != null || phoneError != null) {
      return null;
    }
    return EmergencyContact(
      nxTitleCase(n),
      p,
      relationship: relationshipChoice == 'Other' ? nxTitleCase(r) : r,
    );
  }

  /// Loads the saved contact (and own phone) into the fields.
  Future<void> load() async {
    final db = Supabase.instance.client;
    final uid = db.auth.currentUser?.id;
    if (uid == null) return;
    try {
      final me = await db
          .from('profiles')
          .select('phone')
          .eq('id', uid)
          .maybeSingle();
      myPhone = me?['phone']?.toString();
    } catch (_) {}
    try {
      final c = await loadEmergencyContact(refresh: true);
      if (c != null && name.text.isEmpty && phone.text.isEmpty) fill(c);
    } catch (_) {}
  }

  @override
  void dispose() {
    name.dispose();
    relationship.dispose();
    phone.dispose();
    super.dispose();
  }
}

/// White card: "Emergency Contact (Required)" + fields + the SMS note.
class EmergencyContactCard extends StatelessWidget {
  const EmergencyContactCard({
    super.key,
    required this.draft,
    this.required = true,
    this.onSubmitted,
  });

  final EmergencyContactDraft draft;
  final bool required;
  final VoidCallback? onSubmitted;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: draft,
    builder: (context, _) => Container(
      padding: const EdgeInsets.all(16),
      decoration: Nx.cardBox(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text.rich(
            TextSpan(
              children: [
                const TextSpan(text: 'Emergency Contact'),
                if (required)
                  const TextSpan(
                    text: ' (Required)',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFB91C1C),
                    ),
                  ),
              ],
            ),
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: Nx.ink,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'When you press SOS, we alert this person straight away with your '
            'Live Location and ride details.',
            style: TextStyle(fontSize: 12.5, color: Color(0xFF52525B), height: 1.45),
          ),
          const SizedBox(height: 12),
          _field(
            'Name',
            draft.name,
            draft.nameError,
            hint: 'e.g. Rohana binti Ahmad',
            onChanged: () => draft.clearError('name'),
            caps: TextCapitalization.words,
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 10,
                child: _relationshipDropdown(),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 13,
                child: _field(
                  'Phone Number',
                  draft.phone,
                  draft.phoneError,
                  hint: '019-876 5432',
                  onChanged: () => draft.clearError('phone'),
                  keyboard: TextInputType.phone,
                ),
              ),
            ],
          ),
          if (draft.relationshipChoice == 'Other') ...[
            const SizedBox(height: 10),
            _field(
              'Type the Relationship',
              draft.relationship,
              draft.relationshipChoice == 'Other' ? draft.relationshipError : null,
              hint: 'e.g. Aunt',
              onChanged: () => draft.clearError('relationship'),
              caps: TextCapitalization.words,
              maxLength: 30,
            ),
          ],
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFF3E8F4),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.sms_outlined, size: 18, color: Nx.purple),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    kSosSmsNote,
                    style: TextStyle(fontSize: 12, color: Color(0xFF3F3F46), height: 1.45),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Widget _relationshipDropdown() {
    final err = draft.relationshipChoice == 'Other' ? null : draft.relationshipError;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Relationship',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: Color(0xFF3F3F46),
          ),
        ),
        const SizedBox(height: 4),
        DropdownButtonFormField<String>(
          // Rebuilt when the saved contact loads, so the old value shows.
          key: ValueKey('rel-${draft.relationshipChoice}'),
          initialValue: draft.relationshipChoice,
          isExpanded: true,
          hint: const Text('Choose', style: TextStyle(fontSize: 14)),
          items: [
            for (final o in kRelationships)
              DropdownMenuItem(value: o, child: Text(o, style: const TextStyle(fontSize: 14))),
          ],
          onChanged: draft.chooseRelationship,
          style: const TextStyle(fontSize: 14, color: Nx.ink),
          decoration: InputDecoration(
            errorText: err,
            errorMaxLines: 3,
            isDense: true,
            filled: true,
            fillColor: Colors.white,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFE4E4E7), width: 1.5),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Nx.purple, width: 1.5),
            ),
            errorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFDC2626), width: 1.5),
            ),
            focusedErrorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFDC2626), width: 1.5),
            ),
          ),
        ),
      ],
    );
  }

  Widget _field(
    String label,
    TextEditingController c,
    String? error, {
    required String hint,
    required VoidCallback onChanged,
    TextCapitalization caps = TextCapitalization.none,
    TextInputType? keyboard,
    int? maxLength,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        label,
        style: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: Color(0xFF3F3F46),
        ),
      ),
      const SizedBox(height: 4),
      TextField(
        controller: c,
        keyboardType: keyboard,
        textCapitalization: caps,
        maxLength: maxLength,
        onChanged: (_) => onChanged(),
        onSubmitted: onSubmitted == null ? null : (_) => onSubmitted!(),
        style: const TextStyle(fontSize: 14),
        decoration: InputDecoration(
          hintText: hint,
          errorText: error,
          errorMaxLines: 3,
          isDense: true,
          filled: true,
          fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 12,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: Color(0xFFE4E4E7), width: 1.5),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: Nx.purple, width: 1.5),
          ),
          errorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: Color(0xFFDC2626), width: 1.5),
          ),
          focusedErrorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: Color(0xFFDC2626), width: 1.5),
          ),
        ),
      ),
    ],
  );
}

// ===========================================================================
// Profile → Emergency Contact (edit), or required setup after sign-in
// ===========================================================================

class EmergencyContactScreen extends StatefulWidget {
  const EmergencyContactScreen({super.key, this.required = false});

  /// true = shown after sign-in; cannot be closed until a number is saved.
  final bool required;

  @override
  State<EmergencyContactScreen> createState() => _EmergencyContactScreenState();
}

class _EmergencyContactScreenState extends State<EmergencyContactScreen> {
  final _supabase = Supabase.instance.client;
  final _draft = EmergencyContactDraft();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _draft.load();
  }

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final c = _draft.validate();
    if (c == null) {
      nxError(context, _draft.popupMessage ?? 'Please complete your Emergency Contact.');
      return;
    }
    setState(() => _saving = true);
    try {
      await saveEmergencyContact(c);
      if (!mounted) return;
      await askSmsPermissionForSos(context);
      if (!mounted) return;
      showAppSnack(context, 'Emergency Contact Saved.');
      Navigator.of(context).pop(true);
    } catch (e) {
      debugPrint('Save emergency contact failed: $e');
      if (mounted) {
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
                  : 'Who we alert when you press SOS.',
            ),
            Transform.translate(
              offset: const Offset(0, -24),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    EmergencyContactCard(
                      draft: _draft,
                      required: widget.required,
                      onSubmitted: _save,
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
                : Text(widget.required ? 'Save and Continue' : 'Save'),
          ),
        ),
      ),
    );
  }
}

// ===========================================================================
// SOS: one tap on the red button sends everything at once (item 52 · Part 5)
//   · NexRide Admin alert (sos_alerts, bell + push in the web console)
//   · the Emergency Contact by SMS, sent from this phone (SEND_SMS); if
//     that is not allowed or fails, the SMS app opens with the message
//   · live location every 5 s until "I'm Safe" or the admin handles it
// SQL: supabase/migrations/2026_12_24_g_p5_sos_alerts.sql
// ===========================================================================

/// UPSI campus security office.
const String kUpsiSecurityPhone = '+6054506810';
const String kUpsiSecurityLabel = '05-450 6810 · Campus security office';

const MethodChannel _smsChannel = MethodChannel('nexride/sms');

/// Malaysian number in +60 format for SmsManager: "019-552 3410" → "+60195523410".
String smsPhone(String s) {
  final c = cleanPhone(s);
  if (c.startsWith('+')) return c;
  if (c.startsWith('60')) return '+$c';
  if (c.startsWith('0')) return '+6$c';
  return c;
}

/// Sends an SMS straight from the phone (needs SEND_SMS) and waits for
/// Android's real "sent" result. Asks for the permission here if it is still
/// off (e.g. accounts that skipped Complete Your Profile).
/// Returns (sent, error); error 'permission' = not allowed.
Future<(bool, String?)> _sendSmsDirect(String phone, String text) async {
  try {
    var granted = await Permission.sms.isGranted;
    if (!granted) granted = (await Permission.sms.request()).isGranted;
    if (!granted) return (false, 'permission');
    final r = await _smsChannel.invokeMethod<Object?>('send', {
      'phone': smsPhone(phone),
      'text': text,
    }).timeout(const Duration(seconds: 30));
    if (r is Map) {
      final ok = r['ok'] == true;
      final err = r['error']?.toString();
      return (ok, ok ? null : (err == null || err.isEmpty ? 'Unknown error' : err));
    }
    return (r == true, r == true ? null : 'Unknown error');
  } catch (e) {
    debugPrint('SOS SMS failed: $e');
    return (false, e.toString());
  }
}

/// Opens the SMS app with the message filled in (fallback).
Future<bool> _openSmsApp(String phone, String text) async {
  try {
    return await launchUrl(
      Uri(scheme: 'sms', path: smsPhone(phone), queryParameters: {'body': text}),
    );
  } catch (_) {
    return false;
  }
}

/// The running SOS: one at a time, kept alive when the sheet is closed.
class SosSession extends ChangeNotifier {
  SosSession._();
  static final SosSession instance = SosSession._();

  final _db = Supabase.instance.client;

  String? id;
  String? link;
  String? message;
  Map<String, dynamic> contact = const {};
  bool starting = false;
  bool adminOk = false;

  /// What was sent automatically (Item 54): time, Driver, car, plate, Ride.
  Map<String, dynamic> summary = const {};
  bool smsSent = false;
  bool smsAppOpened = false;
  /// Why the direct SMS failed (shown in red), e.g. "No mobile signal".
  String? smsError;
  String? error;
  Timer? _timer;

  bool get active => id != null || starting;
  String get contactPhone => (contact['phone'] ?? '').toString();
  /// "Rahman bin Ismail" (or the relationship when there is no name).
  String get contactName {
    final name = (contact['name'] ?? '').toString().trim();
    return name.isEmpty ? contactLabel : name;
  }
  String get contactLabel {
    final rel = (contact['relationship'] ?? '').toString().trim();
    if (rel.isNotEmpty) return '${rel[0].toUpperCase()}${rel.substring(1)}';
    final name = (contact['name'] ?? '').toString().trim();
    return name.isEmpty ? 'your Emergency Contact' : name;
  }

  /// The SMS to the Emergency Contact could not be sent → red banner.
  bool get smsFailed => !smsSent && !smsAppOpened;
  bool get allFailed => !adminOk && smsFailed;

  Future<void> _record(String ch, String status, [String? detail, String kind = 'alert']) async {
    final sid = id;
    if (sid == null) return;
    try {
      await _db.rpc('record_sos_delivery', params: {
        'p_sos': sid,
        'p_channel': ch,
        'p_status': status,
        'p_detail': detail,
        'p_kind': kind,
      });
    } catch (e) {
      debugPrint('record_sos_delivery: $e');
    }
  }

  /// SMS by the phone; if not allowed or it fails, the SMS app pre-filled.
  Future<void> _sms(String text, String kind) async {
    final phone = contactPhone;
    if (phone.isEmpty) return;
    final (sent, err) = await _sendSmsDirect(phone, text);
    if (sent) {
      if (kind == 'alert') smsSent = true;
      await _record('sms', 'sent', null, kind);
      return;
    }
    if (kind == 'alert') smsError = err == 'permission' ? 'SMS permission is off' : err;
    final reason = err == 'permission' ? 'SMS permission off' : 'Sending failed: $err';
    if (await _openSmsApp(phone, text)) {
      if (kind == 'alert') smsAppOpened = true;
      await _record('sms', 'opened', 'SMS app opened with the message ($reason)', kind);
    } else {
      await _record('sms', 'failed', 'Could not send or open SMS ($reason)', kind);
    }
  }

  Future<void> start(String? rideId) async {
    if (active) return;
    starting = true;
    error = null;
    smsSent = false;
    smsAppOpened = false;
    smsError = null;
    adminOk = false;
    notifyListeners();

    final p = await currentPosition(ask: true)
        .timeout(const Duration(seconds: 8), onTimeout: () => null)
        .catchError((_) => null);
    try {
      final r = await _db.rpc('start_sos', params: {
        'p_ride': rideId,
        'p_lat': p?.latitude,
        'p_lng': p?.longitude,
      });
      final m = Map<String, dynamic>.from(r as Map);
      id = m['id']?.toString();
      link = m['link']?.toString();
      message = m['message']?.toString();
      contact = Map<String, dynamic>.from((m['contact'] as Map?) ?? const {});
      summary = Map<String, dynamic>.from((m['summary'] as Map?) ?? const {});
      adminOk = true;
    } catch (e) {
      debugPrint('start_sos failed: $e');
      // Older database: still alert the admin the old way.
      try {
        await TrackingService().sendSos(rideId: rideId, position: p);
        adminOk = true;
      } catch (e2) {
        debugPrint('sendSos failed: $e2');
      }
      try {
        final c = await loadEmergencyContact();
        if (c != null) {
          contact = {'name': c.name, 'relationship': c.relationship, 'phone': c.phone};
        }
      } catch (_) {}
      message ??= 'NEXRIDE SOS: I need help during my NexRide trip.'
          '${p == null ? '' : ' Location: https://maps.google.com/?q=${p.latitude},${p.longitude}'}';
    }
    starting = false;
    notifyListeners();

    final text = message ?? '';
    if (contactPhone.isNotEmpty && text.isNotEmpty) await _sms(text, 'alert');
    if (allFailed) error = 'Alert not sent. Call 999 if you are in danger.';
    notifyListeners();

    if (id != null) {
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 5), (_) => _tick());
    }
  }

  Future<void> _tick() async {
    final sid = id;
    if (sid == null) return;
    final p = await currentPosition(ask: false).catchError((_) => null);
    if (p == null) return;
    try {
      final status = await _db.rpc('update_sos_location', params: {
        'p_sos': sid,
        'p_lat': p.latitude,
        'p_lng': p.longitude,
      });
      if (status != null && status.toString() != 'active') _clear();
    } catch (e) {
      debugPrint('update_sos_location: $e');
    }
  }

  void _clear() {
    _timer?.cancel();
    _timer = null;
    id = null;
    link = null;
    message = null;
    notifyListeners();
  }

  /// "I'm Safe · Stop SOS": stops sharing and tells the contact + admins.
  Future<void> imSafe() async {
    final sid = id;
    if (sid == null) {
      _clear();
      return;
    }
    final r = await _db.rpc('end_sos', params: {'p_sos': sid});
    final m = Map<String, dynamic>.from(r as Map);
    final text = (m['message'] ?? 'I am safe now. (NexRide)').toString();
    if (contactPhone.isNotEmpty) await _sms(text, 'safe');
    _clear();
  }
}

/// Opens the SOS sheet. The first tap sends the alerts straight away.
Future<void> startSos(BuildContext context, {String? rideId}) async {
  final s = SosSession.instance;
  if (!s.active) {
    unawaited(s.start(rideId).then((_) {
      if (context.mounted) _sosResultSnack(context);
    }));
  }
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

/// Green / red popup with the SMS result (also shown in the SOS sheet).
void _sosResultSnack(BuildContext context) {
  if (!context.mounted) return;
  final s = SosSession.instance;
  if (s.contactPhone.isEmpty) {
    nxError(context, 'No Emergency Contact saved, so no SMS was sent.');
  } else if (s.smsSent) {
    nxSuccess(context, 'SOS Sent To ${s.contactName}');
  } else if (s.smsAppOpened) {
    nxError(context, 'Tap Send To Alert Your Emergency Contact.');
  } else {
    nxError(context, 'SMS Could Not Be Sent To ${s.contactName}. Call them now.');
  }
}

class _SosSheet extends StatefulWidget {
  const _SosSheet({required this.rideId, required this.parent});

  final String? rideId;
  final BuildContext parent;

  @override
  State<_SosSheet> createState() => _SosSheetState();
}

class _SosSheetState extends State<_SosSheet> {
  final _s = SosSession.instance;
  bool _ending = false;

  @override
  void initState() {
    super.initState();
    _s.addListener(_changed);
  }

  @override
  void dispose() {
    _s.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _dial(String number) async {
    final ok = await launchUrl(Uri(scheme: 'tel', path: number));
    if (!ok && widget.parent.mounted) {
      nxError(widget.parent, 'Could not open the phone app. Dial $number.');
    }
  }

  Future<void> _shareLocation() async {
    final text = _s.message ?? (_s.link == null ? null : 'NEXRIDE SOS live location: ${_s.link}');
    if (text == null) {
      nxError(widget.parent, 'Your live location is not ready yet. Please try again.');
      return;
    }
    await SharePlus.instance.share(ShareParams(text: text));
  }

  Future<void> _safe() async {
    if (_ending) return;
    setState(() => _ending = true);
    final parent = widget.parent;
    try {
      await _s.imSafe();
      if (mounted) Navigator.pop(context);
      if (parent.mounted) nxSuccess(parent, 'Glad You\'re Safe. SOS Stopped.');
    } catch (e) {
      debugPrint('end_sos failed: $e');
      if (parent.mounted) nxError(parent, 'Could not stop the SOS. Please try again.');
    } finally {
      if (mounted) setState(() => _ending = false);
    }
  }

  Widget _banner() {
    if (_s.starting) {
      return _box(
        Nx.amberSoft,
        Nx.amber,
        const SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2, color: Nx.amber),
        ),
        'Sending your SOS alert…',
      );
    }
    if (_s.allFailed) {
      return _box(Nx.redSoft, Nx.red, const Icon(Icons.error_rounded, color: Nx.red, size: 20),
          _s.error ?? 'Alert not sent. Call 999 if you are in danger.');
    }
    final who = _s.contactLabel;
    final live = _s.id != null ? ' Your Live Location is being shared until you are safe.' : '';
    final admin = _s.adminOk ? ' NexRide Admin notified.' : '';
    if (_s.contactPhone.isEmpty) {
      return _box(Nx.redSoft, Nx.red, const Icon(Icons.error_rounded, color: Nx.red, size: 20),
          'No Emergency Contact saved, so no SMS was sent. Add one in Profile.$admin$live');
    }
    final name = _s.contactName;
    final rel = name == who ? '' : ' ($who)';
    if (_s.smsSent) {
      final m = _s.summary;
      final ride = m['ride_code'] == null ? '' : ' Ride ${m['ride_code']}.';
      return _box(Nx.greenSoft, Nx.green, const Icon(Icons.check_circle_rounded, color: Nx.green, size: 20),
          'SOS Sent To $name$rel by SMS.$admin$ride$live');
    }
    if (_s.smsAppOpened) {
      return _box(Nx.amberSoft, Nx.amber, const Icon(Icons.sms_outlined, color: Nx.amber, size: 20),
          'Tap Send To Alert Your Emergency Contact. The SMS to $name is ready in your SMS app.$admin$live');
    }
    final why = _s.smsError == null ? '' : ' (${_s.smsError})';
    return _box(Nx.redSoft, Nx.red, const Icon(Icons.error_rounded, color: Nx.red, size: 20),
        'SMS Could Not Be Sent To $name$why. Call them or use Share Live Location below.$admin$live');
  }

  Widget _box(Color bg, Color fg, Widget icon, String text) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            icon,
            const SizedBox(width: 10),
            Expanded(
              child: Text(text,
                  style: TextStyle(fontSize: 13, color: fg, fontWeight: FontWeight.w600, height: 1.45)),
            ),
          ],
        ),
      );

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
              'Emergency Help',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: Nx.red),
            ),
            const RulesInfo(
              'Sends SMS To Your Emergency Contact',
              topic: RuleTopic.sos,
              driver: false,
              color: Nx.subtle,
            ),
            const SizedBox(height: 6),
            _banner(),
            const SizedBox(height: 12),
            _SosOption(
              icon: Icons.campaign_rounded,
              title: _s.adminOk ? 'Admin Alerted' : 'Alert NexRide Admin',
              subtitle: 'Your live location and ride details are with admin.',
              busy: _s.starting,
              done: _s.adminOk,
              onTap: () {
                if (!_s.active) _s.start(widget.rideId);
              },
            ),
            _SosOption(
              icon: Icons.local_police_outlined,
              title: 'Call UPSI Security',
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
              title: 'Share Live Location',
              subtitle: 'Send your live location link to anyone.',
              onTap: _shareLocation,
            ),
            const SizedBox(height: 6),
            ElevatedButton.icon(
              onPressed: _ending || _s.starting ? null : _safe,
              icon: _ending
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.verified_user_rounded),
              label: const Text("I'm Safe · Stop SOS"),
              style: ElevatedButton.styleFrom(
                backgroundColor: Nx.green,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(50),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              style: TextButton.styleFrom(
                foregroundColor: Nx.subtle,
                minimumSize: const Size.fromHeight(44),
              ),
              child: const Text('Close', style: TextStyle(fontWeight: FontWeight.w700)),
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
/// Tapping sends the SOS alerts at once and opens the "Emergency Help"
/// sheet. [compact] is kept so older code still compiles.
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
