import 'package:flutter_test/flutter_test.dart';
import 'package:nexride/core/utils/fare.dart';
import 'package:nexride/core/utils/route_geo.dart';

void main() {
  test('Trip Fare: normal rounding, whole Ringgit', () {
    expect(Fare.of(4.6, 1).tripFare, 5);
    expect(Fare.of(5.4, 1).tripFare, 5);
    expect(Fare.of(5.5, 1).tripFare, 6);
  });

  test('Each Pays: win-win examples from Item 54', () {
    // RM 6 trip
    expect(Fare.of(6, 1).eachPays, 6.00);
    expect(Fare.of(6, 2).eachPays, 3.50);
    expect(Fare.of(6, 2).driverCollects, 7.00);
    expect(Fare.of(6, 3).eachPays, 3.00);
    expect(Fare.of(6, 3).driverCollects, 9.00);
    // RM 8 trip, 3 Passengers
    expect(Fare.of(8, 3).eachPays, 3.50);
    expect(Fare.of(8, 3).driverCollects, 10.50);
    // Mixed: 2 full at 6 KM + 1 at 3 KM → 3.00, 3.00, 2.00 (Driver 8.00)
    expect(Fare.share(6, 3), 3.00);
    expect(Fare.share(3, 3), 2.00);
    // Never more than riding alone.
    expect(Fare.share(1, 4), 1.00);
  });

  test('Formula text', () {
    expect(Fare.of(8, 3).formulaText, '(RM 8.00 + RM 2) ÷ 3, Rounded Up to RM 0.50');
  });

  test('Route hit: point near the line, in route order', () {
    final route = [const GeoPoint(3.68, 101.52), const GeoPoint(3.69, 101.52)];
    final near = hitRoute(route, const GeoPoint(3.685, 101.5202));
    expect(near.meters, lessThan(50));
    expect(near.alongMeters, greaterThan(500));
  });
}
