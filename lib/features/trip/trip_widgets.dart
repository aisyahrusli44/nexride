import 'package:flutter/material.dart';

import '../../core/theme/nexride_ui.dart';
import '../../core/widgets/nx_snackbar.dart';
import '../payments/services/payment_service.dart';
import 'trip_service.dart';

/// White rounded card used on all trip screens.
class TripCard extends StatelessWidget {
  const TripCard({super.key, required this.child, this.padding = 16});

  final Widget child;
  final double padding;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: EdgeInsets.all(padding),
    decoration: Nx.cardBox(),
    child: child,
  );
}

/// Small grey caps label above a block, e.g. "BOOKING DETAILS".
class TripLabel extends StatelessWidget {
  const TripLabel(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text.toUpperCase(),
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
              color: Nx.muted,
            ),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

/// Label on the left, value on the right.
class TripRow extends StatelessWidget {
  const TripRow(
    this.label,
    this.value, {
    super.key,
    this.bold = false,
    this.color = Nx.ink,
  });

  final String label;
  final String value;
  final bool bold;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 13.5, color: Nx.muted)),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              color: color,
            ),
          ),
        ),
      ],
    ),
  );
}

/// Payment status chip: Paid (green) / Waiting (amber) / Not Paid (grey) /
/// Not Received (red).
class PayChip extends StatelessWidget {
  const PayChip(this.status, {super.key});

  final String? status;

  @override
  Widget build(BuildContext context) {
    final (text, paid, bad) = paymentState(status);
    final (fg, bg) = paid
        ? (Nx.green, Nx.greenSoft)
        : bad
        ? (Nx.red, Nx.redSoft)
        : text == 'Waiting'
        ? (Nx.amber, Nx.amberSoft)
        : (Nx.subtle, const Color(0xFFF4F4F5));
    return NxPill(text, color: fg, background: bg);
  }
}

/// On the Way · Arrived · Trip Started · At Destination
class TripTimeline extends StatelessWidget {
  const TripTimeline({super.key, required this.stage});

  final TripStage stage;

  static const _labels = ['On the Way', 'Arrived', 'Trip Started', 'At Destination'];

