import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';

import '../widgets/nx_snackbar.dart';

/// Saves an image (from a URL or raw bytes) to the phone's Gallery / Photos
/// in the "NexRide" album. Works on Android 10–14 with scoped storage:
///  * The image is always decoded and re-encoded as PNG first, so a WebP,
///    HEIC or broken download can never reach the MediaStore (that was the
///    usual cause of "Save to Gallery" failing).
///  * Android 10 and below ask for the storage permission; Android 11+ save
///    through MediaStore without any permission.
/// Shows green "Saved to Gallery" or a red popup with the reason.
Future<bool> saveImageToGallery(
  BuildContext context, {
  String? url,
  Uint8List? bytes,
  String name = 'NexRide',
}) async {
  String? reason;
  try {
    // 1. Permission (only Android 10 and below need one for an album).
    var allowed = await Gal.hasPermission(toAlbum: true);
    if (!allowed) allowed = await Gal.requestPermission(toAlbum: true);
    if (!allowed) {
      final st = await Permission.storage.status;
      reason = st.isPermanentlyDenied
          ? 'Photo permission is off. Turn it on in Settings › Apps › NexRide.'
          : 'Allow NexRide to save photos, then try again.';
      if (st.isPermanentlyDenied) unawaited(openAppSettings());
      throw _GalleryError();
    }

    // 2. Get the image bytes.
    var data = bytes;
    if (data == null) {
      if (url == null || url.isEmpty) {
        reason = 'There is no image to save.';
        throw _GalleryError();
      }
      final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 20));
      if (res.statusCode != 200 || res.bodyBytes.isEmpty) {
        debugPrint('Save to Gallery: download HTTP ${res.statusCode}');
        reason = 'Could not download the image. Check your internet and try again.';
        throw _GalleryError();
      }
      data = res.bodyBytes;
    }

    // 3. Decode + re-encode as PNG (validates the file).
    final Uint8List png;
    try {
      final codec = await ui.instantiateImageCodec(data);
      final frame = await codec.getNextFrame();
      final bd = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      if (bd == null) throw Exception('PNG encode failed');
      png = bd.buffer.asUint8List();
    } catch (e) {
      debugPrint('Save to Gallery: decode $e');
      reason = 'This image file can\'t be read. Ask for a new one.';
      throw _GalleryError();
    }

    // 4. Save into the "NexRide" album.
    await Gal.putImageBytes(
      png,
      album: 'NexRide',
      name: '${name}_${DateTime.now().millisecondsSinceEpoch}',
    );
    if (context.mounted) nxSuccess(context, 'Saved to Gallery');
    return true;
  } on _GalleryError {
    // reason already set
  } on GalException catch (e) {
    debugPrint('Save to Gallery: ${e.type} ${e.platformException}');
    reason = switch (e.type) {
      GalExceptionType.permissionDenied => 'Allow NexRide to save photos, then try again.',
      GalExceptionType.notEnoughSpace => 'Not enough space on your phone to save the image.',
      GalExceptionType.notSupportedFormat => 'This image format can\'t be saved.',
      _ => 'Could not save to Gallery. Please try again.',
    };
  } on TimeoutException {
    reason = 'The download took too long. Check your internet and try again.';
  } catch (e) {
    debugPrint('Save to Gallery: $e');
    reason = 'Could not save to Gallery. Please try again.';
  }
  if (context.mounted) nxError(context, reason ?? 'Could not save to Gallery.');
  return false;
}

class _GalleryError implements Exception {}
