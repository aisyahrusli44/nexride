import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../services/admin_session.dart';
import '../theme/admin_theme.dart';
import 'common.dart';
import 'notification_widgets.dart';

/// Routes of the web console.
abstract final class AdminRoutes {
  static const login = '/login';
  static const reset = '/reset-password';
  static const dashboard = '/dashboard';
  static const drivers = '/drivers';
  static const reports = '/reports';
  static const places = '/places';
  static const announcement = '/announcement';
  static const account = '/account';
  static const sosList = '/sos';
  static const notifications = '/notifications';
  static const activityLog = '/activity-log';
  static const users = '/users';
  static const walletTopups = '/wallet-topups';
  static const fareSettings = '/fare-commission';
  static const safetyAlerts = '/safety-alerts';
  static String sos(String id) => '/sos/$id';
  static String user(String id) => '/users/$id';
  static String driver(String id) => '/drivers/$id';
  static String report(String id) => '/reports/$id';
}

/// The console's one Navigator. Only the content area changes when it
/// navigates: the sidebar lives above it in [AdminFrame] and stays mounted.
final adminNavKey = GlobalKey<NavigatorState>();

/// Current page route (drives the sidebar highlight).
final adminRoute = ValueNotifier<String>(AdminRoutes.dashboard);

void _setRoute(String? name) {
  if (name == null) return; // dialogs, menus
  final path = Uri.parse(name).path;
  // Never notify in the middle of a build (initial routes, browser back).
  if (SchedulerBinding.instance.schedulerPhase ==
      SchedulerPhase.persistentCallbacks) {
    SchedulerBinding.instance.addPostFrameCallback(
      (_) => adminRoute.value = path,
    );
  } else {
    adminRoute.value = path;
  }
}

/// Keeps [adminRoute] in step with the Navigator (browser back/forward too).
class AdminRouteObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute) _setRoute(route.settings.name);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute && previousRoute is PageRoute) {
      _setRoute(previousRoute.settings.name);
    }
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute is PageRoute) _setRoute(newRoute.settings.name);
  }
}

/// Open a page. The page list stays flat, like a website.
void wGo(BuildContext context, String route, {Object? arguments}) {
  // Highlight the menu item in the same frame as the new page.
  adminRoute.value = Uri.parse(route).path;
  final nav = adminNavKey.currentState ?? Navigator.of(context);
  nav.pushNamedAndRemoveUntil(route, (_) => false, arguments: arguments);
}

/// Open a details page on top of its list, so "Back" returns to the list
/// with the same tab, search and page. Returns what the page pops with.
Future<T?> wOpen<T>(BuildContext context, String route, {Object? arguments}) {
  adminRoute.value = Uri.parse(route).path;
  final nav = adminNavKey.currentState ?? Navigator.of(context);
  return nav.pushNamed<T>(route, arguments: arguments);
}

/// Back from a details page: to the list underneath it, or (opened from a
/// link) to a fresh copy of [listRoute].
void wBack(BuildContext context, String listRoute, [Object? result]) {
  final nav = adminNavKey.currentState ?? Navigator.of(context);
  if (nav.canPop()) {
    nav.pop(result);
  } else {
    wGo(context, listRoute);
  }
}

bool _isConsoleRoute(String r) =>
    r != AdminRoutes.login &&
    r != AdminRoutes.reset &&
    // Public SOS live location (/sos/<32 hex token>): no sidebar.
    !RegExp(r'^/sos/[0-9a-f]{32}$').hasMatch(r);

/// Wraps the Navigator (MaterialApp.builder). On wide screens the sidebar is
/// drawn here once and never rebuilt by page changes, so menu clicks only
/// swap the content area: no flicker, no logo reload.
class AdminFrame extends StatefulWidget {
  const AdminFrame({super.key, required this.child});

  final Widget child;

  @override
  State<AdminFrame> createState() => _AdminFrameState();
}

