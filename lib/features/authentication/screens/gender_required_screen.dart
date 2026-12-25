import 'package:flutter/material.dart';
import '../matric.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../../../core/widgets/women_only_icon.dart';
import '../../navigation/screens/main_navigation_screen.dart';
import '../../safety/emergency_contact.dart';
import '../terms.dart';
import 'account_status_screen.dart';
import 'terms_screen.dart';

/// True when the signed-in user still has no gender saved.
Future<bool> needsGender() async {
  final db = Supabase.instance.client;
  final uid = db.auth.currentUser?.id;
  if (uid == null) return false;
  try {
    final p = await db
        .from('profiles')
        .select('gender')
        .eq('id', uid)
        .maybeSingle();
    final g = p?['gender']?.toString().trim() ?? '';
    return g.isEmpty;
  } catch (e) {
    debugPrint('Gender check failed: $e');
    return false; // never lock someone out because of a network blip
  }
}

/// What the signed-in user must do before Home.
enum ProfileStep { blocked, terms, profile, home }

/// Terms first (never accepted, or a newer version in app_settings), then
/// Complete Your Profile (gender + emergency contact), then Home.
/// A network problem never locks anyone out: it goes to Home and asks again
/// next time.
Future<ProfileStep> nextProfileStep() async {
  final db = Supabase.instance.client;
  final user = db.auth.currentUser;
  if (user == null) return ProfileStep.home;
  // 0. Suspended / banned (item 52 · Part 6): red screen, no Home.
  if (await AccountBlock.load() != null) return ProfileStep.blocked;
  Map<String, dynamic>? p;
  try {
    p = await db
        .from('profiles')
        .select('gender, terms_version, emergency_contact_phone')
        .eq('id', user.id)
        .maybeSingle();
  } on PostgrestException catch (e) {
    // terms_version not added yet (SQL not run): check gender only.
    debugPrint('Profile step: ${e.message}');
    try {
      p = await db
          .from('profiles')
          .select('gender, emergency_contact_phone')
          .eq('id', user.id)
          .maybeSingle();
      p = {...?p, 'terms_version': kTermsFallbackVersion};
    } catch (_) {
      return ProfileStep.home;
    }
  } catch (e) {
    debugPrint('Profile step: $e');
    return ProfileStep.home;
  }
  if (p == null) return ProfileStep.home;

  // 1. Terms & Conditions.
  final current = await TermsService.currentVersion();
  if (termsVersionIsNewer(current, p['terms_version']?.toString())) {
    // Ticked at Create Account (saved with the sign-up) → just record it.
    final meta = user.userMetadata ?? {};
    final metaVersion = meta['terms_version']?.toString() ?? '';
    if (metaVersion.isNotEmpty && !termsVersionIsNewer(current, metaVersion)) {
      try {
        await TermsService.accept(
          acceptedAt: DateTime.tryParse(
            meta['terms_accepted_at']?.toString() ?? '',
          ),
        );
      } catch (e) {
        debugPrint('Accept Terms from sign-up: $e');
      }
    } else {
      return ProfileStep.terms;
    }
  }

  // 2. Matric No. (Item 54c): typed at Register. Google Sign In (or an
  //    older account) gets it from the UPSI email. No extra page: if the
  //    server refuses it (e.g. already registered) the student goes on and
  //    NexRide Admin can fix it.
  try {
    final row = await db.from('profiles').select('matric_no').eq('id', user.id).maybeSingle();
    final has = (row?['matric_no']?.toString().trim() ?? '').isNotEmpty;
    if (!has) {
      final meta = normaliseMatric((user.userMetadata ?? {})['matric_no']?.toString());
      final matric = meta.isNotEmpty ? meta : matricFromUpsiEmail(user.email);
      if (matric.isNotEmpty) {
        try {
          await db.rpc('set_my_matric', params: {'p_matric': matric});
        } catch (e) {
          debugPrint('Matric from email: $e');
        }
      }
    }
  } catch (e) {
    debugPrint('Matric step: $e');
  }

  // 3. Gender + Emergency Contact.
  final gender = p['gender']?.toString().trim() ?? '';
  var hasContact =
      (p['emergency_contact_phone']?.toString().trim() ?? '').isNotEmpty;
  if (!hasContact) {
    try {
      hasContact = await loadEmergencyContact(refresh: true) != null;
    } catch (_) {
      hasContact = true; // offline: ask again next time
    }
  }
  if (gender.isEmpty || !hasContact) return ProfileStep.profile;
  return ProfileStep.home;
}

