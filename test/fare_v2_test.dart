import 'package:flutter_test/flutter_test.dart';
import 'package:nexride/core/utils/fare.dart';
import 'package:nexride/core/utils/route_geo.dart';

void main() {
  test('Trip Fare: normal rounding, whole Ringgit', () {
    expect(Fare.of(4.6, 1).tripFare, 5);
    expect(Fare.of(5.4, 1).tripFare, 5);
    expect(Fare.of(5.5, 1).tripFare, 6);
  });

  test('Each Pays: 9 KM, everyone on the whole route (rounded up to RM 0.50)', () {
    const each = [9.00, 4.50, 3.00, 2.50, 2.00, 1.50];
    const total = [9.00, 9.00, 9.00, 10.00, 10.00, 9.00];
    for (var n = 1; n <= 6; n++) {
      expect(Fare.of(9, n).eachPays, each[n - 1], reason: '$n Passengers');
      expect(Fare.of(9, n).driverCollects, total[n - 1], reason: '$n Passengers');
    }
    expect(Fare.share(1, 4), 0.50); // at least RM 0.50
  });

  test('Fare by route segment: worked examples', () {
    // 8 KM ride KHAR → PT
    expect(Fare.segmentFares([(0, 8)], 8), [8.00]);
    expect(Fare.segmentFares([(0, 8), (0, 8)], 8), [4.00, 4.00]);
    final f = Fare.segmentFares([(0, 8), (0, 8), (0, 3)], 8);
    expect(f, [3.50, 3.50, 1.00]);
    final total = f.reduce((a, b) => a + b);
    expect(total, 8.00);
    expect((total * 10).round() / 100, 0.80); // 10% commission
    // 6 KM ride: A to the end, B gets off at 4 KM
    expect(Fare.segmentFares([(0, 6), (0, 4)], 6), [4.00, 2.00]);
    // 9 KM, 4 Passengers full route
    expect(Fare.segmentFares([(0, 9), (0, 9), (0, 9), (0, 9)], 9), [2.50, 2.50, 2.50, 2.50]);
    // Gets on later: only pays the parts ridden
    expect(Fare.segmentFares([(0, 6), (2, 6)], 6), [4.00, 2.00]);
  });

  test('Formula text', () {
    expect(Fare.of(9, 4).formulaText, 'RM 9.00 ÷ 4, Rounded Up to RM 0.50');
  });

  test('Route hit: point near the line, in route order', () {
    final route = [const GeoPoint(3.68, 101.52), const GeoPoint(3.69, 101.52)];
    final near = hitRoute(route, const GeoPoint(3.685, 101.5202));
    expect(near.meters, lessThan(50));
    expect(near.alongMeters, greaterThan(500));
  });
}
