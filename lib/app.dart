import 'dart:async';

import 'package:flutter/material.dart';
import 'core/widgets/nx_responsive.dart';
import 'core/widgets/nx_scroll_behavior.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/theme/app_theme.dart';
import 'features/authentication/screens/splash_screen.dart';
import 'features/authentication/screens/reset_password_screen.dart';

class NexRideApp extends StatefulWidget {
  const NexRideApp({super.key});

  @override
  State<NexRideApp> createState() => _NexRideAppState();
}

class _NexRideAppState extends State<NexRideApp> {
  StreamSubscription<AuthState>? _authSubscription;

  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  bool _isHandlingRecovery = false;

  @override
  void initState() {
    super.initState();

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
  void dispose() {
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
      theme: AppTheme.lightTheme.copyWith(
        // Bottom sheets stay a readable width on big screens.
        bottomSheetTheme: AppTheme.lightTheme.bottomSheetTheme.copyWith(
          constraints: const BoxConstraints(maxWidth: 640),
        ),
      ),
      themeMode: ThemeMode.light,
      // Phone-width app on big screens (web); admin uses the full window.
      builder: (context, child) => NxPhoneFrame(child: child!),
      home: const SplashScreen(),
    );
  }
}
