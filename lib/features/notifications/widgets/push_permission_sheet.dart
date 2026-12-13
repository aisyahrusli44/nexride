import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/push/push_service.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../../core/widgets/nx_snackbar.dart';

const _kNotNowAt = 'push_not_now_at';
const _askAgainAfter = Duration(days: 3);

/// After login: show "Turn on notifications" (before the Android system
/// dialog) unless notifications are already on, or "Not now" was tapped
/// less than 3 days ago. Already allowed: just saves the token.
Future<void> maybeAskForPush(BuildContext context) async {
  final push = PushService.instance;
  if (!push.ready) return;
  if (await push.permissionGranted()) {
    await push.register();
    return;
  }
  try {
    final p = await SharedPreferences.getInstance();
    final at = p.getInt(_kNotNowAt);
    if (at != null &&
        DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(at)) <
            _askAgainAfter) {
      return;
    }
  } catch (_) {}
  if (!context.mounted) return;
  await showPushPermissionSheet(context);
}

Future<void> showPushPermissionSheet(BuildContext context) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierLabel: 'Turn on notifications',
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (_, _, _) => const _PushPermissionPage(),
    transitionBuilder: (_, a, _, child) => FadeTransition(
      opacity: a,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, 0.06),
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: a, curve: Curves.easeOut)),
        child: child,
      ),
    ),
  );
}

class _PushPermissionPage extends StatefulWidget {
  const _PushPermissionPage();

  @override
  State<_PushPermissionPage> createState() => _PushPermissionPageState();
}

class _PushPermissionPageState extends State<_PushPermissionPage> {
  bool _busy = false;

  Future<void> _allow() async {
    setState(() => _busy = true);
    final ok = await PushService.instance.requestPermission();
    if (!mounted) return;
    if (!ok) await _rememberNotNow();
    if (!mounted) return;
    final nav = Navigator.of(context);
    final messengerContext = nav.context;
    nav.pop();
    if (messengerContext.mounted) {
      showAppSnack(
        messengerContext,
        ok
            ? 'Notifications turned on.'
            : 'Notifications are off. You can turn them on in Profile → Notifications.',
        success: ok,
      );
    }
  }

  Future<void> _rememberNotNow() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setInt(_kNotNowAt, DateTime.now().millisecondsSinceEpoch);
    } catch (_) {}
  }

  Future<void> _notNow() async {
    await _rememberNotNow();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _notNow();
      },
      child: Material(
        color: Colors.transparent,
        child: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF6A2C91), Color(0xFF3B1852)],
            ),
          ),
          child: SafeArea(
            bottom: false,
            // Scrolls on small phones / large text instead of overflowing.
            child: LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight),
                  child: IntrinsicHeight(
                    child: Column(
                      children: [
                        const Expanded(
                          child: Center(
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(20, 24, 20, 24),
                              child: _ExampleNotification(),
                            ),
                          ),
                        ),
                        _sheet(context),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _sheet(BuildContext context) {
    final bottom = MediaQuery.of(context).padding.bottom;
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: EdgeInsets.fromLTRB(22, 10, 22, 16 + bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Nx.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 18),
          const Text(
            'Turn on notifications',
            style: TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              color: Nx.ink,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Get updates on your phone even when NexRide is closed. '
            'We only send what matters for your rides.',
            style: TextStyle(fontSize: 13.5, color: Nx.muted, height: 1.45),
          ),
          const SizedBox(height: 16),
          const _Row(
            NxIcons.check,
            Nx.greenSoft,
            'Booking updates',
            'When a driver accepts, declines or cancels',
          ),
          const _Row(
            NxIcons.chat,
            Nx.pinkSoft,
            'New messages',
            'Chats from your driver or passengers',
          ),
          const _Row(
            NxIcons.clockAmber,
            Nx.amberSoft,
            'Ride reminders',
            '15 minutes before your ride leaves',
          ),
          const _Row(
            NxIcons.shield,
            Nx.redSoft,
            'Safety alerts',
            'SOS and important account notices',
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 50,
            child: FilledButton(
              onPressed: _busy ? null : _allow,
              style: FilledButton.styleFrom(
                backgroundColor: Nx.purple,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                textStyle: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: _busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: Colors.white,
                      ),
                    )
                  : const Text('Allow notifications'),
            ),
          ),
          const SizedBox(height: 4),
          SizedBox(
            height: 46,
            child: TextButton(
              onPressed: _busy ? null : _notNow,
              style: TextButton.styleFrom(
                foregroundColor: Nx.subtle,
                textStyle: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              child: const Text('Not now'),
            ),
          ),
          const Text(
            'You can change this anytime in Profile → Notifications.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: Nx.faint),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.icon, this.bg, this.title, this.sub);

  final String icon;
  final Color bg;
  final String title;
  final String sub;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      children: [
        NxIconTile(icon, background: bg, size: 38, iconSize: 26),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: Nx.ink,
                ),
              ),
              Text(
                sub,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5, color: Nx.muted),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// The example notification at the top: full-colour app logo on the left,
/// "NexRide" + "now", title and text. No small icon beside "NexRide".
class _ExampleNotification extends StatelessWidget {
  const _ExampleNotification();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      boxShadow: const [
        BoxShadow(
          color: Color(0x33000000),
          blurRadius: 24,
          offset: Offset(0, 10),
        ),
      ],
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Image.asset(
            'assets/icon/nexride_icon.png',
            width: 40,
            height: 40,
            fit: BoxFit.cover,
          ),
        ),
        const SizedBox(width: 12),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'NexRide',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: Nx.purple,
                    ),
                  ),
                  Spacer(),
                  Text('now', style: TextStyle(fontSize: 12, color: Nx.faint)),
                ],
              ),
              SizedBox(height: 4),
              Text(
                'Amir accepted your booking',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: Nx.ink,
                ),
              ),
              SizedBox(height: 2),
              Text(
                'KSAS → KSAJS · Today 5:00 PM. Tap to view.',
                style: TextStyle(fontSize: 13, color: Nx.subtle, height: 1.35),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
