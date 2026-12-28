import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// All admin actions go through Supabase functions that check the admin role.
class AdminService {
  AdminService({SupabaseClient? client})
    : _supabase = client ?? Supabase.instance.client;

  final SupabaseClient _supabase;

  Future<bool> isAdmin() async {
    final id = _supabase.auth.currentUser?.id;
    if (id == null) return false;
    final p = await _supabase
        .from('profiles')
        .select('role')
        .eq('id', id)
        .maybeSingle();
    return p?['role'] == 'admin';
  }

  /// The signed-in admin's name, for the Account page.
  Future<String> myName() async {
    final user = _supabase.auth.currentUser;
    if (user == null) return 'Admin';
    try {
      final p = await _supabase
          .from('profiles')
          .select('full_name')
          .eq('id', user.id)
          .maybeSingle();
      final n = p?['full_name']?.toString().trim() ?? '';
      if (n.isNotEmpty) return n;
    } catch (_) {}
    return 'Admin';
  }

  /// Average people per completed trip in the last 7 days
  /// (driver + accepted riders). Null if there are no trips or no access.
  Future<double?> avgPeopleWeek() async => (await weekRides(0))?.avg;

  /// Completed rides in one 7-day window.
  /// weeksAgo 0 = last 7 days, 1 = the 7 days before that.
  /// avg = people per trip (driver + accepted riders). Null if no access.
  Future<({int rides, double? avg})?> weekRides(int weeksAgo) async {
    try {
      final to = DateTime.now().subtract(Duration(days: 7 * weeksAgo));
      final from = to.subtract(const Duration(days: 7));
      final rows = await _supabase
          .from('rides')
          .select('id, bookings(status)')
          .eq('status', 'completed')
          .gte('departure_time', from.toUtc().toIso8601String())
          .lt('departure_time', to.toUtc().toIso8601String());
      final list = rows as List;
      if (list.isEmpty) return (rides: 0, avg: null);
      var people = 0;
      for (final r in list) {
        final b = (r['bookings'] as List?) ?? const [];
        people += 1 + b.where((x) => x['status'] == 'accepted').length;
      }
      return (rides: list.length, avg: people / list.length);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> stats() async {
    final r = await _supabase.rpc('admin_stats');
    return r == null ? {} : Map<String, dynamic>.from(r as Map);
  }

  Future<List<Map<String, dynamic>>> verifications(String status) async {
    final rows = await _supabase.rpc(
      'admin_list_verifications',
      params: {'p_status': status},
    );
    return List<Map<String, dynamic>>.from(rows as List);
  }

  /// Adds a row to the activity log (supabase/migrations/
  /// 2026_12_24_settings_activity_log.sql). Never blocks the action itself.
  Future<void> logActivity(
    String type,
    String action, {
    String? targetType,
    String? targetId,
    Map<String, dynamic>? details,
  }) async {
    try {
      await _supabase.rpc(
        'log_activity',
        params: {
          'p_type': type,
          'p_action': action,
          'p_target_type': targetType,
          'p_target_id': targetId,
          'p_details': details ?? <String, dynamic>{},
        },
      );
    } catch (e) {
      debugPrint('log_activity: $e');
    }
  }

  /// [who] = the driver's name, only for the activity log.
  Future<void> reviewVerification(
    String id, {
    required bool approve,
    String? title,
    String? reason,
    String? who,
  }) async {
    await _supabase.rpc(
      'admin_review_verification',
      params: {
        'p_id': id,
        'p_approve': approve,
        'p_title': title,
        'p_reason': reason,
      },
    );
    final name = _who(who, 'a driver');
    await logActivity(
      'driver',
      approve
          ? 'Approved driver verification for $name'
          : 'Rejected driver verification for $name'
                '${(title ?? '').trim().isEmpty ? '' : ' · ${title!.trim()}'}',
      targetType: 'driver_verification',
      targetId: id,
      details: {'approved': approve, 'reason_title': ?title},
    );
  }

  static String _who(String? who, String fallback) {
    final w = (who ?? '').trim();
    return w.isEmpty ? fallback : w;
  }

  Future<List<Map<String, dynamic>>> reports() async {
    final rows = await _supabase.rpc('admin_list_reports');
    return List<Map<String, dynamic>>.from(rows as List);
  }

  Future<Map<String, dynamic>> userSummary(String userId) async {
    final r = await _supabase.rpc(
      'admin_user_summary',
      params: {'p_user': userId},
    );
    return r == null ? {} : Map<String, dynamic>.from(r as Map);
  }

  /// Extra facts for the web report panel: passengers on the ride and the
  /// reported user's ride count (supabase/migrations/2026_12_12_c_*.sql).
  Future<Map<String, dynamic>> reportExtra(String reportId) async {
    try {
      final r = await _supabase.rpc(
        'admin_report_extra',
        params: {'p_report_id': reportId},
      );
      return r == null ? {} : Map<String, dynamic>.from(r as Map);
    } catch (_) {
      return {};
    }
  }

  /// Sends the admin's optional note with the decision as a notification.
  Future<void> reportNote(String reportId, String action, String note) async {
    await _supabase.rpc(
      'admin_report_note',
      params: {'p_report_id': reportId, 'p_action': action, 'p_note': note},
    );
  }

  /// action: dismissed | warned | suspended. days null = permanent (suspend only).
  /// [who] = the reported user's name, only for the activity log.
  Future<void> resolveReport(
    String reportId,
    String action, {
    int? days,
    String? who,
  }) async {
    await _supabase.rpc(
      'admin_resolve_report',
      params: {'p_report_id': reportId, 'p_action': action, 'p_days': days},
    );
    final name = _who(who, 'the reported user');
    await logActivity(
      'account',
      switch (action) {
        'dismissed' => 'Dismissed a report about $name',
        'warned' => 'Warned $name (report resolved)',
        _ =>
          'Suspended $name ${days == null ? 'permanently' : 'for $days days'} '
              '(report resolved)',
      },
      targetType: 'report',
      targetId: reportId,
      details: {'decision': action, 'days': ?days},
    );
  }

  /// Item 54: send to one group ('all' | 'pax' | 'drv'). The server saves a
  /// notification for each user (pushed by the notifications trigger) and
  /// writes the Activity Log entry itself.
  Future<int> announceTo(String title, String message, String audience) async {
    try {
      final n = await _supabase.rpc(
        'admin_announce_to',
        params: {'p_title': title, 'p_message': message, 'p_audience': audience},
      );
      return (n as num?)?.toInt() ?? 0;
    } on PostgrestException catch (e) {
      // Before 2026_12_26_d runs: the old send-to-everyone path.
      if (audience == 'all' && e.code == 'PGRST202') return announce(title, message);
      rethrow;
    }
  }

  Future<int> announce(String title, String message) async {
    final n = await _supabase.rpc(
      'admin_announce',
      params: {'p_title': title, 'p_message': message},
    );
    final sent = (n as num?)?.toInt() ?? 0;
    await logActivity(
      'account',
      'Sent announcement "${title.trim()}" to $sent students',
      targetType: 'announcement',
      details: {'title': title.trim(), 'sent_to': sent},
    );
    return sent;
  }

  /// Geran path and car owner details for one verification
  /// (supabase/vehicle_ownership.sql). null = not available.
  Future<Map<String, dynamic>?> vehicleOwnership(String verificationId) async {
    try {
      final rows = await _supabase.rpc(
        'admin_get_vehicle_ownership',
        params: {'p_id': verificationId},
      );
      final list = rows as List;
      return list.isEmpty ? null : Map<String, dynamic>.from(list.first);
    } catch (_) {
      return null;
    }
  }

  /// Temporary link to a private document in the "verifications" bucket.
  /// Driver's face photo (Cloudinary URL) for a verification request.
  Future<String?> facePhotoUrl(Map<String, dynamic> v) async {
    final direct = v['face_photo_url']?.toString().trim() ?? '';
    if (direct.isNotEmpty) return direct;
    try {
      final r = await _supabase.rpc(
        'admin_get_face_photo',
        params: {'p_id': v['id']},
      );
      final url = r?.toString().trim() ?? '';
      return url.isEmpty ? null : url;
    } catch (_) {
      return null;
    }
  }

  Future<String?> docUrl(String? path) async {
    if (path == null || path.isEmpty) return null;
    try {
      return await _supabase.storage
          .from('verifications')
          .createSignedUrl(path, 60 * 30);
    } catch (_) {
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> locations() async {
    final rows = await _supabase
        .from('campus_locations')
        .select() // all columns, incl. is_active once the item 54 SQL ran
        .order('campus')
        .order('location_name');
    return List<Map<String, dynamic>>.from(rows);
  }

  /// Add a place (id null) or edit one. Returns the saved row.
  ///
  /// The name is trimmed with single spaces, the code uppercased and the
  /// area always one of KSAS / KSAJS / OTHER, so the place shows up in every
  /// picker. When a place is renamed, its old name is kept as an alias so
  /// students searching the old name still find it.
  Future<Map<String, dynamic>> saveLocation({
    String? id,
    required String campus,
    required String name,
    String? code,
    required double lat,
    required double lng,
    List<String>? aliases,
    bool? isActive,
  }) async {
    final area = campus.trim().toUpperCase();
    final cleanName = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    final cleanCode = (code ?? '').trim().replaceAll(RegExp(r'\s+'), '').toUpperCase();
    final data = <String, dynamic>{
      'campus': (area == 'KSAS' || area == 'KSAJS') ? area : 'OTHER',
      'location_name': cleanName,
      'location_code': cleanCode.isEmpty ? null : cleanCode,
      'latitude': lat,
      'longitude': lng,
      // "Also Known As": trimmed, no empties, no repeats (any case).
      if (aliases != null)
        'aliases': <String>{
          for (final a in aliases)
            if (a.trim().isNotEmpty) a.trim().replaceAll(RegExp(r'\s+'), ' '),
        }.toList(),
      'is_active': ?isActive,
    };
    const cols = '*'; // works before and after the item 54 SQL

    if (id == null) {
      data['created_by'] = _supabase.auth.currentUser?.id;
      final row = await _supabase
          .from('campus_locations')
          .insert(data)
          .select(cols)
          .single();
      await logActivity(
        'place',
        'Added location $cleanName',
        targetType: 'location',
        targetId: row['id']?.toString(),
        details: {'area': data['campus']},
      );
      return Map<String, dynamic>.from(row);
    }

    // Renamed: keep the old name searchable (only when aliases is a list).
    try {
      final before = await _supabase
          .from('campus_locations')
          .select('location_name, aliases')
          .eq('id', id)
          .maybeSingle();
      final oldName = before?['location_name']?.toString().trim() ?? '';
      final current = data['aliases'] ?? before?['aliases'];
      if (oldName.isNotEmpty &&
          oldName.toLowerCase() != cleanName.toLowerCase() &&
          current is List) {
        final list = [for (final a in current) a.toString()];
        if (!list.any((a) => a.toLowerCase() == oldName.toLowerCase())) {
          data['aliases'] = [...list, oldName];
        }
      }
    } catch (_) {
      // Aliases are a bonus; never block the save.
    }

    List rows;
    try {
      rows = await _supabase
          .from('campus_locations')
          .update(data)
          .eq('id', id)
          .select(cols);
    } on PostgrestException {
      if (!data.containsKey('aliases') && !data.containsKey('is_active')) rethrow;
      // Save the place even before the item 54 SQL (no is_active / aliases).
      data.remove('aliases');
      data.remove('is_active');
      rows = await _supabase
          .from('campus_locations')
          .update(data)
          .eq('id', id)
          .select(cols);
    }
    if (rows.isEmpty) {
      throw 'No permission to edit places. Run the admin locations SQL.';
    }
    await logActivity(
      'place',
      'Edited location $cleanName',
      targetType: 'location',
      targetId: id,
      details: {'area': data['campus']},
    );
    return Map<String, dynamic>.from(rows.first as Map);
  }

  /// How many pickup places there are. Null if it could not load.
  Future<int?> countLocations() async {
    try {
      final rows = await _supabase.from('campus_locations').select('id');
      return (rows as List).length;
    } catch (_) {
      return null;
    }
  }

  /// [name] = the place's name, only for the activity log.
  Future<void> deleteLocation(String id, {String? name}) async {
    await _supabase.from('campus_locations').delete().eq('id', id);
    await logActivity(
      'place',
      'Deleted location ${_who(name, '#$id')}',
      targetType: 'location',
      targetId: id,
    );
  }

  /// SOS alerts with student, ride, driver and car. status: active | handled
  /// Safety Alerts: a cancellation left one male and one female in a car.
  Future<List<Map<String, dynamic>>> safetyAlerts() async {
    final res = await _supabase.rpc('admin_list_safety_alerts');
    return (res as List? ?? const [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  Future<void> reviewSafetyAlert(String id) =>
      _supabase.rpc('admin_review_safety_alert', params: {'p_id': id});

  Future<List<Map<String, dynamic>>> listSos({String status = 'active'}) async {
    final r = await _supabase.rpc(
      'admin_list_sos',
      params: {'p_status': status},
    );
    if (r == null) return [];
    return (r as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  /// [who] = the student who sent the SOS, only for the activity log.
  Future<void> handleSos(String id, String note, {String? who}) async {
    await _supabase.rpc(
      'admin_handle_sos',
      params: {'p_id': id, 'p_note': note},
    );
    await logActivity(
      'sos',
      'Handled SOS alert from ${_who(who, 'a student')}',
      targetType: 'sos_alert',
      targetId: id,
      details: {'note': note},
    );
  }
}

/// "3 min ago", "3 hours ago", "Yesterday", "3 days ago"
String adminAgo(dynamic value) {
  final t = DateTime.tryParse(value?.toString() ?? '')?.toLocal();
  if (t == null) return '';
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 60) return '${d.inMinutes < 1 ? 1 : d.inMinutes} min ago';
  if (d.inHours < 24) {
    return '${d.inHours} hour${d.inHours == 1 ? '' : 's'} ago';
  }
  if (d.inDays == 1) return 'Yesterday';
  return '${d.inDays} days ago';
}

String adminDate(dynamic value) {
  final t = DateTime.tryParse(value?.toString() ?? '')?.toLocal();
  if (t == null) return '';
  const m = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${t.day} ${m[t.month - 1]}';
}

/// Matric number from a UPSI email, e.g. d20231012345@siswa.upsi.edu.my → D20231012345
String matricFromEmail(String? email) {
  if (email == null || !email.contains('@')) return '';
  return email.split('@').first.toUpperCase();
}
