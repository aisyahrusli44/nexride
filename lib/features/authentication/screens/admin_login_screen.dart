import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/nexride_ui.dart';
import '../widgets/auth_widgets.dart';
import '../widgets/login_form.dart';

/// Sign in for NexRide admins. Any email works, but only admin accounts get in.
class AdminLoginScreen extends StatelessWidget {
  const AdminLoginScreen({super.key});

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
                title: 'Admin sign in',
                subtitle: 'For NexRide staff only.',
                height: 320,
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
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                const Expanded(
                                  child: Text(
                                    'Admin sign in',
                                    style: TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                      color: Nx.ink,
                                    ),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Nx.purpleSoft,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const Text(
                                    'ADMIN',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: Nx.purple,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            const LoginForm(adminMode: true),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      const AuthNote(
                        icon: Icons.admin_panel_settings_outlined,
                        color: Nx.purple,
                        child: Text(
                          'Any email works here (for example @gmail.com), but only accounts set as admin in NexRide can sign in. Students should use the normal sign in.',
                        ),
                      ),
                      const SizedBox(height: 10),
                      AuthSwitchLine(
                        text: '',
                        action: '← Back to student sign in',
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
