import 'package:flutter_test/flutter_test.dart';
import 'package:nexride/core/utils/fare.dart';
import 'package:nexride/core/utils/route_geo.dart';

void main() {
  test('Trip Fare: normal rounding, whole Ringgit', () {
    expect(Fare.of(4.6, 1).tripFare, 5);
    expect(Fare.of(5.4, 1).tripFare, 5);
    expect(Fare.of(5.5, 1).tripFare, 6);
  });

  test('Each Pays: everyone on the whole route (to the sen)', () {
    expect(Fare.of(6, 1).eachPays, 6.00);
    expect(Fare.of(6, 2).eachPays, 3.50);
    expect(Fare.of(6, 2).driverCollects, 7.00);
    expect(Fare.of(6, 3).eachPays, 2.67);
    expect(Fare.share(1, 4), 1.00); // never more than riding alone
  });

  test('Fare by route segment: worked example', () {
    // A: KHAR → PT (6 KM), B: KHAR → ZUS (4 KM)
    final f = Fare.segmentFares([(0, 6), (0, 4)], 6);
    expect(f, [4.50, 2.50]);
    expect(f[0] + f[1], 7.00);
    // Solo: 1 Passenger KHAR → PT = RM 6
    expect(Fare.segmentFares([(0, 6)], 6), [6.00]);
    // 2 Passengers both to PT = RM 3.50 each
    expect(Fare.segmentFares([(0, 6), (0, 6)], 6), [3.50, 3.50]);
    // 3 Passengers all to PT = RM 2.67 each
    expect(Fare.segmentFares([(0, 6), (0, 6), (0, 6)], 6), [2.67, 2.67, 2.67]);
    // A Passenger who gets on later only pays the parts they ride.
    expect(Fare.segmentFares([(0, 6), (2, 6)], 6), [4.50, 2.50]);
  });

  test('Formula text', () {
    expect(Fare.of(8, 3).formulaText, '(RM 8.00 + RM 2) ÷ 3');
  });

  test('Route hit: point near the line, in route order', () {
    final route = [const GeoPoint(3.68, 101.52), const GeoPoint(3.69, 101.52)];
    final near = hitRoute(route, const GeoPoint(3.685, 101.5202));
    expect(near.meters, lessThan(50));
    expect(near.alongMeters, greaterThan(500));
  });
}
