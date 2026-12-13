import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Design tokens for the NexRide admin web console.
/// Every colour, size and radius used by the console lives here.
abstract final class W {
  // ------------------------------------------------------------- brand
  static const plum = Color(0xFF6A2C91);
  static const plumHover = Color(0xFF55207A);
  static const plum50 = Color(0xFFF6F0FA);
  static const plum100 = Color(0xFFECDDF5);
  static const plumBar = Color(0xFFB993D3);

  // ---------------------------------------------------------- surfaces
  static const sidebar = Color(0xFF3B1852); // sidebar + sign-in panel
  static const banner = Color(0xFF3B1852); // page header banners (same as sidebar)
  static const bannerShadow = Color(0x4D3B1852); // rgba(59,24,82,0.30)
  /// Dark text on yellow (count badges, yellow buttons). Was W.sidebar.
  static const inkDark = Color(0xFF1F1029);
  static const page = Color(0xFFF7F7F9);
  static const card = Colors.white;

  // -------------------------------------------------------------- text
  static const ink = Color(0xFF18181B);
  static const text2 = Color(0xFF3F3F46);
  static const muted = Color(0xFF71717A);
  static const subtle = Color(0xFFA1A1AA);

  // ------------------------------------------------------------- lines
  static const border = Color(0xFFE7E7EB);
  static const divider = Color(0xFFF0F0F3);
  static const tableHead = Color(0xFFFAFAFB);

  // ------------------------------------------------------------ badges
  static const successBg = Color(0xFFECFDF3);
  static const success = Color(0xFF15803D);
  static const successDot = Color(0xFF16A34A);
  static const warnBg = Color(0xFFFFF7E6);
  static const warn = Color(0xFFB45309);
  static const warnDot = Color(0xFFF59E0B);
  static const warnText = Color(0xFF92400E);
  static const dangerBg = Color(0xFFFEF2F2);
  static const danger = Color(0xFFB91C1C);
  static const dangerDot = Color(0xFFDC2626);
  static const dangerDark = Color(0xFF991B1B);
  static const dangerBorder = Color(0xFFFECACA);
  static const dangerRow = Color(0xFFFFFBFB);
  static const infoBg = Color(0xFFEFF4FF);
  static const info = Color(0xFF1D4ED8);
  static const neutralBg = Color(0xFFF4F4F5);
  static const neutral = Color(0xFF52525B);
  static const greenTintBg = Color(0xFFECFDF5);
  static const greenTint = Color(0xFF047857);
  static const orangeBg = Color(0xFFFFF7ED);
  static const orange = Color(0xFFC2410C);

  // ----------------------------------------------------------- buttons
  static const successButton = Color(0xFF16A34A);
  static const red = Color(0xFFDC2626);
  static const disabledBg = Color(0xFFF4F4F5);

  // ----------------------------------------------------------- sidebar
  static const yellow = Color(0xFFFDE68A);
  static const sideLabel = Color(0xFFBFA6D2);
  static const sideText = Color(0xFFE3D3EE);
  static const sideIcon = Color(0xFFE3D3EE);
  static const sideSecondary = Color(0xFFCDB6DD); // admin email, small text
  static const sideActiveIcon = Color(0xFFD8B4F0);
  static const sideActiveBg = Color(0x29FFFFFF); // white 16%
  static const sideLine = Color(0x14FFFFFF); // white 8%

  // ------------------------------------------------------------ sign in
  static const loginPill = Color(0xFFE9DDF2);
  static const loginChip = Color(0xFFCBBBD8);

  /// Avatar tints that rotate by index: (background, text).
  static const tints = [
    (Color(0xFFF6F0FA), Color(0xFF6A2C91)),
    (Color(0xFFEFF4FF), Color(0xFF1D4ED8)),
    (Color(0xFFFDF2F8), Color(0xFFBE185D)),
    (Color(0xFFECFDF5), Color(0xFF047857)),
  ];

  // ------------------------------------------------------------- sizes
  static const sidebarWidth = 240.0;
  static const topBarHeight = 56.0;
  static const contentMaxWidth = 1240.0;
  static const rCard = 12.0;
  static const rControl = 8.0;
  static const buttonHeight = 36.0;
  static const inputHeight = 38.0;
  static const gap = 14.0; // between cards in a grid
  static const blockGap = 20.0; // between page blocks

  /// Window widths.
  static const stackBelow = 1100.0; // two-column grids stack
  static const drawerBelow = 900.0; // sidebar becomes a drawer

  // ----------------------------------------------------------- shadows
  static const cardShadow = [
    BoxShadow(color: Color(0x0A101828), blurRadius: 2, offset: Offset(0, 1)),
  ];
  static const raisedShadow = [
    BoxShadow(color: Color(0x14101828), blurRadius: 32, offset: Offset(0, 12)),
  ];
  static const segmentShadow = [
    BoxShadow(color: Color(0x1F101828), blurRadius: 2, offset: Offset(0, 1)),
  ];

  static BoxDecoration cardBox({double radius = rCard}) => BoxDecoration(
    color: card,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(color: border),
    boxShadow: cardShadow,
  );

  // -------------------------------------------------------- text styles
  static const pageTitle = TextStyle(
    fontSize: 21,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.32,
    color: ink,
  );
  static const pageDesc = TextStyle(fontSize: 13.5, color: muted);
  static const cardTitle = TextStyle(
    fontSize: 14.5,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.2,
    color: ink,
  );
  static const cardSub = TextStyle(fontSize: 12.5, color: muted);
  static const caption = TextStyle(
    fontSize: 11.5,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.7,
    color: subtle,
  );
  static const label = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w500,
    color: text2,
  );
  static const body = TextStyle(fontSize: 13.5, color: text2, height: 1.5);
  static const cell = TextStyle(fontSize: 13, color: text2);
  static const small = TextStyle(fontSize: 12.5, color: muted);
  static const tiny = TextStyle(fontSize: 12, color: muted);
  static const strong = TextStyle(
    fontSize: 13.5,
    fontWeight: FontWeight.w500,
    color: ink,
  );

  static ThemeData theme() {
    final inter = GoogleFonts.inter().fontFamily;
    final base = ThemeData(
      useMaterial3: true,
      fontFamily: inter,
      scaffoldBackgroundColor: page,
      colorScheme: ColorScheme.fromSeed(
        seedColor: plum,
        primary: plum,
        surface: Colors.white,
      ),
      dividerColor: divider,
      splashFactory: InkRipple.splashFactory,
      hoverColor: tableHead,
      textSelectionTheme: const TextSelectionThemeData(
        cursorColor: plum,
        selectionColor: Color(0x336A2C91),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: ink,
          borderRadius: BorderRadius.circular(6),
        ),
        textStyle: TextStyle(
          fontFamily: inter,
          fontSize: 12,
          color: Colors.white,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 6,
        shadowColor: const Color(0x29101828),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: border),
        ),
        textStyle: TextStyle(fontFamily: inter, fontSize: 13.5, color: ink),
      ),
    );
    return base.copyWith(
      textTheme: base.textTheme.apply(bodyColor: ink, displayColor: ink),
    );
  }
}
