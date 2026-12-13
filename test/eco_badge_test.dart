import 'package:flutter_test/flutter_test.dart';
import 'package:nexride/features/sustainability/services/eco_service.dart';

// Eco Points (item 39): the database works out the numbers; the app only
// reads them. These check the app reads them and words them right.
void main() {
  EcoStats row(Map<String, dynamic> m) => EcoStats.fromRow(m);

  test('levels are 25 / 100 / 250 points', () {
    expect(kEcoLevels.map((l) => l.points), [25, 100, 250]);
    expect(kEcoLevels.map((l) => l.name),
        ['Eco Starter', 'Eco Advocate', 'Eco Champion']);
  });

  test('no badge yet', () {
    final s = row({'points_30d': 10, 'level': 'none', 'next_level': 'starter', 'points_to_next': 15});
    expect(s.current, isNull);
    expect(s.next!.name, 'Eco Starter');
    expect(s.nextHint, '15 More Points to Eco Starter.');
    expect(s.progress, closeTo(0.4, 1e-9));
  });

  test('advocate on the way to champion', () {
    final s = row({'points_30d': 168, 'level': 'advocate', 'next_level': 'champion', 'points_to_next': 82});
    expect(s.current!.name, 'Eco Advocate');
    expect(s.nextHint, '82 More Points to Eco Champion.');
    expect(ecoPointsText(s.points30d), '168');
  });

  test('champion has no next level', () {
    final s = row({'points_30d': 300, 'level': 'champion', 'next_level': null});
    expect(s.next, isNull);
    expect(s.progress, 1);
    expect(s.nextHint, "You've reached the Highest Level! Keep Sharing to stay here.");
  });

  test('expiring points: drop or keep', () {
    final drop = row({'points_30d': 110, 'level': 'advocate', 'expiring_points': 20,
        'expiring_in_days': 3, 'level_after_expiry': 'starter'});
    expect(drop.willDrop, isTrue);
    final keep = row({'points_30d': 140, 'level': 'advocate', 'expiring_points': 20,
        'expiring_in_days': 3, 'level_after_expiry': 'advocate'});
    expect(keep.willDrop, isFalse);
  });

  test('points text keeps one decimal only when needed', () {
    expect(ecoPointsText(24.6), '24.6');
    expect(ecoPointsText(15.0), '15');
  });
}
