import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthException, PostgrestException;

import '../services/admin_session.dart';
import '../theme/admin_theme.dart';

// ===========================================================================
// Popups: errors are red, success is green. Never black.
// ===========================================================================

void _toast(BuildContext context, String message, Color bg, IconData icon) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        backgroundColor: bg,
        behavior: SnackBarBehavior.floating,
        width: 420,
        elevation: 4,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        content: Row(
          children: [
            Icon(icon, color: Colors.white, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );
}

void wSuccess(BuildContext context, String message) =>
    _toast(context, message, W.successButton, Icons.check_circle_rounded);

void wError(BuildContext context, String message) =>
    _toast(context, message, W.red, Icons.error_outline_rounded);

/// Short, readable text for an error.
String wErrorText(Object e) {
  final s = e.toString();
  if (s.contains('SocketException') || s.contains('Failed to fetch')) {
    return 'No connection. Check your internet and try again.';
  }
  if (e is PostgrestException) {
    // A database function the page needs has not been created yet.
    if (e.code == 'PGRST202') {
      return 'The database is missing a function this page needs. '
          'Run the latest SQL file in Supabase.';
    }
    return e.message;
  }
  if (e is AuthException) return e.message;
  return s.replaceFirst('Exception: ', '');
}

// ===========================================================================
// Card with optional header and footer
// ===========================================================================

class WCard extends StatelessWidget {
  const WCard({
    super.key,
    this.child,
    this.title,
    this.subtitle,
    this.trailing,
    this.header,
    this.footer,
    this.padding = const EdgeInsets.all(18),
  });

  final Widget? child;
  final String? title;
  final String? subtitle;
  final Widget? trailing;

  /// Custom header content (replaces title/subtitle/trailing).
  final Widget? header;

  /// Grey bar at the bottom (e.g. Cancel / Save).
  final Widget? footer;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final head =
        header ??
        (title == null
            ? null
            : Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title!, style: W.cardTitle),
                        if (subtitle != null) ...[
                          const SizedBox(height: 2),
                          Text(subtitle!, style: W.cardSub),
                        ],
                      ],
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 12),
                    trailing!,
                  ],
                ],
              ));
    return Container(
      decoration: W.cardBox(),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (head != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: W.divider)),
              ),
              child: head,
            ),
          if (child != null) Padding(padding: padding, child: child),
          if (footer != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              decoration: const BoxDecoration(
                color: W.tableHead,
                border: Border(top: BorderSide(color: W.divider)),
              ),
              child: footer,
            ),
        ],
      ),
    );
  }
}

class WCaption extends StatelessWidget {
  const WCaption(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text.toUpperCase(), style: W.caption);
}

// ===========================================================================
// Badges, avatars, icon squares
// ===========================================================================

enum Tone { success, warning, danger, info, neutral, plum }

(Color, Color, Color) toneColors(Tone t) => switch (t) {
  Tone.success => (W.successBg, W.success, W.successDot),
  Tone.warning => (W.warnBg, W.warn, W.warnDot),
  Tone.danger => (W.dangerBg, W.danger, W.dangerDot),
  Tone.info => (W.infoBg, W.info, W.info),
  Tone.neutral => (W.neutralBg, W.neutral, W.subtle),
  Tone.plum => (W.plum50, W.plum, W.plum),
};

class WBadge extends StatelessWidget {
  const WBadge(this.text, this.tone, {super.key, this.dot = true});

  final String text;
  final Tone tone;
  final bool dot;

  /// Verification status: pending / approved / rejected.
  factory WBadge.status(String? status) => switch (status) {
    'approved' => const WBadge('Approved', Tone.success),
    'rejected' => const WBadge('Rejected', Tone.danger),
    _ => const WBadge('Pending', Tone.warning),
  };

  @override
  Widget build(BuildContext context) {
    final (bg, fg, dc) = toneColors(tone);
    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dot) ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: dc, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
          ],
          Text(
            text,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

class WAvatar extends StatelessWidget {
  const WAvatar(
    this.name, {
    super.key,
    this.size = 30,
    this.index = 0,
    this.tint,
    this.ring = false,
  });

  final String name;
  final double size;
  final int index;

  /// Override colours (background, text).
  final (Color, Color)? tint;

  /// Soft ring around (SOS person).
  final bool ring;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = tint ?? W.tints[index.abs() % W.tints.length];
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        shape: BoxShape.circle,
        boxShadow: ring
            ? [BoxShadow(color: fg.withValues(alpha: 0.12), spreadRadius: 4)]
            : null,
      ),
      child: Text(
        AdminSession.initials(name),
        style: TextStyle(
          fontSize: size >= 40 ? size * 0.32 : 12,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }
}

/// Square tinted icon tile.
class WIconSquare extends StatelessWidget {
  const WIconSquare(
    this.icon, {
    super.key,
    this.bg = W.plum50,
    this.fg = W.plum,
    this.size = 34,
    this.radius = 8,
  });

  final IconData icon;
  final Color bg;
  final Color fg;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(radius),
    ),
    child: Icon(icon, color: fg, size: size * 0.5),
  );
}

