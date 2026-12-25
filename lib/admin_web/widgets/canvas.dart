import 'package:flutter/material.dart';

import '../services/admin_session.dart';
import 'common.dart' show WTableRow, WEmpty;

/// Item 55: the exact canvas look for Users, Driver Verifications and
/// Reports (list + details pages). Only those 3 pages use these widgets,
/// so every other admin page keeps its current look.

/// Canvas colours.
abstract final class C {
  static const title = Color(0xFF0B0B0E);
  static const body = Color(0xFF27272A);
  static const muted = Color(0xFF52525B);
  static const faint = Color(0xFF71717A);
  static const primary = Color(0xFF6A2C91);
  static const primarySoft = Color(0xFFF6F0FA);
  static const border = Color(0xFFE7E7EB);
  static const divider = Color(0xFFF0F0F3);
  static const tileBg = Color(0xFFFAFAFB);
  static const pillBg = Color(0xFFF4F4F5);
  static const pillText = Color(0xFF3F3F46);
  static const viewBorder = Color(0xFFE9D5FF);
  static const quoteBg = Color(0xFFFAF5FB);

  static const green = Color(0xFF15803D);
  static const greenBg = Color(0xFFECFDF3);
  static const amber = Color(0xFFB45309);
  static const amberBg = Color(0xFFFFF7E6);
  static const red = Color(0xFFB91C1C);
  static const redBg = Color(0xFFFEF2F2);
  static const redBorder = Color(0xFFFECACA);
  static const banned = Color(0xFF7F1D1D);
  static const approve = Color(0xFF16A34A);

  static const shadow = [
    BoxShadow(color: Color(0x0A101828), blurRadius: 2, offset: Offset(0, 1)),
  ];

  /// Details pages: 2 columns from 1000px browser width.
  static const stackBelow = 1000.0;
  static const sideWidth = 340.0;
  static const listMax = 1240.0;
  static const detailsMax = 1120.0;
}

bool cStacked(BuildContext context) =>
    MediaQuery.sizeOf(context).width < C.stackBelow;

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "Dec 2026", for the "Joined" pill.
String cMonth(dynamic raw) {
  final t = DateTime.tryParse(raw?.toString() ?? '')?.toLocal();
  if (t == null) return '-';
  return '${_months[t.month - 1]} ${t.year}';
}

/// Centered column with a max width (1240 lists, 1120 details).
class CMax extends StatelessWidget {
  const CMax({super.key, required this.maxWidth, required this.children, this.gap = 20});
  final double maxWidth;
  final double gap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: gap,
        children: children,
      ),
    ),
  );
}

/// White card: header 14×18 (title left, sub right), body 14×18.
class CCard extends StatelessWidget {
  const CCard({
    super.key,
    this.title,
    this.sub,
    this.trailing,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
    this.footer,
  });

  final String? title;
  final String? sub;
  final Widget? trailing;
  final Widget child;
  final EdgeInsets padding;
  final Widget? footer;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: C.border),
      boxShadow: C.shadow,
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: C.divider)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  title!,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: C.title),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: sub == null
                      ? const SizedBox.shrink()
                      : Text(
                          sub!,
                          textAlign: TextAlign.right,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, color: C.muted),
                        ),
                ),
                if (trailing != null) ...[const SizedBox(width: 8), trailing!],
              ],
            ),
          ),
        Padding(padding: padding, child: child),
        if (footer != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: C.divider)),
            ),
            child: footer,
          ),
      ],
    ),
  );
}

/// Small info box: label over a bold value.
class CTile extends StatelessWidget {
  const CTile(
    this.label,
    this.value, {
    super.key,
    this.valueColor,
    this.valueSize = 14,
    this.bg = C.tileBg,
    this.borderColor = C.divider,
    this.labelColor = C.muted,
    this.child,
  });

  final String label;
  final String value;
  final Color? valueColor;
  final double valueSize;
  final Color bg;
  final Color borderColor;
  final Color labelColor;
  final Widget? child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: borderColor),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11.5, color: labelColor),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: valueSize,
            fontWeight: FontWeight.w600,
            color: valueColor ?? C.title,
            height: 1.3,
          ),
        ),
        ?child,
      ],
    ),
  );
}

