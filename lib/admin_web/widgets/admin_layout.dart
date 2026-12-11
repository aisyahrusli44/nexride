import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/admin_session.dart';
import '../theme/admin_theme.dart';
import 'common.dart';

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
  static String sos(String id) => '/sos/$id';
}

/// Open a page. The page list stays flat, like a website.
void wGo(BuildContext context, String route, {Object? arguments}) {
  Navigator.of(
    context,
  ).pushNamedAndRemoveUntil(route, (_) => false, arguments: arguments);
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
    this.onSearch,
  });

  /// Route of the menu item to highlight.
  final String route;

  /// Breadcrumb, e.g. [Crumb('Manage'), Crumb('Driver verifications')].
  final List<Crumb> crumbs;

  /// Page content, shown in a column with 20 between blocks.
  final List<Widget> children;

  /// What the top bar search does. Default: search drivers.
  final ValueChanged<String>? onSearch;

  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  final _searchFocus = FocusNode();
  final _search = TextEditingController();
  final _scaffold = GlobalKey<ScaffoldState>();

  @override
  void dispose() {
    _searchFocus.dispose();
    _search.dispose();
    super.dispose();
  }

  void _submit(String q) {
    final t = q.trim();
    if (t.isEmpty) return;
    if (widget.onSearch != null) {
      widget.onSearch!(t);
    } else {
      wGo(context, AdminRoutes.drivers, arguments: t);
    }
  }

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
          searchFocus: _searchFocus,
          search: _search,
          onSubmit: _submit,
          onMenu: () => _scaffold.currentState?.openDrawer(),
        ),
        Expanded(child: content),
      ],
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): () =>
            _searchFocus.requestFocus(),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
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
          body: drawer
              ? right
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AdminSidebar(route: widget.route),
                    Expanded(child: right),
                  ],
                ),
        ),
      ),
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
                          Icons.location_on_outlined,
                          'Pickup locations',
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
                        const SizedBox(height: 18),
                        const _GroupLabel('Settings'),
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
// Top bar: breadcrumb, search, notifications
// ===========================================================================

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.crumbs,
    required this.compact,
    required this.searchFocus,
    required this.search,
    required this.onSubmit,
    required this.onMenu,
  });

  final List<Crumb> crumbs;
  final bool compact;
  final FocusNode searchFocus;
  final TextEditingController search;
  final ValueChanged<String> onSubmit;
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
          if (compact)
            WIconButton(
              icon: Icons.search_rounded,
              tooltip: 'Search',
              size: 34,
              onPressed: () => _searchDialog(context),
            )
          else
            // Fixed width at the far right, next to the bell.
            SizedBox(
              width: MediaQuery.sizeOf(context).width < 900 ? 200 : 300,
              child: WSearchField(
                hint: 'Search students, plates, places',
                controller: search,
                focusNode: searchFocus,
                width: 300,
                fill: W.page,
                onSubmitted: onSubmit,
              ),
            ),
          const SizedBox(width: 12),
          const _Bell(),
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

  Future<void> _searchDialog(BuildContext context) async {
    final c = TextEditingController();
    final q = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        contentPadding: const EdgeInsets.all(16),
        content: SizedBox(
          width: 360,
          child: TextField(
            controller: c,
            autofocus: true,
            onSubmitted: (v) => Navigator.pop(ctx, v),
            decoration: wInputDecoration(
              hint: 'Search students, plates, places',
              prefix: const Icon(
                Icons.search_rounded,
                size: 17,
                color: W.subtle,
              ),
            ),
          ),
        ),
      ),
    );
    c.dispose();
    if (q != null) onSubmit(q);
  }
}

class _Bell extends StatelessWidget {
  const _Bell();

  @override
  Widget build(BuildContext context) {
    final s = AdminSession.instance;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => Builder(
        builder: (btnContext) => WIconButton(
          icon: Icons.notifications_none_rounded,
          tooltip: 'Notifications',
          size: 34,
          dot: s.hasNews,
          onPressed: () => _open(btnContext, s),
        ),
      ),
    );
  }

  Future<void> _open(BuildContext context, AdminSession s) async {
    final box = context.findRenderObject() as RenderBox;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final pos = box.localToGlobal(
      Offset(box.size.width, box.size.height + 6),
      ancestor: overlay,
    );
    final items = <(IconData, Tone, String, String, String)>[
      for (final a in s.sos)
        (
          Icons.sos_rounded,
          Tone.danger,
          'Active SOS from ${a['student_name'] ?? 'a student'}',
          'Open the alert now',
          AdminRoutes.sos(a['id'].toString()),
        ),
      if (s.pending > 0)
        (
          Icons.verified_user_outlined,
          Tone.warning,
          '${s.pending} driver verification${s.pending == 1 ? '' : 's'}',
          'Waiting for review',
          AdminRoutes.drivers,
        ),
      if (s.openReports > 0)
        (
          Icons.flag_outlined,
          Tone.danger,
          '${s.openReports} open report${s.openReports == 1 ? '' : 's'}',
          s.urgentReports > 0
              ? '${s.urgentReports} marked as urgent'
              : 'None urgent',
          AdminRoutes.reports,
        ),
    ];
    final route = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        pos.dx - 320,
        pos.dy,
        overlay.size.width - pos.dx,
        0,
      ),
      constraints: const BoxConstraints(minWidth: 320, maxWidth: 320),
      items: items.isEmpty
          ? [
              const PopupMenuItem<String>(
                enabled: false,
                child: Text('All caught up. Nothing new.', style: W.small),
              ),
            ]
          : [
              for (final i in items)
                PopupMenuItem<String>(
                  value: i.$5,
                  height: 56,
                  child: Row(
                    children: [
                      WIconSquare(
                        i.$1,
                        bg: toneColors(i.$2).$1,
                        fg: toneColors(i.$2).$2,
                        size: 30,
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: WTwoLine(i.$3, i.$4)),
                    ],
                  ),
                ),
            ],
    );
    if (route != null && context.mounted) wGo(context, route);
  }
}