class _AdminFrameState extends State<AdminFrame> {
  late final OverlayEntry _entry = OverlayEntry(builder: _build);
  bool _precached = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_precached) {
      _precached = true;
      precacheImage(
        const AssetImage('assets/images/nexride_symbol.png'),
        context,
      );
    }
  }

  @override
  void didUpdateWidget(AdminFrame old) {
    super.didUpdateWidget(old);
    _entry.markNeedsBuild();
  }

  Widget _build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= W.drawerBelow;
    return ListenableBuilder(
      listenable: Listenable.merge([adminRoute, AdminSession.instance]),
      builder: (context, navigator) {
        final r = adminRoute.value;
        final show =
            wide && _isConsoleRoute(r) && AdminSession.instance.adminConfirmed;
        final row = Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Always two children so the Navigator keeps its place.
            SizedBox(
              width: show ? W.sidebarWidth : 0,
              child: show
                  ? Material(
                      type: MaterialType.transparency,
                      child: AdminSidebar(route: r),
                    )
                  : null,
            ),
            Expanded(child: navigator!),
          ],
        );
        // Red "New SOS" toast on top of every page.
        return Stack(
          fit: StackFit.expand,
          children: [row, const SosToast()],
        );
      },
      child: widget.child,
    );
  }

  @override
  Widget build(BuildContext context) => Overlay(initialEntries: [_entry]);
}

/// One step of the breadcrumb. [route] null = not a link.
class Crumb {
  const Crumb(this.label, [this.route]);
  final String label;
  final String? route;
}

/// Logo symbol. Falls back to an "N" if the file is missing.
class NexSymbol extends StatelessWidget {
  const NexSymbol({super.key, this.size = 30});
  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/images/nexride_symbol.png',
    width: size,
    height: size,
    fit: BoxFit.contain,
    semanticLabel: 'NexRide',
    errorBuilder: (_, _, _) => SizedBox(
      width: size,
      height: size,
      child: Center(
        child: Text(
          'N',
          style: TextStyle(
            fontSize: size * 0.6,
            fontWeight: FontWeight.w800,
            color: W.sideActiveIcon,
          ),
        ),
      ),
    ),
  );
}

// ===========================================================================
// Page frame: sidebar | top bar + scrollable content
// ===========================================================================

class AdminPage extends StatefulWidget {
  const AdminPage({
    super.key,
    required this.route,
    required this.crumbs,
    required this.children,
    this.refreshing = false,
  });

  /// Route of the menu item to highlight.
  final String route;

  /// Breadcrumb, e.g. [Crumb('Manage'), Crumb('Driver verifications')].
  final List<Crumb> crumbs;

  /// Page content, shown in a column with 20 between blocks.
  final List<Widget> children;

  /// Showing saved data while fresh data loads: thin bar under the top bar
  /// instead of blanking the page.
  final bool refreshing;

  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  final _scaffold = GlobalKey<ScaffoldState>();

  @override
  Widget build(BuildContext context) {
    final drawer = MediaQuery.sizeOf(context).width < W.drawerBelow;
    final content = ColoredBox(
      color: W.page,
      child: SelectionArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            drawer ? 16 : 28,
            24,
            drawer ? 16 : 28,
            32,
          ),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: W.contentMaxWidth),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: W.blockGap,
                children: widget.children,
              ),
            ),
          ),
        ),
      ),
    );
    final right = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TopBar(
          crumbs: widget.crumbs,
          compact: drawer,
          onMenu: () => _scaffold.currentState?.openDrawer(),
        ),
        SizedBox(
          height: 2,
          child: widget.refreshing
              ? const LinearProgressIndicator(
                  minHeight: 2,
                  color: W.plum,
                  backgroundColor: Colors.transparent,
                )
              : null,
        ),
        Expanded(child: content),
      ],
    );
    // Wide screens: the sidebar is drawn once by AdminFrame.
    return Scaffold(
      key: _scaffold,
      backgroundColor: W.page,
      drawer: drawer
          ? Drawer(
              width: W.sidebarWidth,
              backgroundColor: W.sidebar,
              shape: const RoundedRectangleBorder(),
              child: AdminSidebar(route: widget.route),
            )
          : null,
      body: right,
    );
  }
}

