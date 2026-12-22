import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexride/features/authentication/screens/gender_required_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', publishableKey: 'test');
  });

  testWidgets('Complete Your Profile: texts, required error, back blocked', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1000));
    await tester.pumpWidget(const MaterialApp(home: GenderRequiredScreen()));
    await tester.pump();

    expect(find.text('Complete Your Profile'), findsOneWidget);
    expect(find.text('One Last Step before you start using NexRide.'), findsOneWidget);
    expect(find.text('Female'), findsOneWidget);
    expect(find.text('Male'), findsOneWidget);
    expect(find.text('Continue'), findsOneWidget);

    // Continue with nothing chosen → red message.
    await tester.tap(find.text('Continue'));
    await tester.pump();
    expect(find.text('Please choose your Gender to continue.'), findsWidgets);

    // Picking one clears the inline error.
    await tester.tap(find.text('Female'));
    await tester.pump(const Duration(seconds: 4));
    expect(
      find.descendant(of: find.byType(ListView), matching: find.text('Please choose your Gender to continue.')),
      findsNothing,
    );

    // Back does nothing: the screen stays.
    final popped = await tester.binding.handlePopRoute();
    await tester.pump();
    expect(popped, isTrue);
    expect(find.byType(GenderRequiredScreen), findsOneWidget);
  });
}
