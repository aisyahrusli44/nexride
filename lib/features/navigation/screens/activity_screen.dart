import 'package:flutter/material.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../bookings/screens/my_bookings_screen.dart';
import '../../rides/screens/my_rides_screen.dart';
import '../../rides/services/booking_request_count.dart';

/// Set this to 0 (As rider) or 1 (As driver) to switch the Activity tab from elsewhere.
final activityTab = ValueNotifier<int>(0);

/// Activity tab: "As rider" (my bookings) and "As driver" (my rides).
class ActivityScreen extends StatefulWidget {
  const ActivityScreen({super.key});

  @override
  State<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends State<ActivityScreen> {
  int _tab = activityTab.value;

  @override
  void initState() {
    super.initState();
    activityTab.addListener(_onTabChange);
  }

  @override
  void dispose() {
    activityTab.removeListener(_onTabChange);
    super.dispose();
  }

  void _onTabChange() {
    if (mounted && _tab != activityTab.value) {
      setState(() => _tab = activityTab.value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    final canGoBack = Navigator.of(context).canPop();

    return Scaffold(
      backgroundColor: Nx.page,
      body: Column(
        children: [
          Container(
            color: Nx.purple,
            padding: EdgeInsets.fromLTRB(canGoBack ? 16 : 20, top + 8, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    // Back only when this page was opened on top of another page.
                    // As a bottom-bar tab there is nothing to go back to.
                    if (canGoBack) ...[
                      Material(
                        color: Colors.white.withValues(alpha: 0.14),
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => Navigator.of(context).pop(),
                          child: const SizedBox(
                            width: 44,
                            height: 44,
                            child: Icon(
                              Icons.arrow_back_rounded,
                              color: Colors.white,
                              size: 20,
                              semanticLabel: 'Back',
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    const Text(
                      'Activity',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      _segment('As passenger', 0),
                      const SizedBox(width: 4),
                      _segment('As driver', 1, badge: true),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: IndexedStack(
              index: _tab,
              children: const [MyBookingsScreen(), MyRidesScreen()],
            ),
          ),
        ],
      ),
    );
  }

  Widget _segment(String label, int index, {bool badge = false}) {
    final selected = _tab == index;
    return Expanded(
      child: Semantics(
        selected: selected,
        button: true,
        child: GestureDetector(
          onTap: () {
            activityTab.value = index;
            setState(() => _tab = index);
          },
          child: Container(
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? Colors.white : Colors.transparent,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: selected ? Nx.ink : Nx.onPurpleMuted,
                  ),
                ),
                if (badge)
                  ValueListenableBuilder<int>(
                    valueListenable: BookingRequestCount.instance.count,
                    builder: (_, n, _) => n == 0
                        ? const SizedBox.shrink()
                        : Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: RequestBadge(n, border: false),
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
