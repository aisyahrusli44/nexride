import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'firebase_web_options.dart';

/// Android notification channel for every NexRide push.
const kPushChannel = AndroidNotificationChannel(
  'nexride',
  'NexRide',
  description: 'Bookings, messages, ride reminders and safety alerts',
  importance: Importance.high,
);

const _accent = Color(0xFF1E1033);
const _kTokenKey = 'push_token';

final _local = FlutterLocalNotificationsPlugin();
bool _localReady = false;

/// Sets up the local notifications plugin (also in the background isolate).
Future<void> _initLocal({DidReceiveNotificationResponseCallback? onTap}) async {
  if (_localReady && onTap == null) return;
  await _local.initialize(
    settings: const InitializationSettings(
      android: AndroidInitializationSettings('ic_stat_nexride'),
    ),
    onDidReceiveNotificationResponse: onTap,
  );
  await _local
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >()
      ?.createNotificationChannel(kPushChannel);
  _localReady = true;
}

/// Shows a push as an Android notification: white NexRide logo in the
/// status bar, the full-colour launcher icon as the large icon.
Future<void> _showLocal(Map<String, dynamic> data) async {
  final title = data['title']?.toString() ?? 'NexRide';
  final body = data['body']?.toString() ?? '';
  final urgent = data['urgent']?.toString() == '1';
  await _local.show(
    id: '${data['type']}-${data['id']}-$title'.hashCode & 0x7fffffff,
    title: title,
    body: body,
    payload: jsonEncode(data),
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        kPushChannel.id,
        kPushChannel.name,
        channelDescription: kPushChannel.description,
        importance: Importance.high,
        priority: urgent ? Priority.max : Priority.high,
        icon: 'ic_stat_nexride',
        color: _accent,
        styleInformation: BigTextStyleInformation(body),
        category: urgent
            ? AndroidNotificationCategory.alarm
            : AndroidNotificationCategory.message,
      ),
    ),
  );
}

/// Push while the app is in the background or closed (Android).
@pragma('vm:entry-point')
Future<void> nexridePushBackground(RemoteMessage message) async {
  await Firebase.initializeApp();
  await _initLocal();
  if (message.data.isEmpty) return;
  await _showLocal(Map<String, dynamic>.from(message.data));
}

/// Push notifications: Firebase setup, device token, foreground banner and
/// opening the right screen when a notification is tapped.
class PushService {
  PushService._();
  static final instance = PushService._();

  bool ready = false;
  StreamSubscription<String>? _refreshSub;

  /// Chat the user is looking at now (no banner for its messages).
  String? openChatId;

  /// Opens the screen for a tapped push. Set by the phone app / admin web.
  void Function(Map<String, dynamic> data)? onOpen;

  /// In-app banner for a push that arrives while the app is open.
  void Function(Map<String, dynamic> data)? onForeground;

  // ------------------------------------------------------ in-app sound

  /// Recently alerted (title|body → when), so a realtime event and the push
  /// for the same thing ring only once.
  final Map<String, DateTime> _recent = {};
  DateTime? _lastAlert;

  Map<String, dynamic>? _prefs;
  DateTime? _prefsAt;

  /// Switch for a category in Profile → Notifications (no row = all on).
  Future<bool> _allowed(String? category) async {
    const col = {
      'booking': 'booking_updates',
      'messages': 'new_messages',
      'reminders': 'ride_reminders',
    };
    final c = col[category];
    if (c == null) return true; // safety / general: always
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return false;
    if (_prefsAt == null ||
        DateTime.now().difference(_prefsAt!) > const Duration(minutes: 1)) {
      try {
        _prefs = await _db
            .from('notification_prefs')
            .select()
            .eq('user_id', uid)
            .maybeSingle();
      } catch (_) {}
      _prefsAt = DateTime.now();
    }
    return _prefs?[c] != false;
  }

  /// Sound + heads-up banner while the app is open (Android), for a push or
  /// a realtime event. Skips duplicates and switched-off categories.
  Future<void> alertInApp(Map<String, dynamic> data, {String? category}) async {
    if (kIsWeb) return;
    final title = data['title']?.toString().trim() ?? '';
    final body = data['body']?.toString().trim() ?? '';
    if (title.isEmpty && body.isEmpty) return;
    final now = DateTime.now();
    final key = '${title.toLowerCase()}|${body.toLowerCase()}';
    _recent.removeWhere((_, t) => now.difference(t) > const Duration(seconds: 30));
    if (_recent.containsKey(key)) return;
    // One event often arrives twice within a moment (realtime + push).
    if (_lastAlert != null &&
        now.difference(_lastAlert!) < const Duration(seconds: 3)) {
      _recent[key] = now;
      return;
    }
    if (!await _allowed(category ?? data['category']?.toString())) return;
    _recent[key] = now;
    _lastAlert = now;
    try {
      if (!_localReady) await _initLocal(onTap: (r) => _tapped(r.payload));
      await _showLocal(data);
    } catch (e) {
      debugPrint('In-app alert: $e');
    }
  }

  /// A tap that arrived before the app could open screens (cold start).
  Map<String, dynamic>? _pending;

  SupabaseClient get _db => Supabase.instance.client;

