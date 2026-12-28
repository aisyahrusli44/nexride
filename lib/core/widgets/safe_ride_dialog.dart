import 'package:flutter/material.dart';

import '../theme/nexride_ui.dart';

final ButtonStyle _btn = nxPrimaryButton().copyWith(
  minimumSize: const WidgetStatePropertyAll(Size(112, 44)),
);

/// Pink "Safe Ride Rule" popup (Item 65).
///
/// With [confirmLabel] it asks a question and returns true when the user
/// confirms; without it there is a single "OK" button.
Future<bool> showSafeRideDialog(
  BuildContext context,
  String message, {
  String title = 'Safe Ride Rule',
  String? confirmLabel,
  String cancelLabel = 'Cancel',
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      icon: Container(
        width: 52,
        height: 52,
        decoration: const BoxDecoration(color: Nx.pinkSoft, shape: BoxShape.circle),
        child: const Icon(Icons.shield_outlined, color: Nx.pink, size: 28),
      ),
      title: Text(
        title,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Nx.ink),
      ),
      content: Text(
        message,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 13.5, height: 1.4, color: Nx.ink),
      ),
      actionsAlignment: MainAxisAlignment.center,
      actions: confirmLabel == null
          ? [
              ElevatedButton(
                style: _btn,
                onPressed: () => Navigator.pop(d, true),
                child: const Text('OK'),
              ),
            ]
          : [
              TextButton(
                onPressed: () => Navigator.pop(d, false),
                child: Text(cancelLabel),
              ),
              ElevatedButton(
                style: _btn,
                onPressed: () => Navigator.pop(d, true),
                child: Text(confirmLabel),
              ),
            ],
    ),
  );
  return ok == true;
}