Widget profileStepScreen(ProfileStep step) => switch (step) {
  ProfileStep.blocked => const AccountStatusScreen(),
  ProfileStep.terms => const TermsScreen(),
  ProfileStep.profile => const GenderRequiredScreen(),
  ProfileStep.home => const MainNavigationScreen(),
};

/// The one way into Home after sign in: Terms, then Complete Your Profile.
Future<void> openHomeAfterSignIn(BuildContext context) async {
  final step = await nextProfileStep();
  if (!context.mounted) return;
  Navigator.of(context).pushAndRemoveUntil(
    MaterialPageRoute<void>(builder: (_) => profileStepScreen(step)),
    (route) => false,
  );
}

/// "Complete Your Profile": gender + emergency contact are required before
/// Home. Back does nothing here; the only way on is to save both.
class GenderRequiredScreen extends StatefulWidget {
  const GenderRequiredScreen({super.key});

  @override
  State<GenderRequiredScreen> createState() => _GenderRequiredScreenState();
}

class _GenderRequiredScreenState extends State<GenderRequiredScreen> {
  SupabaseClient get _db => Supabase.instance.client;

  String? _pick; // 'female' | 'male'
  String? _savedGender; // already saved (locked): not asked again
  bool _saving = false;
  bool _showError = false;
  final _contact = EmergencyContactDraft();
  String _name = '';
  String _email = '';
  String? _photo;

  @override
  void initState() {
    super.initState();
    _email = _db.auth.currentUser?.email ?? '';
    _loadMe();
    _contact.load();
  }

  @override
  void dispose() {
    _contact.dispose();
    super.dispose();
  }

