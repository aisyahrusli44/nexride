import 'package:flutter/material.dart';

import '../../../core/theme/nexride_ui.dart';

/// Dark purple admin header with the yellow ADMIN badge.
class AdminHeader extends StatelessWidget {
  const AdminHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.showBack = false,
    this.bottom,
    this.bottomPadding = 44,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final bool showBack;
  final Widget? bottom;
  final double bottomPadding;

  /// Extra button after the ADMIN badge, e.g. log out.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    return Container(
      color: Nx.purpleDark,
      padding: EdgeInsets.fromLTRB(20, top + 14, 20, bottomPadding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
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
              if (!AdminDesktop.of(context)) const AdminBadge(),
              if (trailing != null) ...[const SizedBox(width: 10), trailing!],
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
          if (bottom != null) ...[const SizedBox(height: 16), bottom!],
        ],
      ),
    );
  }
}

class AdminBadge extends StatelessWidget {
  const AdminBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFFFDE68A),
        borderRadius: BorderRadius.circular(6),
      ),
      child: const Text(
        'ADMIN',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.9,
          color: Nx.purpleDark,
        ),
      ),
    );
  }
}

/// Segmented tabs on the dark header.
class AdminTabs extends StatelessWidget {
  const AdminTabs({
    super.key,
    required this.labels,
    required this.index,
    required this.onChanged,
  });

  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final tabs = _tabs();
    if (!AdminDesktop.of(context)) return tabs;
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: tabs,
      ),
    );
  }

  Widget _tabs() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            Expanded(
              child: Semantics(
                selected: i == index,
                button: true,
                child: GestureDetector(
                  onTap: () => onChanged(i),
                  child: Container(
                    height: 38,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: i == index ? Colors.white : Colors.transparent,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Text(
                      labels[i],
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: i == index ? Nx.purpleDark : Nx.onPurpleMuted,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Avatar tints that rotate by index, like the canvas.
const adminTints = [
  (Nx.purpleSoft, Nx.purple),
  (Nx.blueSoft, Nx.blue),
  (Nx.pinkSoft, Nx.pink),
  (Nx.tealSoft, Nx.teal),
];

/// Grey chip used under list rows ("Class D", "Perodua Myvi · WXY 2048").
class AdminChip extends StatelessWidget {
  const AdminChip(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xFFF4F4F5),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: const TextStyle(fontSize: 12.5, color: Color(0xFF3F3F46)),
      ),
    );
  }
}
// ===========================================================================
// Desktop layout helpers (admin console on a wide screen)
// ===========================================================================

/// Present above the admin pages when they are shown in the desktop layout
/// (sidebar). Pages use [AdminDesktop.of] to arrange cards side by side.
class AdminDesktop extends InheritedWidget {
  const AdminDesktop({super.key, required this.width, required super.child});

  /// Width of the content area next to the sidebar.
  final double width;

  static AdminDesktop? _of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AdminDesktop>();

  static bool of(BuildContext context) => _of(context) != null;

  /// Side padding that keeps a detail page at [maxWidth] in the middle on
  /// desktop. On a phone it is the usual 16.
  static EdgeInsets pagePadding(BuildContext context, {double maxWidth = 860}) {
    final w = _of(context)?.width;
    final side = w == null ? 16.0 : ((w - maxWidth) / 2).clamp(16.0, 2000.0);
    return EdgeInsets.symmetric(horizontal: side);
  }

  @override
  bool updateShouldNotify(AdminDesktop oldWidget) => oldWidget.width != width;
}

/// Cards in [columns] columns on desktop, one under another on a phone.
/// Cards in the same row get the same height.
class AdminGrid extends StatelessWidget {
  const AdminGrid({
    super.key,
    required this.children,
    this.columns = 2,
    this.gap = 12,
  });

  final List<Widget> children;
  final int columns;
  final double gap;

  @override
  Widget build(BuildContext context) {
    if (!AdminDesktop.of(context) || columns < 2) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) SizedBox(height: gap),
            children[i],
          ],
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var r = 0; r < children.length; r += columns) ...[
          if (r > 0) SizedBox(height: gap),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var c = 0; c < columns; c++) ...[
                  if (c > 0) SizedBox(width: gap),
                  Expanded(
                    child: r + c < children.length
                        ? children[r + c]
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// Desktop: [left] and [right] side by side (top aligned).
/// Phone: [left] then [right] in one column.
class AdminColumns extends StatelessWidget {
  const AdminColumns({
    super.key,
    required this.left,
    required this.right,
    this.leftFlex = 1,
    this.rightFlex = 1,
    this.gap = 16,
  });

  final List<Widget> left;
  final List<Widget> right;
  final int leftFlex;
  final int rightFlex;
  final double gap;

  @override
  Widget build(BuildContext context) {
    Widget col(List<Widget> c) =>
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: c);
    if (!AdminDesktop.of(context)) return col([...left, ...right]);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(flex: leftFlex, child: col(left)),
        SizedBox(width: gap),
        Expanded(flex: rightFlex, child: col(right)),
      ],
    );
  }
}
