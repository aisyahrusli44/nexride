import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../theme/nexride_ui.dart';

/// Women-only icon: pink shield with a woman figure.
/// (The green shield with a tick means "Verified" only.)
class WomenOnlyIcon extends StatelessWidget {
  const WomenOnlyIcon({super.key, this.size = 28});

  final double size;

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    'assets/icons/women_only.svg',
    width: size,
    height: size,
    semanticsLabel: 'Women only',
  );
}

/// Pink (#BE185D) Women-only chip: small white icon + label,
/// same size as the other chips (NxPill).
class WomenOnlyChip extends StatelessWidget {
  const WomenOnlyChip(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: Nx.pink,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SvgPicture.asset(
          'assets/icons/women_only_chip.svg',
          width: 12,
          height: 12,
          excludeFromSemantics: true,
        ),
        const SizedBox(width: 4),
        Text(
          text,
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ],
    ),
  );
}

/// Pink info box with the big Women-only icon.
class WomenOnlyNote extends StatelessWidget {
  const WomenOnlyNote({super.key, this.title, required this.text});

  final String? title;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    decoration: BoxDecoration(
      color: const Color(0xFFFDF2F8),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xFFFBCFE8)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const WomenOnlyIcon(size: 32),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (title != null)
                Text(
                  title!,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: Nx.pink,
                  ),
                ),
              Text(
                text,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: Nx.subtle,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
