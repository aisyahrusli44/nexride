import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/admin/services/admin_service.dart';
import '../constants/upsi_contacts.dart';

/// Shared state for the web console: who is signed in, the counts shown in
/// the sidebar and the active SOS alerts. Reuses the mobile AdminService.
class AdminSession extends ChangeNotifier {
  AdminSession._();
  static final instance = AdminSession._();

  final service = AdminService();
  SupabaseClient get _db => Supabase.instance.client;

  bool? _isAdmin; // cached role check for the current user
  String? _checkedFor;

  String name = 'NexRide Admin';
  String email = '';
  DateTime? adminSince;
  Map<String, dynamic> stats = {};
  List<Map<String, dynamic>> sos = [];
  Timer? _timer;

  User? get user => _db.auth.currentUser;
  bool get signedIn => user != null;

  int get pending => (stats['pending_verifications'] as num?)?.toInt() ?? 0;
  int get openReports => (stats['open_reports'] as num?)?.toInt() ?? 0;
  int get urgentReports => (stats['urgent_reports'] as num?)?.toInt() ?? 0;
  int get students => (stats['students'] as num?)?.toInt() ?? 0;
  bool get hasNews => sos.isNotEmpty || pending > 0 || openReports > 0;

  /// Signed in with a UPSI email that has been verified.
  bool get verifiedUpsi {
    final u = user;
    return u != null && isUpsiEmail(u.email) && u.emailConfirmedAt != null;
  }

  /// True if the signed-in user has a verified @upsi.edu.my email and
  /// role = admin in profiles (same role check as the mobile admin).
  Future<bool> checkAdmin() async {
    final u = user;
    if (u == null || !verifiedUpsi) return false;
    if (_checkedFor == u.id && _isAdmin != null) return _isAdmin!;
    final ok = await service.isAdmin();
    _isAdmin = ok;
    _checkedFor = u.id;
    if (ok) await _start();
    return ok;
  }

  Future<void> _start() async {
    email = user?.email ?? '';
    try {
      final p = await _db
          .from('profiles')
          .select('full_name, created_at')
          .eq('id', user!.id)
          .maybeSingle();
      final n = p?['full_name']?.toString().trim() ?? '';
      name = n.isEmpty ? 'NexRide Admin' : n;
      adminSince = DateTime.tryParse(
        p?['created_at']?.toString() ?? user?.createdAt ?? '',
      )?.toLocal();
    } catch (_) {}
    await refresh();
    _timer?.cancel();
    // New SOS alerts and counts every 30 seconds, like the mobile dashboard.
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => refresh());
  }

  /// Reload sidebar counts and active SOS alerts.
  Future<void> refresh() async {
    if (!signedIn) return;
    try {
      stats = await service.stats();
    } catch (_) {}
    try {
      sos = await service.listSos();
    } catch (_) {}
    notifyListeners();
  }

  Future<void> signOut() async {
    _timer?.cancel();
    _isAdmin = null;
    _checkedFor = null;
    stats = {};
    sos = [];
    await _db.auth.signOut();
    notifyListeners();
  }

  /// Initials for avatars: "NexRide Admin" -> "NA".
  static String initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
    if (parts.isEmpty) return '?';
    final skip = {'bin', 'binti', 'a/l', 'a/p'};
    final words = parts.where((p) => !skip.contains(p.toLowerCase())).toList();
    final a = words.first[0];
    final b = words.length > 1 ? words[1][0] : '';
    return (a + b).toUpperCase();
  }
}
