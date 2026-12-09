import 'package:flutter/material.dart';

import '../../../core/theme/nexride_ui.dart';

/// Campus photo used behind Sign in / Sign up. Change this if your file has another name.
const kAuthPhoto = 'assets/images/campus_banner.png';

/// Photo header: logo at the top, title at the bottom,
/// and the UPSI gate signage left clear in the middle.
class AuthHero extends StatelessWidget {
  const AuthHero({
    super.key,
    required this.title,
    required this.subtitle,
    this.height = 400,
    this.showBack = false,
    this.big = true,
  });

  final String title;
  final String subtitle;
  final double height;
  final bool showBack;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    return SizedBox(
      height: height + top,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset(
            kAuthPhoto,
            cacheWidth: 1080,
            fit: BoxFit.cover,
            alignment: Alignment.topCenter,
            errorBuilder: (_, _, _) => const ColoredBox(color: Nx.purpleDark),
          ),
          // Dark at the top (logo) and bottom (title), clear in the middle (UPSI gate).
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xA6180A20),
                  Color(0x00180A20),
                  Color(0x00180A20),
                  Color(0xCC180A20),
                ],
                stops: [0, 0.30, 0.52, 1],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(24, top + 17, 24, 56),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    if (showBack) ...[
                      Material(
                        color: Colors.white.withValues(alpha: 0.16),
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
                              semanticLabel: 'Back to sign in',
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Image.asset(
                      'assets/images/nexride_logo.png',
                      cacheWidth: 160,
                      width: big ? 76 : 54,
                      height: big ? 78 : 56,
                      fit: BoxFit.contain,
                      semanticLabel: 'NexRide logo',
                      errorBuilder: (_, _, _) => const Icon(
                        Icons.directions_car_rounded,
                        color: Colors.white,
                        size: 36,
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'UPSI',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 1.2,
                            color: Nx.onPurpleMuted,
                          ),
                        ),
                        Text(
                          'NexRide',
                          style: TextStyle(
                            fontSize: 26,
                            height: 1.1,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 24,
                        height: 1.2,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 260),
                      child: Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 13,
                          height: 1.5,
                          color: Color(0xFFEFE8F4),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// White card that overlaps the photo header.
class AuthCard extends StatelessWidget {
  const AuthCard({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    decoration: Nx.cardBox(),
    child: child,
  );
}

/// Label + 50px text field with icon, like the canvas.
class AuthField extends StatefulWidget {
  const AuthField({
    super.key,
    required this.label,
    required this.controller,
    required this.icon,
    this.hint,
    this.helper,
    this.labelTrailing,
    this.password = false,
    this.keyboardType,
    this.textInputAction,
    this.validator,
    this.onSubmitted,
    this.onChanged,
    this.textCapitalization = TextCapitalization.none,
    this.autofillHints,
  });

  final String label;
  final TextEditingController controller;
  final IconData icon;
  final String? hint;
  final Widget? helper;
  final Widget? labelTrailing;
  final bool password;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final FormFieldValidator<String>? validator;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;
  final TextCapitalization textCapitalization;
  final Iterable<String>? autofillHints;

  @override
  State<AuthField> createState() => _AuthFieldState();
}

class _AuthFieldState extends State<AuthField> {
  bool _hidden = true;

  OutlineInputBorder _b(Color c, [double w = 1.5]) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: c, width: w),
  );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                widget.label,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Nx.ink,
                ),
              ),
            ),
            ?widget.labelTrailing,
          ],
        ),
        const SizedBox(height: 6),
        TextFormField(
          controller: widget.controller,
          obscureText: widget.password && _hidden,
          keyboardType: widget.keyboardType,
          textInputAction: widget.textInputAction,
          textCapitalization: widget.textCapitalization,
          autocorrect:
              !widget.password &&
              widget.keyboardType != TextInputType.emailAddress,
          enableSuggestions: !widget.password,
          autofillHints: widget.autofillHints,
          validator: widget.validator,
          onFieldSubmitted: widget.onSubmitted,
          onChanged: widget.onChanged,
          style: const TextStyle(fontSize: 14.5, color: Nx.ink),
          decoration: InputDecoration(
            hintText: widget.hint,
            hintStyle: const TextStyle(fontSize: 14, color: Nx.faint),
            prefixIcon: Icon(widget.icon, size: 18, color: Nx.muted),
            suffixIcon: widget.password
                ? IconButton(
                    tooltip: _hidden ? 'Show password' : 'Hide password',
                    icon: Icon(
                      _hidden
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 19,
                      color: Nx.muted,
                    ),
                    onPressed: () => setState(() => _hidden = !_hidden),
                  )
                : null,
            filled: true,
            fillColor: Colors.white,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 15,
            ),
            border: _b(Nx.border),
            enabledBorder: _b(Nx.border),
            focusedBorder: _b(Nx.purple),
            errorBorder: _b(Nx.red),
            focusedErrorBorder: _b(Nx.red),
          ),
        ),
        if (widget.helper != null) ...[
          const SizedBox(height: 6),
          widget.helper!,
        ],
      ],
    );
  }
}

/// Small grey helper line under a field.
class AuthHelper extends StatelessWidget {
  const AuthHelper(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: const TextStyle(fontSize: 12, color: Nx.muted));
}

/// White note card with a tinted icon, under the form.
class AuthNote extends StatelessWidget {
  const AuthNote({
    super.key,
    required this.icon,
    required this.color,
    required this.child,
  });

  final IconData icon;
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xFFECECEE)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: 10),
        Expanded(
          child: DefaultTextStyle.merge(
            style: const TextStyle(
              fontSize: 12.5,
              color: Nx.subtle,
              height: 1.5,
            ),
            child: child,
          ),
        ),
      ],
    ),
  );
}

/// "New to NexRide? Create student account" style link line.
class AuthSwitchLine extends StatelessWidget {
  const AuthSwitchLine({
    super.key,
    required this.text,
    required this.action,
    required this.onTap,
  });

  final String text;
  final String action;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.center,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(text, style: const TextStyle(fontSize: 14, color: Nx.subtle)),
      TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          foregroundColor: Nx.purple,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          minimumSize: const Size(0, 44),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
        ),
        child: Text(action),
      ),
    ],
  );
}

/// Shared email rule: UPSI student emails only.
String? validateUpsiEmail(String? value) {
  final email = value?.trim() ?? '';
  if (email.isEmpty) return 'Please enter your student email.';
  if (!RegExp(
    r'^[^@\s]+@siswa\.upsi\.edu\.my$',
    caseSensitive: false,
  ).hasMatch(email)) {
    return 'Use your @siswa.upsi.edu.my email.';
  }
  return null;
}