/// Fixed grid of tiles: [columns] per row, equal widths, equal heights.
/// Uses [narrowColumns] below 1000px browser width, or when a cell
/// would be narrower than [minCell].
class CTileGrid extends StatelessWidget {
  const CTileGrid({
    super.key,
    required this.children,
    required this.columns,
    int? narrowColumns,
    this.gap = 8,
    this.minCell = 104,
  }) : narrowColumns = narrowColumns ?? columns;

  final List<Widget> children;
  final int columns;
  final int narrowColumns;
  final double gap;
  final double minCell;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      var cols = cStacked(context) ? narrowColumns : columns;
      while (cols > 1 && (c.maxWidth - gap * (cols - 1)) / cols < minCell) {
        cols = cols > narrowColumns ? narrowColumns : cols - 1;
      }
      final rows = <Widget>[];
      for (var i = 0; i < children.length; i += cols) {
        rows.add(
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var j = 0; j < cols; j++) ...[
                  if (j > 0) SizedBox(width: gap),
                  Expanded(
                    child: i + j < children.length ? children[i + j] : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: gap,
        children: rows,
      );
    },
  );
}

/// Grey info pill (Matric, Email, "Joined Dec 2026").
class CPill extends StatelessWidget {
  const CPill(this.text, {super.key});
  final String text;

  @override
  // Width = text width only. (A Container with `alignment` grows to the
  // full width it is given, which stretched the pills across the card.)
  Widget build(BuildContext context) => Container(
    height: 24,
    padding: const EdgeInsets.symmetric(horizontal: 9),
    decoration: BoxDecoration(color: C.pillBg, borderRadius: BorderRadius.circular(6)),
    child: Center(
      widthFactor: 1,
      child: Text(
        text,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12, color: C.pillText),
      ),
    ),
  );
}

enum CTone { green, amber, red, banned, grey, plum }

/// Status chip: height 22, radius 6, 12px w600, no dot.
class CChip extends StatelessWidget {
  const CChip(this.text, this.tone, {super.key});
  final String text;
  final CTone tone;

  /// Picks the colour from the label (Active, Pending, Suspended …).
  factory CChip.auto(String text) {
    final t = text.toLowerCase();
    final tone = t.startsWith('banned')
        ? CTone.banned
        : t.startsWith('active') || t.startsWith('approved') || t.startsWith('completed') || t.startsWith('paid')
        ? CTone.green
        : t.startsWith('warn') || t.startsWith('pending') || t.startsWith('normal')
        ? CTone.amber
        : t.startsWith('suspend') || t.startsWith('reject') || t.startsWith('unpaid') ||
              t.startsWith('urgent') || t.contains('no-show')
        ? CTone.red
        : t.startsWith('upcoming') || t.startsWith('live')
        ? CTone.plum
        : CTone.grey;
    return CChip(text, tone);
  }

  /// Verification status: pending / approved / rejected.
  factory CChip.verification(String? s) => switch (s) {
    'approved' => const CChip('Approved', CTone.green),
    'rejected' => const CChip('Rejected', CTone.red),
    _ => const CChip('Pending', CTone.amber),
  };

  @override
  Widget build(BuildContext context) {
    final (fg, bg) = switch (tone) {
      CTone.green => (C.green, C.greenBg),
      CTone.amber => (C.amber, C.amberBg),
      CTone.red => (C.red, C.redBg),
      CTone.banned => (Colors.white, C.banned),
      CTone.grey => (C.pillText, C.pillBg),
      CTone.plum => (C.primary, C.primarySoft),
    };
    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Center(
        widthFactor: 1,
        child: Text(
          text,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fg),
        ),
      ),
    );
  }
}

/// Round avatar with initials (#F6F0FA / #6A2C91).
class CAvatar extends StatelessWidget {
  const CAvatar(this.name, {super.key, this.size = 32});
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: const BoxDecoration(color: C.primarySoft, shape: BoxShape.circle),
    child: Text(
      AdminSession.initials(name),
      style: TextStyle(
        fontSize: size >= 40 ? size * 0.32 : 12,
        fontWeight: FontWeight.w600,
        color: C.primary,
      ),
    ),
  );
}

