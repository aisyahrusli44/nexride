import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/nexride_ui.dart';
import 'login_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  static const Color _backgroundColor = Nx.purple;

  Timer? _timer;
  bool _hasNavigated = false;

  @override
  void initState() {
    super.initState();

    // Automatically open the login screen after 2 seconds.
    _timer = Timer(const Duration(seconds: 2), _openLoginScreen);
  }

  void _openLoginScreen() {
    // Prevent duplicate navigation from the timer and screen tap.
    if (!mounted || _hasNavigated) return;

    _hasNavigated = true;
    _timer?.cancel();

    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (context) => const LoginScreen()),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: _backgroundColor,
        statusBarIconBrightness: Brightness.light,
        systemNavigationBarColor: _backgroundColor,
        systemNavigationBarIconBrightness: Brightness.light,
        systemNavigationBarDividerColor: _backgroundColor,
      ),
      child: Scaffold(
        backgroundColor: _backgroundColor,
        body: SizedBox.expand(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _openLoginScreen,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Full-screen purple background.
                const Positioned.fill(
                  child: ColoredBox(color: _backgroundColor),
                ),
                // Centered NexRide logo.
                Center(
                  child: Image.asset(
                    'assets/images/nexride_logo.png',
                    width: 220,
                    fit: BoxFit.contain,
                  ),
                ),

                // Terms and Privacy Policy at the bottom.
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 12,
                  child: SafeArea(
                    top: false,
                    child: Text(
                      'By continuing, you agree to our '
                      'Terms & Privacy Policy.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.75),
                        fontSize: 11,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