// ===========================================================================
// Buttons
// ===========================================================================

enum WButtonKind { primary, secondary, danger, success, red }

class WButton extends StatelessWidget {
  const WButton(
    this.label, {
    super.key,
    required this.onPressed,
    this.kind = WButtonKind.primary,
    this.icon,
    this.trailingIcon,
    this.height = W.buttonHeight,
    this.busy = false,
    this.expand = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final WButtonKind kind;
  final IconData? icon;
  final IconData? trailingIcon;
  final double height;
  final bool busy;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !busy;
    final (bg, fg, line, hover) = switch (kind) {
      WButtonKind.primary =>
        WOnDark.of(context)
            ? (W.yellow, W.inkDark, null, const Color(0xFFFCD34D))
            : (W.plum, Colors.white, null, W.plumHover),
      WButtonKind.success => (
        W.successButton,
        Colors.white,
        null,
        const Color(0xFF15803D),
      ),
      WButtonKind.red => (W.red, Colors.white, null, const Color(0xFFB91C1C)),
      WButtonKind.secondary => (Colors.white, W.text2, W.border, W.tableHead),
      WButtonKind.danger => (
        Colors.white,
        W.danger,
        W.dangerBorder,
        W.dangerBg,
      ),
    };
    final filled = line == null;
    final child = busy
        ? SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2, color: fg),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 15),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (trailingIcon != null) ...[
                const SizedBox(width: 6),
                Icon(trailingIcon, size: 15),
              ],
            ],
          );
    final button = TextButton(
      onPressed: enabled ? onPressed : null,
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((s) {
          if (s.contains(WidgetState.disabled) && !busy) {
            return filled ? W.disabledBg : Colors.white;
          }
          if (s.contains(WidgetState.hovered)) return hover;
          return bg;
        }),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) && !busy ? W.subtle : fg,
        ),
        overlayColor: WidgetStateProperty.all(
          filled ? Colors.white.withValues(alpha: 0.08) : W.neutralBg,
        ),
        minimumSize: WidgetStateProperty.all(Size(0, height)),
        padding: WidgetStateProperty.all(
          const EdgeInsets.symmetric(horizontal: 14),
        ),
        shape: WidgetStateProperty.resolveWith(
          (s) => RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(W.rControl),
            side: line == null
                ? (s.contains(WidgetState.disabled) && !busy
                      ? const BorderSide(color: W.border)
                      : BorderSide.none)
                : BorderSide(
                    color: s.contains(WidgetState.disabled) ? W.border : line,
                  ),
          ),
        ),
      ),
      child: child,
    );
    return SizedBox(
      height: height,
      width: expand ? double.infinity : null,
      child: button,
    );
  }
}

/// Square bordered icon button, e.g. Edit / Delete, notifications.
class WIconButton extends StatelessWidget {
  const WIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    required this.tooltip,
    this.size = 32,
    this.fg = W.text2,
    this.bg = Colors.white,
    this.bordered = true,
    this.dot = false,
    this.dotRing = Colors.white,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String tooltip;
  final double size;
  final Color fg;
  final Color bg;
  final bool bordered;
  final bool dot;
  final Color dotRing;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(W.rControl),
        side: bordered ? const BorderSide(color: W.border) : BorderSide.none,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(W.rControl),
        onTap: onPressed,
        child: SizedBox(
          width: size,
          height: size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Icon(icon, color: fg, size: 17, semanticLabel: tooltip),
              if (dot)
                Positioned(
                  top: size * 0.22,
                  right: size * 0.24,
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: W.red,
                      shape: BoxShape.circle,
                      border: Border.all(color: dotRing, width: 1.5),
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

/// Plum text link.
class WLink extends StatelessWidget {
  const WLink(this.text, {super.key, required this.onTap, this.color = W.plum});
  final String text;
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    child: GestureDetector(
      onTap: onTap,
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: color,
        ),
      ),
    ),
  );
}

