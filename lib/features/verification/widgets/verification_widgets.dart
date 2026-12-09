import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../services/verification_service.dart';

/// Purple header with "Driver Verification" and the 3-step tracker.
class VerifyStepHeader extends StatelessWidget {
  const VerifyStepHeader({super.key, required this.step});

  /// 1 = Licence, 2 = Vehicle, 3 = Review
  final int step;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    Widget dot(int n, String label) {
      final done = n < step;
      final current = n == step;
      final active = done || current;
      return Expanded(
        child: Column(
          children: [
            Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: active
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.18),
                shape: BoxShape.circle,
              ),
              child: done
                  ? const Icon(Icons.check_rounded, size: 15, color: Nx.purple)
                  : Text(
                      '$n',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: active ? Nx.purple : Nx.onPurpleMuted,
                      ),
                    ),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: current ? FontWeight.w700 : FontWeight.w500,
                color: active ? Colors.white : Nx.onPurpleMuted,
              ),
            ),
          ],
        ),
      );
    }

    Widget line(bool on) => Container(
      width: 40,
      height: 2,
      margin: const EdgeInsets.only(bottom: 20),
      color: on ? Colors.white : Colors.white.withValues(alpha: 0.25),
    );

    return Container(
      color: Nx.purple,
      padding: EdgeInsets.fromLTRB(20, top + 14, 20, 40),
      child: Column(
        children: [
          Row(
            children: [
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
              const Text(
                'Driver Verification',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Semantics(
            label: 'Step $step of 3',
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                dot(1, 'Licence'),
                line(step > 1),
                dot(2, 'Vehicle'),
                line(step > 2),
                dot(3, 'Review'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Upload box: dashed-look "add" box, or a green "uploaded" row with Change.
class UploadTile extends StatelessWidget {
  const UploadTile({
    super.key,
    required this.title,
    required this.hint,
    required this.doc,
    required this.onPicked,
  });

  final String title;
  final String hint;
  final PickedDoc? doc;
  final ValueChanged<PickedDoc?> onPicked;

  Future<void> _pick(BuildContext context) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take a photo'),
              onTap: () => Navigator.pop(sheetContext, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.pop(sheetContext, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;
    final file = await ImagePicker().pickImage(
      source: source,
      imageQuality: 80,
      maxWidth: 2000,
    );
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (bytes.lengthInBytes > 5 * 1024 * 1024) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('That photo is over 5 MB. Try another one.'),
          ),
        );
      }
      return;
    }
    onPicked(PickedDoc(bytes, file.name));
  }

  @override
  Widget build(BuildContext context) {
    if (doc != null) {
      return Container(
        constraints: const BoxConstraints(minHeight: 76),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFFF3FBF5),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFBBE5C8), width: 1.5),
        ),
        child: Row(
          children: [
            const NxIconTile(
              NxIcons.check,
              background: Nx.greenSoft,
              size: 44,
              iconSize: 32,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: Nx.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${doc!.name} · uploaded',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, color: Nx.green),
                  ),
                ],
              ),
            ),
            OutlinedButton(
              onPressed: () => _pick(context),
              style: OutlinedButton.styleFrom(
                foregroundColor: Nx.ink,
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                side: const BorderSide(color: Nx.border, width: 1.5),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                textStyle: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: const Text('Change'),
            ),
          ],
        ),
      );
    }
    return Material(
      color: const Color(0xFFF9F7FB),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFCEC2D6), width: 2),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _pick(context),
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 96),
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Nx3d(NxIcons.upload, size: 40),
              const SizedBox(height: 6),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Nx.ink,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                hint,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, color: Nx.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Label + rounded text field (50 high) like the canvas.
class VerifyField extends StatelessWidget {
  const VerifyField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.icon,
    this.caps = TextCapitalization.none,
    this.keyboard,
    this.onChanged,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final IconData? icon;
  final TextCapitalization caps;
  final TextInputType? keyboard;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Color(0xFF3F3F46),
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          textCapitalization: caps,
          keyboardType: keyboard,
          onChanged: onChanged,
          decoration: InputDecoration(
            hintText: hint,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 15,
            ),
            prefixIcon: icon == null
                ? null
                : Icon(icon, size: 18, color: Nx.muted),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Nx.border, width: 1.5),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Nx.purple, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }
}

/// Grey or amber note box with an icon.
class VerifyNote extends StatelessWidget {
  const VerifyNote(
    this.text, {
    super.key,
    this.icon = NxIcons.question,
    this.amber = false,
  });

  final String text;
  final String icon; // NxIcons svg
  final bool amber;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: amber ? Nx.amberSoft : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: amber ? null : Border.all(color: const Color(0xFFECECEE)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Nx3d(icon, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                color: amber ? const Color(0xFF713F12) : Nx.subtle,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
