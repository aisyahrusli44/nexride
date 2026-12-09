import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../theme/admin_theme.dart';
import '../widgets/admin_layout.dart';
import '../widgets/common.dart';
import 'login_page.dart';

/// Opened from the "Forgot password?" email link. Supabase has already
/// signed the user in for recovery; here they choose a new password.
class ResetPasswordPage extends StatefulWidget {
  const ResetPasswordPage({super.key});

  @override
  State<ResetPasswordPage> createState() => _ResetPasswordPageState();
}

class _ResetPasswordPageState extends State<ResetPasswordPage> {
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final p = _password.text;
    String? error;
    if (Supabase.instance.client.auth.currentUser == null) {
      error = 'This reset link has expired. Ask for a new one from Sign in.';
    } else if (p.length < 8) {
      error = 'Use at least 8 characters.';
    } else if (p != _confirm.text) {
      error = 'The two passwords do not match.';
    }
    if (error != null) {
      setState(() => _error = error);
      wError(context, error);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await Supabase.instance.client.auth.updateUser(
        UserAttributes(password: p),
      );
      if (!mounted) return;
      wSuccess(context, 'Password changed. Welcome back.');
      // The guard on the Dashboard still checks the UPSI email and admin role.
      wGo(context, AdminRoutes.dashboard);
    } catch (e) {
      final m = 'Could not change the password. ${wErrorText(e)}';
      if (mounted) {
        setState(() => _error = m);
        wError(context, m);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AuthFrame(
      card: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 18,
        children: [
          const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Set a new password',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.33,
                  color: W.ink,
                ),
              ),
              SizedBox(height: 4),
              Text(
                'Choose a password with at least 8 characters.',
                style: W.pageDesc,
              ),
            ],
          ),
          WField(
            label: 'New password',
            controller: _password,
            obscure: true,
            autofillHints: const [AutofillHints.newPassword],
          ),
          WField(
            label: 'Confirm new password',
            controller: _confirm,
            obscure: true,
            onSubmitted: (_) => _save(),
          ),
          if (_error != null) WResultBox(_error!, success: false),
          WButton(
            'Save password',
            onPressed: _save,
            busy: _busy,
            height: 40,
            expand: true,
          ),
          Center(
            child: WLink(
              'Back to sign in',
              onTap: () => wGo(context, AdminRoutes.login),
            ),
          ),
        ],
      ),
    );
  }
}