// ===========================================================================
// Inputs
// ===========================================================================

OutlineInputBorder _border(Color c, [double w = 1]) => OutlineInputBorder(
  borderRadius: BorderRadius.circular(W.rControl),
  borderSide: BorderSide(color: c, width: w),
);

InputDecoration wInputDecoration({
  String? hint,
  Widget? prefix,
  Widget? suffix,
  Color fill = Colors.white,
}) => InputDecoration(
  hintText: hint,
  hintStyle: const TextStyle(fontSize: 13.5, color: W.subtle),
  isDense: true,
  counterText: '',
  filled: true,
  fillColor: fill,
  prefixIcon: prefix,
  prefixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 34),
  suffixIcon: suffix,
  suffixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
  border: _border(W.border),
  enabledBorder: _border(W.border),
  focusedBorder: _border(W.plum, 1.5),
  errorBorder: _border(W.dangerDot),
  focusedErrorBorder: _border(W.dangerDot, 1.5),
  errorStyle: const TextStyle(fontSize: 12, color: W.danger),
);

/// Label above a 38 high field, with an optional "x / max" counter and a
/// widget on the right of the label (e.g. "Forgot password?").
class WField extends StatelessWidget {
  const WField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.maxLength,
    this.lines = 1,
    this.obscure = false,
    this.error,
    this.onChanged,
    this.onSubmitted,
    this.keyboardType,
    this.labelTrailing,
    this.optional = false,
    this.autofillHints,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final int? maxLength;
  final int lines;
  final bool obscure;
  final String? error;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextInputType? keyboardType;
  final Widget? labelTrailing;
  final bool optional;
  final Iterable<String>? autofillHints;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(label, style: W.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                if (optional) ...[
                  const SizedBox(width: 6),
                  const Text(
                    'Optional',
                    style: TextStyle(fontSize: 12, color: W.subtle),
                  ),
                ],
              ],
            ),
          ),
          ?labelTrailing,
          if (maxLength != null)
            ListenableBuilder(
              listenable: controller,
              builder: (_, _) => Text(
                '${controller.text.length} / $maxLength',
                style: const TextStyle(fontSize: 12, color: W.subtle),
              ),
            ),
        ],
      ),
      const SizedBox(height: 6),
      TextField(
        controller: controller,
        obscureText: obscure,
        maxLength: maxLength,
        minLines: lines,
        maxLines: lines,
        keyboardType: keyboardType,
        autofillHints: autofillHints,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        style: const TextStyle(fontSize: 13.5, color: W.ink, height: 1.4),
        decoration: wInputDecoration(hint: hint).copyWith(errorText: error),
      ),
    ],
  );
}

/// Search box.
class WSearchField extends StatelessWidget {
  const WSearchField({
    super.key,
    required this.hint,
    this.controller,
    this.focusNode,
    this.onChanged,
    this.onSubmitted,
    this.width = 320,
    this.height = 34,
    this.fill = Colors.white,
    this.shortcut,
  });

  final String hint;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final double width;
  final double height;
  final Color fill;

  /// Small key hint at the end, e.g. "Ctrl K".
  final String? shortcut;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(maxWidth: width),
    child: SizedBox(
      height: height,
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        style: const TextStyle(fontSize: 13.5, color: W.ink),
        decoration: wInputDecoration(
          hint: hint,
          fill: fill,
          prefix: const Icon(Icons.search_rounded, size: 17, color: W.subtle),
          suffix: shortcut == null
              ? null
              : Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: W.border),
                    ),
                    child: Text(
                      shortcut!,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: W.muted,
                      ),
                    ),
                  ),
                ),
        ).copyWith(contentPadding: EdgeInsets.zero),
      ),
    ),
  );
}

// ===========================================================================
// Tabs, segmented control, chips
// ===========================================================================