// ===========================================================================
// Sidebar
// ===========================================================================

class AdminSidebar extends StatelessWidget {
  const AdminSidebar({super.key, required this.route});

  final String route;

  @override
  Widget build(BuildContext context) {
    final s = AdminSession.instance;
    return SizedBox(
      width: W.sidebarWidth,
      // Plain dark sidebar (no dots).
      child: ColoredBox(
        color: W.sidebar,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 18, 12, 14),
          child: ListenableBuilder(
            listenable: s,
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _brand(context),
                const SizedBox(height: 22),
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const _GroupLabel('Overview'),
                        _item(
                          context,
                          Icons.space_dashboard_outlined,
                          'Dashboard',
                          AdminRoutes.dashboard,
                          color: const Color(0xFFA855F7),
                        ),
                        const SizedBox(height: 18),
                        const _GroupLabel('Manage'),
                        _item(
                          context,
                          Icons.people_alt_outlined,
                          'Users',
                          AdminRoutes.users,
                          color: const Color(0xFF6366F1),
                        ),
                        _item(
                          context,
                          Icons.verified_user_outlined,
                          'Driver verifications',
                          AdminRoutes.drivers,
                          color: const Color(0xFFF59E0B),
                          count: s.pending,
                        ),
                        _item(
                          context,
                          Icons.flag_outlined,
                          'Reports',
                          AdminRoutes.reports,
                          color: const Color(0xFFEF4444),
                          count: s.openReports,
                        ),
                        _item(
                          context,
                          Icons.warning_amber_rounded,
                          'SOS alerts',
                          AdminRoutes.sosList,
                          color: W.red,
                          count: s.sos.length,
                          countRed: true,
                        ),
                        _item(
                          context,
                          Icons.shield_outlined,
                          'Safety alerts',
                          AdminRoutes.safetyAlerts,
                          color: const Color(0xFFEC4899),
                          count: s.newSafetyAlerts,
                          countRed: true,
                        ),
                        _item(
                          context,
                          Icons.location_on_outlined,
                          'Locations',
                          AdminRoutes.places,
                          color: const Color(0xFF14B8A6),
                        ),
                        _item(
                          context,
                          Icons.campaign_outlined,
                          'Announcement',
                          AdminRoutes.announcement,
                          color: const Color(0xFFF97316),
                        ),
                        _item(
                          context,
                          Icons.account_balance_wallet_outlined,
                          'Wallet top-ups',
                          AdminRoutes.walletTopups,
                          color: const Color(0xFF22C55E),
                          count: s.pendingTopups,
                        ),
                        const SizedBox(height: 18),
                        const _GroupLabel('Settings'),
                        _item(
                          context,
                          Icons.payments_outlined,
                          'Fare & commission',
                          AdminRoutes.fareSettings,
                          color: const Color(0xFFEAB308),
                        ),
                        _item(
                          context,
                          Icons.history_rounded,
                          'Activity log',
                          AdminRoutes.activityLog,
                          color: const Color(0xFF8B5CF6),
                        ),
                        _item(
                          context,
                          Icons.person_outline_rounded,
                          'Account',
                          AdminRoutes.account,
                          color: const Color(0xFF3B82F6),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                _userBox(context, s),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _brand(BuildContext context) => Material(
    color: Colors.transparent,
    child: InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => wGo(context, AdminRoutes.dashboard),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(
          children: [
            // No frame behind the logo. The PNG is 256x256 but the N only
            // fills y 53-204, so cover-crop it to 74x44: the N then runs from
            // the top of "NexRide" to the bottom of the yellow pill.
            SizedBox(
              width: 74,
              height: 44,
              child: ClipRect(
                child: Image.asset(
                  'assets/images/nexride_symbol.png',
                  gaplessPlayback: true,
                  fit: BoxFit.cover,
                  alignment: Alignment.center,
                  semanticLabel: 'NexRide',
                ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              height: 44,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'NexRide',
                    style: TextStyle(
                      fontSize: 17,
                      height: 20 / 17,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                      color: Colors.white,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: W.yellow,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: const Text(
                      'ADMIN CONSOLE',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.8,
                        color: Color(0xFF3D1A3F),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _item(
    BuildContext context,
    IconData icon,
    String label,
    String target, {
    required Color color,
    int count = 0,
    bool countRed = false,
  }) {
    // SOS alert pages also light up "SOS alerts".
    final on =
        route == target ||
        route.startsWith('$target/') ||
        (target == AdminRoutes.sosList && route.startsWith('/sos'));
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Semantics(
        button: true,
        selected: on,
        child: Material(
          color: on ? W.sideActiveBg : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            hoverColor: Colors.white.withValues(alpha: 0.05),
            onTap: () {
              Scaffold.maybeOf(context)?.closeDrawer();
              wGo(context, target);
            },
            child: SizedBox(
              height: 40,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x40000000),
                            blurRadius: 6,
                            offset: Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Icon(icon, size: 15, color: Colors.white),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        label,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                          color: on ? Colors.white : W.sideText,
                        ),
                      ),
                    ),
                    if (count > 0)
                      Container(
                        constraints: const BoxConstraints(minWidth: 20),
                        height: 20,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: countRed ? W.red : W.yellow,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '$count',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: countRed ? Colors.white : W.inkDark,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _userBox(BuildContext context, AdminSession s) => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      border: Border.all(color: W.sideLine),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(
      children: [
        WAvatar(s.name, size: 32),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                s.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
              Text(
                s.email,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5, color: W.sideSecondary),
              ),
            ],
          ),
        ),
        WIconButton(
          icon: Icons.logout_rounded,
          tooltip: 'Sign out',
          bg: Colors.transparent,
          fg: W.sideText,
          bordered: false,
          onPressed: () async {
            await s.signOut();
            if (context.mounted) wGo(context, AdminRoutes.login);
          },
        ),
      ],
    ),
  );
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
    child: Text(
      text.toUpperCase(),
      style: const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.9,
        color: W.sideLabel,
      ),
    ),
  );
}

// ===========================================================================
// Top bar: breadcrumb, notifications
// ===========================================================================

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.crumbs,
    required this.compact,
    required this.onMenu,
  });

  final List<Crumb> crumbs;
  final bool compact;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: W.topBarHeight,
      padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 24),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: W.border)),
      ),
      child: Row(
        children: [
          if (compact) ...[
            WIconButton(
              icon: Icons.menu_rounded,
              tooltip: 'Menu',
              size: 34,
              onPressed: onMenu,
            ),
            const SizedBox(width: 12),
          ],
          Expanded(child: _breadcrumb(context)),
          const SizedBox(width: 16),
          const NotifBell(),
        ],
      ),
    );
  }

  Widget _breadcrumb(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Row(
      children: [
        for (var i = 0; i < crumbs.length; i++) ...[
          if (i > 0)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8),
              child: Text('/', style: TextStyle(fontSize: 13, color: W.subtle)),
            ),
          if (i < crumbs.length - 1 && crumbs[i].route != null)
            WLink(
              crumbs[i].label,
              color: W.muted,
              onTap: () => wGo(context, crumbs[i].route!),
            )
          else
            Text(
              crumbs[i].label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: i == crumbs.length - 1
                    ? FontWeight.w500
                    : FontWeight.w400,
                color: i == crumbs.length - 1 ? W.ink : W.muted,
              ),
            ),
        ],
      ],
    ),
  );
}
