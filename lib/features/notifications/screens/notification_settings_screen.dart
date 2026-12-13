import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/push/push_service.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../../core/widgets/nx_snackbar.dart';

/// Profile -> Notifications: which push notifications to get.
/// Saved in notification_prefs. Safety alerts can't be turned off.
class NotificationSettingsScreen extends StatefulWidget {
  const NotificationSettingsScreen({super.key});

  @override
  State<NotificationSettingsScreen> createState() =>
      _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState extends State<NotificationSettingsScreen>
    with WidgetsBindingObserver {
  final _db = Supabase.instance.client;
  bool _loading = true;
  bool _phoneAllowed = true;
  final Map<String, bool> _on = {
    'booking_updates': true,
    'new_messages': true,
    'ride_reminders': true,
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Back from phone Settings: check the permission again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkPhone();
  }

  Future<void> _checkPhone() async {
    final ok = await PushService.instance.permissionGranted();
    if (ok) await PushService.instance.register();
    if (mounted) setState(() => _phoneAllowed = ok);
  }

  Future<void> _load() async {
    await _checkPhone();
    try {
      final uid = _db.auth.currentUser?.id;
      if (uid != null) {
        final row = await _db
            .from('notification_prefs')
            .select('booking_updates, new_messages, ride_reminders')
            .eq('user_id', uid)
            .maybeSingle();
        if (row != null) {
          for (final k in _on.keys.toList()) {
            _on[k] = row[k] != false;
          }
        }
      }
    } catch (e) {
      debugPrint('Notification settings not loaded: $e');
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _set(String column, bool value) async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return;
    setState(() => _on[column] = value);
    try {
      await _db.from('notification_prefs').upsert({
        'user_id': uid,
        ..._on,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });
      if (mounted) showAppSnack(context, 'Notification settings saved.');
    } catch (e) {
      debugPrint('Notification settings not saved: $e');
      if (!mounted) return;
      setState(() => _on[column] = !value);
      showAppSnack(
        context,
        'Could not save. Please try again.',
        success: false,
      );
    }
  }

  Future<void> _turnOnPhone() async {
    final ok = await PushService.instance.requestPermission();
    if (!mounted) return;
    if (ok) {
      setState(() => _phoneAllowed = true);
      showAppSnack(context, 'Notifications turned on.');
    } else {
      // Blocked before: only phone Settings can turn it back on.
      await Geolocator.openAppSettings();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Nx.page,
      body: ListView(
        padding: EdgeInsets.zero,
        children: [
          const NxPageHeader(
            title: 'Notifications',
            subtitle: 'Choose what NexRide sends to your phone.',
          ),
          Transform.translate(
            offset: const Offset(0, -24),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _loading
                  ? Container(
                      height: 160,
                      decoration: Nx.cardBox(),
                      alignment: Alignment.center,
                      child: const CircularProgressIndicator(color: Nx.purple),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!_phoneAllowed) ...[
                          _phoneOff(),
                          const SizedBox(height: 14),
                        ],
                        _tile(
                          NxIcons.check,
                          Nx.greenSoft,
                          'Booking updates',
                          'Requests, accepted, declined, cancelled, payments',
                          _on['booking_updates']!,
                          (v) => _set('booking_updates', v),
                        ),
                        const SizedBox(height: 10),
                        _tile(
                          NxIcons.chat,
                          Nx.pinkSoft,
                          'New messages',
                          'Chats from your driver or passengers',
                          _on['new_messages']!,
                          (v) => _set('new_messages', v),
                        ),
                        const SizedBox(height: 10),
                        _tile(
                          NxIcons.clockAmber,
                          Nx.amberSoft,
                          'Ride reminders',
                          '15 minutes before, driver arrived, high demand',
                          _on['ride_reminders']!,
                          (v) => _set('ride_reminders', v),
                        ),
                        const SizedBox(height: 10),
                        _tile(
                          NxIcons.shield,
                          Nx.redSoft,
                          'Safety alerts',
                          'Always on, for your safety',
                          true,
                          null,
                        ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _phoneOff() => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Nx.amberSoft,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xFFF5DFA6)),
    ),
    child: Row(
      children: [
        const Nx3d(NxIcons.bell, size: 26),
        const SizedBox(width: 10),
        const Expanded(
          child: Text(
            'Notifications are off on this phone.',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Nx.amber,
            ),
          ),
        ),
        TextButton(
          onPressed: _turnOnPhone,
          style: TextButton.styleFrom(foregroundColor: Nx.purple),
          child: const Text(
            'Turn on',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );

  Widget _tile(
    String icon,
    Color bg,
    String title,
    String sub,
    bool value,
    ValueChanged<bool>? onChanged,
  ) => Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: const BorderSide(color: Nx.border),
    ),
    child: InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onChanged == null ? null : () => onChanged(!value),
      child: Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            NxIconTile(icon, background: bg),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: Nx.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    sub,
                    style: const TextStyle(fontSize: 12.5, color: Nx.muted),
                  ),
                ],
              ),
            ),
            Switch(
              value: value,
              onChanged: onChanged,
              activeThumbColor: Colors.white,
              activeTrackColor: Nx.purple,
            ),
          ],
        ),
      ),
    ),
  );
}
