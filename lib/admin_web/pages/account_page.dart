import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/admin_push.dart';
import '../services/admin_session.dart';
import '../theme/admin_theme.dart';
import '../widgets/admin_layout.dart';
import '../widgets/common.dart';

/// Help Centre (canvas "Admin · Account"): 12 answers in 4 groups.
const _faqGroups = [
  (
    'Safety',
    [
      (
        'What to do when someone presses SOS',
        "Open the SOS alert on the Dashboard. You can see the student's location, the ride, the Driver, "
            'and both phone numbers (only Admins see phone numbers). Call the student first. If they are in '
            'danger, call 999 or UPSI Security (KSAJS +605-450 6969, KSAS +6015-4879 7999). Once they are '
            'safe, check the ride, warn or suspend if needed, then click Mark as Handled with a short note.',
      ),
      (
        'A Passenger tapped "Not This Car"',
        'The trip is blocked automatically and an urgent report is created. Contact the Passenger, check '
            "the Driver's registered car and plate, and suspend the Driver if they used another car or "
            'another person drove.',
      ),
      (
        'How the Gender Safety Rules work',
        'Female Drivers take Female Passengers only. A Male Driver takes Female Passengers only when 2 or '
            'more are in the ride. The system checks this on every booking and cancels for free when the '
            "rule is not met. Admins don't need to do anything.",
      ),
    ],
  ),
  (
    'Drivers',
    [
      (
        'How to approve a driver',
        "Check that the licence and vehicle grant are clear, the name matches the student's profile, the "
            'face photo matches and the expiry dates are correct. If anything is unclear, reject it with a '
            'short reason so the student can fix it.',
      ),
      (
        'Licence or road tax expired',
        'The Driver gets a reminder 30 days before. On the expiry date the Driver is paused automatically. '
            'Approve the new documents in Driver Verifications to turn them back on.',
      ),
      (
        'Warn or suspend a driver',
        'Warn for a first minor issue, such as rude messages. Suspend for unsafe driving, repeated reports '
            'or anything that puts a student at risk. A reason is always required.',
      ),
    ],
  ),
  (
    'Payments and Wallet',
    [
      (
        'Approve a Wallet Top-up',
        'Open Wallet Top-ups → View Details. Check that the amount and the Reference (NXW-…) on the receipt '
            "match. Approve adds the amount to the Driver's Wallet. Reject sends your reason to the Driver.",
      ),
      (
        'Balance Refund requests',
        'When a Driver stops driving, transfer the balance to their bank first, then tick the box and tap '
            'Mark as Refunded. The Wallet becomes RM 0.00.',
      ),
      (
        'A Passenger did not pay',
        'Unpaid fares get reminders, then become Overdue after 2 hours and block new bookings. If the '
            'Driver reports a payment issue, check the receipt and decide in Reports.',
      ),
    ],
  ),
  (
    'Accounts',
    [
      (
        "Fixing a student's gender",
        "Students can't change their gender in the app. If it was saved by mistake, check their UPSI "
            'record and fix it in the Supabase table editor (profiles → gender). The change is saved in the '
            'Activity Log.',
      ),
      (
        'Who can see licence photos and phone numbers',
        'Licence photos and phone numbers are private. Only Admins can see them, and only to review a '
            'Driver, a report or an SOS.',
      ),
      (
        'When a report is urgent',
        'Unsafe driving, harassment, threats and "Not This Car" are urgent. Handle these first, before '
            'normal reports such as no-shows.',
      ),
    ],
  ),
];

String _signInText(DateTime? t) {
  if (t == null) return '-';
  final l = t.toLocal();
  final now = DateTime.now();
  final today = l.year == now.year && l.month == now.month && l.day == now.day;
  return today
      ? 'Today, ${wTime(l)}'
      : '${l.day} ${wMonths[l.month - 1]}, ${wTime(l)}';
}

class AccountPage extends StatelessWidget {
  const AccountPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AdminSession.instance;
    return AdminPage(
      route: AdminRoutes.account,
      crumbs: const [Crumb('Settings'), Crumb('Account')],
      children: [
        const WDetailsColumn(
          children: [
            WPageHeader(
              title: 'Account',
              description: 'Your Admin profile, security and quick help.',
            ),
          ],
        ),
        WDetailsLayout(
          sideFirst: true,
          side: ListenableBuilder(
            listenable: s,
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _profile(s),
                const SizedBox(height: 12),
                _security(context, s),
                const SizedBox(height: 12),
                const _PushCard(),
                const Text(
                  'UPSI NexRide · Admin Console v1.1.0',
                  textAlign: TextAlign.center,
                  style: W.tiny,
                ),
              ],
            ),
          ),
          main: const WCard(
            title: 'Help Centre',
            subtitle: 'Answers to common Admin questions',
            padding: EdgeInsets.zero,
            child: _Faq(),
          ),
        ),
      ],
    );
  }

  Widget _profile(AdminSession s) {
    final since = s.adminSince;
    final lastIn = DateTime.tryParse(
      Supabase.instance.client.auth.currentUser?.lastSignInAt ?? '',
    );
    return WCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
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
          const SizedBox(height: 14),
          WRow(
            minWidth: 120,
            gap: 10,
            children: [
              const WInfoTile('Role', 'Administrator'),
              WInfoTile(
                'Admin Since',
                since == null
                    ? '-'
                    : '${since.day} ${wMonths[since.month - 1]} ${since.year}',
              ),
            ],
          ),
          const SizedBox(height: 10),
          WRow(
            minWidth: 120,
            gap: 10,
            children: [
              WInfoTile('Last Sign In', _signInText(lastIn)),
              const WInfoTile('Sign In', 'Website only'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _security(BuildContext context, AdminSession s) => WCard(
    title: 'Security',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Admins sign in on this website only. The mobile app has no admin login. '
          'Every admin action is saved in the Activity Log.',
          style: W.small,
        ),
        const SizedBox(height: 12),
        WButton(
          'View My Activity',
          icon: Icons.history_rounded,
          kind: WButtonKind.secondary,
          expand: true,
          onPressed: () {
            s.cache['activitySearch'] = s.name;
            wGo(context, AdminRoutes.activityLog);
          },
        ),
        const SizedBox(height: 8),
        WButton(
          'Log Out',
          icon: Icons.logout_rounded,
          kind: WButtonKind.danger,
          expand: true,
          onPressed: () async {
            await s.signOut();
            if (context.mounted) wGo(context, AdminRoutes.login);
          },
        ),
      ],
    ),
  );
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
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: WCard(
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
  String? _open; // all closed at the start

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (group, items) in _faqGroups) ...[
        Container(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: W.divider)),
          ),
          child: WCaption(group),
        ),
        for (final (q, a) in items) _item(q, a),
      ],
    ],
  );

  Widget _item(String q, String a) {
    final open = _open == q;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: open,
          child: InkWell(
            onTap: () => setState(() => _open = open ? null : q),
            child: Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      q,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: open ? W.plum : W.ink,
                      ),
                    ),
                  ),
                  AnimatedRotation(
                    turns: open ? 0.5 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 20,
                      color: open ? W.plum : W.subtle,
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
          child: open
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 44, 14),
                  child: Text(
                    a,
                    style: W.body.copyWith(color: W.text2, height: 1.6),
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}
