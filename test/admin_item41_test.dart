import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexride/admin_web/widgets/busy_places_card.dart';
import 'package:nexride/admin_web/widgets/common.dart';

void main() {
  // 13 Dec 2026, 10:00 Malaysia time = 02:00 UTC.
  final now = DateTime.utc(2026, 12, 13, 2);
  String f(Duration ago) => formatSubmitted(now.subtract(ago).toIso8601String(), now: now);

  test('Submitted time formats', () {
    expect(f(const Duration(seconds: 20)), 'Just now');
    expect(f(const Duration(minutes: 5)), '5 min ago');
    expect(f(const Duration(minutes: 70)), '1 hour ago');
    expect(f(const Duration(hours: 3)), '3 hours ago');
    expect(f(const Duration(hours: 30)), 'Yesterday');
    expect(formatSubmitted('2026-12-06T04:00:00Z', now: now), '6 Dec');
    expect(formatSubmitted('2025-12-06T04:00:00Z', now: now), '6 Dec 2025');
    expect(formatSubmitted(null, now: now), '-');
  });

  test('Busy Places range text and helpers', () {
    expect(busyRangeText(BusyPeriod.today, now: now), 'Today');
    expect(busyRangeText(BusyPeriod.week, now: now), '7–13 Dec');
    expect(busyRangeText(BusyPeriod.month, now: now), '1–31 Dec');
    expect(thousands(2486), '2,486');
    expect(thousands(104), '104');
    expect(busyBarColor(1), const Color(0xFFEF4444));
    expect(busyBarColor(0.65), const Color(0xFFF97316));
    expect(busyBarColor(0.45), const Color(0xFFF59E0B));
    expect(busyBarColor(0.2), const Color(0xFF22C55E));
  });
}