/// Underline tabs with a count pill, for the top of a table card.
class WTabs extends StatelessWidget {
  const WTabs({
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
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: W.border)),
    ),
    padding: const EdgeInsets.symmetric(horizontal: 18),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++) ...[
            if (i > 0) const SizedBox(width: 22),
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
                bottom: BorderSide(
                  color: on ? W.plum : Colors.transparent,
                  width: 2,
                ),
              ),
            ),
            child: Row(
              children: [
                Text(
                  labels[i],
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                    color: on ? W.ink : W.muted,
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
                      color: on ? W.plum50 : W.neutralBg,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Text(
                      '$count',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: on ? W.plum : W.muted,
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

/// Segmented control: grey track, the selected item is white.
class WSegmented<T> extends StatelessWidget {
  const WSegmented({
    super.key,
    required this.items,
    required this.value,
    required this.onChanged,
    this.selectedColor,
  });

  final List<(T, String)> items;
  final T value;
  final ValueChanged<T> onChanged;

  /// Text colour of a selected item (e.g. red for Suspend).
  final Color? Function(T value)? selectedColor;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      color: W.neutralBg,
      borderRadius: BorderRadius.circular(W.rControl),
    ),
    child: Row(
      children: [
        for (final (v, label) in items)
          Expanded(
            child: Semantics(
              button: true,
              selected: v == value,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: () => onChanged(v),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    height: 30,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: v == value ? Colors.white : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                      boxShadow: v == value ? W.segmentShadow : null,
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: v == value
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: v == value
                            ? (selectedColor?.call(v) ?? W.ink)
                            : W.muted,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// Outline chip (reject reasons, suspension length).
class WChip extends StatelessWidget {
  const WChip(
    this.label, {
    super.key,
    required this.selected,
    required this.onTap,
    this.solidRed = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// Selected = solid red (reject reasons). Otherwise red outline + pale red.
  final bool solidRed;

  @override
  Widget build(BuildContext context) {
    final Color bg;
    final Color fg;
    final Color line;
    if (!selected) {
      bg = Colors.white;
      fg = W.text2;
      line = W.border;
    } else if (solidRed) {
      bg = W.red;
      fg = Colors.white;
      line = W.red;
    } else {
      bg = W.dangerBg;
      fg = W.danger;
      line = W.dangerDot;
    }
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: bg,
        shape: StadiumBorder(side: BorderSide(color: line)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: fg,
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

// ===========================================================================
// Message boxes
// ===========================================================================

/// Green or red bordered result box.
class WResultBox extends StatelessWidget {
  const WResultBox(this.text, {super.key, this.success = true});
  final String text;
  final bool success;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: success ? W.successBg : W.dangerBg,
      borderRadius: BorderRadius.circular(W.rControl),
      border: Border.all(
        color: success ? const Color(0xFFABEFC6) : W.dangerBorder,
      ),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          success ? Icons.check_circle_outline_rounded : Icons.cancel_outlined,
          size: 16,
          color: success ? W.success : W.danger,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              height: 1.45,
              color: success ? W.success : W.danger,
            ),
          ),
        ),
      ],
    ),
  );
}

/// Box with an icon: grey info, or amber warning.
class WInfoBox extends StatelessWidget {
  const WInfoBox({
    super.key,
    required this.icon,
    required this.child,
    this.warning = false,
  });

  final IconData icon;
  final Widget child;
  final bool warning;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: warning ? W.warnBg : W.page,
      borderRadius: BorderRadius.circular(W.rControl),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: warning ? W.warn : W.muted),
        const SizedBox(width: 9),
        Expanded(
          child: DefaultTextStyle.merge(
            style: TextStyle(
              fontSize: 12.5,
              color: warning ? W.warnText : W.text2,
              height: 1.5,
            ),
            child: child,
          ),
        ),
      ],
    ),
  );
}

class WLoading extends StatelessWidget {
  const WLoading({super.key, this.height = 200});
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: const Center(
      child: SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(strokeWidth: 2.2, color: W.plum),
      ),
    ),
  );
}

class WEmpty extends StatelessWidget {
  const WEmpty(this.text, {super.key, this.icon = Icons.inbox_outlined});
  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 20),
    child: Column(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: W.neutralBg,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 20, color: W.subtle),
        ),
        const SizedBox(height: 10),
        Text(text, textAlign: TextAlign.center, style: W.small),
      ],
    ),
  );
}

// ===========================================================================
// Layout helpers
// ===========================================================================

bool wStacked(BuildContext context) =>
    MediaQuery.sizeOf(context).width < W.stackBelow;

/// Main column (1.55fr) + side column (1fr). Stacks below ~1100px window.
class WSplit extends StatelessWidget {
  const WSplit({
    super.key,
    required this.main,
    required this.side,
    this.mainFlex = 155,
    this.sideFlex = 100,
    this.minSide = 320,
    this.gap = W.gap,
    this.sideFirst = false,
  });

  final Widget main;
  final Widget side;
  final int mainFlex;
  final int sideFlex;
  final double minSide;
  final double gap;

