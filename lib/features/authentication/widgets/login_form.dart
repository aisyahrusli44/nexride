import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:nexride/features/admin/screens/admin_shell.dart';
import 'package:nexride/features/navigation/screens/main_navigation_screen.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../screens/complete_profile_screen.dart';
import '../screens/forgot_password_screen.dart';
import '../services/google_auth_service.dart';
import '../services/remember_me.dart';
import 'auth_widgets.dart';

/// Email + password sign in.
/// Student mode: UPSI emails only. Admin mode: any email, but the account must be an admin.
class LoginForm extends StatefulWidget {
  const LoginForm({super.key, this.adminMode = false});

  final bool adminMode;

  @override
  State<LoginForm> createState() => _LoginFormState();
}

class _LoginFormState extends State<LoginForm> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isLoading = false;
  bool _googleLoading = false;
  bool _remember = true;

  @override
  void initState() {
    super.initState();
    _loadRemember();
  }

  Future<void> _loadRemember() async {
    final on = await RememberMe.enabled();
    final email = on ? await RememberMe.savedEmail() : null;
    if (!mounted) return;
    setState(() {
      _remember = on;
      if (email != null && _emailController.text.isEmpty) {
        _emailController.text = email;
      }
    });
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  String _friendly(AuthException e) {
    final m = e.message.toLowerCase();
    if (m.contains('invalid login') || m.contains('invalid credentials')) {
      return 'Wrong email or password. Please try again.';
    }
    if (m.contains('email not confirmed')) {
      return 'Please verify your email first. Check your inbox for the link.';
    }
    return e.message;
  }

  /// Admin sign in accepts any normal email address (e.g. @gmail.com).
  String? _validateAnyEmail(String? value) {
    final email = value?.trim() ?? '';
    if (email.isEmpty) return 'Please enter your admin email.';
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      return 'Enter a valid email address.';
    }
    return null;
  }

  void _toast(String message) {
    if (!mounted) return;
    nxError(context, message); // sign-in problems are errors: red
  }

  Future<void> _handleLogin() async {
    FocusScope.of(context).unfocus();
    if (_isLoading || !_formKey.currentState!.validate()) return;

    setState(() => _isLoading = true);
    final supabase = Supabase.instance.client;
    try {
      final response = await supabase.auth.signInWithPassword(
        email: _emailController.text.trim(),
        password: _passwordController.text,
      );
      final user = response.user;
      if (user == null) {
        throw const AuthException('Unable to sign in. Please try again.');
      }

      final profile = await supabase
          .from('profiles')
          .select('role, phone, full_name')
          .eq('id', user.id)
          .maybeSingle();
      final isAdmin = profile?['role'] == 'admin';

      // Admin sign in is only for admin accounts.
      if (widget.adminMode && !isAdmin) {
        await supabase.auth.signOut();
        _toast('This account is not an admin. Please use the student sign in.');
        return;
      }

      // Copy the phone number and name typed at sign-up into the profile (first sign in).
      final meta = user.userMetadata ?? {};
      final updates = <String, dynamic>{};
      final metaPhone = meta['phone']?.toString().trim() ?? '';
      final metaName = meta['full_name']?.toString().trim() ?? '';
      if (metaPhone.isNotEmpty &&
          (profile?['phone']?.toString().trim() ?? '').isEmpty) {
        updates['phone'] = metaPhone;
      }
      if (metaName.isNotEmpty &&
          (profile?['full_name']?.toString().trim() ?? '').isEmpty) {
        updates['full_name'] = metaName;
      }
      if (updates.isNotEmpty) {
        try {
          await supabase.from('profiles').update(updates).eq('id', user.id);
        } catch (_) {}
      }

      await RememberMe.save(remember: _remember, email: _emailController.text);
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(
          builder: (_) =>
              isAdmin ? const AdminShell() : const MainNavigationScreen(),
        ),
        (route) => false,
      );
    } on AuthException catch (e) {
      _toast(_friendly(e));
    } catch (_) {
      _toast('Unable to sign in. Check your connection and try again.');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// Student sign in with Google (UPSI accounts only).
  Future<void> _handleGoogle() async {
    FocusScope.of(context).unfocus();
    if (_isLoading || _googleLoading) return;
    setState(() => _googleLoading = true);
    try {
      final outcome = await GoogleAuthService.instance.signIn();
      if (!mounted || outcome == GoogleSignInOutcome.cancelled) return;
      await RememberMe.save(
        remember: _remember,
        email: Supabase.instance.client.auth.currentUser?.email,
      );
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(
          builder: (_) => outcome == GoogleSignInOutcome.completeProfile
              ? const CompleteProfileScreen()
              : const MainNavigationScreen(),
        ),
        (route) => false,
      );
    } on GoogleSignInFailure catch (e) {
      if (mounted) nxError(context, e.message);
    } catch (e) {
      debugPrint('Google sign-in error: $e');
      if (mounted) nxError(context, 'Google sign-in failed. Please try again.');
    } finally {
      if (mounted) setState(() => _googleLoading = false);
    }
  }

  Widget _googleSection() {
    const line = Expanded(child: Divider(height: 1, color: Color(0xFFE4E4E7)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 18),
        const Row(
          children: [
            line,
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                'Or',
                style: TextStyle(fontSize: 13, color: Nx.muted),
              ),
            ),
            line,
          ],
        ),
        const SizedBox(height: 18),
        SizedBox(
          height: 52,
          child: OutlinedButton(
            onPressed: _isLoading || _googleLoading ? null : _handleGoogle,
            style: OutlinedButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: Nx.ink,
              side: const BorderSide(color: Color(0xFFE4E4E7)),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              textStyle: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
            child: _googleLoading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Nx.purple,
                    ),
                  )
                : Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SvgPicture.asset(
                        'assets/images/google_g.svg',
                        width: 20,
                        height: 20,
                      ),
                      const SizedBox(width: 12),
                      const Text('Continue with Google'),
                    ],
                  ),
          ),
        ),
        const SizedBox(height: 10),
        const Text(
          'Use your UPSI student Google account (@siswa.upsi.edu.my).',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: Nx.muted),
        ),
      ],
    );
  }

  Widget _rememberRow() {
    return MergeSemantics(
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => setState(() => _remember = !_remember),
        child: Row(
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: Checkbox(
                value: _remember,
                activeColor: Nx.purple,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
                onChanged: (v) => setState(() => _remember = v ?? true),
              ),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Remember me',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: Nx.ink,
                    ),
                  ),
                  Text(
                    'Stay signed in on this phone',
                    style: TextStyle(fontSize: 12, color: Nx.muted),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final admin = widget.adminMode;
    return Form(
      key: _formKey,
      child: AutofillGroup(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AuthField(
              label: admin ? 'Admin email' : 'Student email',
              controller: _emailController,
              icon: Icons.mail_outline_rounded,
              hint: admin
                  ? 'Enter your admin email'
                  : 'Enter your UPSI student email',
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              autofillHints: const [AutofillHints.email],
              validator: admin ? _validateAnyEmail : validateUpsiEmail,
            ),
            const SizedBox(height: 16),
            AuthField(
              label: 'Password',
              controller: _passwordController,
              icon: Icons.lock_outline_rounded,
              hint: 'Enter your password',
              password: true,
              textInputAction: TextInputAction.done,
              autofillHints: const [AutofillHints.password],
              validator: (v) => (v == null || v.isEmpty)
                  ? 'Please enter your password.'
                  : null,
              onSubmitted: (_) => _handleLogin(),
              labelTrailing: TextButton(
                onPressed: _isLoading
                    ? null
                    : () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const ForgotPasswordScreen(),
                        ),
                      ),
                style: TextButton.styleFrom(
                  foregroundColor: Nx.purple,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                child: const Text('Forgot password?'),
              ),
            ),
            const SizedBox(height: 10),
            _rememberRow(),
            const SizedBox(height: 14),
            SizedBox(
              height: 52,
              child: ElevatedButton(
                onPressed: _isLoading ? null : _handleLogin,
                style: nxPrimaryButton(),
                child: _isLoading
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(admin ? 'Sign in as admin' : 'Sign in'),
              ),
            ),
            if (!admin) _googleSection(),
          ],
        ),
      ),
    );
  }
}
