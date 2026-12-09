import 'package:flutter/material.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../chat/screens/chat_list_screen.dart';
import '../../home/screens/home_screen.dart';
import '../../profile/screens/profile_screen.dart';
import '../../rides/services/booking_request_count.dart';
import '../../safety/emergency_contact.dart';
import '../ride_actions.dart';
import 'activity_screen.dart';

/// Set to a tab index (0 Home, 1 Activity, 2 Messages, 3 Profile) to switch tabs from a pushed screen.
final mainTab = ValueNotifier<int>(-1);

/// App shell after sign in: Home · Activity · (+) · Messages · Profile
class MainNavigationScreen extends StatefulWidget {
  const MainNavigationScreen({super.key, this.initialIndex = 0});

  final int initialIndex;

  @override
  State<MainNavigationScreen> createState() => _MainNavigationScreenState();
}

class _MainNavigationScreenState extends State<MainNavigationScreen> {
  late int _index = widget.initialIndex;

  void _go(int index) => setState(() => _index = index);

  @override
  void initState() {
    super.initState();
    mainTab.addListener(_onMainTab);
    BookingRequestCount.instance.start();
    // Emergency contact is required before using NexRide.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => ensureEmergencyContact(context),
    );
  }

  @override
  void dispose() {
    mainTab.removeListener(_onMainTab);
    BookingRequestCount.instance.stop();
    super.dispose();
  }

  void _onMainTab() {
    final i = mainTab.value;
    if (i < 0) return;
    if (mounted) _go(i);
    mainTab.value = -1;
  }

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      HomeScreen(onOpenProfile: () => _go(3), onOpenActivity: () => _go(1)),
      const ActivityScreen(),
      const ChatListScreen(),
      ProfileScreen(
        onOpenActivity: (tab) {
          activityTab.value = tab;
          _go(1);
        },
      ),
    ];

    return Scaffold(
      backgroundColor: Nx.page,
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: _NexRideNavBar(
        index: _index,
        onSelect: _go,
        onPlus: () => showPlusSheet(context),
      ),
    );
  }
}

class _NexRideNavBar extends StatelessWidget {
  const _NexRideNavBar({
    required this.index,
    required this.onSelect,
    required this.onPlus,
  });

  final int index;
  final ValueChanged<int> onSelect;
  final VoidCallback onPlus;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Color(0xFFECECEE))),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _item(Icons.home_outlined, Icons.home_rounded, 'Home', 0),
              _item(
                Icons.calendar_today_outlined,
                Icons.calendar_today_rounded,
                'Activity',
                1,
                badge: true,
              ),
              Expanded(
                child: Center(
                  child: Transform.translate(
                    offset: const Offset(0, -18),
                    child: Semantics(
                      button: true,
                      label: 'Request or offer a ride',
                      child: GestureDetector(
                        onTap: onPlus,
                        child: Container(
                          width: 58,
                          height: 58,
                          decoration: BoxDecoration(
                            color: Nx.purple,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 4),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x596A2C91),
                                blurRadius: 16,
                                offset: Offset(0, 6),
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.add_rounded,
                            color: Colors.white,
                            size: 30,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              _item(
                Icons.chat_bubble_outline_rounded,
                Icons.chat_bubble_rounded,
                'Messages',
                2,
              ),
              _item(
                Icons.person_outline_rounded,
                Icons.person_rounded,
                'Profile',
                3,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _item(
    IconData icon,
    IconData activeIcon,
    String label,
    int i, {
    bool badge = false,
  }) {
    final selected = index == i;
    final color = selected ? Nx.purple : Nx.muted;
    return Expanded(
      child: InkWell(
        onTap: () => onSelect(i),
        child: Semantics(
          selected: selected,
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Column(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Icon(selected ? activeIcon : icon, color: color, size: 24),
                    if (badge)
                      ValueListenableBuilder<int>(
                        valueListenable: BookingRequestCount.instance.count,
                        builder: (_, n, _) => n == 0
                            ? const SizedBox.shrink()
                            : Positioned(
                                top: -6,
                                left: 14,
                                child: RequestBadge(n),
                              ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