  /// Put the side column on the left (Account page).
  final bool sideFirst;

  @override
  Widget build(BuildContext context) {
    if (wStacked(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: sideFirst
            ? [side, SizedBox(height: gap), main]
            : [main, SizedBox(height: gap), side],
      );
    }
    return LayoutBuilder(
      builder: (context, c) {
        // Keep the side column at least [minSide] wide.
        final total = c.maxWidth - gap;
        final sideW = (total * sideFlex / (mainFlex + sideFlex)).clamp(
          minSide,
          total / 2,
        );
        final s = SizedBox(width: sideW, child: side);
        final m = Expanded(child: main);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: sideFirst
              ? [s, SizedBox(width: gap), m]
              : [m, SizedBox(width: gap), s],
        );
      },
    );
  }
}

/// Equal columns in one row; items share the row height.
/// Falls to 2 columns, then 1, when narrow.
class WRow extends StatelessWidget {
  const WRow({
    super.key,
    required this.children,
    this.gap = W.gap,
    this.minWidth = 200,
  });

  final List<Widget> children;
  final double gap;
  final double minWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      var cols = children.length;
      while (cols > 1 && (c.maxWidth - gap * (cols - 1)) / cols < minWidth) {
        cols = cols == children.length && children.length % 2 == 0
            ? children.length ~/ 2
            : cols - 1;
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var r = 0; r < children.length; r += cols) ...[
            if (r > 0) SizedBox(height: gap),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < cols; i++) ...[
                    if (i > 0) SizedBox(width: gap),
                    Expanded(
                      child: r + i < children.length
                          ? children[r + i]
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      );
    },
  );
}

// ===========================================================================
// Table
// ===========================================================================

class WColumn {
  const WColumn(this.label, {this.flex = 1, this.alignEnd = false});
  final String label;
  final int flex;
  final bool alignEnd;
}

class WTableRow {
  const WTableRow({
    required this.cells,
    this.selected = false,
    this.onTap,
    this.color,
  });
  final List<Widget> cells;
  final bool selected;
  final VoidCallback? onTap;

  /// Row background (e.g. very light red).
  final Color? color;
}

/// Table without its own card, so it can sit under tabs in a card.
/// Scrolls sideways when narrower than [minWidth].
class WTable extends StatelessWidget {
  const WTable({
    super.key,
    required this.columns,
    required this.rows,
    this.minWidth = 620,
    this.empty = 'Nothing here yet.',
    this.emptyIcon = Icons.inbox_outlined,
  });

  final List<WColumn> columns;
  final List<WTableRow> rows;
  final double minWidth;
  final String empty;
  final IconData emptyIcon;

  Widget _row(List<Widget> cells, EdgeInsets padding) => Padding(
    padding: padding,
    child: Row(
      children: [
        for (var i = 0; i < columns.length; i++) ...[
          if (i > 0) const SizedBox(width: 14),
          Expanded(
            flex: columns[i].flex,
            child: Align(
              alignment: columns[i].alignEnd
                  ? Alignment.centerRight
                  : Alignment.centerLeft,
              child: cells[i],
            ),
          ),
        ],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final table = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: W.tableHead,
          child: _row([
            for (final c in columns)
              Text(
                c.label,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: W.muted,
                ),
              ),
          ], const EdgeInsets.symmetric(horizontal: 18, vertical: 9)),
        ),
        if (rows.isEmpty) WEmpty(empty, icon: emptyIcon),
        for (final r in rows)
          DecoratedBox(
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: W.divider)),
            ),
            child: Material(
              color: r.selected ? W.plum50 : (r.color ?? Colors.white),
              child: InkWell(
                onTap: r.onTap,
                hoverColor: r.selected ? W.plum50 : W.tableHead,
                child: _row(
                  r.cells,
                  const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                ),
              ),
            ),
          ),
      ],
    );
    return LayoutBuilder(
      builder: (context, c) => c.maxWidth >= minWidth
          ? table
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(width: minWidth, child: table),
            ),
    );
  }
}

/// Title with a muted line under it (table cells, list rows).
class WTwoLine extends StatelessWidget {
  const WTwoLine(
    this.title,
    this.sub, {
    super.key,
    this.titleSize = 13.5,
    this.weight = FontWeight.w500,
    this.subMaxLines = 1,
  });
  final String title;
  final String sub;
  final double titleSize;
  final FontWeight weight;
  final int subMaxLines;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: titleSize, fontWeight: weight, color: W.ink),
      ),
      if (sub.isNotEmpty) ...[
        const SizedBox(height: 1),
        Text(
          sub,
          maxLines: subMaxLines,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, color: W.muted),
        ),
      ],
    ],
  );
}

