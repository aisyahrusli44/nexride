import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/admin/services/admin_service.dart';
import '../constants/upsi_contacts.dart';
import '../../core/push/push_service.dart';
import 'admin_notifications.dart';
import 'admin_push.dart';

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

  /// Admin role already confirmed for this user (no network needed).
  bool get adminConfirmed =>
      _isAdmin == true && _checkedFor != null && _checkedFor == user?.id;

  /// Last data of each page, so going back to a page shows it at once and
  /// refreshes in the background. Cleared on sign out.
  final Map<String, Object?> cache = {};
  bool get signedIn => user != null;

  int get pending => (stats['pending_verifications'] as num?)?.toInt() ?? 0;

  /// Wallet commission summary (admin_commission_summary): this week,
  /// last week, rate, and top-ups waiting for review.
  Map<String, dynamic> commission = {};
  int get pendingTopups => (commission['pending_topups'] as num?)?.toInt() ?? 0;
  /// All reports from admin_list_reports, minus SOS rows (see [isSosReport]).
  /// The sidebar badge, the bell, the Dashboard and the Reports page all
  /// count from this one list, so they always agree.
  List<Map<String, dynamic>> reports = [];
  bool reportsLoaded = false;
  RealtimeChannel? _reportsChannel;

  /// Old SOS alerts that were saved in the reports table. They live on the
  /// SOS alerts page now and never count as reports.
  static bool isSosReport(Map<String, dynamic> r) {
    final details = r['details']?.toString().trim().toLowerCase() ?? '';
    final status = r['status']?.toString() ?? '';
    final category = r['category']?.toString() ?? '';
    return details.startsWith('sos alert') ||
        status == 'moved_to_sos' ||
        category == 'sos';
  }

  /// Same rule as the Reports page "Open" tab.
  static bool isOpenReport(Map<String, dynamic> r) =>
      !isSosReport(r) && r['status'] == 'open';

  List<Map<String, dynamic>> get openReportList =>
      reports.where(isOpenReport).toList();

  int get openReports => reportsLoaded
      ? openReportList.length
      : (stats['open_reports'] as num?)?.toInt() ?? 0;
  int get urgentReports => reportsLoaded
      ? openReportList.where((r) => r['urgent'] == true).length
      : (stats['urgent_reports'] as num?)?.toInt() ?? 0;

  /// Load the reports list (Reports page, badge, bell, Dashboard).
  Future<List<Map<String, dynamic>>> loadReports() async {
    final rows = await service.reports();
    reports = rows.where((r) => !isSosReport(r)).toList();
    reportsLoaded = true;
    notifyListeners();
    return reports;
  }

  /// Realtime: any change to the reports table reloads the counts at once.
  void _listenReports() {
    _reportsChannel?.unsubscribe();
    _reportsChannel = _db
        .channel('admin-reports')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'reports',
          callback: (_) => loadReports().catchError((_) => reports),
        )
        .subscribe();
  }
  /// Safety Alerts (admin_list_safety_alerts): a cancellation left one male
  /// and one female in a car. Badge = alerts not reviewed yet.
  List<Map<String, dynamic>> safetyAlerts = [];
  RealtimeChannel? _safetyChannel;
  int get newSafetyAlerts =>
      safetyAlerts.where((a) => a['reviewed_at'] == null).length;

  Future<List<Map<String, dynamic>>> loadSafetyAlerts() async {
    safetyAlerts = await service.safetyAlerts();
    notifyListeners();
    return safetyAlerts;
  }

  void _listenSafety() {
    _safetyChannel?.unsubscribe();
    _safetyChannel = _db
        .channel('admin-safety-alerts')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'safety_alerts',
          callback: (_) =>
              loadSafetyAlerts().catchError((_) => safetyAlerts),
        )
        .subscribe();
  }

  int get students => (stats['students'] as num?)?.toInt() ?? 0;
  bool get hasNews =>
      sos.isNotEmpty || pending > 0 || openReports > 0 || newSafetyAlerts > 0;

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
    if (ok) {
      notifyListeners(); // show the sidebar
      await _start();
    }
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
    _listenReports();
    _listenSafety();
    AdminNotifications.instance.start();
    AdminPush.instance.start();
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
    try {
      await loadReports();
    } catch (_) {}
    try {
      await loadSafetyAlerts();
    } catch (_) {}
    try {
      final c = await _db.rpc('admin_commission_summary');
      if (c is Map) commission = Map<String, dynamic>.from(c);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> signOut() async {
    await PushService.instance.unregister();
    _timer?.cancel();
    _reportsChannel?.unsubscribe();
    _reportsChannel = null;
    _safetyChannel?.unsubscribe();
    _safetyChannel = null;
    safetyAlerts = [];
    AdminNotifications.instance.stop();
    reports = [];
    reportsLoaded = false;
    _isAdmin = null;
    _checkedFor = null;
    stats = {};
    commission = {};
    sos = [];
    cache.clear();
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
