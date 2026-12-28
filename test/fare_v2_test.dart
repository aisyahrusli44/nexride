import 'package:flutter_test/flutter_test.dart';
import 'package:nexride/core/utils/fare.dart';
import 'package:nexride/core/utils/route_geo.dart';

void main() {
  test('Trip Fare: normal rounding, whole Ringgit', () {
    expect(Fare.of(4.6, 1).tripFare, 5);
    expect(Fare.of(5.4, 1).tripFare, 5);
    expect(Fare.of(5.5, 1).tripFare, 6);
  });

  test('Each Pays: 9 KM, everyone on the whole route (+ RM 1 Shared Ride Fee, rounded up to RM 0.50)', () {
    const each = [9.00, 5.50, 4.00, 3.50, 3.00, 2.50];
    const total = [9.00, 11.00, 12.00, 14.00, 15.00, 15.00];
    for (var n = 1; n <= 6; n++) {
      expect(Fare.of(9, n).eachPays, each[n - 1], reason: '$n Passengers');
      expect(Fare.of(9, n).driverCollects, total[n - 1], reason: '$n Passengers');
    }
    // Commission: 9 KM, 3 Passengers → RM 12.00 total, RM 1.20 commission.
    expect(Fare.of(9, 3).commission, 1.20);
    expect(Fare.share(1, 4), 1.00); // never more than riding alone
  });

  test('Fare by route segment: worked examples', () {
    // 8 KM ride KHAR → PT
    expect(Fare.segmentFares([(0, 8)], 8), [8.00]);
    expect(Fare.segmentFares([(0, 8), (0, 8)], 8), [5.00, 5.00]);
    final f = Fare.segmentFares([(0, 8), (0, 8), (0, 3)], 8);
    expect(f, [4.50, 4.50, 2.00]);
    expect(f.reduce((a, b) => a + b), 11.00);
    // 9 KM KHAR → PT, ZUS at 4 KM (mid-route joiner)
    expect(Fare.segmentFares([(0, 9)], 9), [9.00]);
    expect(Fare.segmentFares([(0, 9), (0, 4)], 9), [8.00, 3.00]);
    expect(Fare.segmentFares([(0, 9), (0, 4), (4, 9)], 9), [5.50, 3.00, 3.50]);
    final g = Fare.segmentFares([(0, 9), (0, 4), (4, 9), (0, 9)], 9);
    expect(g, [4.00, 2.50, 3.00, 4.00]);
    expect(g.reduce((a, b) => a + b), 13.50);
    // 9 KM, 4 Passengers full route
    expect(Fare.segmentFares([(0, 9), (0, 9), (0, 9), (0, 9)], 9), [3.50, 3.50, 3.50, 3.50]);
  });

  test('Formula text', () {
    expect(Fare.of(9, 4).formulaText, 'RM 9.00 ÷ 4 + RM 1.00 Shared Ride Fee, Rounded Up to RM 0.50');
    expect(Fare.of(9, 1).formulaText, 'Trip Fare, 1 Passenger');
  });

  test('Route hit: point near the line, in route order', () {
    final route = [const GeoPoint(3.68, 101.52), const GeoPoint(3.69, 101.52)];
    final near = hitRoute(route, const GeoPoint(3.685, 101.5202));
    expect(near.meters, lessThan(50));
    expect(near.alongMeters, greaterThan(500));
  });
}