/// Plain table cell text.
class WCell extends StatelessWidget {
  const WCell(this.text, {super.key, this.color = W.text2});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(fontSize: 13, color: color),
  );
}

/// Search row inside a table card.
class WTableSearch extends StatelessWidget {
  const WTableSearch({
    super.key,
    required this.hint,
    required this.controller,
    required this.onChanged,
  });
  final String hint;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
    child: Align(
      alignment: Alignment.centerLeft,
      child: WSearchField(
        hint: hint,
        controller: controller,
        onChanged: onChanged,
      ),
    ),
  );
}

/// "Showing 10 of 34 places" + Previous / Next.
class WPager extends StatelessWidget {
  const WPager({
    super.key,
    required this.total,
    required this.page,
    required this.pageSize,
    required this.onPage,
    required this.text,
  });

  final int total;
  final int page; // from 0
  final int pageSize;
  final ValueChanged<int> onPage;
  final String text;

  int get pages => total == 0 ? 1 : (total + pageSize - 1) ~/ pageSize;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(text, style: W.small)),
      if (pages > 1) ...[
        Text('Page ${page + 1} of $pages', style: W.tiny),
        const SizedBox(width: 10),
      ],
      WButton(
        'Previous',
        kind: WButtonKind.secondary,
        height: 28,
        onPressed: page > 0 ? () => onPage(page - 1) : null,
      ),
      const SizedBox(width: 6),
      WButton(
        'Next',
        kind: WButtonKind.secondary,
        height: 28,
        onPressed: page < pages - 1 ? () => onPage(page + 1) : null,
      ),
    ],
  );
}

/// The rows of [list] on [page].
List<T> wPage<T>(List<T> list, int page, int size) =>
    list.skip(page * size).take(size).toList();

/// Page header: a dark dotted banner (like the sign-in panel) with the
/// title + description, and actions on the right. Primary buttons in it
/// turn yellow so they stand out on the dark background.
class WPageHeader extends StatelessWidget {
  const WPageHeader({
    super.key,
    required this.title,
    required this.description,
    this.actions = const [],
    this.titleTrailing,
  });

  final String title;
  final String description;
  final List<Widget> actions;

  /// Next to the title, e.g. an "Active" badge.
  final Widget? titleTrailing;

