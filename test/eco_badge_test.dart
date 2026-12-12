import 'package:flutter_test/flutter_test.dart';
import 'package:nexride/features/sustainability/services/eco_service.dart';

/// Builds stats the same way EcoService does: each trip adds 1 ÷ people.
EcoStats statsFor(List<int> peoplePerTrip) {
  double sum = 0;
  for (final p in peoplePerTrip) {
    sum += 1 / p;
  }
  return EcoStats(trips: peoplePerTrip.length, scoreSum: sum);
}

void main() {
  group('Eco Driver Badge - level calculation', () {
    test('ED-01 No trips yet: no badge, next is Eco Starter', () {
      final s = statsFor([]);
      expect(s.level, -1);
      expect(s.current, isNull);
      expect(s.next?.name, 'Eco Starter');
      expect(s.avgScore, isNull);
    });

    test('ED-02 3 trips with 2 people each: Eco Starter', () {
      final s = statsFor([2, 2, 2]);
      expect(s.avgScore, closeTo(0.50, 0.001));
      expect(s.current?.name, 'Eco Starter');
    });

    test('ED-03 10 trips with 3 people each: Eco Advocate', () {
      final s = statsFor(List.filled(10, 3));
      expect(s.peopleText, '3');
      expect(s.current?.name, 'Eco Advocate');
    });

    test('ED-04 20 trips with 4 people each: Eco Champion', () {
      final s = statsFor(List.filled(20, 4));
      expect(s.current?.name, 'Eco Champion');
      expect(s.next, isNull);
    });

    test('ED-05 Many trips but always alone: no badge', () {
      final s = statsFor(List.filled(25, 1));
      expect(s.avgScore, closeTo(1.0, 0.001));
      expect(s.level, -1);
    });

    test('ED-06 Mixed trips use the average (1, 3, 2, 4, 3 people)', () {
      final s = statsFor([1, 3, 2, 4, 3]);
      // (1 + 0.33 + 0.5 + 0.25 + 0.33) / 5 = 0.48
      expect(s.avgScore, closeTo(0.483, 0.001));
      expect(s.current?.name, 'Eco Starter');
    });

    test('ED-07 Enough people but not enough trips: stays lower level', () {
      final s = statsFor(List.filled(5, 4)); // full car, only 5 trips
      expect(s.current?.name, 'Eco Starter');
      expect(s.tripsLeft, 5); // 10 trips needed for Eco Advocate
    });
  });

  group('Eco Driver Badge - level can go down', () {
    test('ED-08 Warning shows when one solo trip would drop the badge', () {
      final s = statsFor(List.filled(10, 3)); // exactly at Eco Advocate line
      expect(s.current?.name, 'Eco Advocate');
      expect(s.atRisk, isTrue);
    });

    test('ED-09 No warning when the average is comfortably above the line', () {
      final s = statsFor(List.filled(12, 4)); // Advocate with full cars
      expect(s.current?.name, 'Eco Advocate');
      expect(s.atRisk, isFalse);
    });

    test('ED-10 Solo trips pull the badge down a level', () {
      final before = statsFor(List.filled(10, 3));
      final after = statsFor([...List.filled(10, 3), 1, 1]);
      expect(before.current?.name, 'Eco Advocate');
      expect(after.current?.name, 'Eco Starter');
    });
  });
}
