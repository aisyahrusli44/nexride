import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/push/push_service.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../authentication/screens/login_screen.dart';
import '../services/admin_service.dart';
import '../widgets/admin_widgets.dart';

/// Admin "Account" tab: who is signed in, account details, tips, log out.
class AdminAccountScreen extends StatefulWidget {
  const AdminAccountScreen({super.key});

  @override
  State<AdminAccountScreen> createState() => _AdminAccountScreenState();
}

class _AdminAccountScreenState extends State<AdminAccountScreen> {
  final _supabase = Supabase.instance.client;
  final _service = AdminService();
  String _name = 'Admin';

  static const _tips = [
    (
      "Fixing a student's gender",
      "Students can't change their gender in the app. If one was saved by mistake, fix it in the Supabase table editor (profiles → gender).",
    ),
    (
      'Who can see licence photos',
      'Licence photos are private. Only admins can open them, and only to review a driver.',
    ),
    (
      'How to approve a driver',
      "Check that the licence photo is clear, the name matches the student's profile and the car details look right. If anything is unclear, reject it with a short reason so the student can fix it.",
    ),
    (
      'When a report is urgent',
      'Unsafe driving, harassment and threats are urgent. Handle these first, before normal reports such as no-shows.',
    ),
    (
      'Warn or suspend a driver',
      'Warn for a first minor issue, such as rude messages. Suspend for unsafe driving, repeated reports or anything that puts a student at risk.',
    ),
    (
      'What to do when someone presses SOS',
      'Open the SOS alert on the Dashboard and call the student first. If they are in danger, call 999 or UPSI security. Once they are safe, check the driver and ride details, warn or suspend if needed, then tap Mark as handled with a short note.',
    ),
  ];

  @override
  void initState() {
    super.initState();
    _service.myName().then((n) {
      if (mounted) setState(() => _name = n);
    });
  }

  Future<void> _logout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Log out?'),
        content: const Text('You will need to sign in again to use NexRide.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: Nx.red),
            child: const Text('Log out'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await PushService.instance.unregister();
    await _supabase.auth.signOut();
    if (!mounted) return;
    Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (_) => false,
    );
  }

  String _since() {
    final t = DateTime.tryParse(
      _supabase.auth.currentUser?.createdAt ?? '',
    )?.toLocal();
    if (t == null) return '-';
    return '${adminDate(t.toIso8601String())} ${t.year}';
  }

