import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexride/core/theme/nexride_ui.dart';
import 'package:nexride/core/widgets/women_only_icon.dart';

void main() {
  testWidgets('women-only chip, icon and note render', (tester) async {
    tester.view.physicalSize = const Size(360, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: RepaintBoundary(
          key: ValueKey('shot'),
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  WomenOnlyChip('Women Only'),
                  SizedBox(width: 8),
                  NxPill('UPSI ride', color: Nx.purple, background: Nx.purpleSoft),
                ]),
                SizedBox(height: 12),
                WomenOnlyIcon(size: 48),
                SizedBox(height: 12),
                WomenOnlyNote(title: 'Women-only Ride', text: 'Only female students can see and book this ride.'),
              ],
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // Chip is no taller than the other chips.
    final chip = tester.getSize(find.byType(WomenOnlyChip));
    final pill = tester.getSize(find.byType(NxPill));
    expect(chip.height, lessThanOrEqualTo(pill.height + 1));
  });
}
