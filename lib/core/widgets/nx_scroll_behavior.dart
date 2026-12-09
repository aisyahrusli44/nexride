import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';

/// Lets lists be dragged with a mouse too (emulator), not only touch.
class NxScrollBehavior extends MaterialScrollBehavior {
  const NxScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
  };
}
