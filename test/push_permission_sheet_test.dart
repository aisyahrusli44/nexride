import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nexride/features/notifications/widgets/push_permission_sheet.dart';

/// "Turn on notifications" must fit a small phone and a tablet without
/// overflow, with every text from the canvas.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final size in const [Size(360, 640), Size(412, 915), Size(820, 1180)]) {
    testWidgets('permission sheet fits ${size.width}x${size.height}', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showPushPermissionSheet(context),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      for (final t in [
        'NexRide',
        'now',
        'Amir accepted your booking',
        'KSAS → KSAJS · Today 5:00 PM. Tap to view.',
        'Turn on notifications',
        'Booking updates',
        'New messages',
        'Ride reminders',
        'Safety alerts',
        'Allow notifications',
        'Not now',
        'You can change this anytime in Profile → Notifications.',
      ]) {
        expect(find.text(t), findsOneWidget, reason: t);
      }
      await tester.ensureVisible(find.text('Not now'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(find.text('Turn on notifications'), findsNothing);
    });
  }
}
