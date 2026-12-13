import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:nexride/admin_web/services/admin_notifications.dart';
import 'package:nexride/admin_web/widgets/notification_widgets.dart';

// Bell badge must sit fully inside the 56px top bar, at the bell's
// top-right corner, and never be clipped.
void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', publishableKey: 'test');
  });

  for (final n in [3, 12]) {
    testWidgets('bell badge fully visible ($n)', (tester) async {
      tester.view.physicalSize = const Size(400, 200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      AdminNotifications.instance.unread = n;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: RepaintBoundary(
            key: const ValueKey('bar'),
            child: Container(
              height: 56,
              color: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: const Row(children: [Spacer(), NotifBell()]),
            ),
          ),
        ),
      ));
      final bar = tester.getRect(find.byKey(const ValueKey('bar')));
      final badge = tester.getRect(find.byType(NotifCountBadge));
      final bell = tester.getRect(find.byType(InkWell));
      expect(bell.size, const Size(34, 34));
      expect(badge.height, 18);
      expect(badge.top, bell.top - 6);
      expect(badge.right, bell.right + 6);
      expect(bar.contains(badge.topLeft) && bar.contains(badge.bottomRight - const Offset(1, 1)), isTrue);
      expect(find.text(n > 9 ? '9+' : '$n'), findsOneWidget);
      // No clipping widget between the badge and the bar.
      final clips = find.ancestor(
        of: find.byType(NotifCountBadge),
        matching: find.byWidgetPredicate((w) =>
            w is ClipRect || w is ClipRRect || w is ClipPath ||
            (w is Stack && w.clipBehavior != Clip.none)),
      );
      expect(clips, findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

}
