import '../../payments/screens/driver_wallet_screen.dart';
import 'package:flutter/material.dart';
import '../../help/faq_rules.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/push/push_service.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_icons.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../../authentication/screens/login_screen.dart';
import '../../drivers/screens/vehicle_management_screen.dart';
import '../../payments/screens/payment_methods_screen.dart';
import '../../ratings/screens/reviews_screen.dart';
import '../../safety/emergency_contact.dart';
import '../../sustainability/screens/eco_driver_badge_screen.dart';
import '../../sustainability/widgets/eco_icon.dart';
import '../../sustainability/widgets/eco_verified_badge.dart';
import '../../verification/verification_entry.dart';
import '../../notifications/screens/notification_settings_screen.dart';
import 'edit_profile_screen.dart';
import 'ride_preferences_screen.dart';

/// Profile tab: account, activity, support.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, this.onOpenActivity});

  /// Switch to the Activity tab: 0 = As rider, 1 = As driver.
  final ValueChanged<int>? onOpenActivity;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _supabase = Supabase.instance.client;

  bool _loading = true;
  Map<String, dynamic>? _profile;
  int _ridesTaken = 0;
  int _ridesDriven = 0;
  double? _avg;
  int _ratingCount = 0;
  int _vehicles = 0;
  String _payText = 'Not set yet';
  String? _verifyStatus; // pending | approved | rejected | null
  String? _licenceYear;
  EmergencyContact? _contact;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _loadContact() async {
    try {
      final c = await loadEmergencyContact(refresh: true);
      if (mounted) setState(() => _contact = c);
    } catch (_) {}
  }

  /// Changes on every reload so the eco medal reads the latest level.
  int _ecoReload = 0;

  Future<void> _load() async {
    final me = _supabase.auth.currentUser?.id;
    if (me == null) return;
    EcoMedalAvatar.forget(me);
    if (mounted) setState(() => _ecoReload++);
    _loadContact();
    try {
      final profile = await _supabase
          .from('profiles')
          .select('id, full_name, avatar_url, gender, is_verified_driver, role')
          .eq('id', me)
          .maybeSingle();

      int taken = 0, driven = 0, vehicles = 0, count = 0;
      double? avg;
      String pay = 'Not set yet';
      String? verify;
      String? licenceYear;

      try {
        final b = await _supabase
            .from('bookings')
            .select('id, rides!inner(status)')
            .eq('passenger_id', me)
            .eq('status', 'accepted')
            .eq('rides.status', 'completed');
        taken = (b as List).length;
      } catch (_) {}
      try {
        final r = await _supabase
            .from('rides')
            .select('id')
            .eq('driver_id', me)
            .eq('status', 'completed');
        driven = (r as List).length;
      } catch (_) {}
      try {
        final s = await _supabase
            .from('rating_summary')
            .select('avg_stars, rating_count')
            .eq('user_id', me)
            .maybeSingle();
        avg = (s?['avg_stars'] as num?)?.toDouble();
        count = (s?['rating_count'] as num?)?.toInt() ?? 0;
      } catch (_) {}
      try {
        final v = await _supabase
            .from('vehicles')
            .select('id')
            .eq('owner_id', me);
        vehicles = (v as List).length;
      } catch (_) {}
      try {
        final p = await _supabase
            .from('driver_payment_methods')
            .select('duitnow_qr_path, accepts_cash')
            .eq('driver_id', me)
            .maybeSingle();
        final qr = p?['duitnow_qr_path'] != null;
        final cash = p == null || p['accepts_cash'] != false;
        pay = [if (qr) 'DuitNow QR', if (cash) 'Cash'].join(' · ');
        if (pay.isEmpty) pay = 'Not set yet';
      } catch (_) {}
      try {
        final d = await _supabase
            .from('driver_verifications')
            .select('status, licence_expiry')
            .eq('user_id', me)
            .order('created_at', ascending: false)
            .limit(1);
        if ((d as List).isNotEmpty) {
          verify = d.first['status']?.toString();
          licenceYear = d.first['licence_expiry']?.toString().split('-').first;
        }
      } catch (_) {}

      if (!mounted) return;
      setState(() {
        _profile = profile;
        _ridesTaken = taken;
        _ridesDriven = driven;
        _avg = avg;
        _ratingCount = count;
        _vehicles = vehicles;
        _payText = pay;
        _verifyStatus = verify;
        _licenceYear = licenceYear;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  /// Driver Wallet is only for drivers whose verification is Approved.
  bool get _isApprovedDriver =>
      _profile?['is_verified_driver'] == true && _verifyStatus == 'approved';

  /// Header icon and the "Driver Wallet" row open the same page.
  Future<void> _openWallet() => _push(const DriverWalletScreen());

  Future<void> _push(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
    if (mounted) _load();
  }

  Future<void> _editProfile() async {
    final result = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute(
        builder: (_) => EditProfileScreen(
          currentName: _name,
          currentAvatarUrl: _profile?['avatar_url']?.toString(),
        ),
      ),
    );
    if (result != null && mounted) {
      await _load();
      if (mounted) nxSuccess(context, 'Profile updated successfully.');
    }
  }

  Future<void> _logout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Log out?'),
        content: const Text('You will need to sign in again to use NexRide.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: Nx.red),
            child: const Text('Log out'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await PushService.instance.unregister();
    await _supabase.auth.signOut();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (_) => false,
    );
  }

  void _help() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => const SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 20, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Help & safety',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: Nx.ink,
                ),
              ),
              SizedBox(height: 12),
              _HelpLine(
                Icons.verified_user_outlined,
                'Only verified UPSI drivers can offer rides.',
              ),
              _HelpLine(
                Icons.chat_bubble_outline_rounded,
                'Keep chats in NexRide so there is a record.',
              ),
              _HelpLine(
                Icons.near_me_outlined,
                'Share your trip and use SOS from the Track ride screen.',
              ),
              _HelpLine(
                Icons.payments_outlined,
                'Pay the driver directly. NexRide never holds money.',
              ),
              _HelpLine(
                Icons.flag_outlined,
                'Report problems from the rating screen or payments screen.',
              ),
              _HelpLine(
                Icons.local_police_outlined,
                'In an emergency call 999 or UPSI security.',
              ),
            ],
          ),
        ),
      ),
    );
  }

  String get _name {
    final n = _profile?['full_name']?.toString().trim();
    if (n != null && n.isNotEmpty) return n;
    return _supabase.auth.currentUser?.userMetadata?['full_name']?.toString() ??
        'Student';
  }

  String get _verifyLine {
    if (_profile?['is_verified_driver'] == true) {
      return _licenceYear == null
          ? 'Verified driver'
          : 'Verified driver · Licence valid to $_licenceYear';
    }
    switch (_verifyStatus) {
      case 'pending':
        return 'Under review · usually 1–2 working days';
      case 'rejected':
        return 'Not approved · tap to see why';
      default:
        return 'Not verified · needed to offer rides';
    }
  }

  Color get _verifyColor {
    if (_profile?['is_verified_driver'] == true) return Nx.green;
    if (_verifyStatus == 'pending') return Nx.amber;
    if (_verifyStatus == 'rejected') return Nx.red;
    return Nx.muted;
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    final email = _supabase.auth.currentUser?.email ?? '';
    final isAdmin = _profile?['role'] == 'admin';

    return Scaffold(
      backgroundColor: Nx.page,
      body: RefreshIndicator(
        color: Nx.purple,
        onRefresh: _load,
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            Container(
              color: Nx.purple,
              padding: EdgeInsets.fromLTRB(20, top + 14, 20, 72),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Profile',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      if (_isApprovedDriver) ...[
                        Tooltip(
                          message: 'Driver Wallet',
                          child: Material(
                            color: Colors.white.withValues(alpha: 0.14),
                            shape: const CircleBorder(),
                            child: InkWell(
                              customBorder: const CircleBorder(),
                              onTap: _openWallet,
                              child: const SizedBox(
                                width: 44,
                                height: 44,
                                child: Icon(
                                  Icons.account_balance_wallet_outlined,
                                  color: Colors.white,
                                  size: 20,
                                  semanticLabel: 'Driver Wallet',
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Material(
                        color: Colors.white.withValues(alpha: 0.14),
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: _editProfile,
                          child: const SizedBox(
                            width: 44,
                            height: 44,
                            child: Icon(
                              Icons.edit_outlined,
                              color: Colors.white,
                              size: 20,
                              semanticLabel: 'Edit profile',
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Material(
                        color: Colors.white.withValues(alpha: 0.14),
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: _logout,
                          child: const SizedBox(
                            width: 44,
                            height: 44,
                            child: Icon(
                              Icons.logout_rounded,
                              color: Colors.white,
                              size: 20,
                              semanticLabel: 'Log out',
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      EcoMedalAvatar(
                        key: ValueKey('eco-$_ecoReload'),
                        driverId: _supabase.auth.currentUser?.id,
                        medalWidth: 30,
                        medalHeight: 36,
                        child: _avatar(),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    _name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 19,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                                EcoVerifiedBadge(
                                  driverId: _supabase.auth.currentUser?.id,
                                  size: 20,
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              email,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                color: Nx.onPurpleMuted,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Nx3d(NxIcons.shield, size: 15),
                                  const SizedBox(width: 4),
                                  Text(
                                    isAdmin ? 'NexRide Admin' : 'UPSI Student',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: Nx.purple,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Transform.translate(
              offset: const Offset(0, -48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        vertical: 16,
                        horizontal: 8,
                      ),
                      decoration: Nx.cardBox(),
                      child: IntrinsicHeight(
                        child: Row(
                          children: [
                            _stat('$_ridesTaken', 'Rides taken'),
                            const VerticalDivider(width: 1, color: Nx.line),
                            _stat('$_ridesDriven', 'Rides driven'),
                            const VerticalDivider(width: 1, color: Nx.line),
                            Expanded(
                              child: InkWell(
                                onTap: () => _push(const ReviewsScreen()),
                                child: Column(
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          _ratingCount >= 3 && _avg != null
                                              ? _avg!.toStringAsFixed(1)
                                              : 'New',
                                          style: const TextStyle(
                                            fontSize: 20,
                                            fontWeight: FontWeight.w800,
                                            color: Nx.ink,
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        const Icon(
                                          Icons.star_rounded,
                                          size: 18,
                                          color: Color(0xFFF59E0B),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    const Text(
                                      'Your rating',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Nx.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const NxSectionTitle('Account'),
                    const SizedBox(height: 10),
                    _group([
                      _row(
                        NxIcons.person,
                        Nx.purple,
                        Nx.purpleSoft,
                        'Edit profile',
                        'Name and photo',
                        _editProfile,
                      ),
                      _row(
                        NxIcons.shield,
                        Nx.green,
                        Nx.greenSoft,
                        'Driver verification',
                        _loading ? '…' : _verifyLine,
                        () async {
                          await openDriverVerification(context);
                          if (mounted) _load();
                        },
                        subColor: _verifyColor,
                      ),
                      _row(
                        NxIcons.car,
                        Nx.teal,
                        Nx.tealSoft,
                        'My vehicles',
                        _vehicles == 0
                            ? 'No vehicle yet'
                            : '$_vehicles vehicle${_vehicles == 1 ? '' : 's'} registered',
                        () => _push(const VehicleManagementScreen()),
                      ),
                      _row(
                        NxIcons.sliders,
                        Nx.pink,
                        const Color(0xFFFCE7F3),
                        'Ride preferences',
                        'Gender, women-only rides',
                        () => _push(const RidePreferencesScreen()),
                      ),
                      _row(
                        NxIcons.card,
                        Nx.green,
                        Nx.greenSoft,
                        'Payment methods',
                        _payText,
                        () => _push(const PaymentMethodsScreen()),
                      ),
                      if (_isApprovedDriver)
                        _row(
                          NxIcons.cash,
                          Nx.purple,
                          Nx.purpleSoft,
                          'Driver Wallet',
                          'Top Up · Commission history',
                          _openWallet,
                        ),
                      _row(
                        NxIcons.bell,
                        Nx.purple,
                        Nx.purpleSoft,
                        'Notifications',
                        'Bookings, messages, reminders',
                        () => _push(const NotificationSettingsScreen()),
                      ),
                    ]),
                    const SizedBox(height: 16),
                    const NxSectionTitle('Activity'),
                    const SizedBox(height: 10),
                    _group([
                      _row(
                        NxIcons.cal,
                        Nx.blue,
                        Nx.blueSoft,
                        'Activity · As passenger',
                        'Rides you booked',
                        () => widget.onOpenActivity?.call(0),
                      ),
                      _row(
                        NxIcons.steering,
                        Nx.teal,
                        Nx.tealSoft,
                        'Activity · As driver',
                        'Rides you offered',
                        () => widget.onOpenActivity?.call(1),
                      ),
                      _row(
                        NxIcons.star,
                        Nx.amber,
                        Nx.amberSoft,
                        'Ratings & reviews',
                        _ratingCount == 0
                            ? 'No ratings yet'
                            : '${_avg?.toStringAsFixed(1) ?? '-'} from $_ratingCount rating${_ratingCount == 1 ? '' : 's'}',
                        () => _push(const ReviewsScreen()),
                      ),
                      _row(
                        kEcoIconSvg,
                        Nx.green,
                        Nx.greenSoft,
                        'Eco Driver Badge',
                        'Fill your car, earn badges',
                        () => _push(const EcoDriverBadgeScreen()),
                      ),
                    ]),
                    if (isAdmin) ...[
                      const SizedBox(height: 16),
                      const NxSectionTitle('Admin'),
                      const SizedBox(height: 10),
                      _group([
                        _row(
                          NxIcons.shield,
                          Nx.purple,
                          Nx.purpleSoft,
                          'Admin dashboard',
                          'Verify drivers, handle reports',
                          () => openAdminDashboard(context),
                        ),
                      ]),
                    ],
                    const SizedBox(height: 16),
                    const NxSectionTitle('Support'),
                    const SizedBox(height: 10),
                    _group([
                      _row(
                        NxIcons.phone,
                        Nx.red,
                        Nx.redSoft,
                        'Emergency Contact',
                        _contact == null
                            ? 'Add who we alert when you press SOS'
                            : _contact!.summary,
                        () => _push(const EmergencyContactScreen()),
                      ),
                      _row(
                        NxIcons.question,
                        Nx.purple,
                        Nx.purpleSoft,
                        'FAQ & Rules',
                        'Driver Rules · Passenger Rules',
                        () => _push(const FaqRulesScreen()),
                      ),
                      _row(
                        NxIcons.question,
                        const Color(0xFF3F3F46),
                        const Color(0xFFF4F4F5),
                        'Help & safety',
                        null,
                        _help,
                      ),
                      _row(
                        NxIcons.logout,
                        Nx.red,
                        Nx.redSoft,
                        'Log out',
                        null,
                        _logout,
                        titleColor: Nx.red,
                      ),
                    ]),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _avatar() {
    final url = _profile?['avatar_url']?.toString();
    final initial = _name.isNotEmpty ? _name[0].toUpperCase() : 'S';
    return Container(
      width: 68,
      height: 68,
      decoration: const BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
      ),
      clipBehavior: Clip.antiAlias,
      alignment: Alignment.center,
      child: url != null && url.isNotEmpty
          ? Image.network(
              url,
              width: 68,
              height: 68,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Text(
                initial,
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  color: Nx.purple,
                ),
              ),
            )
          : Text(
              initial,
              style: const TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w800,
                color: Nx.purple,
              ),
            ),
    );
  }

  Widget _stat(String value, String label) => Expanded(
    child: Column(
      children: [
        Text(
          value,
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            color: Nx.ink,
          ),
        ),
        const SizedBox(height: 2),
        Text(label, style: const TextStyle(fontSize: 12, color: Nx.muted)),
      ],
    ),
  );

  Widget _group(List<Widget> rows) => Container(
    decoration: Nx.cardBox(),
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          rows[i],
          if (i < rows.length - 1) const Divider(height: 1, color: Nx.line),
        ],
      ],
    ),
  );

  Widget _row(
    String icon,
    Color color,
    Color bg,
    String title,
    String? sub,
    VoidCallback onTap, {
    Color? subColor,
    Color titleColor = Nx.ink,
  }) => Material(
    color: Colors.white,
    child: InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 60),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            NxIconTile(icon, background: bg, size: 38, iconSize: 28),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: titleColor,
                    ),
                  ),
                  if (sub != null)
                    Text(
                      sub,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: subColor ?? Nx.muted,
                        fontWeight: subColor != null
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, size: 18, color: Nx.faint),
          ],
        ),
      ),
    ),
  );
}

class _HelpLine extends StatelessWidget {
  const _HelpLine(this.icon, this.text);

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: Nx.purple),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 13.5,
                color: Nx.subtle,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
