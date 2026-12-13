import 'package:flutter/material.dart';

import '../services/admin_push.dart';
import '../services/admin_session.dart';
import '../theme/admin_theme.dart';
import '../widgets/admin_layout.dart';
import '../widgets/common.dart';

const _faq = [
  (
    'What to do when someone presses SOS',
    'Open the SOS alert on the Dashboard. Call the student first. If they are '
        'in danger, call 999 or the UPSI Security hotline (KSAJS +605-450 6969, '
        'KSAS +6015-4879 7999). Once they are safe, check the '
        'driver and ride details, warn or suspend if needed, then click Mark '
        'as handled with a short note.',
  ),
  (
    'Fixing a student\'s gender',
    'Students can\'t change their gender in the app. If one was saved by '
        'mistake, fix it in the Supabase table editor (profiles → gender).',
  ),
  (
    'Who can see licence photos',
    'Licence photos are private. Only admins can open them, and only to '
        'review a driver.',
  ),
  (
    'How to approve a driver',
    'Check that the licence photo is clear, the name matches the student\'s '
        'profile and the car details look right. If anything is unclear, '
        'reject it with a short reason so the student can fix it.',
  ),
  (
    'When a report is urgent',
    'Unsafe driving, harassment and threats are urgent. Handle these first, '
        'before normal reports such as no-shows.',
  ),
  (
    'Warn or suspend a driver',
    'Warn for a first minor issue, such as rude messages. Suspend for unsafe '
        'driving, repeated reports or anything that puts a student at risk.',
  ),
];

class AccountPage extends StatelessWidget {
  const AccountPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AdminSession.instance;
    return AdminPage(
      route: AdminRoutes.account,
      crumbs: const [Crumb('Settings'), Crumb('Account')],
      children: [
        const WPageHeader(
          title: 'Account',
          description: 'Your admin profile and quick help.',
        ),
        WSplit(
          sideFirst: true,
          minSide: 300,
          side: ListenableBuilder(
            listenable: s,
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _profile(context, s),
                const SizedBox(height: 12),
                const _PushCard(),
                const SizedBox(height: 12),
                const Text(
                  'UPSI NexRide · Admin console v1.0.0',
                  textAlign: TextAlign.center,
                  style: W.tiny,
                ),
              ],
            ),
          ),
          main: const WCard(
            title: 'Help centre',
            subtitle: 'Quick answers for common admin tasks',
            padding: EdgeInsets.zero,
            child: _Faq(),
          ),
        ),
      ],
    );
  }

  Widget _profile(BuildContext context, AdminSession s) {
    final since = s.adminSince;
    final rows = [
      ('Role', 'Administrator'),
      (
        'Admin since',
        since == null
            ? '-'
            : '${since.day} ${wMonths[since.month - 1]} ${since.year}',
      ),
    ];
    return WCard(
      padding: EdgeInsets.zero,
      footer: WButton(
        'Log out',
        icon: Icons.logout_rounded,
        kind: WButtonKind.danger,
        expand: true,
        onPressed: () async {
          await s.signOut();
          if (context.mounted) wGo(context, AdminRoutes.login);
        },
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(18),
            child: Row(
              children: [
                WAvatar(s.name, size: 52),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: W.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        s.email,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: W.small,
                      ),
                      const SizedBox(height: 8),
                      const WBadge('Administrator', Tone.plum, dot: false),
                    ],
                  ),
                ),
              ],
            ),
          ),
          for (final r in rows)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: W.divider)),
              ),
              child: Row(
                children: [
                  SizedBox(width: 110, child: Text(r.$1, style: W.small)),
                  Expanded(
                    child: Text(
                      r.$2,
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: W.ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Browser notifications: shown when they are not on yet.
class _PushCard extends StatelessWidget {
  const _PushCard();

  @override
  Widget build(BuildContext context) {
    final push = AdminPush.instance;
    return ListenableBuilder(
      listenable: push,
      builder: (context, _) {
        if (!push.available || push.permission == 'granted') {
          return const SizedBox.shrink();
        }
        final blocked = push.permission == 'denied';
        return WCard(
          title: 'Notifications',
          subtitle: blocked
              ? 'Blocked in this browser. Allow notifications for '
                    'nexride-admin.web.app in the site settings (lock icon).'
              : 'Get SOS alerts and new tasks even when this tab is closed.',
          child: WButton(
            'Turn on notifications',
            icon: Icons.notifications_active_outlined,
            expand: true,
            onPressed: blocked
                ? null
                : () async {
                    final ok = await push.turnOn();
                    if (!context.mounted) return;
                    if (ok) {
                      wSuccess(context, 'Notifications turned on.');
                    } else {
                      wError(
                        context,
                        'Notifications are blocked. Allow them in the browser site settings.',
                      );
                    }
                  },
          ),
        );
      },
    );
  }
}

/// Accordion: one row open at a time, all closed at the start.
class _Faq extends StatefulWidget {
  const _Faq();

  @override
  State<_Faq> createState() => _FaqState();
}

class _FaqState extends State<_Faq> {
  int? _open; // all closed at the start

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < _faq.length; i++)
        DecoratedBox(
          decoration: BoxDecoration(
            border: i == 0
                ? null
                : const Border(top: BorderSide(color: W.divider)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                button: true,
                expanded: _open == i,
                child: InkWell(
                  onTap: () => setState(() => _open = _open == i ? null : i),
                  child: Container(
                    height: 48,
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _faq[i].$1,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                              color: _open == i ? W.plum : W.ink,
                            ),
                          ),
                        ),
                        AnimatedRotation(
                          turns: _open == i ? 0.5 : 0,
                          duration: const Duration(milliseconds: 180),
                          child: Icon(
                            Icons.keyboard_arrow_down_rounded,
                            size: 20,
                            color: _open == i ? W.plum : W.subtle,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                alignment: Alignment.topCenter,
                child: _open == i
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(18, 0, 44, 16),
                        child: Text(
                          _faq[i].$2,
                          style: W.body.copyWith(color: W.text2, height: 1.6),
                        ),
                      )
                    : const SizedBox(width: double.infinity),
              ),
            ],
          ),
        ),
    ],
  );
}
