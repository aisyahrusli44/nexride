import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:nexride/admin_web/pages/drivers_page.dart';
import 'package:nexride/admin_web/pages/reports_page.dart';
import 'package:nexride/admin_web/pages/users_page.dart';
import 'package:nexride/admin_web/services/admin_session.dart';
import 'package:nexride/admin_web/theme/admin_theme.dart';
import 'package:nexride/admin_web/widgets/admin_layout.dart';
import 'package:nexride/admin_web/widgets/canvas.dart';
import 'package:nexride/admin_web/widgets/common.dart' show WCard, WTableRow;

/// Item 55: Users, Driver Verifications and Reports never stretch past
/// 1240 (lists) / 1120 (details), stay centred, and the right action
/// card sits beside the left column from 1000px and under it below.
void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(url: 'http://127.0.0.1:9', publishableKey: 'test');
    final users = [
      for (var i = 0; i < 3; i++)
        <String, dynamic>{
          'id': 'u$i',
          'full_name': 'Nur Aina Sofea binti Abdullah $i',
          'email': 'd2023107777$i@siswa.upsi.edu.my',
          'phone': '012-345 678$i',
          'rating': 4.8,
          'is_driver': i.isEven,
          'warnings_90d': i,
          'created_at': '2026-12-01T10:00:00Z',
        },
    ];
    AdminSession.instance.cache['users'] = [users, 3, <String, dynamic>{'total': 3}];
    AdminSession.instance.cache['drivers'] = <String, List<Map<String, dynamic>>>{
      'pending': [
        {
          'id': 'v1',
          'full_name': 'Amir Hakim bin Rahman',
          'email': 'd20231011111@siswa.upsi.edu.my',
          'status': 'pending',
          'licence_class': 'D',
          'vehicle_model': 'Perodua Myvi',
          'registration_number': 'PKN 4821',
          'submitted_at': DateTime.now().toIso8601String(),
        },
      ],
      'approved': [],
      'rejected': [],
    };
  });

  Future<void> pump(WidgetTester tester, Widget page, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: W.theme(),
        navigatorKey: adminNavKey,
        builder: (context, child) => AdminFrame(child: child!),
        home: page,
      ),
    );
    await tester.pump();
  }

  final lists = <String, Widget>{
    'users': const UsersPage(),
    'drivers': const DriversPage(),
    'reports': const ReportsPage(),
  };

  final details = <String, (Widget, String)>{
    'user details': (
      const UserDetailsPage(
        id: 'u1',
        initial: {
          'id': 'u1',
          'full_name': 'Nur Aina Sofea binti Abdullah',
          'email': 'd20231077777@siswa.upsi.edu.my',
          'is_driver': true,
          'created_at': '2026-12-01T10:00:00Z',
        },
      ),
      'Take Action',
    ),
    'driver details': (
      const DriverDetailsPage(
        id: 'v1',
        initial: {'id': 'v1', 'full_name': 'Amir Hakim', 'status': 'pending', 'licence_class': 'D'},
      ),
      'Review',
    ),
    'report details': (
      const ReportDetailsPage(
        id: 'r1',
        initial: {
          'id': 'r1',
          'status': 'open',
          'category': 'safety',
          'details': 'Drove too fast',
          'reported_name': 'Amir Hakim',
          'ride_id': 'x1',
          'pickup': 'KSAS',
          'destination': 'KSAJS',
        },
      ),
      'Take Action',
    ),
  };

  const wide = [Size(1366, 768), Size(1920, 1080)];

  for (final e in lists.entries) {
    for (final size in [...wide, const Size(900, 900)]) {
      testWidgets('${e.key} list at ${size.width.toInt()}', (tester) async {
        await pump(tester, e.value, size);
        // Users shows its red error card when the test server can't be
        // reached; then measure that card instead of the table.
        final t = find.byType(CTable);
        final table = tester.getRect(
          t.evaluate().isNotEmpty
              ? t.first
              : find.ancestor(of: find.textContaining("Couldn't load"), matching: find.byType(WCard)).first,
        );
        expect(table.width, lessThanOrEqualTo(1240));
        if (size.width >= 1366) {
          // Centred in the page area.
          final mid = tester.getRect(find.byType(AdminPage)).center.dx;
          expect((table.center.dx - mid).abs(), lessThan(2));
        }
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  for (final e in details.entries) {
    for (final size in [...wide, const Size(900, 1400)]) {
      testWidgets('${e.key} at ${size.width.toInt()}', (tester) async {
        await pump(tester, e.value.$1, size);
        // The details column itself (inside CDetails' centring box).
        final body = tester.getRect(
          find.descendant(of: find.byType(CDetails), matching: find.byType(ConstrainedBox)).first,
        );
        expect(body.width, lessThanOrEqualTo(1120));
        final side = tester.getRect(
          find.ancestor(of: find.text(e.value.$2), matching: find.byType(CCard)).first,
        );
        final header = tester.getRect(find.byType(CHeader));
        expect(header.width, lessThanOrEqualTo(1120));
        // Item 55a: pills are as wide as their text, never the card.
        for (final el in find.byType(CPill).evaluate()) {
          final pill = find.byWidget(el.widget);
          final text = find.descendant(of: pill, matching: find.byType(Text));
          expect(tester.getSize(pill).width - tester.getSize(text).width, closeTo(18, 0.5));
        }
        final pills = find.byType(CPill).evaluate().toList();
        if (pills.length > 1 && size.width >= 1920) {
          // All on one line.
          final tops = {for (final el in pills) tester.getTopLeft(find.byWidget(el.widget)).dy};
          expect(tops.length, 1);
        }
        if (size.width >= 1000) {
          expect(side.width, 340);
          expect(side.right, closeTo(body.right, 1));
          final mid = tester.getRect(find.byType(AdminPage)).center.dx;
          expect((body.center.dx - mid).abs(), lessThan(2));
        } else {
          // Below 1000px the action card goes under the left column.
          expect(side.width, closeTo(body.width, 1));
        }
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  // The Users table itself (with rows), at full and narrow widths.
  for (final w in const [1180.0, 700.0]) {
    testWidgets('users table at $w', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: w,
                child: CTable(
                  columns: const [
                    CCol('User', flex: 1.8, minWidth: 200),
                    CCol('Role', flex: 1.1, minWidth: 120),
                    CCol('Phone', width: 120),
                    CCol('Rating', width: 70),
                    CCol('Status', width: 100),
                    CCol('', width: 116, alignEnd: true),
                  ],
                  rows: [
                    for (var i = 0; i < 3; i++)
                      WTableRow(
                        cells: [
                          CPerson('Nur Aina Sofea binti Abdullah', 'D20231077777 · Joined Dec 2026', onTap: () {}),
                          const CText('Verified Driver'),
                          const CText('012-345 6789'),
                          const CText('★ 4.8'),
                          const CChip('Warned ×2', CTone.amber),
                          CViewDetails(onPressed: () {}),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final user = tester.getRect(find.text('User'));
      final view = tester.getRect(find.text('View Details').first);
      if (w >= 1180) {
        // Fixed columns keep their width; flexible ones share the rest.
        expect(view.right, lessThanOrEqualTo((1400 + w) / 2 - 18 + 0.5));
        expect(user.left, closeTo((1400 - w) / 2 + 18, 0.5));
      }
    });
  }
}
