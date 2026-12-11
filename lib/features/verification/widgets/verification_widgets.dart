import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/services/photo_upload.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_snackbar.dart';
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
    this.allowPdf = false,
  });

  final String title;
  final String hint;
  final PickedDoc? doc;
  final ValueChanged<PickedDoc?> onPicked;

  /// Also offer "Choose a PDF" (e.g. the vehicle grant).
  final bool allowPdf;

  static const _maxBytes = 5 * 1024 * 1024;

  void _tooBig(BuildContext context, String what) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: Nx.red,
        content: Text('That $what is over 5 MB. Try another one.'),
      ),
    );
  }

  Future<void> _pickPdf(BuildContext context) async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
    );
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (bytes.lengthInBytes > _maxBytes) {
      if (context.mounted) _tooBig(context, 'PDF');
      return;
    }
    final name = file.name.toLowerCase().endsWith('.pdf')
        ? file.name
        : '${file.name}.pdf';
    onPicked(PickedDoc(bytes, name));
  }

  Future<void> _pick(BuildContext context) async {
    const pdf = 'pdf';
    final source = await showModalBottomSheet<Object>(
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
            if (allowPdf)
              ListTile(
                leading: const Icon(Icons.picture_as_pdf_outlined),
                title: const Text('Choose a PDF'),
                onTap: () => Navigator.pop(sheetContext, pdf),
              ),
          ],
        ),
      ),
    );
    if (source == null) return;
    if (source == pdf) {
      if (context.mounted) await _pickPdf(context);
      return;
    }
    final file = await ImagePicker().pickImage(
      source: source as ImageSource,
      imageQuality: 80,
      maxWidth: 2000,
    );
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (bytes.lengthInBytes > _maxBytes) {
      if (context.mounted) _tooBig(context, 'photo');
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

/// "Your face photo — Required": round preview, tips, selfie / gallery.
/// The photo is uploaded right away; [onUploaded] gets its URL.
class FacePhotoCard extends StatefulWidget {
  const FacePhotoCard({super.key, required this.url, required this.onUploaded});

  final String? url;
  final ValueChanged<String> onUploaded;

  @override
  State<FacePhotoCard> createState() => _FacePhotoCardState();
}

class _FacePhotoCardState extends State<FacePhotoCard> {
  bool _uploading = false;

  Future<void> _pick(ImageSource source) async {
    if (_uploading) return;
    try {
      final file = await ImagePicker().pickImage(
        source: source,
        preferredCameraDevice: CameraDevice.front,
        maxWidth: 1080,
        imageQuality: 85,
      );
      if (file == null) return;
      setState(() => _uploading = true);
      final url = await uploadProfilePhoto(
        await file.readAsBytes(),
        fileName: 'face_photo.jpg',
      );
      widget.onUploaded(url);
      if (mounted) nxSuccess(context, 'Face photo uploaded.');
    } catch (e) {
      debugPrint('Face photo: $e');
      if (mounted) {
        nxError(context, 'Could not upload the photo. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Widget _tip(bool ok, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          ok ? Icons.check_rounded : Icons.close_rounded,
          size: 16,
          color: ok ? Nx.green : Nx.red,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              fontSize: 12.5,
              color: Nx.subtle,
              height: 1.35,
            ),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final url = widget.url;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: Nx.cardBox(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Expanded(
                child: Text(
                  'Your face photo',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: Nx.ink,
                  ),
                ),
              ),
              NxPill('Required', color: Nx.red, background: Nx.redSoft),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Nx.purpleSoft,
                  border: Border.all(
                    color: url == null ? Nx.border : Nx.green,
                    width: 2,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: _uploading
                    ? const Center(
                        child: CircularProgressIndicator(color: Nx.purple),
                      )
                    : url == null
                    ? const Icon(Icons.face_rounded, size: 46, color: Nx.purple)
                    : Image.network(url, fit: BoxFit.cover),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _tip(true, 'Face the camera, whole face visible'),
                    _tip(true, 'Good lighting, plain background'),
                    _tip(true, 'Only you in the photo'),
                    _tip(false, 'No mask, sunglasses or cap'),
                    _tip(false, 'No filters, stickers or group photos'),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 46,
                  child: ElevatedButton.icon(
                    onPressed: _uploading
                        ? null
                        : () => _pick(ImageSource.camera),
                    style: nxPrimaryButton(),
                    icon: const Icon(Icons.camera_alt_outlined, size: 18),
                    label: const Text('Take a selfie'),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 46,
                  child: OutlinedButton.icon(
                    onPressed: _uploading
                        ? null
                        : () => _pick(ImageSource.gallery),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Nx.purple,
                      side: const BorderSide(color: Nx.purple, width: 1.5),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.photo_library_outlined, size: 18),
                    label: const Text('Choose photo'),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Text(
            "Admin checks that this photo matches the face on your licence. You can't offer rides without it.",
            style: TextStyle(fontSize: 12, color: Nx.muted, height: 1.4),
          ),
        ],
      ),
    );
  }
}

/// Verified drivers with no face photo: "Add a clear face photo to keep
/// offering rides". Returns true once a photo is saved. They can close it
/// with "Not now" and still use NexRide as a passenger.
Future<bool> showFacePhotoRequiredSheet(BuildContext context) async {
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    isDismissible: false,
    enableDrag: false,
    backgroundColor: Nx.page,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetContext) => const _FacePhotoRequiredSheet(),
  );
  return saved == true;
}

class _FacePhotoRequiredSheet extends StatefulWidget {
  const _FacePhotoRequiredSheet();

  @override
  State<_FacePhotoRequiredSheet> createState() =>
      _FacePhotoRequiredSheetState();
}

class _FacePhotoRequiredSheetState extends State<_FacePhotoRequiredSheet> {
  String? _url;
  bool _saving = false;

  Future<void> _save(String url) async {
    setState(() {
      _url = url;
      _saving = true;
    });
    try {
      await VerificationService().saveFacePhoto(url);
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      debugPrint('Save face photo: $e');
      if (mounted) {
        nxError(context, 'Could not save your face photo. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 22, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Add a clear face photo to keep offering rides',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: Nx.ink,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Passengers need to recognise their driver. Until you add one, '
              'you can still book rides as a passenger, but Offer ride is locked.',
              style: TextStyle(fontSize: 13.5, color: Nx.subtle, height: 1.5),
            ),
            const SizedBox(height: 14),
            FacePhotoCard(url: _url, onUploaded: _save),
            if (_saving) ...[
              const SizedBox(height: 10),
              const LinearProgressIndicator(color: Nx.purple),
            ],
            TextButton(
              onPressed: _saving ? null : () => Navigator.pop(context, false),
              style: TextButton.styleFrom(
                foregroundColor: Nx.subtle,
                minimumSize: const Size.fromHeight(46),
              ),
              child: const Text(
                'Not now',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
