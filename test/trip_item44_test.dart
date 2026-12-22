import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexride/features/navigation/widgets/activity_widgets.dart';
import 'package:nexride/features/tracking/trip_trail.dart';
import 'package:nexride/features/trip/trip_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('TripTrail', () {
    test('adds points, skips tiny steps, counts KM', () {
      final t = TripTrail();
      expect(t.add(const TrailPoint(3.6800, 101.5200)), isTrue);
      expect(t.add(const TrailPoint(3.68001, 101.52001)), isFalse); // ~1.5 m
      expect(t.add(const TrailPoint(3.6890, 101.5200)), isTrue); // ~1 KM
      expect(t.points.length, 2);
      expect(t.km, closeTo(1.0, 0.02));
    });

    test('never keeps more than 300 points, distance unchanged', () {
      final t = TripTrail();
      for (var i = 0; i < 1000; i++) {
        t.add(TrailPoint(3.68 + i * 0.0002, 101.52)); // ~22 m steps
      }
      expect(t.points.length, lessThanOrEqualTo(300));
      expect(t.points.first.lat, 3.68); // start point kept
      expect(t.km, closeTo(999 * 0.0222, 0.3));
    });

    test('restart from the pickup when the trip starts', () {
      final t = TripTrail()..add(const TrailPoint(3.6, 101.5));
      t.restart('trip', from: const TrailPoint(3.7, 101.6), place: 'Main Gate');
      expect(t.phase, 'trip');
      expect(t.points.single.lat, 3.7);
      expect(t.startPlace, 'Main Gate');
      expect(t.metres, 0);
    });

    test('saved and read back on this phone', () async {
      SharedPreferences.setMockInitialValues({});
      final t = TripTrail()
        ..restart('trip', from: const TrailPoint(3.7, 101.6), place: 'KSAS')
        ..add(const TrailPoint(3.71, 101.6));
      await t.save('ride1');
      final back = TripTrail();
      await back.load('ride1');
      expect(back.phase, 'trip');
      expect(back.points.length, 2);
      expect(back.startPlace, 'KSAS');
      await TripTrail.clear('ride1');
      final gone = TripTrail();
      await gone.load('ride1');
      expect(gone.points, isEmpty);
    });
  });

  group('tripErrorText', () {
    test('shows messages meant for users', () {
      const e = PostgrestException(
        message: 'You can start this trip from 7:00 AM (30 min before departure).',
        hint: 'nexride_user',
      );
      expect(tripErrorText(e), e.message);
    });
    test('hides raw database errors', () {
      const e = PostgrestException(
        message: 'function public.start_ride(p_ride_id => uuid) does not exist',
        code: '42883',
      );
      expect(tripErrorText(e), 'Could not update the trip. Please try again.');
      expect(tripErrorText(Exception('x'), fallback: 'Short'), 'Short');
    });
  });

  testWidgets('Rated line shows the stars', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: RatedLine(stars: 5))));
    expect(find.text('Rated '), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: RatedLine(stars: 4.5))));
    expect(find.text('4.5'), findsOneWidget);
  });
}
