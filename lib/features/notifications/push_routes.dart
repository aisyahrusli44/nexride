import 'package:flutter/material.dart';

import '../admin/screens/admin_shell.dart';
import '../chat/screens/chat_screen.dart';
import '../intelligent_features/demand_alerts/demand_alert_screen.dart';
import '../navigation/screens/activity_screen.dart';
import '../navigation/ride_actions.dart';
import '../navigation/screens/main_navigation_screen.dart';
import '../rides/screens/booking_requests_screen.dart';
import '../tracking/screens/track_ride_screen.dart';
import '../trip/screens/booking_confirmed_screen.dart';
import '../trip/screens/trip_arrived_screen.dart';
import 'screens/notifications_screen.dart';

/// The app's one Navigator (used to open a screen from a push).
final appNavigatorKey = GlobalKey<NavigatorState>();

void _activity(NavigatorState nav, int tab) {
  activityTab.value = tab;
  mainTab.value = 1;
  nav.popUntil((r) => r.isFirst);
}

/// Opens the screen a push points to (data.route + data.id).
void openPushTarget(Map<String, dynamic> data) {
  final nav = appNavigatorKey.currentState;
  if (nav == null) return;
  final route = data['route']?.toString() ?? '';
  final id = data['id']?.toString() ?? '';
  void push(Widget w) => nav.push(MaterialPageRoute<void>(builder: (_) => w));

  switch (route) {
    case 'chat' when id.isNotEmpty:
      push(ChatScreen(bookingId: id));
    case 'track' when id.isNotEmpty:
      push(TrackRideScreen(bookingId: id));
    case 'arrived' when id.isNotEmpty:
      push(TripArrivedScreen(bookingId: id)); // trip completed
    case 'booking' when id.isNotEmpty && data['type'] == 'booking_accepted':
      push(BookingConfirmedScreen(bookingId: id));
    case 'booking_requests':
      push(const BookingRequestsScreen());
    case 'booking' || 'activity':
      _activity(nav, 0); // Activity · As passenger
    case 'driver_ride' || 'confirm_payments':
      _activity(nav, 1); // Activity · As driver
    case 'demand':
      push(const DemandAlertScreen());
    case 'offer' when id.isNotEmpty:
      // "High Demand Near You": id = pickup|destination|hour.
      final parts = id.split('|');
      openOfferRide(
        nav.context,
        pickupId: parts.isNotEmpty ? parts[0] : null,
        destinationId: parts.length > 1 && parts[1].isNotEmpty ? parts[1] : null,
        hour: parts.length > 2 ? int.tryParse(parts[2]) : null,
      );
    default:
      if (route.startsWith('/sos')) {
        push(const AdminShell(initialIndex: 2));
      } else {
        push(const NotificationsScreen());
      }
  }
}

/// Push while the app is open: a popup in the same style as our other
/// popups (green), with "View" to open it.
void showPushBanner(Map<String, dynamic> data) {
  final ctx = appNavigatorKey.currentContext;
  if (ctx == null) return;
  final messenger = ScaffoldMessenger.maybeOf(ctx);
  if (messenger == null) return;
  final title = data['title']?.toString() ?? 'NexRide';
  final body = data['body']?.toString() ?? '';
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(
              Icons.notifications_active_rounded,
              color: Colors.white,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (body.isNotEmpty)
                    Text(
                      body,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12.5,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        action: SnackBarAction(
          label: 'View',
          textColor: Colors.white,
          onPressed: () => openPushTarget(data),
        ),
        backgroundColor: const Color(0xFF15803D),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
}