  @override
  Widget build(BuildContext context) {
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(title, style: W.pageTitle.copyWith(color: Colors.white)),
            ?titleTrailing,
          ],
        ),
        const SizedBox(height: 4),
        Text(description, style: W.pageDesc.copyWith(color: W.loginPill)),
      ],
    );
    final buttons = WOnDark(
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: actions,
      ),
    );
    return WDots(
      color: W.banner,
      dotColor: const Color(0x17FFFFFF), // white ~9%
      radius: BorderRadius.circular(16),
      shadow: const [
        BoxShadow(color: W.bannerShadow, blurRadius: 24, offset: Offset(0, 8)),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 22),
        child: LayoutBuilder(
          builder: (context, c) {
            if (actions.isEmpty) return heading;
            if (c.maxWidth < 620) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [heading, const SizedBox(height: 12), buttons],
              );
            }
            return Row(
              children: [
                Expanded(child: heading),
                const SizedBox(width: 16),
                buttons,
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Marks a dark background: primary [WButton]s inside turn yellow.
class WOnDark extends InheritedWidget {
  const WOnDark({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WOnDark>() != null;

  @override
  bool updateShouldNotify(WOnDark oldWidget) => false;
}

/// Purple background with faint 1px dots every 22px.
/// Used by the page header banners.
class WDots extends StatelessWidget {
  const WDots({
    super.key,
    required this.child,
    this.color = W.sidebar,
    this.dotColor = const Color(0x14FFFFFF),
    this.radius,
    this.shadow,
  });

  final Widget child;
  final Color color;
  final Color dotColor;
  final BorderRadius? radius;
  final List<BoxShadow>? shadow;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color,
      borderRadius: radius,
      boxShadow: shadow,
    ),
    child: ClipRRect(
      borderRadius: radius ?? BorderRadius.zero,
      child: CustomPaint(painter: _DotsPainter(dotColor), child: child),
    ),
  );
}

class _DotsPainter extends CustomPainter {
  const _DotsPainter(this.dot);

  final Color dot;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = dot;
    for (double y = 11; y < size.height; y += 22) {
      for (double x = 11; x < size.width; x += 22) {
        canvas.drawCircle(Offset(x, y), 1, p);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DotsPainter oldDelegate) =>
      oldDelegate.dot != dot;
}

// ===========================================================================
// Dialogs, dates
// ===========================================================================

/// Ask before something important. Returns true on confirm.
Future<bool> wConfirm(
  BuildContext context, {
  required String title,
  required String message,
  required String confirm,
  bool danger = false,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(22, 20, 22, 0),
      contentPadding: const EdgeInsets.fromLTRB(22, 10, 22, 18),
      title: Text(
        title,
        style: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: W.ink,
        ),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Text(message, style: W.body),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
      actions: [
        WButton(
          'Cancel',
          kind: WButtonKind.secondary,
          onPressed: () => Navigator.pop(ctx, false),
        ),
        WButton(
          confirm,
          kind: danger ? WButtonKind.red : WButtonKind.primary,
          onPressed: () => Navigator.pop(ctx, true),
        ),
      ],
    ),
  );
  return ok == true;
}

const wMonths = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

const _days = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

/// "Tuesday, 8 December 2026"
String wLongDate(DateTime d) =>
    '${_days[d.weekday - 1]}, ${d.day} ${wMonths[d.month - 1]} ${d.year}';

/// "Tue, 8 Dec 2026"
String wShortDate(DateTime d) =>
    '${_days[d.weekday - 1].substring(0, 3)}, ${d.day} '
    '${wMonths[d.month - 1].substring(0, 3)} ${d.year}';

/// "8 Dec"
String wDayMonth(DateTime d) =>
    '${d.day} ${wMonths[d.month - 1].substring(0, 3)}';

/// "4:42 PM"
String wTime(DateTime? t) {
  if (t == null) return '-';
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
}

DateTime? wParse(dynamic v) =>
    DateTime.tryParse(v?.toString() ?? '')?.toLocal();

/// "8 Dec 2026, 5:02 PM"
String wDateTime(dynamic value) {
  final t = wParse(value);
  if (t == null) return '-';
  return '${wDayMonth(t)} ${t.year}, ${wTime(t)}';
}

/// Submitted time, in Malaysia time (Asia/Kuala_Lumpur, UTC+8):
/// "Just now", "5 min ago", "1 hour ago", "3 hours ago", "Yesterday",
/// "6 Dec", or "6 Dec 2025" when not this year.
String formatSubmitted(dynamic value, {DateTime? now}) {
  final raw = DateTime.tryParse(value?.toString() ?? '');
  if (raw == null) return '-';
  final t = raw.toUtc();
  final n = (now ?? DateTime.now()).toUtc();
  final d = n.difference(t);
  if (d.inMinutes < 1) return 'Just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inHours < 24) {
    return d.inHours == 1 ? '1 hour ago' : '${d.inHours} hours ago';
  }
  if (d.inHours < 48) return 'Yesterday';
  const kl = Duration(hours: 8);
  final local = t.add(kl);
  final thisYear = n.add(kl).year;
  final day = wDayMonth(local);
  return local.year == thisYear ? day : '$day ${local.year}';
}

/// "3h ago", "12m ago", "2d ago"
String wAgoShort(dynamic value) {
  final t = wParse(value);
  if (t == null) return '';
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'Just now';
  if (d.inMinutes < 60) return '${d.inMinutes}m ago';
  if (d.inHours < 24) return '${d.inHours}h ago';
  if (d.inDays < 7) return '${d.inDays}d ago';
  return wDayMonth(t);
}

// ===========================================================================
// List -> details pages (Users, Driver verifications, Reports)
// ===========================================================================

/// Purple name/title that opens the details page, with a grey line under it.
class WLinkTwoLine extends StatelessWidget {
  const WLinkTwoLine(this.title, this.sub, {super.key, required this.onTap});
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
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: W.plum,
            ),
          ),
        ),
      ),
      if (sub.isNotEmpty) ...[
        const SizedBox(height: 1),
        Text(
          sub,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, color: W.muted),
        ),
      ],
    ],
  );
}

