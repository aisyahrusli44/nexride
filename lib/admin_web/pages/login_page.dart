import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../constants/upsi_contacts.dart';
import '../services/admin_session.dart';
import '../theme/admin_theme.dart';
import '../widgets/admin_layout.dart';
import '../widgets/common.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _sendingReset = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _skipIfSignedIn();
  }

  /// Already signed in as an admin (e.g. page reload) -> straight in.
  Future<void> _skipIfSignedIn() async {
    final s = AdminSession.instance;
    if (!s.signedIn) return;
    try {
      if (await s.checkAdmin()) {
        if (mounted) wGo(context, AdminRoutes.dashboard);
      } else {
        await s.signOut();
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    final email = _email.text.trim();
    final password = _password.text;
    // 1. UPSI email only. Checked before calling Supabase.
    if (!isUpsiEmail(email)) {
      _fail('Use your UPSI email (@upsi.edu.my).');
      return;
    }
    if (password.isEmpty) {
      _fail('Enter your password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final s = AdminSession.instance;
    final auth = Supabase.instance.client.auth;
    try {
      try {
        await auth.signInWithPassword(email: email, password: password);
      } on AuthException catch (e) {
        // With "Confirm email" on, Supabase refuses unverified sign-ins.
        if (_notConfirmed(e)) {
          await _resend(email);
          _fail("Please verify your UPSI email first. We've sent you a link.");
          return;
        }
        rethrow;
      }
      // 2. Email must be verified.
      if (s.user?.emailConfirmedAt == null) {
        await s.signOut();
        await _resend(email);
        _fail("Please verify your UPSI email first. We've sent you a link.");
        return;
      }
      // 3. Role must be admin.
      if (!await s.checkAdmin()) {
        await s.signOut();
        _fail('This account is not an admin.');
        return;
      }
      if (mounted) wGo(context, AdminRoutes.dashboard);
    } on AuthException catch (e) {
      _fail(
        e.message.toLowerCase().contains('invalid')
            ? 'Wrong email or password.'
            : e.message,
      );
    } catch (e) {
      _fail(wErrorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _notConfirmed(AuthException e) =>
      e.code == 'email_not_confirmed' ||
      e.message.toLowerCase().contains('not confirmed');

  /// Send the verification link again. The link opens this console.
  Future<void> _resend(String email) async {
    try {
      await Supabase.instance.client.auth.resend(
        type: OtpType.signup,
        email: email,
        emailRedirectTo: '${Uri.base.origin}/',
      );
    } catch (_) {
      // Too many requests etc. The red message still tells them to verify.
    }
  }

  /// "Forgot password?": email a reset link that opens this console.
  Future<void> _forgot() async {
    final email = _email.text.trim();
    if (!isUpsiEmail(email)) {
      _fail('Enter your UPSI email (@upsi.edu.my) first.');
      return;
    }
    setState(() => _sendingReset = true);
    try {
      await Supabase.instance.client.auth.resetPasswordForEmail(
        email,
        redirectTo: '${Uri.base.origin}/',
      );
      if (!mounted) return;
      setState(() => _error = null);
      wSuccess(context, 'Password reset link sent to $email.');
    } catch (e) {
      _fail('Could not send the reset link. ${wErrorText(e)}');
    } finally {
      if (mounted) setState(() => _sendingReset = false);
    }
  }

  /// Red error in the card and a red popup.
  void _fail(String message) {
    if (!mounted) return;
    setState(() => _error = message);
    wError(context, message);
  }

  @override
  Widget build(BuildContext context) {
    return AuthFrame(
      card: AutofillGroup(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 18,
          children: [
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Sign in',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.33,
                    color: W.ink,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  'Use your UPSI admin email to continue.',
                  style: W.pageDesc,
                ),
              ],
            ),
            WField(
              label: 'Email',
              controller: _email,
              hint: 'yourname@upsi.edu.my',
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              onSubmitted: (_) => _signIn(),
            ),
            WField(
              label: 'Password',
              controller: _password,
              obscure: true,
              hint: 'Your password',
              autofillHints: const [AutofillHints.password],
              labelTrailing: _sendingReset
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: W.plum,
                      ),
                    )
                  : WLink('Forgot password?', onTap: _forgot),
              onSubmitted: (_) => _signIn(),
            ),
            if (_error != null) WResultBox(_error!, success: false),
            WButton(
              'Sign in',
              onPressed: _signIn,
              busy: _busy,
              height: 40,
              expand: true,
            ),
            const AuthCardFooter(
              'Only verified @upsi.edu.my accounts with the admin role can sign in.',
            ),
          ],
        ),
      ),
    );
  }
}

