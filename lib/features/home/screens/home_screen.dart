import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/campus_detector.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../intelligent_features/demand_alerts/demand_alert_screen.dart';
import '../../intelligent_features/demand_alerts/demand_alert_service.dart';
import '../../intelligent_features/weather/weather_intelligence_screen.dart';
import '../../intelligent_features/weather/weather_intelligence_service.dart';
import '../../navigation/ride_actions.dart';
import '../../navigation/screens/activity_screen.dart';
import '../../navigation/screens/main_navigation_screen.dart';
import '../../notifications/screens/notifications_screen.dart';
import '../../notifications/services/notification_service.dart';
import '../../profile/screens/profile_screen.dart';
import '../../rides/screens/booking_requests_screen.dart';
import '../../rides/screens/destination_search_screen.dart';
import '../../rides/screens/find_ride_screen.dart';
import '../../rides/services/booking_request_count.dart';
import '../../sustainability/screens/eco_driver_badge_screen.dart';
import '../../sustainability/services/eco_service.dart';
import '../../sustainability/widgets/eco_icon.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.onOpenProfile, this.onOpenActivity});

  /// Switch to the Profile / Activity tab (given by MainNavigationScreen).
  final VoidCallback? onOpenProfile;
  final VoidCallback? onOpenActivity;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final _supabase = Supabase.instance.client;
  final _notificationService = NotificationService();
  final _weatherService = WeatherIntelligenceService();

  String _fullName = '';
  int _unread = 0;

  String? _campus; // 'KSAS', 'KSAJS' or null
  bool _locating = true;
  String? _area; // e.g. 'Tanjong Malim, Perak'
  bool _locationOff = false;

  String? _weatherTitle;
  String? _weatherSub;
  bool _weatherRainy = false;

  String? _demandTitle;
  String? _demandSub;

  String? _ecoTitle;
  String? _ecoSub;

  final _cardsScroll = ScrollController();

  Map<String, dynamic>?
  _upcoming; // {status, departure_time, fare, pickup, destination}
  bool _loadingUpcoming = true;

  /// Live updates for the bell (new / read notifications).
  RealtimeChannel? _notifChannel;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadAll();
    _listenNotifications();
  }

  /// Refresh the bell when the app comes back to the front.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _loadUnread();
  }

  void _listenNotifications() {
    final uid = _supabase.auth.currentUser?.id;
    if (uid == null) return;
    _notifChannel = _supabase
        .channel('home-bell-$uid')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'notifications',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: uid,
          ),
          callback: (_) => _loadUnread(),
        )
        .subscribe();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final ch = _notifChannel;
    if (ch != null) _supabase.removeChannel(ch);
    _weatherService.dispose();
    _cardsScroll.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    await Future.wait([
      _loadName(),
      _loadUnread(),
      _loadUpcoming(),
      _loadCampusAndWeather(),
      _loadDemand(),
      _loadEco(),
    ]);
  }

  /// Eco badge summary for the eco card.
  Future<void> _loadEco() async {
    try {
      final s = await EcoService().myStats();
      if (!mounted) return;
      final next = s.next;
      setState(() {
        _ecoTitle = s.trips == 0
            ? 'No eco badge yet'
            : '${s.current?.name ?? 'No badge yet'} · ${s.peopleText} people per trip';
        _ecoSub = s.trips == 0
            ? 'Offer a ride to start earning.'
            : s.atRisk
            ? 'Close to dropping a level. Fill your car!'
            : next == null
            ? 'Keep your car full to stay ${s.current!.name}.'
            : s.tripsLeft > 0
            ? '${s.tripsLeft} more trips to ${next.name}.'
            : 'Carry more passengers to reach ${next.name}.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _ecoTitle = 'Eco Driver Badge';
        _ecoSub = 'Tap to see your badge.';
      });
    }
  }

  Future<void> _openEco() async {
    await _push(const EcoDriverBadgeScreen());
    if (mounted) _loadEco();
  }

  /// Short demand summary for the second card (today only).
  Future<void> _loadDemand() async {
    try {
      final all = await DemandAlertService().today();
      final waiting = all.where((d) => d.upcoming && d.waiting > 0).toList()
        ..sort((a, b) => b.ratio.compareTo(a.ratio));
      if (!mounted) return;
      setState(() {
        if (waiting.isEmpty) {
          _demandTitle = 'No rush right now';
          _demandSub = 'Seats are easy to find today.';
        } else {
          final top = waiting.first;
          _demandTitle =
              '${top.level == 3 ? 'High demand' : 'Busy'} ${slotLabel(top.slot)}';
          _demandSub =
              '${top.waiting} waiting at ${top.place}, ${top.seats} seat${top.seats == 1 ? '' : 's'} offered.';
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _demandTitle = 'Smart demand alert';
        _demandSub = 'See where students need rides today.';
      });
    }
  }

  // ---------------------------------------------------------------- data

  Future<void> _loadName() async {
    try {
      final user = _supabase.auth.currentUser;
      if (user == null) return;
      final profile = await _supabase
          .from('profiles')
          .select('full_name')
          .eq('id', user.id)
          .maybeSingle();
      if (!mounted) return;
      setState(
        () => _fullName = profile?['full_name']?.toString().trim() ?? '',
      );
    } catch (e) {
      debugPrint('Home name error: $e');
    }
  }

  Future<void> _loadUnread() async {
    try {
      final count = await _notificationService.getUnreadCount();
      if (!mounted) return;
      setState(() => _unread = count);
    } catch (_) {}
  }

  Future<void> _loadCampusAndWeather() async {
    final loc = await CampusDetector.locate();
    final campus = loc.campus;
    if (!mounted) return;
    setState(() {
      _campus = campus;
      _area = loc.area;
      _locationOff = loc.off;
      _locating = false;
    });

    await _loadWeather();
  }

  bool _weatherFailed = false;

  Future<void> _loadWeather({bool force = false}) async {
    final campus = _campus ?? 'KSAS';
    try {
      final data = await _weatherService.getWeatherAdvice(
        campus: campus,
        force: force,
      );
      if (!mounted) return;
      _weatherFailed = false;
      _applyWeather(data, campus);
    } catch (e) {
      debugPrint('Home weather failed: $e');
      if (!mounted) return;
      setState(() {
        _weatherFailed = true;
        _weatherRainy = false;
        _weatherTitle = 'Weather unavailable';
        _weatherSub = 'Tap to try again';
      });
    }
  }

  void _retryWeather() {
    setState(() {
      _weatherTitle = null; // "Checking the weather…"
      _weatherSub = null;
    });
    _loadWeather(force: true);
  }

  void _applyWeather(Map<String, dynamic> data, String campus) {
    final isRainyNow = data['is_rainy'] == true;
    final temp = (data['temperature'] as num?)?.round();

    // Look ahead up to 10 hours (today only) for the first hour with a high rain chance.
    DateTime? rainFrom;
    final hourly = data['hourly_forecast'];
    if (hourly is List) {
      final now = DateTime.now();
      for (final h in hourly) {
        if (h is! Map) continue;
        final time = DateTime.tryParse(h['time']?.toString() ?? '');
        final chance = (h['precipitation_probability'] as num?) ?? 0;
        if (time == null) continue;
        final local = time.toLocal();
        if (local.isBefore(now) || local.day != now.day) continue;
        if (local.difference(now).inHours > 10) break;
        if (chance >= 60) {
          rainFrom = local;
          break;
        }
      }
    }

    setState(() {
      if (isRainyNow) {
        _weatherRainy = true;
        _weatherTitle = 'Raining now at $campus';
        _weatherSub = 'Bring an umbrella and wait somewhere sheltered.';
      } else if (rainFrom != null) {
        _weatherRainy = true;
        _weatherTitle = 'Rain likely after ${nxHourLabel(rainFrom)}';
        _weatherSub = 'Book your ride back early.';
      } else {
        _weatherRainy = false;
        _weatherTitle = temp != null
            ? 'No rain expected · $temp°C'
            : 'No rain expected today';
        _weatherSub = 'Good time to travel between campuses.';
      }
    });
  }

  Future<void> _loadUpcoming() async {
    try {
      final user = _supabase.auth.currentUser;
      if (user == null) return;

      final rows = await _supabase
          .from('bookings')
          .select(
            'id, status, rides(id, departure_time, fare, pickup_location, destination, status)',
          )
          .eq('passenger_id', user.id)
          .inFilter('status', ['pending', 'accepted']);

      final cutoff = DateTime.now().subtract(const Duration(hours: 1));
      Map<String, dynamic>? best;
      DateTime? bestTime;

      for (final row in List<Map<String, dynamic>>.from(rows)) {
        final ride = row['rides'];
        if (ride is! Map) continue;
        final rideStatus = ride['status']?.toString() ?? '';
        if (rideStatus == 'cancelled' ||
            rideStatus == 'completed' ||
            rideStatus == 'expired') {
          continue;
        }
        final time = DateTime.tryParse(
          ride['departure_time']?.toString() ?? '',
        );
        if (time == null || time.toLocal().isBefore(cutoff)) continue;
        // A request the driver never answered expires at departure.
        if (row['status'] == 'pending' &&
            time.toLocal().isBefore(DateTime.now())) {
          continue;
        }
        if (bestTime == null || time.isBefore(bestTime)) {
          bestTime = time;
          best = {
            'status': row['status'],
            'departure_time': time,
            'fare': ride['fare'],
            'pickup': ride['pickup_location']?.toString() ?? '-',
            'destination': ride['destination']?.toString() ?? '-',
          };
        }
      }

      if (!mounted) return;
      setState(() {
        _upcoming = best;
        _loadingUpcoming = false;
      });
    } catch (e) {
      debugPrint('Home upcoming error: $e');
      if (!mounted) return;
      setState(() => _loadingUpcoming = false);
    }
  }

  // ---------------------------------------------------------- navigation

  Future<void> _push(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
    if (!mounted) return;
    _loadUnread();
    _loadUpcoming();
  }

  void _openProfile() {
    if (widget.onOpenProfile != null) {
      widget.onOpenProfile!();
    } else {
      _push(const ProfileScreen());
    }
  }

  // --------------------------------------------------------------- build

  String get _initial =>
      _fullName.isNotEmpty ? _fullName[0].toUpperCase() : 'S';

  String get _locationLine {
    if (_locating) return 'Finding your location…';
    if (_locationOff) return 'Location off';
    if (_campus != null) {
      return _area == null ? '$_campus · UPSI' : '$_campus · $_area';
    }
    return _area ?? 'Location unavailable';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Nx.page,
      body: RefreshIndicator(
        color: Nx.purple,
        onRefresh: _loadAll,
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            // The two big cards overlap the purple header by 46px. They sit
            // inside a Stack (header + spacer, cards at the bottom), so the
            // whole card is inside the Stack's box and every part of it
            // receives taps. (Transform.translate would move only the
            // painting, not where taps are caught.)
            Stack(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildHeader(context),
                    const SizedBox(height: _featuredHeight - 46),
                  ],
                ),
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 0,
                  child: _buildFeatured(),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 12),
                  _buildServices(),
                  _buildRequestsStrip(),
                  const SizedBox(height: 18),
                  _buildCards(),
                  const SizedBox(height: 18),
                  _buildUpcoming(),
                  // Same space at the bottom as before.
                  const SizedBox(height: 46),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    return Container(
      color: Nx.purple,
      padding: EdgeInsets.fromLTRB(20, top + 14, 20, 64),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.location_on_outlined,
                          size: 15,
                          color: Nx.onPurpleMuted,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            _locationLine,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              color: Nx.onPurpleMuted,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _fullName.isEmpty ? 'Student' : _fullName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
              _HeaderCircle(
                tooltip: _unread > 0
                    ? 'Notifications, $_unread unread'
                    : 'Notifications',
                onTap: () => _push(const NotificationsScreen()),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    const Icon(
                      Icons.notifications_none_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                    if (_unread > 0)
                      Positioned(
                        right: -1,
                        top: -1,
                        child: Container(
                          width: 9,
                          height: 9,
                          decoration: const BoxDecoration(
                            color: Color(0xFFFBBF24),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _HeaderCircle(
                tooltip: 'Profile',
                filled: true,
                onTap: _openProfile,
                child: Text(
                  _initial,
                  style: const TextStyle(
                    color: Nx.purple,
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            elevation: 3,
            shadowColor: Colors.black26,
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => _push(const DestinationSearchScreen()),
              child: const SizedBox(
                height: 52,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Icon(Icons.search_rounded, color: Nx.purple, size: 22),
                      SizedBox(width: 12),
                      Text(
                        'Where are you going?',
                        style: TextStyle(fontSize: 15, color: Nx.subtle),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _openActivity(int tab) {
    activityTab.value = tab;
    widget.onOpenActivity?.call();
  }

  /// Two big cards: the main actions.
  Widget _buildFeatured() {
    return Row(
      children: [
        Expanded(
          child: _FeaturedCard(
            title: 'Find ride',
            sub: 'Book a seat',
            svg: NxIcons.car,
            colors: const [Color(0xFFF3E8FF), Color(0xFFE9D5FF)],
            onTap: () => _push(const FindRideScreen()),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _FeaturedCard(
            title: 'Offer ride',
            sub: 'Share your car',
            svg: NxIcons.offer,
            colors: const [Color(0xFFCCFBF1), Color(0xFF99F6E4)],
            onTap: () async {
              await openOfferRide(context);
              if (mounted) _loadUpcoming();
            },
          ),
        ),
      ],
    );
  }

  /// Shown only when a driver has booking requests waiting.
  Widget _buildRequestsStrip() {
    return ValueListenableBuilder<int>(
      valueListenable: BookingRequestCount.instance.count,
      builder: (context, n, _) {
        if (n == 0) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () async {
                await _push(const BookingRequestsScreen());
                BookingRequestCount.instance.refresh();
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: const Color(0xFFFECACA),
                    width: 1.5,
                  ),
                  boxShadow: Nx.shadow,
                ),
                child: Row(
                  children: [
                    const NxTint(
                      icon: Icons.person_add_alt_1_rounded,
                      color: Nx.red,
                      background: Nx.redSoft,
                      size: 40,
                      iconSize: 22,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$n booking request${n == 1 ? '' : 's'} waiting',
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w700,
                              color: Nx.ink,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            n == 1
                                ? 'A passenger wants a seat on your ride'
                                : 'Passengers want a seat on your ride',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: Nx.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Text(
                      'Review →',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Nx.red,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// The other services: round 3D icons, 3 per row.
  Widget _buildServices() {
    final tiles = [
      _Tile(
        label: 'Request',
        svg: NxIcons.request,
        background: const Color(0xFFDBEAFE),
        onTap: () => openRequestRide(context),
      ),
      _Tile(
        label: 'Bookings',
        svg: NxIcons.bookings,
        background: const Color(0xFFFFEDD5),
        onTap: () => _openActivity(0),
      ),
      _Tile(
        label: 'Messages',
        svg: NxIcons.messages,
        background: const Color(0xFFFCE7F3),
        onTap: () => mainTab.value = 2,
      ),
      _Tile(
        label: 'Demand',
        svg: NxIcons.demand,
        background: const Color(0xFFFFEDD5),
        onTap: () => _push(const DemandAlertScreen()),
      ),
      _Tile(
        label: 'Weather',
        svg: NxIcons.weather,
        background: const Color(0xFFE0F2FE),
        onTap: () => _push(const WeatherIntelligenceScreen()),
      ),
      _Tile(
        label: 'Eco badges',
        svg: kEcoIconSvg,
        background: const Color(0xFFDCFCE7),
        onTap: _openEco,
      ),
    ];
    return Container(
      decoration: Nx.cardBox(radius: 20),
      padding: const EdgeInsets.fromLTRB(6, 16, 6, 14),
      child: Column(
        children: [
          Row(children: tiles.sublist(0, 3)),
          const SizedBox(height: 16),
          Row(children: tiles.sublist(3)),
        ],
      ),
    );
  }

  /// Weather, eco and demand cards. Scroll sideways (scrollbar shows there is more).
  Widget _buildCards() {
    final w = MediaQuery.of(context).size.width * 0.72;
    return SizedBox(
      height: 130,
      child: RawScrollbar(
        controller: _cardsScroll,
        thumbVisibility: true,
        thickness: 4,
        radius: const Radius.circular(2),
        thumbColor: Nx.faint,
        child: ListView(
          controller: _cardsScroll,
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          padding: const EdgeInsets.only(bottom: 12),
          children: [
            SizedBox(width: w, child: _buildWeatherCard()),
            const SizedBox(width: 12),
            SizedBox(
              width: w,
              child: _InfoCard(
                background: const Color(0xFF14532D),
                label: 'ECO DRIVER',
                labelColor: const Color(0xFF86EFAC),
                title: _ecoTitle ?? 'Checking your eco badge…',
                sub: _ecoSub,
                subColor: const Color(0xFFD1FAE5),
                art: const Nx3d(kEcoIconSvg, size: 52),
                onTap: _openEco,
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: w,
              child: _InfoCard(
                background: const Color(0xFF7C2D12),
                label: 'DEMAND TODAY',
                labelColor: const Color(0xFFFDBA74),
                title: _demandTitle ?? 'Checking demand…',
                sub: _demandSub,
                subColor: const Color(0xFFFED7AA),
                art: const Nx3d(NxIcons.demand, size: 52),
                onTap: () => _push(const DemandAlertScreen()),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWeatherCard() {
    return _InfoCard(
      background: Nx.weatherCard,
      label: 'WEATHER',
      labelColor: const Color(0xFF93C5FD),
      title: _weatherTitle ?? 'Checking the weather…',
      sub: _weatherSub,
      subColor: const Color(0xFFD1D5DB),
      art: Nx3d(_weatherRainy ? NxIcons.rain : NxIcons.sun, size: 52),
      onTap: _weatherFailed
          ? _retryWeather
          : () => _push(const WeatherIntelligenceScreen()),
    );
  }

  Widget _buildUpcoming() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Upcoming ride',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: Nx.ink,
                ),
              ),
            ),
            TextButton(
              onPressed: () => _openActivity(0),
              style: TextButton.styleFrom(foregroundColor: Nx.purple),
              child: const Text(
                'My bookings',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (_loadingUpcoming)
          Container(
            height: 110,
            decoration: Nx.cardBox(),
            alignment: Alignment.center,
            child: const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: Nx.purple,
              ),
            ),
          )
        else if (_upcoming == null)
          _EmptyUpcoming(onFind: () => _push(const FindRideScreen()))
        else
          _UpcomingCard(data: _upcoming!, onTap: () => _openActivity(0)),
      ],
    );
  }
}

// ------------------------------------------------------------------ pieces

class _HeaderCircle extends StatelessWidget {
  const _HeaderCircle({
    required this.child,
    required this.onTap,
    required this.tooltip,
    this.filled = false,
  });

  final Widget child;
  final VoidCallback onTap;
  final String tooltip;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: filled ? Colors.white : Colors.white.withValues(alpha: 0.14),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(width: 44, height: 44, child: Center(child: child)),
        ),
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({
    required this.background,
    required this.label,
    required this.labelColor,
    required this.title,
    required this.sub,
    required this.subColor,
    required this.art,
    required this.onTap,
  });

  final Color background;
  final String label;
  final Color labelColor;
  final String title;
  final String? sub;
  final Color subColor;
  final Widget art;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: background,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: labelColor,
                        letterSpacing: 0.7,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        height: 1.3,
                      ),
                    ),
                    if (sub != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        sub!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: subColor),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 10),
              art,
            ],
          ),
        ),
      ),
    );
  }
}

/// Height of the Find ride / Offer ride cards.
const double _featuredHeight = 78;

class _FeaturedCard extends StatelessWidget {
  const _FeaturedCard({
    required this.title,
    required this.sub,
    required this.svg,
    required this.colors,
    required this.onTap,
  });

  final String title;
  final String sub;
  final String svg;
  final List<Color> colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '$title. $sub',
      excludeSemantics: true,
      child: Material(
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          height: _featuredHeight,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: colors,
            ),
          ),
          child: InkWell(
            onTap: onTap,
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: Nx.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        sub,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF3F3F46),
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(right: 6, bottom: 2, child: Nx3d(svg, size: 60)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.label,
    required this.svg,
    required this.background,
    required this.onTap,
  });

  final String label;
  final String svg;
  final Color background;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: [
              Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  color: background,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Nx3d(svg, size: 40),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Nx.ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UpcomingCard extends StatelessWidget {
  const _UpcomingCard({required this.data, this.onTap});

  final Map<String, dynamic> data;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final accepted = data['status'] == 'accepted';
    final fare = (data['fare'] as num?)?.toDouble();

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            boxShadow: Nx.shadow,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  accepted
                      ? const NxPill(
                          'Confirmed',
                          color: Nx.green,
                          background: Nx.greenSoft,
                        )
                      : const NxPill(
                          'Waiting for driver',
                          color: Nx.amber,
                          background: Nx.amberSoft,
                        ),
                  const Spacer(),
                  Text(
                    nxFriendlyDateTime(data['departure_time'] as DateTime),
                    style: const TextStyle(
                      fontSize: 13,
                      color: Nx.subtle,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Column(
                    children: [
                      const SizedBox(height: 4),
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: Nx.purple, width: 2.5),
                        ),
                      ),
                      Container(width: 2, height: 18, color: Nx.border),
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: Nx.purple,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          data['pickup'] as String,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: Nx.ink,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          data['destination'] as String,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: Nx.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (fare != null)
                    Text(
                      'RM ${fare.toStringAsFixed(2)}',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: Nx.ink,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyUpcoming extends StatelessWidget {
  const _EmptyUpcoming({required this.onFind});

  final VoidCallback onFind;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: Nx.cardBox(),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: const Color(0xFFFFEDD5),
              borderRadius: BorderRadius.circular(12),
            ),
            alignment: Alignment.center,
            child: const Nx3d(NxIcons.cal, size: 30),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'No upcoming ride',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: Nx.ink,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Find a ride to the other campus.',
                  style: TextStyle(fontSize: 12.5, color: Nx.muted),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: onFind,
            style: TextButton.styleFrom(foregroundColor: Nx.purple),
            child: const Text(
              'Find',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