/// "← Back to Users" + "Users / Siti Aminah".
class CBackBar extends StatelessWidget {
  const CBackBar({super.key, required this.page, required this.details, required this.onBack});
  final String page;
  final String details;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: const BorderSide(color: C.border),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onBack,
          child: SizedBox(
            height: 34,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.arrow_back_rounded, size: 15, color: C.body),
                  const SizedBox(width: 6),
                  Text(
                    'Back to $page',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: C.body),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      const SizedBox(width: 8),
      Flexible(
        child: Text(
          '$page / $details',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13, color: C.faint),
        ),
      ),
    ],
  );
}

/// Details header card: avatar + title + status, pills, then a tile grid.
class CHeader extends StatelessWidget {
  const CHeader({
    super.key,
    required this.leading,
    required this.title,
    this.status,
    this.pills = const [],
    this.right,
    this.tiles = const [],
    this.columns = 4,
    this.narrowColumns,
  });

  final Widget leading;
  final String title;
  final Widget? status;
  final List<String> pills;

  /// Pushed to the right of the title line (e.g. "Reported 2h ago").
  final Widget? right;
  final List<Widget> tiles;
  final int columns;
  final int? narrowColumns;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: C.border),
      boxShadow: C.shadow,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            leading,
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: C.title),
                        ),
                      ),
                      if (status != null) ...[const SizedBox(width: 10), status!],
                      if (right != null) ...[const Spacer(), const SizedBox(width: 10), right!],
                    ],
                  ),
                  if (pills.any((p) => p.trim().isNotEmpty)) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      alignment: WrapAlignment.start,
                      children: [
                        for (final p in pills)
                          if (p.trim().isNotEmpty) CPill(p),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        if (tiles.isNotEmpty)
          CTileGrid(columns: columns, narrowColumns: narrowColumns, children: tiles),
      ],
    ),
  );
}

/// Underline tabs with a count badge (height 40, gap 20).
class CTabs extends StatelessWidget {
  const CTabs({
    super.key,
    required this.labels,
    required this.index,
    required this.onChanged,
    this.counts,
  });

  final List<String> labels;
  final List<int?>? counts;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 18),
    decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.border))),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++) ...[
            if (i > 0) const SizedBox(width: 20),
            _tab(i),
          ],
        ],
      ),
    ),
  );

  Widget _tab(int i) {
    final on = i == index;
    final count = counts != null && i < counts!.length ? counts![i] : null;
    return Semantics(
      button: true,
      selected: on,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onChanged(i),
          child: Container(
            height: 40,
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: on ? C.primary : Colors.transparent, width: 2),
              ),
            ),
            child: Row(
              children: [
                Text(
                  labels[i],
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                    color: on ? C.title : C.muted,
                  ),
                ),
                if (count != null) ...[
                  const SizedBox(width: 7),
                  Container(
                    height: 18,
                    constraints: const BoxConstraints(minWidth: 18),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: on ? C.primarySoft : C.pillBg,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Text(
                      '$count',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: on ? C.primary : C.muted,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Search box (height 34, radius 8, search icon).
class CSearch extends StatelessWidget {
  const CSearch({super.key, required this.hint, required this.controller, required this.onChanged});
  final String hint;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 34,
    child: TextField(
      controller: controller,
      onChanged: onChanged,
      style: const TextStyle(fontSize: 13.5, color: C.title),
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        hintStyle: const TextStyle(fontSize: 13.5, color: C.faint),
        filled: true,
        fillColor: Colors.white,
        contentPadding: EdgeInsets.zero,
        prefixIcon: const Icon(Icons.search_rounded, size: 17, color: C.faint),
        prefixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 34),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: C.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: C.primary, width: 1.5),
        ),
      ),
    ),
  );
}

/// Table column: a fixed [width], or a [flex] share with a [minWidth].
class CCol {
  const CCol(this.label, {this.flex, this.width, this.minWidth = 0, this.alignEnd = false})
    : assert(flex != null || width != null);
  final String label;
  final double? flex;
  final double? width;
  final double minWidth;
  final bool alignEnd;
}

