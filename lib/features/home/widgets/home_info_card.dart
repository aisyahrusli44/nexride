import 'package:flutter/material.dart';

/// One card in the Home horizontal row (Weather, Eco driver, Smart demand).
/// Every card is exactly [width] × [height]: the size never follows the text.
class HomeInfoCard extends StatelessWidget {
  const HomeInfoCard({
    super.key,
    required this.background,
    required this.label,
    required this.labelColor,
    required this.title,
    required this.sub,
    required this.subColor,
    required this.icon,
    required this.onTap,
  });

  static const double width = 300;
  static const double height = 128;
  static const double gap = 12;
  static const double iconBox = 48;

  final Color background;
  final String label;
  final Color labelColor;
  final String title;
  final String? sub;
  final Color subColor;

  /// Drawn inside a 48 × 48 box with BoxFit.contain.
  final Widget icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 11 * 0.06,
                          color: labelColor,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                          height: 1.3,
                        ),
                      ),
                      if (sub != null && sub!.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          sub!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, color: subColor),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: iconBox,
                  height: iconBox,
                  child: FittedBox(fit: BoxFit.contain, child: icon),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
