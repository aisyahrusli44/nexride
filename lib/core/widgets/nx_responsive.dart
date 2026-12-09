import 'package:flutter/material.dart';

/// Screen width from which the admin area switches to the desktop layout
/// (sidebar instead of bottom bar).
const double kNxDesktopWidth = 900;

/// Widest the phone-style app is drawn on a big screen (web / desktop).
const double kNxPhoneMaxWidth = 440;

/// How many screens that want the full window are open (the admin area).
/// While > 0 the app is not squeezed into the phone frame.
final ValueNotifier<int> _fullWidthScreens = ValueNotifier(0);

/// Put this around a screen that has its own desktop layout (the admin area).
/// While it is on screen the whole window is used; elsewhere the app is shown
/// at phone width in the middle of big screens.
class NxFullWidth extends StatefulWidget {
  const NxFullWidth({super.key, required this.child});

  final Widget child;

  @override
  State<NxFullWidth> createState() => _NxFullWidthState();
}

class _NxFullWidthState extends State<NxFullWidth> {
  @override
  void initState() {
    super.initState();
    // Change it after this frame: the frame above us is being built now.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _fullWidthScreens.value++,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _fullWidthScreens.value--,
    );
    WidgetsBinding.instance.scheduleFrame();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Used in MaterialApp.builder: on screens wider than a phone, draws the app
/// as a phone-width column in the middle, so nothing gets stretched.
/// Phones are not affected. The admin area (NxFullWidth) uses the full window.
class NxPhoneFrame extends StatelessWidget {
  const NxPhoneFrame({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: _fullWidthScreens,
      child: child,
      builder: (context, fullWidth, child) {
        final mq = MediaQuery.of(context);
        final width = mq.size.width;
        if (fullWidth > 0 || width <= kNxPhoneMaxWidth + 40) return child!;

        return ColoredBox(
          color: const Color(0xFFE7E5EC),
          child: Center(
            child: Container(
              width: kNxPhoneMaxWidth,
              decoration: const BoxDecoration(
                boxShadow: [
                  BoxShadow(
                    color: Color(0x22000000),
                    blurRadius: 30,
                    spreadRadius: 2,
                  ),
                ],
              ),
              child: ClipRect(
                child: MediaQuery(
                  // Screens that read the screen size see the phone width.
                  data: mq.copyWith(
                    size: Size(kNxPhoneMaxWidth, mq.size.height),
                  ),
                  child: child!,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
