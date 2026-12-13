import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'admin_web/admin_web_app.dart';
import 'app.dart';
import 'core/config/supabase_config.dart';
import 'core/push/push_service.dart';
import 'features/authentication/services/remember_me.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Phones and tablets: portrait only, so a tablet turned sideways does not
  // squash the layout. (The web admin console can still rotate.)
  if (!kIsWeb) {
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
  }

  await Supabase.initialize(
    url: SupabaseConfig.projectUrl,
    publishableKey: SupabaseConfig.publishableKey,
  );

  // Push notifications (Firebase). Never blocks the app if it fails.
  await PushService.instance.init();

  // "Remember me" was off last time: start signed out.
  if (!kIsWeb) await RememberMe.applyOnColdStart();

  // Browser: the admin web console. Phone: the student app, as before.
  runApp(kIsWeb ? const AdminWebApp() : const NexRideApp());
}
