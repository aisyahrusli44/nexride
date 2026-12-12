import 'package:flutter/material.dart';

/// The one popup used across the app.
/// success: green (#15803D) with a tick. Otherwise red (#DC2626) with an
/// error icon. Floating, 3 seconds. Log technical errors with debugPrint,
/// never in [message].
void showAppSnack(BuildContext context, String message, {bool success = true}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              success
                  ? Icons.check_circle_rounded
                  : Icons.error_outline_rounded,
              color: Colors.white,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(message, style: const TextStyle(color: Colors.white)),
            ),
          ],
        ),
        backgroundColor: success
            ? const Color(0xFF15803D)
            : const Color(0xFFDC2626),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
}

/// Green popup with a tick, for actions that worked.
void nxSuccess(BuildContext context, String message) =>
    showAppSnack(context, message);

/// Red popup for errors.
void nxError(BuildContext context, String message) =>
    showAppSnack(context, message, success: false);
