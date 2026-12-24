import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/push/push_service.dart';
import '../../../core/theme/nexride_ui.dart';
import '../../../core/widgets/nx_snackbar.dart';
import '../../safety/emergency_contact.dart';
import 'gender_required_screen.dart';
import 'login_screen.dart';

/// Suspended / banned account (item 52 · Part 6). From my_account_status().
class AccountBlock {
  const AccountBlock(this.status, this.reason, this.endsAt);

  /// 'suspended' | 'banned'
  final String status;
  final String reason;
  final DateTime? endsAt;

  bool get banned => status == 'banned';

  /// null = not blocked (or the check failed: never lock out on a blip).
  static Future<AccountBlock?> load() async {
    try {
      final r = await Supabase.instance.client.rpc('my_account_status');
      final m = Map<String, dynamic>.from(r as Map);
      final s = m['status']?.toString() ?? 'active';
      if (s != 'suspended' && s != 'banned') return null;
      return AccountBlock(
        s,
        m['reason']?.toString() ?? '',
        DateTime.tryParse(m['ends_at']?.toString() ?? '')?.toLocal(),
      );
    } catch (e) {
      debugPrint('Account status: $e');
      return null;
    }
  }
}

/// Red screen: "Account Suspended" (with the end date) or "Account Banned".
/// Back does nothing. SOS emergency calls stay available.
class AccountStatusScreen extends StatefulWidget {
  const AccountStatusScreen({super.key, this.block});

  final AccountBlock? block;

  @override
  State<AccountStatusScreen> createState() => _AccountStatusScreenState();
}

class _AccountStatusScreenState extends State<AccountStatusScreen> {
  AccountBlock? _b;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _b = widget.block;
    if (_b == null) _check();
  }

  Future<void> _check() async {
    setState(() => _loading = true);
    final b = await AccountBlock.load();
    if (!mounted) return;
    setState(() {
      _b = b;
      _loading = false;
    });
    if (b == null) {
      nxSuccess(context, 'Your Account is Active Again.');
      await openHomeAfterSignIn(context);
    }
  }

  Future<void> _logout() async {
    await PushService.instance.unregister();
    await Supabase.instance.client.auth.signOut();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  String _when(DateTime d) {
    final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    final m = d.minute.toString().padLeft(2, '0');
    return '${d.day} ${_months[d.month - 1]} ${d.year}, $h:$m ${d.hour < 12 ? 'AM' : 'PM'}';
  }

  @override
  Widget build(BuildContext context) {
    final b = _b;
    final banned = b?.banned ?? false;
    return PopScope(
      canPop: false,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: const Color(0xFF991B1B),
          body: SafeArea(
            child: b == null
                ? const Center(child: CircularProgressIndicator(color: Colors.white))
                : ListView(
                    padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
                    children: [
                      Icon(
                        banned ? Icons.block_rounded : Icons.pause_circle_filled_rounded,
                        size: 72,
                        color: Colors.white,
                      ),
                      const SizedBox(height: 18),
                      Text(
                        banned ? 'Account Banned' : 'Account Suspended',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: Colors.white),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        banned
                            ? 'Your NexRide account is blocked. You can\'t book or offer rides.'
                            : 'You can\'t book or offer rides until ${b.endsAt == null ? 'the suspension ends' : _when(b.endsAt!)}.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 15, color: Color(0xFFFEE2E2), height: 1.5),
                      ),
                      const SizedBox(height: 22),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Reason',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Nx.muted)),
                            const SizedBox(height: 4),
                            Text(b.reason.isEmpty ? '-' : b.reason,
                                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Nx.ink)),
                            if (!banned && b.endsAt != null) ...[
                              const SizedBox(height: 12),
                              const Text('Ends',
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Nx.muted)),
                              const SizedBox(height: 4),
                              Text(_when(b.endsAt!),
                                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Nx.ink)),
                              const SizedBox(height: 8),
                              const Text(
                                'Your Eco Badge is held one level lower for 30 days.',
                                style: TextStyle(fontSize: 13, color: Nx.subtle),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'If you think this is a mistake, contact NexRide Admin through your UPSI email.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, color: Color(0xFFFEE2E2), height: 1.5),
                      ),
                      const SizedBox(height: 24),
                      if (!banned)
                        ElevatedButton(
                          onPressed: _loading ? null : _check,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: const Color(0xFF991B1B),
                            minimumSize: const Size.fromHeight(50),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          child: Text(_loading ? 'Checking…' : 'Check Again',
                              style: const TextStyle(fontWeight: FontWeight.w800)),
                        ),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: () => startSos(context),
                        icon: const Icon(Icons.sos_rounded),
                        label: const Text('Emergency Help'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white),
                          minimumSize: const Size.fromHeight(48),
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextButton(
                        onPressed: _logout,
                        style: TextButton.styleFrom(foregroundColor: Colors.white),
                        child: const Text('Log Out', style: TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