/// "View Details" button at the end of a list row.
class WViewDetails extends StatelessWidget {
  const WViewDetails({super.key, required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerRight,
    child: WButton(
      'View Details',
      kind: WButtonKind.secondary,
      height: 30,
      onPressed: onPressed,
    ),
  );
}

/// "← Back to (page)" above a details page.
class WBackButton extends StatelessWidget {
  const WBackButton(this.label, {super.key, required this.onPressed});
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: WButton(
      label,
      icon: Icons.arrow_back_rounded,
      kind: WButtonKind.secondary,
      onPressed: onPressed,
    ),
  );
}

/// Details page body: info on the left (wider), action card on the right.
/// Below ~1100px the action card goes under the info.
class WDetailsLayout extends StatefulWidget {
  const WDetailsLayout({
    super.key,
    required this.main,
    required this.side,
    this.header,
    this.sideFirst = false,
  });

  /// Put the 340px sticky card on the LEFT (e.g. Account).
  final bool sideFirst;

  /// Left column: separate cards.
  final Widget main;

  /// Right column: the action card (340px, stays in view while scrolling).
  final Widget side;

  /// Full-width header card above both columns.
  final Widget? header;

  static const sideWidth = 340.0;

  @override
  State<WDetailsLayout> createState() => _WDetailsLayoutState();
}

class _WDetailsLayoutState extends State<WDetailsLayout> {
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

  /// Sticky right card: keep it 16px below the top of the page while the
  /// left column scrolls, never past the bottom of the left column.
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
    final stacked = wStacked(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !stacked) _follow();
    });
    return WDetailsColumn(
      children: [
        if (widget.header != null) widget.header!,
        if (stacked)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: W.gap,
            children: widget.sideFirst ? [widget.side, widget.main] : [widget.main, widget.side],
          )
        else
          Row(
            key: _rowKey,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!widget.sideFirst) ...[
                Expanded(child: widget.main),
                const SizedBox(width: W.gap),
              ],
              SizedBox(
                width: WDetailsLayout.sideWidth,
                child: Transform.translate(
                  offset: Offset(0, _dy),
                  child: KeyedSubtree(key: _sideKey, child: widget.side),
                ),
              ),
              if (widget.sideFirst) ...[
                const SizedBox(width: W.gap),
                Expanded(child: widget.main),
              ],
            ],
          ),
      ],
    );
  }
}

/// Details pages (Users, Driver Verifications, Reports, Wallet Top-ups,
/// Announcement): content max 1120px, centered.
class WDetailsColumn extends StatelessWidget {
  const WDetailsColumn({super.key, required this.children});
  final List<Widget> children;

  static const maxWidth = 1120.0;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: maxWidth),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: W.gap,
        children: children,
      ),
    ),
  );
}

/// Grey info pill in a details header ("D20231077777", "Joined 3 Dec").
class WInfoPill extends StatelessWidget {
  const WInfoPill(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    height: 24,
    padding: const EdgeInsets.symmetric(horizontal: 9),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: W.neutralBg,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 12, color: W.text2),
    ),
  );
}

/// Small grey tile: label above a bold value.
class WInfoTile extends StatelessWidget {
  const WInfoTile(this.label, this.value, {super.key, this.valueColor, this.child});
  final String label;
  final String value;
  final Color? valueColor;

  /// Shown under the value (e.g. a "View User" link).
  final Widget? child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: W.tableHead,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: W.divider),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11.5, color: W.neutral),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: valueColor ?? W.ink,
            height: 1.3,
          ),
        ),
        ?child,
      ],
    ),
  );
}

/// Full-width header card on a details page: avatar or icon, title +
/// status chip, grey pills, optional big value on the right, and a row of
/// info tiles.
class WDetailsHeader extends StatelessWidget {
  const WDetailsHeader({
    super.key,
    required this.leading,
    required this.title,
    this.status,
    this.pills = const [],
    this.tiles = const [],
    this.trailing,
    this.tileMinWidth = 120,
  });

  final Widget leading;
  final String title;
  final Widget? status;
  final List<String> pills;
  final List<Widget> tiles;

  /// e.g. the Top-up Amount on the right.
  final Widget? trailing;
  final double tileMinWidth;

  @override
  Widget build(BuildContext context) => WCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            leading,
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: W.ink,
                        ),
                      ),
                      ?status,
                    ],
                  ),
                  if (pills.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final p in pills)
                          if (p.trim().isNotEmpty) WInfoPill(p),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 14), trailing!],
          ],
        ),
        if (tiles.isNotEmpty) ...[
          const SizedBox(height: 16),
          WRow(minWidth: tileMinWidth, gap: 8, children: tiles),
        ],
      ],
    ),
  );
}
