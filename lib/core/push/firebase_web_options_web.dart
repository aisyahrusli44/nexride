import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:firebase_core/firebase_core.dart';

/// Reads self.NEXRIDE_FIREBASE set by web/firebase_config.js.
FirebaseOptions? firebaseWebOptions() {
  final cfg = globalContext['NEXRIDE_FIREBASE'];
  if (cfg == null || cfg.isUndefinedOrNull) return null;
  final o = cfg as JSObject;
  String v(String k) {
    final x = o[k];
    return (x == null || x.isUndefinedOrNull) ? '' : (x as JSString).toDart;
  }

  if (v('apiKey').isEmpty || v('appId').isEmpty) return null;
  return FirebaseOptions(
    apiKey: v('apiKey'),
    appId: v('appId'),
    messagingSenderId: v('messagingSenderId'),
    projectId: v('projectId'),
    authDomain: v('authDomain'),
    storageBucket: v('storageBucket'),
  );
}

/// VAPID key (Firebase console -> Cloud Messaging -> Web Push certificates).
String? firebaseVapidKey() {
  final k = globalContext['NEXRIDE_VAPID_KEY'];
  if (k == null || k.isUndefinedOrNull) return null;
  final s = (k as JSString).toDart.trim();
  return s.isEmpty ? null : s;
}

/// Browser notification permission: 'granted', 'denied', 'default'.
String browserNotificationPermission() {
  final n = globalContext['Notification'];
  if (n == null || n.isUndefinedOrNull) return 'denied';
  final p = (n as JSObject)['permission'];
  return (p == null || p.isUndefinedOrNull)
      ? 'default'
      : (p as JSString).toDart;
}