/// Table with fixed + flexible columns. Scrolls sideways when a flexible
/// column would go below its minimum width.
class CTable extends StatelessWidget {
  const CTable({
    super.key,
    required this.columns,
    required this.rows,
    this.rowVPad = 11,
    this.empty = 'Nothing here yet.',
  });

  final List<CCol> columns;
  final List<WTableRow> rows;
  final double rowVPad;
  final String empty;

  static const _gap = 14.0;
  static const _pad = 18.0;

  List<double> _widths(double total) {
    final fixed = columns.fold<double>(0, (a, c) => a + (c.width ?? 0));
    final sumF = columns.fold<double>(0, (a, c) => a + (c.flex ?? 0));
    final free = total - fixed - _gap * (columns.length - 1) - _pad * 2;
    return [
      for (final c in columns) c.width ?? (sumF == 0 ? 0 : free * c.flex! / sumF),
    ];
  }

  double get _minTotal {
    final fixed = columns.fold<double>(0, (a, c) => a + (c.width ?? 0));
    final sumF = columns.fold<double>(0, (a, c) => a + (c.flex ?? 0));
    var need = 0.0;
    for (final c in columns) {
      if (c.flex != null && c.flex! > 0) {
        final n = c.minWidth * sumF / c.flex!;
        if (n > need) need = n;
      }
    }
    return need + fixed + _gap * (columns.length - 1) + _pad * 2;
  }

  Widget _row(List<Widget> cells, List<double> w, double vPad) => Padding(
    padding: EdgeInsets.symmetric(horizontal: _pad, vertical: vPad),
    child: Row(
      children: [
        for (var i = 0; i < columns.length; i++) ...[
          if (i > 0) const SizedBox(width: _gap),
          SizedBox(
            width: w[i],
            child: Align(
              alignment: columns[i].alignEnd ? Alignment.centerRight : Alignment.centerLeft,
              child: cells[i],
            ),
          ),
        ],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final min = _minTotal;
      final width = c.maxWidth >= min ? c.maxWidth : min;
      final w = _widths(width);
      final table = SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              decoration: const BoxDecoration(
                color: C.tileBg,
                border: Border(bottom: BorderSide(color: C.divider)),
              ),
              child: _row([
                for (final col in columns)
                  Text(
                    col.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: C.muted),
                  ),
              ], w, 9),
            ),
            if (rows.isEmpty) WEmpty(empty),
            for (var i = 0; i < rows.length; i++)
              DecoratedBox(
                decoration: BoxDecoration(
                  border: i == 0 ? null : const Border(top: BorderSide(color: C.divider)),
                ),
                child: Material(
                  color: rows[i].selected ? C.primarySoft : (rows[i].color ?? Colors.white),
                  child: InkWell(
                    onTap: rows[i].onTap,
                    hoverColor: C.tileBg,
                    child: _row(rows[i].cells, w, rowVPad),
                  ),
                ),
              ),
          ],
        ),
      );
      return c.maxWidth >= min
          ? table
          : SingleChildScrollView(scrollDirection: Axis.horizontal, child: table);
    },
  );
}

/// Plain cell text.
class CText extends StatelessWidget {
  const CText(this.text, {super.key, this.color = C.body, this.size = 13, this.weight = FontWeight.w400});
  final String text;
  final Color color;
  final double size;
  final FontWeight weight;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(fontSize: size, color: color, fontWeight: weight),
  );
}

/// Purple name link + a muted line under it.
class CLink extends StatelessWidget {
  const CLink(this.title, this.sub, {super.key, required this.onTap});
  final String title;
  final String sub;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: C.primary),
          ),
        ),
      ),
      if (sub.isNotEmpty) ...[
        const SizedBox(height: 1),
        Text(
          sub,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, color: C.faint),
        ),
      ],
    ],
  );
}

/// Avatar + name link + sub line (list rows).
class CPerson extends StatelessWidget {
  const CPerson(this.name, this.sub, {super.key, required this.onTap, this.size = 32});
  final String name;
  final String sub;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      CAvatar(name, size: size),
      const SizedBox(width: 10),
      Expanded(child: CLink(name, sub, onTap: onTap)),
    ],
  );
}

