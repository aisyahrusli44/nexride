import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexride/features/home/widgets/home_info_card.dart';
import 'package:nexride/features/intelligent_features/weather/weather_look.dart';

/// Home row: every card is exactly 300 × 128 on a phone and a tablet,
/// whatever the text, and nothing overflows (long text ends with "…").
void main() {
  final texts = <(String, String)>[
    for (final w in Wx.values)
      ('30° · ${w.homeText('KSAJS').$1}', w.homeText('KSAJS').$2),
    // Eco driver / demand style texts, including a very long one.
    ('Eco Champion · 4.1 people per trip', 'You keep 3 cars off campus roads.'),
    ('High demand 5–7 PM', '7 ride requests: KSAS Library → KSAJS Main Gate.'),
    ('A very very long title that cannot possibly fit in two lines on the card',
        'And a subtitle that is much too long for one line on this card'),
  ];

  for (final screen in const [Size(360, 780), Size(820, 1180)]) {
    testWidgets('all cards same size on ${screen.width}', (tester) async {
      tester.view.physicalSize = screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                for (final (t, s) in texts)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: HomeInfoCard(
                      background: const Color(0xFF1F2937),
                      label: 'WEATHER',
                      labelColor: const Color(0xFF93C5FD),
                      title: t,
                      sub: s,
                      subColor: const Color(0xFFD1D5DB),
                      icon: SvgPicture.string(kWxIconRain),
                      onTap: () {},
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      for (final e in find.byType(HomeInfoCard).evaluate()) {
        final size = tester.getSize(find.byWidget(e.widget));
        expect(size, const Size(300, 128));
      }
    });
  }
}