// ===========================================================================
// Shared frame for Sign in and Reset password
// ===========================================================================

class AuthFrame extends StatelessWidget {
  const AuthFrame({super.key, required this.card});

  final Widget card;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: W.page,
      body: LayoutBuilder(
        builder: (context, c) {
          final wide = c.maxWidth >= W.drawerBelow;
          final left = CustomPaint(
            painter: const _DotsPainter(),
            child: Container(
              padding: const EdgeInsets.all(48),
              alignment: Alignment.center,
              child: _brand(),
            ),
          );
          final right = Container(
            padding: EdgeInsets.all(wide ? 48 : 20),
            alignment: Alignment.center,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  constraints: const BoxConstraints(maxWidth: 400),
                  padding: const EdgeInsets.all(32),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: W.border),
                    boxShadow: W.raisedShadow,
                  ),
                  child: card,
                ),
                const SizedBox(height: 18),
                const Text(
                  '© 2026 UPSI NexRide · Admin console v1.0',
                  style: TextStyle(fontSize: 12, color: W.subtle),
                ),
              ],
            ),
          );
          if (wide) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: ColoredBox(color: W.sidebar, child: left),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: c.maxHeight),
                      child: right,
                    ),
                  ),
                ),
              ],
            );
          }
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ColoredBox(color: W.sidebar, child: left),
                right,
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _brand() => Column(
    mainAxisSize: MainAxisSize.min,
    spacing: 28,
    children: [
      Image.asset(
        'assets/images/nexride_logo_full.png',
        width: 230,
        semanticLabel: 'NexRide',
      ),
      Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: W.yellow,
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_outline_rounded, size: 14, color: _pillInk),
            SizedBox(width: 6),
            Text(
              'ADMIN CONSOLE',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.72,
                color: _pillInk,
              ),
            ),
          ],
        ),
      ),
      const FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            _Chip(
              Icons.verified_user_outlined,
              'Driver verification',
              Color(0xFFF59E0B),
            ),
            _Chip(Icons.flag_outlined, 'Reports & SOS', Color(0xFFEF4444)),
            _Chip(
              Icons.location_on_outlined,
              'Pickup places',
              Color(0xFF14B8A6),
            ),
          ],
        ),
      ),
    ],
  );
}

/// Divider + shield line at the bottom of the sign-in card.
class AuthCardFooter extends StatelessWidget {
  const AuthCardFooter(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Divider(height: 1, color: W.divider),
      const SizedBox(height: 14),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.shield_outlined, size: 15, color: W.muted),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: W.small.copyWith(height: 1.45))),
        ],
      ),
    ],
  );
}

/// Dark plum text on the yellow "ADMIN CONSOLE" pill.
const _pillInk = Color(0xFF3D1A3F);

/// Tinted feature chip: colour at 22% with a 45% border, white icon + text.
class _Chip extends StatelessWidget {
  const _Chip(this.icon, this.label, this.color);
  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    height: 32,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.22),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: color.withValues(alpha: 0.45)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: Colors.white),
        const SizedBox(width: 7),
        Text(
          label,
          style: const TextStyle(fontSize: 12.5, color: Colors.white),
        ),
      ],
    ),
  );
}

/// 1px dots every 22px.
class _DotsPainter extends CustomPainter {
  const _DotsPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = const Color(0x14FFFFFF); // white ~8%
    for (double y = 11; y < size.height; y += 22) {
      for (double x = 11; x < size.width; x += 22) {
        canvas.drawCircle(Offset(x, y), 1, p);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
