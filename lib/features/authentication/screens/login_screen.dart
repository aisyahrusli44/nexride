import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/nexride_ui.dart';
import '../widgets/auth_widgets.dart';
import '../widgets/login_form.dart';
import 'admin_login_screen.dart';
import 'register_screen.dart';

/// Sign in: campus photo header, white card with the form.
class LoginScreen extends StatelessWidget {
  const LoginScreen({super.key});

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
                title: 'Your campus.\nYour way there.',
                subtitle:
                    'Share rides between KSAS and KSAJS with fellow UPSI students.',
              ),
              Transform.translate(
                offset: const Offset(0, -40),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const AuthCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Sign in',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: Nx.ink,
                              ),
                            ),
                            SizedBox(height: 16),
                            LoginForm(),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      const AuthNote(
                        icon: Icons.verified_user_outlined,
                        color: Nx.green,
                        child: Text(
                          'Only UPSI student emails can sign up, so every passenger and driver is a verified student.',
                        ),
                      ),
                      const SizedBox(height: 10),
                      AuthSwitchLine(
                        text: 'New to NexRide?',
                        action: 'Create student account',
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const RegisterScreen(),
                          ),
                        ),
                      ),
                      AuthSwitchLine(
                        text: 'NexRide staff?',
                        action: 'Login as Admin',
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const AdminLoginScreen(),
                          ),
                        ),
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