  @override
  Widget build(BuildContext context) {
    final reached = stage.step;
    return Semantics(
      label: 'Trip progress: ${reached == 0 ? 'Not started' : _labels[reached - 1]}',
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < 4; i++)
            Expanded(
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 3,
                          color: i == 0
                              ? Colors.transparent
                              : (i < reached ? Nx.purple : Nx.border),
                        ),
                      ),
                      Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: i < reached ? Nx.purple : Colors.white,
                          border: Border.all(
                            color: i < reached
                                ? Nx.purple
                                : (i == reached ? Nx.purple : Nx.border),
                            width: 2,
                          ),
                        ),
                        child: i < reached
                            ? const Icon(Icons.check_rounded, size: 14, color: Colors.white)
                            : null,
                      ),
                      Expanded(
                        child: Container(
                          height: 3,
                          color: i == 3
                              ? Colors.transparent
                              : (i + 1 < reached ? Nx.purple : Nx.border),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _labels[i],
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.2,
                      fontWeight: i < reached ? FontWeight.w700 : FontWeight.w500,
                      color: i < reached ? Nx.ink : Nx.muted,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// White bar over the map: coloured dot, "Live · …", "Updated 8 s ago".
class LiveBar extends StatelessWidget {
  const LiveBar({
    super.key,
    required this.dot,
    required this.title,
    required this.sub,
  });

  final Color dot;
  final String title;
  final String sub;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    elevation: 3,
    borderRadius: BorderRadius.circular(14),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: Row(
        children: [
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: Nx.ink,
                    ),
                  ),
                ),
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11.5, color: Nx.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// Round white map button (back, re-centre).
class MapRoundButton extends StatelessWidget {
  const MapRoundButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    shape: const CircleBorder(),
    elevation: 3,
    child: InkWell(
      customBorder: const CircleBorder(),
      onTap: onTap,
      child: SizedBox(
        width: 44,
        height: 44,
        child: Icon(icon, color: Nx.ink, size: 20, semanticLabel: label),
      ),
    ),
  );
}

/// Coloured info box (amber "Location Paused", green proximity hint).
class TripNotice extends StatelessWidget {
  const TripNotice({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    required this.color,
    required this.background,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String text;
  final Color color;
  final Color background;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: background,
    borderRadius: BorderRadius.circular(12),
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: color,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    text,
                    style: TextStyle(fontSize: 12.5, color: color, height: 1.35),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Small coloured action button (Chat / Call / Share Trip).
class TripAction extends StatelessWidget {
  const TripAction({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    required this.background,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final Color background;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: background,
    borderRadius: BorderRadius.circular(12),
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: SizedBox(
        height: 46,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Outlined secondary button, full width.
class TripOutlineButton extends StatelessWidget {
  const TripOutlineButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.danger = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final c = danger ? Nx.red : Nx.purple;
    return SizedBox(
      height: 50,
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: c,
          side: BorderSide(color: onPressed == null ? Nx.border : c, width: 1.5),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          textStyle: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
        ),
        icon: Icon(icon, size: 19),
        label: Text(label),
      ),
    );
  }
}

/// "Report a Problem": category + details → reports table.
Future<void> showReportProblemSheet(
  BuildContext context, {
  required String? rideId,
  String? bookingId,
  String? reportedUserId,
}) async {
  final details = TextEditingController();
  var category = 'other';
  var sending = false;
  // Keys map to reports.category; the 3 newer reasons keep an existing
  // category and start the details with their title (read by the admin).
  const cats = {
    'safety': 'Safety',
    'behaviour': 'Behaviour',
    'payment': 'Payment',
    'extra_money': 'Asked for Extra Money',
    'driver_no_show': 'Driver No-show',
    'other': 'Other',
  };
  String catOf(String k) => switch (k) {
        'extra_money' => 'payment',
        'driver_no_show' => 'other',
        _ => k,
      };
  String detailsOf(String k, String text) => switch (k) {
        'extra_money' => 'Asked for Extra Money: $text',
        'driver_no_show' => 'Driver No-show: $text',
        _ => text,
      };
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheet) => StatefulBuilder(
      builder: (sheet, set) => Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          22,
          16,
          16 + MediaQuery.of(sheet).viewInsets.bottom,
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Report a Problem',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Nx.ink),
              ),
              const SizedBox(height: 6),
              const Text(
                'The NexRide admin team reviews every report.',
                style: TextStyle(fontSize: 13.5, color: Nx.subtle),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final e in cats.entries)
                    ChoiceChip(
                      label: Text(e.value),
                      selected: category == e.key,
                      onSelected: (_) => set(() => category = e.key),
                      selectedColor: Nx.purpleSoft,
                      labelStyle: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: category == e.key ? Nx.purple : Nx.subtle,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: details,
                maxLines: 3,
                maxLength: 500,
                decoration: InputDecoration(
                  hintText: 'What happened?',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 8),
              ElevatedButton(
                style: nxPrimaryButton(),
                onPressed: sending
                    ? null
                    : () async {
                        set(() => sending = true);
                        try {
                          await PaymentService().reportIssue(
                            category: catOf(category),
                            reportedUserId: reportedUserId,
                            rideId: rideId,
                            bookingId: bookingId,
                            details: detailsOf(category, details.text.trim()),
                          );
                          if (sheet.mounted) Navigator.pop(sheet);
                          if (context.mounted) {
                            nxSuccess(context, 'Report sent successfully.');
                          }
                        } catch (e) {
                          debugPrint('Report failed: $e');
                          set(() => sending = false);
                          if (context.mounted) {
                            nxError(context, 'Report not sent. Please try again.');
                          }
                        }
                      },
                child: Text(sending ? 'Sending…' : 'Send Report'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  details.dispose();
}

/// Simple receipt sheet.
Future<void> showReceiptSheet(
  BuildContext context, {
  required List<(String, String)> lines,
  required String total,
}) => showModalBottomSheet<void>(
  context: context,
  backgroundColor: Colors.white,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
  ),
  builder: (sheet) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Receipt',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Nx.ink),
          ),
          const SizedBox(height: 12),
          for (final (k, v) in lines) TripRow(k, v),
          const Divider(height: 22),
          TripRow('Total', total, bold: true, color: Nx.teal),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => Navigator.pop(sheet),
            child: const Text('Close'),
          ),
        ],
      ),
    ),
  ),
);
