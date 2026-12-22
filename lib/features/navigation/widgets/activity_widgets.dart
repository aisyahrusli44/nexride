import 'package:flutter/material.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';

/// "Now", "Upcoming", "Past" headings.
class ActivitySection extends StatelessWidget {
  const ActivitySection(this.title, {super.key, this.count});

  final String title;
  final int? count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 10, left: 2),
      child: Text(
        count == null ? title : '$title · $count',
        style: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: Nx.ink,
        ),
      ),
    );
  }
}

/// Pickup → destination with the purple dot / square line, and an optional price on the right.
class ActivityRoute extends StatelessWidget {
  const ActivityRoute({
    super.key,
    required this.pickup,
    required this.destination,
    this.fare,
    this.fareLabel,
  });

  final String pickup;
  final String destination;
  final double? fare;
  final String? fareLabel;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          children: [
            const SizedBox(height: 4),
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: Nx.purple, width: 2.5),
              ),
            ),
            Container(width: 2, height: 18, color: Nx.border),
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: Nx.purple,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ],
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                pickup,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: Nx.ink,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                destination,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: Nx.ink,
                ),
              ),
            ],
          ),
        ),
        if (fare != null)
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                'RM ${fare!.toStringAsFixed(2)}',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: Nx.teal,
                ),
              ),
              if (fareLabel != null)
                Text(
                  fareLabel!,
                  style: const TextStyle(fontSize: 11.5, color: Nx.muted),
                ),
            ],
          ),
      ],
    );
  }
}

/// White rounded card used for every ride in Activity.
class ActivityCard extends StatelessWidget {
  const ActivityCard({super.key, required this.children, this.faded = false});

  final List<Widget> children;
  final bool faded;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: faded ? 0.75 : 1,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: Nx.cardBox(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}

/// Coloured strip inside a card, e.g. "Not paid yet".
class ActivityBanner extends StatelessWidget {
  const ActivityBanner({
    super.key,
    required this.icon,
    required this.text,
    required this.color,
    required this.background,
    this.svg,
    this.trailing,
    this.onTap,
  });

  final IconData icon;
  final String? svg; // 3D icon; used instead of [icon] when set
  final String text;
  final Color color;
  final Color background;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: background,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              svg != null
                  ? Nx3d(svg!, size: 20)
                  : Icon(icon, size: 17, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}

/// Small action button used in cards.
class ActivityButton extends StatelessWidget {
  const ActivityButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.primary = false,
    this.danger = false,
    this.busy = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool primary;
  final bool danger;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final fg = primary ? Colors.white : (danger ? Nx.red : Nx.ink);
    final child = busy
        ? SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2, color: fg),
          )
        : Icon(icon, size: 17);

    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
    );
    const size = Size.fromHeight(42);

    if (primary) {
      return ElevatedButton.icon(
        onPressed: busy ? null : onPressed,
        icon: child,
        label: Text(label),
        style: ElevatedButton.styleFrom(
          backgroundColor: Nx.purple,
          foregroundColor: Colors.white,
          elevation: 0,
          minimumSize: size,
          shape: shape,
          textStyle: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      );
    }
    return OutlinedButton.icon(
      onPressed: busy ? null : onPressed,
      icon: child,
      label: Text(label),
      style: OutlinedButton.styleFrom(
        foregroundColor: fg,
        minimumSize: size,
        shape: shape,
        side: BorderSide(
          color: danger ? const Color(0xFFFBD5D5) : Nx.border,
          width: 1.5,
        ),
        textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// Grey empty state with an icon.
class ActivityEmpty extends StatelessWidget {
  const ActivityEmpty({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: Nx.cardBox(),
      child: Column(
        children: [
          NxTint(
            icon: icon,
            color: Nx.purple,
            background: Nx.purpleSoft,
            size: 52,
            iconSize: 26,
          ),
          const SizedBox(height: 12),
          Text(
            title,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: Nx.ink,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13, color: Nx.muted),
          ),
          if (action != null) ...[const SizedBox(height: 14), action!],
        ],
      ),
    );
  }
}

/// One part of the "Now" card, e.g. Trip, Driver or Payment.
class ActivityNowSection {
  const ActivityNowSection({
    required this.label,
    required this.children,
    this.trailing,
  });

  final String label;
  final List<Widget> children;
  final Widget? trailing; // shown on the right of the label, e.g. the fare
}

/// The current trip, split into clear parts:
/// header (live dot · Now · status · time), then Trip / Driver / Payment.
class ActivityNowCard extends StatelessWidget {
  const ActivityNowCard({
    super.key,
    required this.status,
    required this.time,
    required this.sections,
    this.statusColor = Nx.blue,
    this.statusBackground = Nx.blueSoft,
  });

  final String status;
  final String time;
  final List<ActivityNowSection> sections;
  final Color statusColor;
  final Color statusBackground;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: Nx.cardBox(),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: statusColor,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(color: statusBackground, spreadRadius: 4),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                const Text(
                  'Now',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: Nx.ink,
                  ),
                ),
                const SizedBox(width: 8),
                NxPill(
                  status,
                  color: statusColor,
                  background: statusBackground,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    time,
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: Nx.subtle,
                    ),
                  ),
                ),
              ],
            ),
          ),
          for (final s in sections)
            Container(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: Nx.line)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          s.label,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Nx.muted,
                          ),
                        ),
                      ),
                      ?s.trailing,
                    ],
                  ),
                  const SizedBox(height: 10),
                  ...s.children,
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// "Rated ★ 5" in place of the Rate button once a rating is saved.
class RatedLine extends StatelessWidget {
  const RatedLine({super.key, required this.stars});

  /// Stars given (an average when several people were rated).
  final num stars;

  @override
  Widget build(BuildContext context) {
    final text = stars % 1 == 0 ? stars.toInt().toString() : stars.toStringAsFixed(1);
    return Container(
      height: 44,
      decoration: BoxDecoration(
        color: Nx.greenSoft,
        borderRadius: BorderRadius.circular(10),
      ),
      alignment: Alignment.center,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.check_circle_rounded, size: 17, color: Nx.green),
          const SizedBox(width: 6),
          const Text(
            'Rated ',
            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Nx.green),
          ),
          const Icon(Icons.star_rounded, size: 17, color: Color(0xFFF59E0B)),
          const SizedBox(width: 2),
          Text(
            text,
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Nx.green),
          ),
        ],
      ),
    );
  }
}
