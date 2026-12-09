import 'package:flutter/material.dart';

import '../../../core/theme/nexride_ui.dart';

/// Five tappable stars.
class StarPicker extends StatelessWidget {
  const StarPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.size = 40,
  });

  final int value;
  final ValueChanged<int> onChanged;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(5, (i) {
        final n = i + 1;
        final on = n <= value;
        return Semantics(
          button: true,
          selected: value == n,
          label: '$n ${n == 1 ? 'star' : 'stars'}',
          child: InkResponse(
            onTap: () => onChanged(n),
            radius: size * 0.7,
            child: SizedBox(
              width: size + 12,
              height: size + 12,
              child: Icon(
                on ? Icons.star_rounded : Icons.star_outline_rounded,
                size: size,
                color: on ? const Color(0xFFF59E0B) : Nx.faint,
              ),
            ),
          ),
        );
      }),
    );
  }
}

/// Small read-only star row.
class StarRow extends StatelessWidget {
  const StarRow({super.key, required this.stars, this.size = 14});

  final int stars;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(
        5,
        (i) => Icon(
          Icons.star_rounded,
          size: size,
          color: i < stars ? const Color(0xFFF59E0B) : Nx.border,
        ),
      ),
    );
  }
}

/// Rounded toggle chip used for rating tags.
class TagChip extends StatelessWidget {
  const TagChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.danger = false,
    this.small = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool danger;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final border = selected ? (danger ? Nx.red : Nx.purple) : Nx.border;
    final bg = selected ? (danger ? Nx.redSoft : Nx.purpleSoft) : Colors.white;
    final fg = selected
        ? (danger ? Nx.red : Nx.purpleDark)
        : const Color(0xFF3F3F46);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: bg,
        shape: StadiumBorder(side: BorderSide(color: border, width: 1.5)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Container(
            height: small ? 34 : 38,
            padding: EdgeInsets.symmetric(horizontal: small ? 12 : 14),
            alignment: Alignment.center,
            child: Text(
              label,
              style: TextStyle(
                fontSize: small ? 12.5 : 13,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

const ratingWords = ['', 'Very bad', 'Bad', 'Okay', 'Good', 'Excellent!'];
