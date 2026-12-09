import 'package:flutter/material.dart';

import '../admin/screens/admin_shell.dart';
import 'screens/verify_flow_screens.dart';
import 'screens/verify_status_screen.dart';
import 'services/verification_service.dart';

/// Opens the right driver-verification screen:
/// never applied → "Become a Driver"; otherwise → status (pending / verified / not approved).
Future<void> openDriverVerification(BuildContext context) async {
  final service = VerificationService();
  Widget screen = const VerifyIntroScreen();
  try {
    final verified = await service.isVerifiedDriver();
    final latest = await service.latest();
    if (verified || latest != null) screen = const VerifyStatusScreen();
  } catch (_) {}
  if (!context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
}

/// Opens the admin app (Dashboard · Drivers · Reports · Account).
Future<void> openAdminDashboard(BuildContext context) async {
  await Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => const AdminShell()));
}
