import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/push/push_service.dart';

/// "Remember me" on the sign-in page.
/// On: the Supabase session is kept (auto sign-in next time) and the email
/// is filled in. Off: no email saved, and the session is cleared on the next
/// cold start. The password is never stored.
class RememberMe {
  RememberMe._();

  static const _kRemember = 'remember_me';
  static const _kEmail = 'remember_email';

  /// Checked unless the user turned it off last time.
  static Future<bool> enabled() async {
    try {
      final p = await SharedPreferences.getInstance();
      return p.getBool(_kRemember) ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<String?> savedEmail() async {
    try {
      final p = await SharedPreferences.getInstance();
      return p.getString(_kEmail);
    } catch (_) {
      return null;
    }
  }

  /// Call after a successful sign-in (email or Google).
  static Future<void> save({required bool remember, String? email}) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_kRemember, remember);
      if (remember && email != null && email.trim().isNotEmpty) {
        await p.setString(_kEmail, email.trim());
      } else if (!remember) {
        await p.remove(_kEmail);
      }
    } catch (e) {
      debugPrint('Remember me not saved: $e');
    }
  }

  /// Cold start: "Remember me" was off, so sign out on this phone only.
  static Future<void> applyOnColdStart() async {
    try {
      final auth = Supabase.instance.client.auth;
      if (auth.currentSession == null) return;
      if (await enabled()) return;
      await PushService.instance.unregister();
      await auth.signOut(scope: SignOutScope.local);
    } catch (e) {
      debugPrint('Remember me cold start: $e');
    }
  }
}
