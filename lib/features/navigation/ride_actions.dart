import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/nexride_ui.dart';
import '../../core/widgets/nx_icons.dart';
import '../rides/screens/offer_ride_screen.dart';
import '../rides/screens/post_ride_request_screen.dart';
import '../verification/screens/verify_flow_screens.dart';
import '../verification/screens/verify_status_screen.dart';
import '../verification/services/verification_service.dart';
import '../verification/widgets/verification_widgets.dart';
import '../../core/widgets/nx_snackbar.dart';

/// Opens "Offer a ride" only for verified drivers.
/// Others see a popup asking them to complete (or fix) their driver details first.
/// [pickupId] / [hour] pre-fill the form (used by Smart Demand Alert).
Future<void> openOfferRide(
  BuildContext context, {
  String? pickupId,
  int? hour,
  String? destinationId,
}) async {
  if (Supabase.instance.client.auth.currentUser == null) return;

  final service = VerificationService();
  var verified = false;
  Map<String, dynamic>? latest;
  await _withLoading(context, () async {
    try {
      verified = await service.isVerifiedDriver();
      if (!verified) latest = await service.latest();
    } catch (_) {
      verified = false;
    }
  });
  if (!context.mounted) return;

  // Verified drivers need a face photo before offering rides.
  if (verified) {
    var needsFace = false;
    try {
      needsFace = await service.needsFacePhoto();
    } catch (_) {}
    if (!context.mounted) return;
    if (needsFace) {
      final added = await showFacePhotoRequiredSheet(context);
      if (!added || !context.mounted) return;
      nxSuccess(context, 'Face photo added. You can offer rides again.');
    }
  }
  if (!context.mounted) return;

  if (verified) {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            OfferRideScreen(
              initialPickupId: pickupId,
              initialHour: hour,
              initialDestinationId: destinationId,
            ),
      ),
    );
    return;
  }

  final status = latest?['status']?.toString();
  final _GateAction? action = await showModalBottomSheet<_GateAction>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => _DriverGateSheet(
      status: status == 'pending' || status == 'rejected' ? status! : 'none',
      sentAt: DateTime.tryParse(
        latest?['created_at']?.toString() ?? '',
      )?.toLocal(),
      reason: latest?['reject_reason']?.toString().trim(),
    ),
  );
  if (!context.mounted || action == null) return;

  await Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => action == _GateAction.status
          ? const VerifyStatusScreen()
          : const VerifyIntroScreen(),
    ),
  );
}

/// Shows a small "please wait" spinner while [task] runs.
/// Keeps a handle on the spinner so exactly that popup is removed afterwards.
Future<void> _withLoading(
  BuildContext context,
  Future<void> Function() task,
) async {
  final nav = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.black26,
    builder: (_) => const PopScope(
      canPop: false,
      child: Center(
        child: SizedBox(
          width: 72,
          height: 72,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.all(Radius.circular(18)),
            ),
            child: Padding(
              padding: EdgeInsets.all(22),
              child: CircularProgressIndicator(
                strokeWidth: 3,
                color: Nx.purple,
                semanticsLabel: 'Checking your driver status',
              ),
            ),
          ),
        ),
      ),
    ),
  );
  nav.push(route);
  try {
    await task();
  } finally {
    if (route.isActive) nav.removeRoute(route);
  }
}

enum _GateAction { intro, status }

/// Popup for students who are not verified drivers yet.
/// [status]: 'none' (never applied), 'pending' or 'rejected'.
class _DriverGateSheet extends StatelessWidget {
  const _DriverGateSheet({required this.status, this.sentAt, this.reason});

