import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'pages/account_page.dart';
import 'pages/activity_log_page.dart';
import 'pages/fare_settings_page.dart';
import 'pages/users_page.dart';
import 'pages/wallet_topups_page.dart';
import 'pages/announcement_page.dart';
import 'pages/notifications_page.dart';
import 'pages/dashboard_page.dart';
import 'pages/drivers_page.dart';
import 'pages/login_page.dart';
import 'pages/places_page.dart';
import 'pages/reports_page.dart';
import 'pages/reset_password_page.dart';
import 'pages/safety_alerts_page.dart';
import 'pages/sos_list_page.dart';
import 'pages/sos_live_page.dart';
import 'pages/sos_page.dart';
import 'services/admin_session.dart';
import 'theme/admin_theme.dart';
import 'widgets/admin_layout.dart';

/// NexRide admin console for the browser (Flutter Web).
/// Only accounts with role = admin in profiles can get past Sign in.
class AdminWebApp extends StatefulWidget {
  const AdminWebApp({super.key});

  @override
  State<AdminWebApp> createState() => _AdminWebAppState();
}

class _AdminWebAppState extends State<AdminWebApp> {
  StreamSubscription<AuthState>? _auth;

  @override
  void initState() {
    super.initState();
    // Signed out anywhere (another tab, expired session) -> back to Sign in.
    _auth = Supabase.instance.client.auth.onAuthStateChange.listen((s) {
      // Link from a "Forgot password?" email -> set a new password.
      if (s.event == AuthChangeEvent.passwordRecovery) {
        adminNavKey.currentState?.pushNamedAndRemoveUntil(
          AdminRoutes.reset,
          (_) => false,
        );
        return;
      }
      if (s.event == AuthChangeEvent.signedOut) {
        adminNavKey.currentState?.pushNamedAndRemoveUntil(
          AdminRoutes.login,
          (_) => false,
        );
      }
    });
  }

  @override
  void dispose() {
    _auth?.cancel();
    super.dispose();
  }

  /// The list row handed to a details page (null when opened from a link).
  static Map<String, dynamic>? _row(RouteSettings s) =>
      s.arguments is Map ? Map<String, dynamic>.from(s.arguments as Map) : null;

  Route<dynamic> _route(RouteSettings settings) {
    final uri = Uri.parse(settings.name ?? AdminRoutes.dashboard);
    final path = uri.path;
    Widget page;
    var guarded = true;
    if (path == AdminRoutes.login) {
      page = const LoginPage();
      guarded = false;
    } else if (path == AdminRoutes.reset) {
      page = const ResetPasswordPage();
      guarded = false;
    } else if (path == AdminRoutes.drivers) {
      page = DriversPage(query: settings.arguments as String?);
    } else if (path == AdminRoutes.reports) {
      page = const ReportsPage();
    } else if (path == AdminRoutes.places) {
      page = const PlacesPage();
    } else if (path == AdminRoutes.announcement) {
      page = const AnnouncementPage();
    } else if (path == AdminRoutes.account) {
      page = const AccountPage();
    } else if (path == AdminRoutes.activityLog) {
      page = const ActivityLogPage();
    } else if (path == AdminRoutes.walletTopups) {
      page = const WalletTopupsPage();
    } else if (path == AdminRoutes.fareSettings) {
      page = const FareSettingsPage();
    } else if (path == AdminRoutes.users) {
      page = const UsersPage();
    } else if (path == AdminRoutes.notifications) {
      page = const NotificationsPage();
    } else if (path == AdminRoutes.sosList) {
      page = const SosListPage();
    } else if (path == AdminRoutes.safetyAlerts) {
      page = const SafetyAlertsPage();
    } else if (uri.pathSegments.length == 2 &&
        uri.pathSegments[0] == 'sos' &&
        SosLivePage.isToken(uri.pathSegments[1])) {
      // Public live location for the Emergency Contact: no sign-in.
      page = SosLivePage(token: uri.pathSegments[1]);
      guarded = false;
    } else if (uri.pathSegments.length == 2 && uri.pathSegments[0] == 'sos') {
      page = SosPage(id: uri.pathSegments[1]);
    } else if (uri.pathSegments.length == 2 && uri.pathSegments[0] == 'users') {
      page = UserDetailsPage(id: uri.pathSegments[1], initial: _row(settings));
    } else if (uri.pathSegments.length == 2 && uri.pathSegments[0] == 'drivers') {
      page = DriverDetailsPage(id: uri.pathSegments[1], initial: _row(settings));
    } else if (uri.pathSegments.length == 2 && uri.pathSegments[0] == 'reports') {
      page = ReportDetailsPage(id: uri.pathSegments[1], initial: _row(settings));
    } else {
      page = const DashboardPage();
      settings = const RouteSettings(name: AdminRoutes.dashboard);
    }
    return PageRouteBuilder<void>(
      settings: settings,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (_, _, _) => guarded ? AdminGuard(child: page) : page,
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'NexRide Admin',
      debugShowCheckedModeBanner: false,
      navigatorKey: adminNavKey,
      navigatorObservers: [AdminRouteObserver()],
      // Sidebar sits above the Navigator: menu clicks swap only the page.
      builder: (context, child) => AdminFrame(child: child!),
      theme: W.theme(),
      initialRoute: AdminRoutes.dashboard,
      onGenerateRoute: _route,
      // Open only the page in the address bar, not every parent path.
      onGenerateInitialRoutes: (name) => [_route(RouteSettings(name: name))],
    );
  }
}

/// Shows [child] only to a signed-in admin. Anyone else goes to Sign in.
class AdminGuard extends StatefulWidget {
  const AdminGuard({super.key, required this.child});

  final Widget child;

  @override
  State<AdminGuard> createState() => _AdminGuardState();
}

class _AdminGuardState extends State<AdminGuard> {
  late final Future<bool> _ok = _check();

  Future<bool> _check() async {
    final s = AdminSession.instance;
    if (!s.signedIn) return false;
    try {
      final ok = await s.checkAdmin();
      if (!ok) await s.signOut();
      return ok;
    } catch (_) {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Already confirmed: show the page in the first frame (no spinner).
    if (AdminSession.instance.adminConfirmed) return widget.child;
    return FutureBuilder<bool>(
      future: _ok,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Scaffold(
            backgroundColor: W.page,
            body: Center(child: CircularProgressIndicator(color: W.plum)),
          );
        }
        if (snap.data != true) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) wGo(context, AdminRoutes.login);
          });
          return const Scaffold(backgroundColor: W.page);
        }
        return widget.child;
      },
    );
  }
}
