import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:nexride/admin_web/pages/account_page.dart';
import 'package:nexride/admin_web/pages/activity_log_page.dart';
import 'package:nexride/admin_web/pages/fare_settings_page.dart';
import 'package:nexride/admin_web/pages/sos_live_page.dart';
import 'package:nexride/admin_web/pages/users_page.dart';
import 'package:nexride/admin_web/pages/wallet_topups_page.dart';
import 'package:nexride/admin_web/pages/announcement_page.dart';
import 'package:nexride/admin_web/pages/dashboard_page.dart';
import 'package:nexride/admin_web/pages/drivers_page.dart';
import 'package:nexride/admin_web/pages/places_page.dart';
import 'package:nexride/admin_web/pages/reports_page.dart';
import 'package:nexride/admin_web/pages/sos_list_page.dart';
import 'package:nexride/admin_web/pages/notifications_page.dart';
import 'package:nexride/admin_web/pages/sos_page.dart';
import 'package:nexride/admin_web/theme/admin_theme.dart';
import 'package:nexride/admin_web/widgets/admin_layout.dart';

/// Every admin page must build inside the persistent frame without a crash,
/// even when the server cannot be reached (dummy Supabase).
void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://127.0.0.1:9',
      publishableKey: 'test',
    );
  });

  final pages = <String, Widget>{
    'dashboard': const DashboardPage(),
    'drivers': const DriversPage(),
    'reports': const ReportsPage(),
    'sos list': const SosListPage(),
    'notifications': const NotificationsPage(),
    'sos detail': const SosPage(id: '00000000-0000-0000-0000-000000000000'),
    'places': const PlacesPage(),
    'announcement': const AnnouncementPage(),
    'account': const AccountPage(),
    'activity log': const ActivityLogPage(),
    'users': const UsersPage(),
    'user details': const UserDetailsPage(
      id: 'u1',
      initial: {'id': 'u1', 'full_name': 'Aina Sofea', 'email': 'd012345@siswa.upsi.edu.my', 'is_driver': true},
    ),
    'driver details': const DriverDetailsPage(
      id: 'v1',
      initial: {'id': 'v1', 'full_name': 'Amir Hakim', 'status': 'pending', 'licence_class': 'D'},
    ),
    'report details': const ReportDetailsPage(
      id: 'r1',
      initial: {'id': 'r1', 'status': 'open', 'category': 'safety', 'details': 'Drove too fast', 'reported_name': 'Amir Hakim'},
    ),
    'wallet top-ups': const WalletTopupsPage(),
    'fare & commission': const FareSettingsPage(),
    'sos live (public)': const SosLivePage(token: '0123456789abcdef0123456789abcdef'),
  };

  for (final e in pages.entries) {
    for (final size in const [Size(1366, 768)]) {
      testWidgets('${e.key} builds at ${size.width}', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: W.theme(),
            navigatorKey: adminNavKey,
            builder: (context, child) => AdminFrame(child: child!),
            home: e.value,
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        // Any layout/build error fails the test with full details.
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  testWidgets('bell opens the notifications panel, Esc closes it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: W.theme(),
        navigatorKey: adminNavKey,
        builder: (context, child) => AdminFrame(child: child!),
        home: const AccountPage(),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byTooltip('Notifications'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('View all notifications'), findsOneWidget);
    expect(find.text('Unread'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('View all notifications'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
