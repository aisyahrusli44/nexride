import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexride/core/utils/text_format.dart';
import 'package:nexride/features/authentication/terms.dart';

void main() {
  test('7 Terms (v1.1) in the right order', () {
    expect(kTerms.map((t) => t.$1), [
      'Fixed Fare by NexRide',
      'Shared Fare (Win-Win)',
      'Along the Route',
      'Payment & Commission',
      'Cancel & No-show',
      'Gender Safety Rules',
      'Safety & Privacy',
    ]);
  });

  test('Terms version compare', () {
    expect(termsVersionIsNewer('1.0', null), isTrue);
    expect(termsVersionIsNewer('1.0', ''), isTrue);
    expect(termsVersionIsNewer('1.0', '1.0'), isFalse);
    expect(termsVersionIsNewer('1.1', '1.0'), isTrue);
    expect(termsVersionIsNewer('1.0', '1.1'), isFalse);
    expect(termsVersionIsNewer('2.0', '1.10'), isTrue);
    expect(termsVersionIsNewer('1.10', '1.9'), isTrue);
  });

  test('Malaysian phone display', () {
    expect(nxPhone('0198765432'), '019-876 5432');
    expect(nxPhone('019-876 5432'), '019-876 5432');
    expect(nxPhone('01123456789'), '011-2345 6789');
    expect(nxPhone('+60198765432'), '+60 19-876 5432');
    expect(nxPhone('0355443322'), '03-5544 3322');
  });

  testWidgets('Checklist counter and error', (tester) async {
    var ticked = <int>{0, 1};
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, set) => SingleChildScrollView(
              child: TermsChecklist(
                ticked: ticked,
                error: true,
                onChanged: (t) => set(() => ticked = t),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('2 of 7 Ticked'), findsOneWidget);
    expect(
      find.text('Please tick all 7 Rules to create your account.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Along the Route'));
    await tester.pump();
    expect(find.text('3 of 7 Ticked'), findsOneWidget);
    await tester.tap(find.text('Shared Fare (Win-Win)'));
    await tester.pump();
    expect(find.text('2 of 7 Ticked'), findsOneWidget);
    // Read shows the full rule, Hide closes it.
    expect(find.textContaining('No Surge Pricing: the fare'), findsNothing);
    await tester.tap(find.text('Read').first);
    await tester.pump();
    expect(find.textContaining('No Surge Pricing: the fare'), findsOneWidget);
    expect(find.text('Hide'), findsOneWidget);
  });
}
