import 'package:flutter/material.dart';
import '../matric.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../safety/emergency_contact.dart' show cleanPhone, isValidMyPhone;
import '../terms.dart';
import '../widgets/auth_widgets.dart';
import '../../../core/widgets/nx_snackbar.dart';

/// Create student account (UPSI emails only).
class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _matric = TextEditingController();
  final _password = TextEditingController();

  Set<int> _ticked = {};
  bool _termsError = false;
  bool _loading = false;

  bool get _strong =>
      _password.text.length >= 8 && RegExp(r'\d').hasMatch(_password.text);

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _phone.dispose();
    _matric.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _register() async {
    FocusScope.of(context).unfocus();
    if (_loading) return;
    final formOk = _formKey.currentState!.validate();
    if (_ticked.length < kTerms.length) {
      setState(() => _termsError = true);
      showAppSnack(
        context,
        'Please tick all Terms & Conditions to create your account.',
        success: false,
      );
      return;
    }
    if (!formOk) return;

    setState(() => _loading = true);
    // One account per Matric No. (checked again on the server).
    final matric = normaliseMatric(_matric.text);
    try {
      final taken = await Supabase.instance.client
          .rpc('matric_taken', params: {'p_matric': matric});
      if (taken == true) {
        if (mounted) {
          setState(() => _loading = false);
          showAppSnack(context, 'This Matric No. already has an account. Sign in instead.', success: false);
        }
        return;
      }
    } catch (e) {
      debugPrint('matric_taken: $e'); // checked again at first sign in
    }
    try {
      // Saved with the sign-up; recorded on the profile at first sign in.
      final version = await TermsService.currentVersion();
      final res = await Supabase.instance.client.auth.signUp(
        email: _email.text.trim(),
        password: _password.text,
        data: {
          'full_name': _name.text.trim(),
          'phone': cleanPhone(_phone.text),
          'matric_no': matric,
          'terms_version': version,
          'terms_accepted_at': DateTime.now().toUtc().toIso8601String(),
        },
      );

      // Email confirmation turned off → already signed in, save the phone now.
      final user = res.user;
      if (res.session != null && user != null) {
        try {
          await Supabase.instance.client
              .from('profiles')
              .update({
                'full_name': _name.text.trim(),
                'phone': cleanPhone(_phone.text),
              })
              .eq('id', user.id);
        } catch (_) {}
        await Supabase.instance.client.auth.signOut();
      }

      if (!mounted) return;
      showAppSnack(context, 'Account Created. Check your UPSI Email to verify.');
      if (mounted) Navigator.of(context).pop();
    } on AuthException catch (e) {
      if (!mounted) return;
      final m = e.message.toLowerCase();
      final text = m.contains('already') || m.contains('registered')
          ? 'This email already has an account. Sign in instead.'
          : e.message;
      showAppSnack(context, text, success: false);
    } catch (_) {
      if (mounted) {
        showAppSnack(
          context,
          'Unable to create account. Check your connection and try again.',
          success: false,
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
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
                title: 'Create Student Account',
                subtitle: 'UPSI students only. Read and accept the NexRide Rules.',
                height: 300,
                showBack: true,
                big: false,
              ),
              Transform.translate(
                offset: const Offset(0, -40),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AuthCard(
                        child: Form(
                          key: _formKey,
                          child: AutofillGroup(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                AuthField(
                                  label: 'Full Name',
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
                                  label: 'UPSI Student Email',
                                  controller: _email,
                                  icon: Icons.mail_outline_rounded,
                                  hint: 'd2023xxxxxxx@siswa.upsi.edu.my',
                                  keyboardType: TextInputType.emailAddress,
                                  textInputAction: TextInputAction.next,
                                  autofillHints: const [AutofillHints.email],
                                  validator: validateUpsiEmail,
                                  helper: const AuthHelper(
                                    'Must end with @siswa.upsi.edu.my. We will email you a verification link.',
                                  ),
                                ),
                                const SizedBox(height: 14),
                                AuthField(
                                  label: 'Matric No.',
                                  controller: _matric,
                                  icon: Icons.badge_outlined,
                                  hint: 'D20231077777',
                                  textInputAction: TextInputAction.next,
                                  validator: (v) => validateMatric(v, _email.text),
                                  helper: const AuthHelper(
                                    'One account per Matric No. It must match your UPSI email.',
                                  ),
                                ),
                                const SizedBox(height: 14),
                                AuthField(
                                  label: 'Phone Number',
                                  controller: _phone,
                                  icon: Icons.phone_outlined,
                                  hint: '01X-XXX XXXX',
                                  keyboardType: TextInputType.phone,
                                  textInputAction: TextInputAction.next,
                                  autofillHints: const [
                                    AutofillHints.telephoneNumber,
                                  ],
                                  validator: (v) => isValidMyPhone(v ?? '')
                                      ? null
                                      : 'Enter a valid Malaysian number, e.g. 012-345 6789.',
                                  helper: const AuthHelper(
                                    'Only NexRide Admin can see your phone number.',
                                  ),
                                ),
                                const SizedBox(height: 14),
                                AuthField(
                                  label: 'Password',
                                  controller: _password,
                                  icon: Icons.lock_outline_rounded,
                                  hint: 'Create a password',
                                  password: true,
                                  textInputAction: TextInputAction.done,
                                  autofillHints: const [
                                    AutofillHints.newPassword,
                                  ],
                                  onChanged: (_) => setState(() {}),
                                  validator: (_) => _strong
                                      ? null
                                      : 'Use at least 8 characters with a number.',
                                  helper: Row(
                                    children: [
                                      Icon(
                                        _strong
                                            ? Icons.check_rounded
                                            : Icons.circle_outlined,
                                        size: 14,
                                        color: _strong ? Nx.green : Nx.faint,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        'At least 8 characters with a number',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: _strong ? Nx.green : Nx.muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      TermsChecklist(
                        ticked: _ticked,
                        error: _termsError,
                        onChanged: (t) => setState(() {
                          _ticked = t;
                          _termsError = false;
                        }),
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 52,
                        child: ElevatedButton(
                          onPressed: _loading ? null : _register,
                          style: nxPrimaryButton(),
                          child: _loading
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text('Create Account'),
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Terms v$kTermsFallbackVersion · Your acceptance is saved with the date and '
                        'time. Google Sign In shows the same Terms once.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          color: Color(0xFF52525B),
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: 14),
                      const AuthNote(
                        icon: Icons.directions_car_outlined,
                        color: Nx.teal,
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text:
                                    'Everyone starts as a passenger. Want to drive? Verify your licence later in ',
                              ),
                              TextSpan(
                                text: 'Profile → Driver verification',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                              TextSpan(text: '.'),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      AuthSwitchLine(
                        text: 'Already have an account?',
                        action: 'Sign in',
                        onTap: () => Navigator.of(context).maybePop(),
                      ),
                      const SizedBox(height: 12),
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
}
