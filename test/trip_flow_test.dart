import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexride/features/trip/trip_service.dart';
import 'package:nexride/features/trip/trip_widgets.dart';

void main() {
  test('trip stage from trip_status, and from old columns', () {
    expect(tripStageOf({'trip_status': 'arrived'}), TripStage.arrived);
    expect(tripStageOf({'status': 'completed'}), TripStage.completed);
    expect(tripStageOf({'started_at': '2026-12-14T08:00:00Z'}), TripStage.onTheWay);
    expect(tripStageOf({'status': 'available'}), TripStage.scheduled);
    expect(TripStage.started.step, 3);
    expect(TripStage.arrived.isLive, isTrue);
  });

  test('map smoothing drops inaccurate points and impossible jumps', () {
    final f = LocationFilter();
    final t0 = DateTime.utc(2026, 12, 14, 8);
    Map<String, dynamic> row(double lat, int s, {double acc = 10}) => {
      'lat': lat,
      'lng': 101.5,
      'accuracy_m': acc,
      'updated_at': t0.add(Duration(seconds: s)).toIso8601String(),
    };
    expect(f.accept(row(3.7000, 0)), isTrue);
    expect(f.accept(row(3.7001, 5, acc: 80)), isFalse); // accuracy > 50 m
    expect(f.accept(row(3.7100, 10)), isFalse); // 1.1 km in 10 s > 150 km/h
    expect(f.accept(row(3.7005, 10)), isTrue); // ~55 m in 10 s
  });

  test('ETA only every 90 s or after 300 m', () {
    final t = EtaThrottle();
    expect(t.due(3.7, 101.5, 'pickup'), isTrue);
    t.mark(3.7, 101.5, 'pickup');
    expect(t.due(3.7010, 101.5, 'pickup'), isFalse); // ~110 m
    expect(t.due(3.7030, 101.5, 'pickup'), isTrue); // ~330 m
    expect(t.due(3.7, 101.5, 'dest'), isTrue); // new target
  });

  test('payment chip text and booking code', () {
    expect(paymentState('confirmed').$1, 'Paid');
    expect(paymentState('rider_marked_paid').$1, 'Waiting');
    expect(paymentState('unpaid').$1, 'Not Paid');
    expect(bookingCode('1a2b3c4d-0000-0000-0000-000000000000'), 'NX-1A2B3C4D');
  });

  testWidgets('timeline fits a 320 px phone', (tester) async {
    tester.view.physicalSize = const Size(320, 200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final s in TripStage.values) {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: Padding(
          padding: const EdgeInsets.all(16),
          child: TripTimeline(stage: s),
        )),
      ));
      expect(tester.takeException(), isNull);
    }
    expect(find.text('At Destination'), findsOneWidget);
  });
}