  /// Call once in main(), before runApp. Never throws.
  Future<void> init() async {
    try {
      if (kIsWeb) {
        final options = firebaseWebOptions();
        if (options == null) return; // web/firebase_config.js missing
        await Firebase.initializeApp(options: options);
      } else {
        await Firebase.initializeApp();
        FirebaseMessaging.onBackgroundMessage(nexridePushBackground);
        await _initLocal(onTap: (r) => _tapped(r.payload));
        final launch = await _local.getNotificationAppLaunchDetails();
        if (launch?.didNotificationLaunchApp == true) {
          _tapped(launch!.notificationResponse?.payload);
        }
      }
      FirebaseMessaging.onMessage.listen(_foreground);
      // Web: notification clicked while the tab was open in the background.
      FirebaseMessaging.onMessageOpenedApp.listen((m) => _open(m.data));
      ready = true;
    } catch (e) {
      debugPrint('Push init failed: $e');
    }
  }

  void _tapped(String? payload) {
    if (payload == null || payload.isEmpty) return;
    try {
      _open(Map<String, dynamic>.from(jsonDecode(payload) as Map));
    } catch (e) {
      debugPrint('Push payload: $e');
    }
  }

  void _open(Map<String, dynamic> data) {
    final handler = onOpen;
    if (handler == null) {
      _pending = data; // opened after sign-in, see [consumePending]
    } else {
      handler(data);
    }
  }

  /// Call when the main screen is ready: opens a tap from a cold start.
  void consumePending() {
    final p = _pending;
    _pending = null;
    if (p != null) onOpen?.call(p);
  }

  void _foreground(RemoteMessage m) {
    final data = Map<String, dynamic>.from(m.data);
    if (data.isEmpty && m.notification != null) {
      data['title'] = m.notification!.title ?? '';
      data['body'] = m.notification!.body ?? '';
    }
    final type = data['type']?.toString() ?? '';
    // Chat open: the message is already on screen.
    if (type == 'message' && data['id'] != null && data['id'] == openChatId) {
      return;
    }
    final urgent = data['urgent']?.toString() == '1' || type.contains('sos');
    if (!kIsWeb && urgent) {
      _showLocal(data); // SOS always shows as a notification
      return;
    }
    // Sound + heads-up banner, then the in-app popup as before.
    alertInApp(data);
    onForeground?.call(data);
  }

  // ----------------------------------------------------------------- tokens

  /// Android 13+ / browser permission already given?
  Future<bool> permissionGranted() async {
    if (!ready) return false;
    try {
      final s = await FirebaseMessaging.instance.getNotificationSettings();
      return s.authorizationStatus == AuthorizationStatus.authorized ||
          s.authorizationStatus == AuthorizationStatus.provisional;
    } catch (_) {
      return false;
    }
  }

  /// Not asked yet (browser) / can still show the system dialog.
  Future<bool> permissionNotDetermined() async {
    if (!ready) return false;
    try {
      final s = await FirebaseMessaging.instance.getNotificationSettings();
      return s.authorizationStatus == AuthorizationStatus.notDetermined;
    } catch (_) {
      return false;
    }
  }

  /// Shows the system permission dialog (Android 13+ / browser), then saves
  /// the token. Returns true if notifications are allowed.
  Future<bool> requestPermission() async {
    if (!ready) return false;
    try {
      final s = await FirebaseMessaging.instance.requestPermission();
      final ok =
          s.authorizationStatus == AuthorizationStatus.authorized ||
          s.authorizationStatus == AuthorizationStatus.provisional;
      if (ok) await register();
      return ok;
    } catch (e) {
      debugPrint('Push permission: $e');
      return false;
    }
  }

  /// Save this device's token for the signed-in user (login, app start,
  /// token refresh). Does nothing without permission.
  Future<void> register() async {
    if (!ready || _db.auth.currentUser == null) return;
    if (!await permissionGranted()) return;
    // FCM registration tokens (what the HTTP v1 send API takes as
    // message.token). getToken / onTokenRefresh are marked deprecated in
    // firebase_messaging 17 in favour of installation IDs, but still work.
    // ignore_for_file: deprecated_member_use
    try {
      String? token;
      if (kIsWeb) {
        final vapid = firebaseVapidKey();
        if (vapid == null) return;
        token = await FirebaseMessaging.instance.getToken(vapidKey: vapid);
      } else {
        token = await FirebaseMessaging.instance.getToken();
      }
      if (token != null) await _save(token);
      _refreshSub ??= FirebaseMessaging.instance.onTokenRefresh.listen(_save);
    } catch (e) {
      debugPrint('Push token not saved: $e');
    }
  }

  Future<void> _save(String token) async {
    if (_db.auth.currentUser == null) return;
    try {
      await _db.rpc(
        'register_device_token',
        params: {'p_token': token, 'p_platform': kIsWeb ? 'web' : 'android'},
      );
      final p = await SharedPreferences.getInstance();
      await p.setString(_kTokenKey, token);
    } catch (e) {
      debugPrint('Push token not saved: $e');
    }
  }

  /// Call BEFORE signing out: this device stops getting this user's pushes.
  Future<void> unregister() async {
    try {
      final p = await SharedPreferences.getInstance();
      final token = p.getString(_kTokenKey);
      if (token == null) return;
      if (_db.auth.currentUser != null) {
        await _db
            .rpc('unregister_device_token', params: {'p_token': token})
            .timeout(const Duration(seconds: 5));
      }
      await p.remove(_kTokenKey);
    } catch (e) {
      debugPrint('Push token not removed: $e');
    }
  }
}
