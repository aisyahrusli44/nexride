import 'package:flutter/material.dart';

// ============================================================
// UPSI NEXRIDE - COLOUR SYSTEM
// ============================================================
// PURPLE is only for the main action on a screen (primary buttons,
// active tab, centre "+" button, key icons). Other features use
// their own colour based on meaning:
//   eco / CO2 / levels ............ green  (eco)
//   money / fuel share / fares .... teal   (money)
//   streaks / badges / alerts ..... orange (reward)
//   schedule / info / weather ..... blue   (info)
//   women-only features ........... pink   (women)
//   safety / SOS / errors ......... red    (error / danger)

class AppColors {
  AppColors._();

  // ---------------- Brand purple ----------------
  static const Color primary = Color(0xFF6A2C91);
  static const Color primaryDark = Color(0xFF311A3F);
  static const Color primarySoft = Color(0xFFEFE8F4);
  static const Color primaryTint = Color(0xFFF8F6FA);
  static const Color primaryBorder = Color(0xFFE0D9E4);
  static const Color logoMagenta = Color(0xFFC026D3);
  static const Color logoBlue = Color(0xFF3B82F6);

  // ---------------- Feature colours ----------------
  static const Color eco = Color(0xFF15803D);
  static const Color ecoDark = Color(0xFF14532D);
  static const Color ecoLight = Color(0xFFDCFCE7);

  static const Color money = Color(0xFF0F766E);
  static const Color moneyDark = Color(0xFF115E59);
  static const Color moneyLight = Color(0xFFCCFBF1);

  static const Color reward = Color(0xFFEA580C);
  static const Color rewardDark = Color(0xFF9A3412);
  static const Color rewardLight = Color(0xFFFFEDD5);

  static const Color info = Color(0xFF1D4ED8);
  static const Color infoDark = Color(0xFF1E3A8A);
  static const Color infoLight = Color(0xFFDBEAFE);

  static const Color women = Color(0xFFDB2777);
  static const Color womenDark = Color(0xFF9D174D);
  static const Color womenLight = Color(0xFFFCE7F3);

  static const Color highlight = Color(0xFFFDE047);
  static const Color highlightLight = Color(0xFFFEF9C3);

  // ---------------- Status ----------------
  static const Color success = Color(0xFF15803D);
  static const Color successLight = Color(0xFFDCFCE7);

  static const Color warning = Color(0xFFB45309);
  static const Color warningDark = Color(0xFF78350F);
  static const Color warningLight = Color(0xFFFEF3C7);
  static const Color warningBorder = Color(0xFFFCD34D);

  static const Color error = Color(0xFFB91C1C);
  static const Color errorLight = Color(0xFFFEE2E2);
  static const Color danger = Color(0xFFB91C1C);

  // ---------------- Neutrals ----------------
  static const Color background = Color(0xFFFAF7F2);
  static const Color surface = Color(0xFFFFFFFF);

  static const Color textPrimary = Color(0xFF1B1420);
  static const Color textSecondary = Color(0xFF675E6D);
  static const Color textMuted = Color(0xFF877E8D);

  static const Color border = Color(0xFFEBE6EE);
  static const Color divider = Color(0xFFEEEAF1);

  static const Color white = Color(0xFFFFFFFF);
  static const Color black = Color(0xFF000000);
  static const Color black20 = Color(0x33000000);

  // ---------------- Old names (kept so existing code still works) ----
  static const Color darkPlum = primaryDark;
  static const Color nexRidePurple = primary;
  static const Color accentPurple = Color(0xFF813FAA);
  static const Color mutedSage = textSecondary;
  static const Color paleSage = ecoLight;
  static const Color lightGrey = border;
  static const Color offWhite = background;
  static const Color primaryLight = primarySoft;
  static const Color secondary = textSecondary;
}