/// "View Details" button (height 30, border #E9D5FF).
class CViewDetails extends StatelessWidget {
  const CViewDetails({super.key, required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerRight,
    child: Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: const BorderSide(color: C.viewBorder),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onPressed,
        child: const SizedBox(
          height: 30,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: Center(
              widthFactor: 1,
              child: Text(
                'View Details',
                maxLines: 1,
                softWrap: false,
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: C.primary),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Table footer text ("Showing 12 of 40 users").
class CFooterText extends StatelessWidget {
  const CFooterText(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: const TextStyle(fontSize: 12.5, color: C.muted));
}

/// Details body: max 1120 centered; header card, then left cards
/// (flexible) + right action card (340, sticky 16px from the top).
/// Below 1000px browser width the right card goes under the left.
class CDetails extends StatefulWidget {
  const CDetails({super.key, required this.back, this.header, required this.main, required this.side});

  final Widget back;
  final Widget? header;
  final List<Widget> main;
  final Widget side;

  @override
  State<CDetails> createState() => _CDetailsState();
}

class _CDetailsState extends State<CDetails> {
  final _rowKey = GlobalKey();
  final _sideKey = GlobalKey();
  ScrollPosition? _pos;
  double _dy = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final pos = Scrollable.maybeOf(context)?.position;
    if (pos != _pos) {
      _pos?.removeListener(_follow);
      _pos = pos?..addListener(_follow);
    }
  }

  @override
  void dispose() {
    _pos?.removeListener(_follow);
    super.dispose();
  }

  void _follow() {
    final row = _rowKey.currentContext?.findRenderObject() as RenderBox?;
    final side = _sideKey.currentContext?.findRenderObject() as RenderBox?;
    final view = Scrollable.maybeOf(context)?.context.findRenderObject() as RenderBox?;
    if (row == null || side == null || view == null || !row.attached) return;
    final top = row.localToGlobal(Offset.zero, ancestor: view).dy;
    final room = row.size.height - side.size.height;
    final dy = room <= 0 ? 0.0 : (16 - top).clamp(0.0, room);
    if ((dy - _dy).abs() > 0.5) setState(() => _dy = dy);
  }

  @override
  Widget build(BuildContext context) {
    final stacked = cStacked(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !stacked) _follow();
    });
    final left = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: widget.main,
    );
    return CMax(
      maxWidth: C.detailsMax,
      gap: 14,
      children: [
        widget.back,
        ?widget.header,
        if (stacked)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [left, widget.side],
          )
        else
          Row(
            key: _rowKey,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: left),
              const SizedBox(width: 14),
              SizedBox(
                width: C.sideWidth,
                child: Transform.translate(
                  offset: Offset(0, _dy),
                  child: KeyedSubtree(key: _sideKey, child: widget.side),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// Grey rules box (Penalty Rules).
class CNoteBox extends StatelessWidget {
  const CNoteBox({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: C.tileBg,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: C.divider),
    ),
    child: DefaultTextStyle.merge(
      style: const TextStyle(fontSize: 12, color: C.muted, height: 1.45),
      child: child,
    ),
  );
}

/// Action button (height 34/38, radius 8).
class CButton extends StatelessWidget {
  const CButton(
    this.label, {
    super.key,
    required this.onPressed,
    this.bg = Colors.white,
    this.fg = C.body,
    this.border = C.border,
    this.height = 34,
    this.busy = false,
    this.icon,
  });

  final String label;
  final VoidCallback? onPressed;
  final Color bg;
  final Color fg;
  final Color border;
  final double height;
  final bool busy;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final off = onPressed == null;
    return Material(
      color: off && bg != Colors.white ? const Color(0xFFD4D4D8) : bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: off && bg != Colors.white ? const Color(0xFFD4D4D8) : border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: busy ? null : onPressed,
        child: SizedBox(
          height: height,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (busy)
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                  )
                else if (icon != null)
                  Icon(icon, size: 15, color: off && bg == Colors.white ? C.faint : fg),
                if (busy || icon != null) const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: off && bg == Colors.white ? C.faint : fg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

