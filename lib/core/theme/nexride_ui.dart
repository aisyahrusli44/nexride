import 'package:flutter/material.dart';

/// Design 2 colours and small shared widgets for the new NexRide screens.
class Nx {
  Nx._();

  // Brand
  static const purple = Color(0xFF6A2C91);
  static const purpleDark = Color(0xFF311A3F);
  static const purpleSoft = Color(0xFFEFE8F4);
  static const purpleBorder = Color(0xFFE0D9E4);
  static const onPurpleMuted = Color(0xFFE2D5EA);

  // Page + text
  static const page = Color(0xFFF6F6F7);
  static const ink = Color(0xFF111114);
  static const subtle = Color(0xFF52525B);
  static const muted = Color(0xFF71717A);
  static const faint = Color(0xFFA1A1AA);
  static const line = Color(0xFFF0F0F2);
  static const border = Color(0xFFE4E4E7);

  // Tints (icon colour + soft background), chosen by meaning
  static const teal = Color(0xFF0F766E);
  static const tealSoft = Color(0xFFE6F4F1);
  static const blue = Color(0xFF1D4ED8);
  static const blueSoft = Color(0xFFE8EEFB);
  static const orange = Color(0xFFC2410C);
  static const orangeSoft = Color(0xFFFDF2E7);
  static const pink = Color(0xFFBE185D);
  static const pinkSoft = Color(0xFFFCEEF5);
  static const green = Color(0xFF15803D);
  static const greenSoft = Color(0xFFE9F6EC);
  static const red = Color(0xFFB91C1C);
  static const redSoft = Color(0xFFFEECEC);
  static const amber = Color(0xFFA16207);
  static const amberSoft = Color(0xFFFEF6E0);

  static const weatherCard = Color(0xFF1F2937);

  static const List<BoxShadow> shadow = [
    BoxShadow(color: Color(0x0F111114), blurRadius: 12, offset: Offset(0, 2)),
  ];

  static BoxDecoration cardBox({double radius = 16}) => BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(radius),
    boxShadow: shadow,
  );
}

/// Rounded square with a tinted background and an icon.
class NxTint extends StatelessWidget {
  const NxTint({
    super.key,
    required this.icon,
    required this.color,
    required this.background,
    this.size = 52,
    this.iconSize = 26,
    this.radius = 16,
  });

  final IconData icon;
  final Color color;
  final Color background;
  final double size;
  final double iconSize;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Icon(icon, color: color, size: iconSize),
    );
  }
}

/// Small coloured label, e.g. "Confirmed".
class NxPill extends StatelessWidget {
  const NxPill(
    this.text, {
    super.key,
    required this.color,
    required this.background,
  });

  final String text;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

/// "Today, 4:30 PM" / "Tomorrow, 8:00 AM" / "Mon, 17 Nov · 8:00 AM"
String nxFriendlyDateTime(DateTime t) {
  final local = t.toLocal();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(local.year, local.month, local.day);
  final diff = day.difference(today).inDays;

  final hour12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
  final minute = local.minute.toString().padLeft(2, '0');
  final ampm = local.hour < 12 ? 'AM' : 'PM';
  final time = '$hour12:$minute $ampm';

  if (diff == 0) return 'Today, $time';
  if (diff == 1) return 'Tomorrow, $time';

  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${days[local.weekday - 1]}, ${local.day} ${months[local.month - 1]} · $time';
}

/// "5 PM", "11 AM"
String nxHourLabel(DateTime t) {
  final local = t.toLocal();
  final hour12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
  return '$hour12 ${local.hour < 12 ? 'AM' : 'PM'}';
}

// ---------------------------------------------------------------------------
// Shared page pieces (added for Payments, Ratings, Profile, Verify, Admin…)
// ---------------------------------------------------------------------------

/// Purple page header: round back button, title, optional subtitle.
/// Put the first card under it with Transform.translate(offset: Offset(0, -24)).
class NxPageHeader extends StatelessWidget {
  const NxPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.showBack = true,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final bool showBack;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    return Container(
      color: Nx.purple,
      padding: EdgeInsets.fromLTRB(20, top + 14, 20, 44),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (showBack) ...[
                Material(
                  color: Colors.white.withValues(alpha: 0.14),
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => Navigator.of(context).maybePop(),
                    child: const SizedBox(
                      width: 44,
                      height: 44,
                      child: Icon(
                        Icons.arrow_back_rounded,
                        color: Colors.white,
                        size: 20,
                        semanticLabel: 'Back',
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 10),
            Text(
              subtitle!,
              style: const TextStyle(
                fontSize: 13,
                color: Nx.onPurpleMuted,
                height: 1.4,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// White bar fixed at the bottom of a screen, holding one main button.
class NxBottomBar extends StatelessWidget {
  const NxBottomBar({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Color(0xFFECECEE))),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: SizedBox(height: 52, width: double.infinity, child: child),
        ),
      ),
    );
  }
}

/// Main purple button style (52 high, rounded 14).
ButtonStyle nxPrimaryButton({Color background = Nx.purple}) =>
    ElevatedButton.styleFrom(
      backgroundColor: background,
      foregroundColor: Colors.white,
      disabledBackgroundColor: const Color(0xFFD4D4D8),
      elevation: 0,
      minimumSize: const Size.fromHeight(52),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
    );

/// Section title like "What riders see".
class NxSectionTitle extends StatelessWidget {
  const NxSectionTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4, left: 2, bottom: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: Nx.ink,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Round avatar with initials.
class NxAvatar extends StatelessWidget {
  const NxAvatar({
    super.key,
    required this.name,
    this.size = 44,
    this.color = Nx.purple,
    this.background = Nx.purpleSoft,
    this.photoUrl,
  });

  final String name;
  final double size;
  final Color color;
  final Color background;

  /// Profile photo. Initials show while it loads or if there is none.
  final String? photoUrl;

  @override
  Widget build(BuildContext context) {
    final initials = name
        .split(' ')
        .where((p) => p.isNotEmpty)
        .take(2)
        .map((p) => p[0].toUpperCase())
        .join();
    final letters = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: background, shape: BoxShape.circle),
      child: Text(
        initials.isEmpty ? '?' : initials,
        style: TextStyle(
          color: color,
          fontWeight: FontWeight.w700,
          fontSize: size * 0.34,
        ),
      ),
    );
    final url = photoUrl?.trim() ?? '';
    if (url.isEmpty) return letters;
    return ClipOval(
      child: Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        loadingBuilder: (_, child, progress) =>
            progress == null ? child : letters,
        errorBuilder: (_, _, _) => letters,
      ),
    );
  }
}
