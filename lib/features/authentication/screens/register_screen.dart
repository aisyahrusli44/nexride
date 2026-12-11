import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../safety/emergency_contact.dart' show cleanPhone, isValidMyPhone;
import '../widgets/auth_widgets.dart';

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
  final _password = TextEditingController();

  bool _agree = false;
  bool _loading = false;

  late final TapGestureRecognizer _rulesTap = TapGestureRecognizer()
    ..onTap = () => _showInfo(_rules);
  late final TapGestureRecognizer _privacyTap = TapGestureRecognizer()
    ..onTap = () => _showInfo(_privacy);

  static const _rules = (
    'Community rules',
    '• Be on time. Passengers wait at the pickup point; drivers leave within their waiting time.\n'
        '• Be respectful in chat and in the car.\n'
        '• Pay the agreed fare by DuitNow QR or cash. NexRide never holds your money.\n'
        '• Drive safely and follow road laws.\n'
        '• Report unsafe behaviour. Repeated reports can lead to warnings or suspension.',
  );

  static const _privacy = (
    'Privacy policy',
    '• We only use your UPSI email, name and phone number to run NexRide.\n'
        '• Your phone number is shown only to people on the same ride.\n'
        '• A driver\'s live location is shared only with passengers on that ride, until it ends.\n'
        '• Driver documents are seen only by NexRide admins for verification.\n'
        '• Ratings are anonymous.',
  );

  bool get _strong =>
      _password.text.length >= 8 && RegExp(r'\d').hasMatch(_password.text);

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _phone.dispose();
    _password.dispose();
    _rulesTap.dispose();
    _privacyTap.dispose();
    super.dispose();
  }

  void _showInfo((String, String) info) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(info.$1),
        content: SingleChildScrollView(
          child: Text(info.$2, style: const TextStyle(height: 1.5)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _register() async {
    FocusScope.of(context).unfocus();
    if (!_agree || _loading || !_formKey.currentState!.validate()) return;

    setState(() => _loading = true);
    try {
      final res = await Supabase.instance.client.auth.signUp(
        email: _email.text.trim(),
        password: _password.text,
        data: {
          'full_name': _name.text.trim(),
          'phone': cleanPhone(_phone.text),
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
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          icon: const Icon(
            Icons.mark_email_read_outlined,
            color: Nx.green,
            size: 36,
          ),
          title: const Text('Check your email'),
          content: Text(
            'We sent a verification link to ${_email.text.trim()}. Open it, then come back and sign in.',
            textAlign: TextAlign.center,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Back to sign in'),
            ),
          ],
        ),
      );
      if (mounted) Navigator.of(context).pop();
    } on AuthException catch (e) {
      if (!mounted) return;
      final m = e.message.toLowerCase();
      final text = m.contains('already') || m.contains('registered')
          ? 'This email already has an account. Sign in instead.'
          : e.message;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Unable to create account. Check your connection and try again.',
            ),
          ),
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
                title: 'Create your account',
                subtitle: 'Takes less than a minute. UPSI students only.',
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
                                  label: 'Student email',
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
                                  label: 'Phone number',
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
                                    'So your driver or passengers can reach you.',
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
                                const SizedBox(height: 14),
                                Semantics(
                                  checked: _agree,
                                  child: InkWell(
                                    onTap: () =>
                                        setState(() => _agree = !_agree),
                                    borderRadius: BorderRadius.circular(8),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 4,
                                      ),
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Container(
                                            width: 22,
                                            height: 22,
                                            margin: const EdgeInsets.only(
                                              top: 1,
                                            ),
                                            decoration: BoxDecoration(
                                              color: _agree
                                                  ? Nx.purple
                                                  : Colors.white,
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                              border: _agree
                                                  ? null
                                                  : Border.all(
                                                      color: Nx.faint,
                                                      width: 2,
                                                    ),
                                            ),
                                            child: _agree
                                                ? const Icon(
                                                    Icons.check_rounded,
                                                    size: 15,
                                                    color: Colors.white,
                                                  )
                                                : null,
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Text.rich(
                                              TextSpan(
                                                style: const TextStyle(
                                                  fontSize: 13,
                                                  color: Color(0xFF3F3F46),
                                                  height: 1.5,
                                                ),
                                                children: [
                                                  const TextSpan(
                                                    text:
                                                        'I agree to the NexRide ',
                                                  ),
                                                  TextSpan(
                                                    text: 'community rules',
                                                    style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: Nx.purple,
                                                    ),
                                                    recognizer: _rulesTap,
                                                  ),
                                                  const TextSpan(text: ' and '),
                                                  TextSpan(
                                                    text: 'privacy policy',
                                                    style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: Nx.purple,
                                                    ),
                                                    recognizer: _privacyTap,
                                                  ),
                                                  const TextSpan(text: '.'),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 16),
                                SizedBox(
                                  height: 52,
                                  child: ElevatedButton(
                                    onPressed: _agree && !_loading
                                        ? _register
                                        : null,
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
                                        : const Text('Create account'),
                                  ),
                                ),
                              ],
                            ),
                          ),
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