  final String status;
  final DateTime? sentAt;
  final String? reason;

  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  @override
  Widget build(BuildContext context) {
    final (
      String icon,
      Color bg,
      String title,
      String body,
      String primary,
      String secondary,
      _GateAction go,
    ) = switch (status) {
      'pending' => (
        NxIcons.clockAmber,
        Nx.amberSoft,
        'Your details are being reviewed',
        'You can offer rides once admin approves your licence and vehicle. We will send you a notification.',
        'View status',
        'Okay',
        _GateAction.status,
      ),
      'rejected' => (
        NxIcons.shieldX,
        Nx.redSoft,
        'Your verification was not approved',
        'Please check the reason, fix your details and send them again.',
        'Fix and resend',
        'Not now',
        _GateAction.intro,
      ),
      _ => (
        NxIcons.shield,
        Nx.purpleSoft,
        'Complete your driver details first',
        'To keep passengers safe, we check every driver before they can offer rides.',
        'Start verification',
        'Not now',
        _GateAction.intro,
      ),
    };

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Nx.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Center(
              child: NxIconTile(
                icon,
                background: bg,
                size: 72,
                iconSize: 48,
                radius: 22,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: Nx.ink,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              body,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 14,
                color: Nx.subtle,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 16),
            if (status == 'none') ...[
              Container(
                decoration: BoxDecoration(
                  border: Border.all(color: Nx.line),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Column(
                  children: [
                    _Need(
                      NxIcons.doc,
                      Nx.blueSoft,
                      'Driving licence',
                      'Photo of the front side',
                    ),
                    Divider(height: 1, color: Nx.line),
                    _Need(
                      NxIcons.car,
                      Nx.tealSoft,
                      'Vehicle details',
                      'Plate number, model and colour',
                    ),
                    Divider(height: 1, color: Nx.line),
                    _Need(
                      NxIcons.person,
                      Nx.purpleSoft,
                      'Your photo',
                      'So passengers know who to look for',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Takes about 3 minutes · Admin usually reviews within 1–2 days',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: Nx.muted),
              ),
            ],
            if (status == 'pending')
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: Nx.amberSoft,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(
                        text: 'Sent on ',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      TextSpan(
                        text: sentAt == null
                            ? '-'
                            : '${sentAt!.day} ${_months[sentAt!.month - 1]} · usually 1–2 days',
                      ),
                    ],
                  ),
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xFF713F12),
                  ),
                ),
              ),
            if (status == 'rejected' && reason != null && reason!.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: Nx.redSoft,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(
                        text: 'Reason from admin: ',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      TextSpan(text: reason),
                    ],
                  ),
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xFF7F1D1D),
                    height: 1.45,
                  ),
                ),
              ),
            const SizedBox(height: 18),
            SizedBox(
              height: 52,
              child: FilledButton(
                onPressed: () => Navigator.of(context).pop(go),
                style: FilledButton.styleFrom(
                  backgroundColor: Nx.purple,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: Text(
                  primary,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 48,
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                style: TextButton.styleFrom(foregroundColor: Nx.subtle),
                child: Text(
                  secondary,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Need extends StatelessWidget {
  const _Need(this.icon, this.background, this.title, this.sub);

  final String icon;
  final Color background;
  final String title;
  final String sub;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          NxIconTile(icon, background: background),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: Nx.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  sub,
                  style: const TextStyle(fontSize: 12.5, color: Nx.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

void openRequestRide(BuildContext context) {
  Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => const PostRideRequestScreen()));
}

/// Bottom sheet opened by the centre "+" button.
Future<void> showPlusSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetContext) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Nx.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'What would you like to do?',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: Nx.ink,
              ),
            ),
            const SizedBox(height: 14),
            _PlusOption(
              icon: NxIcons.request,
              color: Nx.purple,
              background: Nx.purpleSoft,
              title: 'Request a ride',
              subtitle: 'No ride at your time? Tell drivers you need one',
              onTap: () {
                Navigator.of(sheetContext).pop();
                openRequestRide(context);
              },
            ),
            const SizedBox(height: 10),
            _PlusOption(
              icon: NxIcons.steering,
              color: Nx.teal,
              background: Nx.tealSoft,
              title: 'Offer a ride',
              subtitle: 'For Drivers · Share Your Empty Seats',
              onTap: () {
                Navigator.of(sheetContext).pop();
                openOfferRide(context);
              },
            ),
          ],
        ),
      ),
    ),
  );
}

class _PlusOption extends StatelessWidget {
  const _PlusOption({
    required this.icon,
    required this.color,
    required this.background,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final String icon;
  final Color color;
  final Color background;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFECECEE), width: 1.5),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: background,
                  borderRadius: BorderRadius.circular(14),
                ),
                alignment: Alignment.center,
                child: Nx3d(icon, size: 38),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: Nx.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(fontSize: 12.5, color: Nx.muted),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: Nx.faint),
            ],
          ),
        ),
      ),
    );
  }
}
