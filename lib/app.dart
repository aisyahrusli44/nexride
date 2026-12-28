import 'dart:async';

import 'package:flutter/material.dart';
import 'core/widgets/nx_scroll_behavior.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/services/time_rules.dart';
import 'core/theme/app_theme.dart';
import 'features/authentication/screens/splash_screen.dart';
import 'features/authentication/screens/reset_password_screen.dart';
import 'features/notifications/push_routes.dart';

class NexRideApp extends StatefulWidget {
  const NexRideApp({super.key});

  @override
  State<NexRideApp> createState() => _NexRideAppState();
}

class _NexRideAppState extends State<NexRideApp>
    with WidgetsBindingObserver {
  StreamSubscription<AuthState>? _authSubscription;

  // Shared with push notifications (open a screen from a tap).
  final GlobalKey<NavigatorState> _navigatorKey = appNavigatorKey;

  bool _isHandlingRecovery = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    TimeRules.load();

    _authSubscription = Supabase.instance.client.auth.onAuthStateChange.listen((
      data,
    ) {
      if (data.event == AuthChangeEvent.passwordRecovery) {
        _openResetPasswordScreen();
      }
    });
  }

  void _openResetPasswordScreen() {
    if (_isHandlingRecovery) return;

    _isHandlingRecovery = true;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final navigator = _navigatorKey.currentState;

      if (navigator == null || !mounted) {
        _isHandlingRecovery = false;
        return;
      }

      navigator
          .pushAndRemoveUntil(
            MaterialPageRoute(builder: (_) => const ResetPasswordScreen()),
            (route) => false,
          )
          .then((_) {
            _isHandlingRecovery = false;
          });
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) TimeRules.load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _authSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      scrollBehavior: const NxScrollBehavior(),
      navigatorKey: _navigatorKey,
      title: 'UPSI NexRide',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      themeMode: ThemeMode.light,
      // Phones: unchanged (font size setting kept between 0.9x and 1.2x).
      // Tablets: the 430-wide phone design is scaled up to fill the screen.
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        final clamped = mq.copyWith(
          textScaler: mq.textScaler.clamp(
            minScaleFactor: 0.9,
            maxScaleFactor: 1.2,
          ),
        );
        if (mq.size.shortestSide < 600) {
          return MediaQuery(data: clamped, child: child!);
        }
        const designWidth = 600.0;
        final scale = mq.size.width / designWidth;
        final logical = Size(designWidth, mq.size.height / scale);
        return MediaQuery(
          data: clamped.copyWith(
            size: logical,
            devicePixelRatio: mq.devicePixelRatio * scale,
            padding: mq.padding / scale,
            viewPadding: mq.viewPadding / scale,
            viewInsets: mq.viewInsets / scale,
          ),
          child: FittedBox(
            fit: BoxFit.contain,
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: logical.width,
              height: logical.height,
              child: child,
            ),
          ),
        );
      },
      home: const SplashScreen(),
    );
  }
}
