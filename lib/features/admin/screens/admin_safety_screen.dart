import 'package:flutter/material.dart';

import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../services/admin_service.dart';
import 'admin_sos_screen.dart' show sosCar;

String _s(dynamic v) => v?.toString().trim() ?? '';

/// Mobile admin: Safety Alerts (a cancellation left one male and one female
/// in the car). Newest first. The trip is not blocked; Admin just checks.
class AdminSafetyAlertsScreen extends StatefulWidget {
  const AdminSafetyAlertsScreen({super.key});

  @override
  State<AdminSafetyAlertsScreen> createState() =>
      _AdminSafetyAlertsScreenState();
}

class _AdminSafetyAlertsScreenState extends State<AdminSafetyAlertsScreen> {
  final _service = AdminService();
  List<Map<String, dynamic>> _rows = [];
  bool _loading = true;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await _service.safetyAlerts();
      if (mounted) setState(() => _rows = r);
    } catch (e) {
      debugPrint('Safety alerts: $e');
      if (mounted) {
        showAppSnack(context, 'Could not load Safety Alerts.', success: false);
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _review(Map<String, dynamic> a) async {
    final id = a['id'].toString();
    setState(() => _busy.add(id));
    try {
      await _service.reviewSafetyAlert(id);
      await _load();
      if (mounted) showAppSnack(context, 'Safety Alert Marked as Reviewed.');
    } catch (e) {
      debugPrint('Review safety alert: $e');
      if (mounted) {
        showAppSnack(
          context,
          'Could not update the alert. Please try again.',
          success: false,
        );
      }
    }
    if (mounted) setState(() => _busy.remove(id));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Nx.page,
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: Nx.ink,
        elevation: 0,
        title: const Text(
          'Safety Alerts',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: Nx.purple))
          : RefreshIndicator(
              color: Nx.purple,
              onRefresh: _load,
              child: _rows.isEmpty
                  ? ListView(
                      children: const [
                        SizedBox(height: 120),
                        Center(
                          child: Text(
                            'No Safety Alerts. All good.',
                            style: TextStyle(fontSize: 14, color: Nx.muted),
                          ),
                        ),
                      ],
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: _rows.length + 1,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (_, i) => i == 0
                          ? const Text(
                              'A cancellation left one male and one female in '
                              'the car. The trip continues as normal.',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: Nx.subtle,
                                height: 1.4,
                              ),
                            )
                          : _card(_rows[i - 1]),
                    ),
            ),
    );
  }

  Widget _card(Map<String, dynamic> a) {
    final isNew = a['reviewed_at'] == null;
    final id = a['id'].toString();
    final dep = DateTime.tryParse(_s(a['departure_time']))?.toLocal();
    final loc = MaterialLocalizations.of(context);
    final when = dep == null
        ? ''
        : '${loc.formatMediumDate(dep)} · '
              '${loc.formatTimeOfDay(TimeOfDay.fromDateTime(dep))}';
    final car = sosCar(a);
    final status = switch (_s(a['cancel_status'])) {
      'no_show' => 'Marked No-show',
      'declined' => 'Declined',
      'removed' => 'Removed',
      'continued_alone' => 'Continued Alone (No Other Rides)',
      'start_backup' => 'Trip Started With 1 Male + 1 Female',
      _ => 'Cancelled',
    };
    String name(String k, String d) => _s(a[k]).isEmpty ? d : _s(a[k]);

    Widget line(String label, String value) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12.5, color: Nx.muted),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Nx.ink,
              ),
            ),
          ),
        ],
      ),
    );

    return Container(
      decoration: Nx.cardBox(),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.shield_outlined, color: Nx.red, size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '1 Male + 1 Female in Car',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: Nx.ink,
                  ),
                ),
              ),
              isNew
                  ? const NxPill('New', color: Nx.red, background: Nx.redSoft)
                  : const NxPill(
                      'Reviewed',
                      color: Nx.green,
                      background: Nx.greenSoft,
                    ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            adminAgo(a['created_at']),
            style: const TextStyle(fontSize: 12, color: Nx.muted),
          ),
          line(
            'Driver',
            '${name('driver_name', 'Driver')} · ${_s(a['driver_gender'])}',
          ),
          line(
            'Passenger',
            '${name('passenger_name', 'Passenger')} · ${_s(a['passenger_gender'])}',
          ),
          line('Pickup', name('pickup', '-')),
          line('Destination', name('destination', '-')),
          if (when.isNotEmpty) line('Date & Time', when),
          if (car.isNotEmpty) line('Car', car),
          line(
            'Cancelled',
            '${name('cancelled_name', 'A Passenger')} · $status',
          ),
          if (isNew) ...[
            const SizedBox(height: 12),
            SizedBox(
              height: 44,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Nx.purple,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: _busy.contains(id) ? null : () => _review(a),
                child: Text(
                  _busy.contains(id) ? 'Saving…' : 'Mark Reviewed',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
