import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/utils/text_format.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../../navigation/screens/main_navigation_screen.dart';
import '../../safety/emergency_contact.dart';
import '../widgets/auth_widgets.dart';

/// First Google sign in: ask for the same details as email sign-up
/// (full name and phone), then go to Home. The emergency contact step
/// follows on Home, the same as for email sign-up.
class CompleteProfileScreen extends StatefulWidget {
  const CompleteProfileScreen({super.key});

  @override
  State<CompleteProfileScreen> createState() => _CompleteProfileScreenState();
}

class _CompleteProfileScreenState extends State<CompleteProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  bool _saving = false;

  SupabaseClient get _db => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    _prefill();
  }

  Future<void> _prefill() async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return;
    try {
      final p = await _db
          .from('profiles')
          .select('full_name, phone')
          .eq('id', uid)
          .maybeSingle();
      if (!mounted) return;
      _name.text = p?['full_name']?.toString().trim() ?? '';
      _phone.text = p?['phone']?.toString().trim() ?? '';
    } catch (_) {}
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (_saving || !_formKey.currentState!.validate()) return;
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return;
    setState(() => _saving = true);
    try {
      await _db
          .from('profiles')
          .update({
            'full_name': nxTitleCase(_name.text.trim()),
            'phone': cleanPhone(_phone.text),
          })
          .eq('id', uid);
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const MainNavigationScreen()),
        (route) => false,
      );
    } catch (_) {
      if (mounted) {
        nxError(context, 'Could not save your details. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Nx.page,
        body: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const AuthHero(
                title: 'Almost there',
                subtitle:
                    'Add your name and phone so drivers and passengers '
                    'can reach you.',
              ),
              Transform.translate(
                offset: const Offset(0, -40),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: AuthCard(
                    child: Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'Complete your profile',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: Nx.ink,
                            ),
                          ),
                          const SizedBox(height: 16),
                          AuthField(
                            label: 'Full name',
                            controller: _name,
                            icon: Icons.person_outline_rounded,
                            hint: 'As in your student card',
                            textCapitalization: TextCapitalization.words,
                            textInputAction: TextInputAction.next,
                            autofillHints: const [AutofillHints.name],
                            validator: (v) => (v ?? '').trim().length < 3
                                ? 'Please enter your full name.'
                                : null,
                          ),
                          const SizedBox(height: 14),
                          AuthField(
                            label: 'Phone number',
                            controller: _phone,
                            icon: Icons.phone_outlined,
                            hint: '01X-XXX XXXX',
                            keyboardType: TextInputType.phone,
                            textInputAction: TextInputAction.done,
                            autofillHints: const [
                              AutofillHints.telephoneNumber,
                            ],
                            validator: (v) => isValidMyPhone(v ?? '')
                                ? null
                                : 'Enter a valid Malaysian number, e.g. 012-345 6789.',
                            helper: const AuthHelper(
                              'So your driver or passengers can reach you.',
                            ),
                            onSubmitted: (_) => _save(),
                          ),
                          const SizedBox(height: 20),
                          SizedBox(
                            height: 52,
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
                                  : const Text('Continue'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
