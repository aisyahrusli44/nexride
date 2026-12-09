import 'package:flutter/material.dart';

// ============================================================
// UPSI NEXRIDE - DIMENSIONS
// ============================================================

class AppDimensions {
  AppDimensions._();

  // Spacing
  static const double space4 = 4;
  static const double space8 = 8;
  static const double space12 = 12;
  static const double space16 = 16;
  static const double space20 = 20;
  static const double space24 = 24;
  static const double space32 = 32;
  static const double space40 = 40;

  // Border radius
  static const double radius8 = 8;
  static const double radius12 = 12;
  static const double radius16 = 16;
  static const double radius20 = 20;

  // Common dimensions
  static const double buttonHeight = 48;
  static const double inputHeight = 52;
  static const double screenPadding = 24;
  static const double contentMaxWidth = 420;

  static const BorderRadius inputRadius = BorderRadius.all(
    Radius.circular(radius12),
  );

  static const BorderRadius cardRadius = BorderRadius.all(
    Radius.circular(radius16),
  );

  static const BorderRadius buttonRadius = BorderRadius.all(
    Radius.circular(radius12),
  );
}