  Future<void> _loadMe() async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return;
    try {
      final p = await _db
          .from('profiles')
          .select('full_name, avatar_url, gender')
          .eq('id', uid)
          .maybeSingle();
      if (!mounted) return;
      setState(() {
        _name = p?['full_name']?.toString().trim() ?? '';
        final a = p?['avatar_url']?.toString() ?? '';
        _photo = a.isEmpty ? null : a;
        final g = p?['gender']?.toString().trim().toLowerCase() ?? '';
        _savedGender = g.isEmpty ? null : g;
      });
    } catch (_) {}
  }

  Future<void> _continue() async {
    if (_saving) return;
    final needGender = _savedGender == null;
    final contact = _contact.validate();
    if (needGender && _pick == null) {
      setState(() => _showError = true);
      nxError(context, 'Please choose your Gender to continue.');
      return;
    }
    if (contact == null) {
      nxError(context, 'Please add your Emergency Contact to continue.');
      return;
    }
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return;
    setState(() => _saving = true);
    try {
      if (needGender) {
        await _db
            .from('profiles')
            .update({'gender': _pick, 'gender_locked': true})
            .eq('id', uid);
        _savedGender = _pick;
      }
      await saveEmergencyContact(contact);
      if (!mounted) return;
      await askSmsPermissionForSos(context);
      if (!mounted) return;
      nxSuccess(context, 'Profile Saved. Welcome to NexRide!');
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const MainNavigationScreen()),
        (route) => false,
      );
    } on PostgrestException catch (e) {
      debugPrint('Save profile failed: ${e.message}');
      if (mounted) nxError(context, 'Could not save your Profile. Please try again.');
    } catch (e) {
      debugPrint('Save profile failed: $e');
      if (mounted) nxError(context, 'Could not save your Profile. Please try again.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false, // required step: back does nothing
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: Nx.page,
          body: ListView(
            padding: EdgeInsets.zero,
            children: [
              const NxPageHeader(
                title: 'Complete Your Profile',
                subtitle: 'Two quick things before you start using NexRide.',
                showBack: false,
              ),
              Transform.translate(
                offset: const Offset(0, -24),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _meCard(),
                      const SizedBox(height: 12),
                      _genderCard(),
                      const SizedBox(height: 12),
                      const WomenOnlyNote(
                        title: 'Why we ask',
                        text:
                            'Women-only Rides are only shown to Female students. This keeps them safe.',
                      ),
                      const SizedBox(height: 10),
                      _lockNote(),
                      const SizedBox(height: 12),
                      EmergencyContactCard(draft: _contact),
                      const SizedBox(height: 18),
                      SizedBox(
                        height: 52,
                        child: ElevatedButton(
                          style: nxPrimaryButton(),
                          onPressed: _saving ? null : _continue,
                          child: _saving
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.4,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text('Continue'),
                        ),
                      ),
                      SizedBox(height: MediaQuery.of(context).padding.bottom + 16),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _meCard() => Container(
    padding: const EdgeInsets.all(14),
    decoration: Nx.cardBox(),
    child: Row(
      children: [
        NxAvatar(name: _name.isEmpty ? _email : _name, size: 48, photoUrl: _photo),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _name.isEmpty ? 'UPSI Student' : _name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: Nx.ink,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                _email,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5, color: Nx.muted),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _genderCard() {
    Widget option(String value, String label, IconData icon, Color c) {
      final on = _pick == value;
      return Expanded(
        child: Material(
          color: on ? c.withValues(alpha: 0.08) : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: on
                  ? c
                  : (_showError ? const Color(0xFFDC2626) : Nx.border),
              width: 1.5,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() {
              _pick = value;
              _showError = false;
            }),
            child: SizedBox(
              height: 54,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 20, color: on ? c : Nx.muted),
                  const SizedBox(width: 8),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: on ? c : Nx.ink,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: Nx.cardBox(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text.rich(
            TextSpan(
              children: [
                TextSpan(text: 'Your Gender '),
                TextSpan(
                  text: '(Required)',
                  style: TextStyle(fontWeight: FontWeight.w600, color: Nx.pink),
                ),
              ],
            ),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: Color(0xFF3F3F46),
            ),
          ),
          const SizedBox(height: 10),
          if (_savedGender != null)
            Row(
              children: [
                Icon(
                  _savedGender == 'female'
                      ? Icons.female_rounded
                      : Icons.male_rounded,
                  size: 20,
                  color: _savedGender == 'female' ? Nx.pink : Nx.purple,
                ),
                const SizedBox(width: 8),
                Text(
                  '${_savedGender == 'female' ? 'Female' : 'Male'} · Saved',
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: Nx.ink,
                  ),
                ),
                const SizedBox(width: 6),
                const Icon(Icons.lock_outline_rounded, size: 16, color: Nx.muted),
              ],
            )
          else
          Row(
            children: [
              option('female', 'Female', Icons.female_rounded, Nx.pink),
              const SizedBox(width: 10),
              option('male', 'Male', Icons.male_rounded, Nx.purple),
            ],
          ),
          if (_showError) ...[
            const SizedBox(height: 8),
            const Text(
              'Please choose your Gender to continue.',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: Color(0xFFDC2626),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _lockNote() => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Nx.amberSoft,
      borderRadius: BorderRadius.circular(12),
    ),
    child: const Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.lock_outline_rounded, size: 18, color: Nx.amber),
        SizedBox(width: 10),
        Expanded(
          child: Text(
            "You can't change it after saving. For drivers, it is checked against the Driving Licence.",
            style: TextStyle(fontSize: 12.5, color: Nx.amber, height: 1.35),
          ),
        ),
      ],
    ),
  );
}
