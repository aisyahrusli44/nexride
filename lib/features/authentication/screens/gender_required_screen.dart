import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../../../core/widgets/women_only_icon.dart';
import '../../navigation/screens/main_navigation_screen.dart';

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

/// The one way into Home after sign in: asks for gender first if missing.
Future<void> openHomeAfterSignIn(BuildContext context) async {
  final ask = await needsGender();
  if (!context.mounted) return;
  Navigator.of(context).pushAndRemoveUntil(
    MaterialPageRoute<void>(
      builder: (_) =>
          ask ? const GenderRequiredScreen() : const MainNavigationScreen(),
    ),
    (route) => false,
  );
}

/// "Complete Your Profile": gender is required before Home.
/// Back does nothing here; the only way on is to save a gender.
class GenderRequiredScreen extends StatefulWidget {
  const GenderRequiredScreen({super.key});

  @override
  State<GenderRequiredScreen> createState() => _GenderRequiredScreenState();
}

class _GenderRequiredScreenState extends State<GenderRequiredScreen> {
  SupabaseClient get _db => Supabase.instance.client;

  String? _pick; // 'female' | 'male'
  bool _saving = false;
  bool _showError = false;
  String _name = '';
  String _email = '';
  String? _photo;

  @override
  void initState() {
    super.initState();
    _email = _db.auth.currentUser?.email ?? '';
    _loadMe();
  }

  Future<void> _loadMe() async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return;
    try {
      final p = await _db
          .from('profiles')
          .select('full_name, avatar_url')
          .eq('id', uid)
          .maybeSingle();
      if (!mounted) return;
      setState(() {
        _name = p?['full_name']?.toString().trim() ?? '';
        final a = p?['avatar_url']?.toString() ?? '';
        _photo = a.isEmpty ? null : a;
      });
    } catch (_) {}
  }

  Future<void> _continue() async {
    if (_saving) return;
    final uid = _db.auth.currentUser?.id;
    if (_pick == null || uid == null) {
      setState(() => _showError = true);
      nxError(context, 'Please choose your Gender to continue.');
      return;
    }
    setState(() => _saving = true);
    try {
      await _db
          .from('profiles')
          .update({'gender': _pick, 'gender_locked': true})
          .eq('id', uid);
      if (!mounted) return;
      nxSuccess(context, 'Profile Saved. Welcome to NexRide!');
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const MainNavigationScreen()),
        (route) => false,
      );
    } on PostgrestException catch (e) {
      debugPrint('Save gender failed: ${e.message}');
      if (mounted) nxError(context, 'Could not save your Gender. Please try again.');
    } catch (e) {
      debugPrint('Save gender failed: $e');
      if (mounted) nxError(context, 'Could not save your Gender. Please try again.');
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
                subtitle: 'One Last Step before you start using NexRide.',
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
                            'Women-only Rides are only shown to Female students, and only Female drivers can offer them. This keeps those rides safe.',
                      ),
                      const SizedBox(height: 10),
                      _lockNote(),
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
            "You can't change it after saving. If it is wrong, contact the NexRide admin.",
            style: TextStyle(fontSize: 12.5, color: Nx.amber, height: 1.35),
          ),
        ),
      ],
    ),
  );
}
