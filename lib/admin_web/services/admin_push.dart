import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/push/firebase_web_options.dart';
import '../../core/push/push_service.dart';
import '../widgets/admin_layout.dart';
import '../widgets/common.dart';

/// Browser push for the admin console (SOS, verifications, reports,
/// payment disputes). Background: web/firebase-messaging-sw.js shows them.
class AdminPush extends ChangeNotifier {
  AdminPush._();
  static final instance = AdminPush._();

  static const _kAsked = 'admin_web_push_asked';

  /// 'granted', 'denied' or 'default' (not asked yet).
  String permission = 'default';

  /// Push is set up (firebase_config.js with a VAPID key is deployed).
  bool get available =>
      PushService.instance.ready && firebaseVapidKey() != null;

  /// After admin sign-in: ask the browser once, then save the token.
  Future<void> start() async {
    final push = PushService.instance;
    push.onOpen = (d) {
      final route = d['route']?.toString() ?? '';
      final ctx = adminNavKey.currentContext;
      if (ctx != null) {
        wGo(ctx, route.startsWith('/') ? route : AdminRoutes.notifications);
      }
    };
    push.onForeground = (d) {
      // Tab open: the bell updates live and a new SOS shows the red toast.
      final type = d['type']?.toString() ?? '';
      if (type.contains('sos')) return;
      final ctx = adminNavKey.currentContext;
      final title = d['title']?.toString() ?? '';
      if (ctx != null && title.isNotEmpty) wSuccess(ctx, title);
    };
    if (!available) return;
    _read();
    if (permission == 'granted') {
      await push.register();
    } else if (permission == 'default') {
      try {
        final p = await SharedPreferences.getInstance();
        if (p.getBool(_kAsked) != true) {
          await p.setBool(_kAsked, true);
          await turnOn();
        }
      } catch (_) {}
    }
  }

  void _read() {
    permission = browserNotificationPermission();
    notifyListeners();
  }

  /// "Turn on notifications" (Account page). Returns true if allowed.
  Future<bool> turnOn() async {
    final ok = await PushService.instance.requestPermission();
    _read();
    return ok;
  }
}