  @override
  Widget build(BuildContext context) {
    final email = _supabase.auth.currentUser?.email ?? '';
    final initial = _name.isNotEmpty ? _name[0].toUpperCase() : 'A';

    return ListView(
      padding: EdgeInsets.zero,
      children: [
        AdminHeader(
          title: 'Account',
          bottomPadding: 56,
          trailing: Material(
            color: Colors.white.withValues(alpha: 0.14),
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: _logout,
              child: const SizedBox(
                width: 44,
                height: 44,
                child: Icon(
                  Icons.logout_rounded,
                  color: Colors.white,
                  size: 20,
                  semanticLabel: 'Log out',
                ),
              ),
            ),
          ),
        ),
        Transform.translate(
          offset: const Offset(0, -40),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (AdminDesktop.of(context))
                  AdminColumns(
                    leftFlex: 2,
                    rightFlex: 3,
                    left: [
                      Container(
                        padding: const EdgeInsets.all(18),
                        decoration: Nx.cardBox(),
                        child: Row(
                          children: [
                            Container(
                              width: 60,
                              height: 60,
                              alignment: Alignment.center,
                              decoration: const BoxDecoration(
                                color: Nx.purpleSoft,
                                shape: BoxShape.circle,
                              ),
                              child: Text(
                                initial,
                                style: const TextStyle(
                                  fontSize: 24,
                                  fontWeight: FontWeight.w800,
                                  color: Nx.purpleDark,
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _name,
                                    style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w700,
                                      color: Nx.ink,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    email,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: Nx.muted,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  const NxPill(
                                    'Administrator',
                                    color: Nx.purpleDark,
                                    background: Nx.purpleSoft,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      const NxSectionTitle('Account details'),
                      const SizedBox(height: 10),
                      Container(
                        decoration: Nx.cardBox(),
                        child: Column(
                          children: [
                            _detail('Role', 'Administrator'),
                            const Divider(height: 1, color: Nx.line),
                            _detail('Signed in with', 'Email · any domain'),
                            const Divider(height: 1, color: Nx.line),
                            _detail('Admin since', _since()),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        height: 52,
                        child: OutlinedButton(
                          onPressed: _logout,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Nx.red,
                            backgroundColor: Colors.white,
                            side: const BorderSide(
                              color: Color(0xFFFECACA),
                              width: 1.5,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            textStyle: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          child: const Text('Log out'),
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Center(
                        child: Text(
                          'UPSI NexRide · Admin · v1.0.0',
                          style: TextStyle(fontSize: 12, color: Nx.faint),
                        ),
                      ),
                    ],
                    right: [
                      // Start below the purple header (title is dark text).
                      const SizedBox(height: 52),
                      const NxSectionTitle('Good to know'),
                      const SizedBox(height: 10),
                      Container(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0xFFECECEE)),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Theme(
                          data: Theme.of(
                            context,
                          ).copyWith(dividerColor: Colors.transparent),
                          child: Column(
                            children: [
                              for (var i = 0; i < _tips.length; i++) ...[
                                if (i > 0)
                                  const Divider(height: 1, color: Nx.line),
                                ExpansionTile(
                                  tilePadding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                  ),
                                  childrenPadding: const EdgeInsets.fromLTRB(
                                    14,
                                    0,
                                    14,
                                    14,
                                  ),
                                  expandedAlignment: Alignment.centerLeft,
                                  iconColor: Nx.muted,
                                  collapsedIconColor: Nx.faint,
                                  title: Text(
                                    _tips[i].$1,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: Nx.ink,
                                    ),
                                  ),
                                  children: [
                                    Text(
                                      _tips[i].$2,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        color: Nx.subtle,
                                        height: 1.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  )
                else ...[
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: Nx.cardBox(),
                    child: Row(
                      children: [
                        Container(
                          width: 60,
                          height: 60,
                          alignment: Alignment.center,
                          decoration: const BoxDecoration(
                            color: Nx.purpleSoft,
                            shape: BoxShape.circle,
                          ),
                          child: Text(
                            initial,
                            style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w800,
                              color: Nx.purpleDark,
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _name,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  color: Nx.ink,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                email,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: Nx.muted,
                                ),
                              ),
                              const SizedBox(height: 6),
                              const NxPill(
                                'Administrator',
                                color: Nx.purpleDark,
                                background: Nx.purpleSoft,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  const NxSectionTitle('Account details'),
                  const SizedBox(height: 10),
                  Container(
                    decoration: Nx.cardBox(),
                    child: Column(
                      children: [
                        _detail('Role', 'Administrator'),
                        const Divider(height: 1, color: Nx.line),
                        _detail('Signed in with', 'Email · any domain'),
                        const Divider(height: 1, color: Nx.line),
                        _detail('Admin since', _since()),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  const NxSectionTitle('Good to know'),
                  const SizedBox(height: 10),
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFECECEE)),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Theme(
                      data: Theme.of(
                        context,
                      ).copyWith(dividerColor: Colors.transparent),
                      child: Column(
                        children: [
                          for (var i = 0; i < _tips.length; i++) ...[
                            if (i > 0) const Divider(height: 1, color: Nx.line),
                            ExpansionTile(
                              tilePadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              childrenPadding: const EdgeInsets.fromLTRB(
                                14,
                                0,
                                14,
                                14,
                              ),
                              expandedAlignment: Alignment.centerLeft,
                              iconColor: Nx.muted,
                              collapsedIconColor: Nx.faint,
                              title: Text(
                                _tips[i].$1,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: Nx.ink,
                                ),
                              ),
                              children: [
                                Text(
                                  _tips[i].$2,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: Nx.subtle,
                                    height: 1.5,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    height: 52,
                    child: OutlinedButton(
                      onPressed: _logout,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Nx.red,
                        backgroundColor: Colors.white,
                        side: const BorderSide(
                          color: Color(0xFFFECACA),
                          width: 1.5,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      child: const Text('Log out'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Center(
                    child: Text(
                      'UPSI NexRide · Admin · v1.0.0',
                      style: TextStyle(fontSize: 12, color: Nx.faint),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
    child: Row(
      children: [
        Text(label, style: const TextStyle(fontSize: 13.5, color: Nx.muted)),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: Nx.ink,
            ),
          ),
        ),
      ],
    ),
  );
}
