import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Bumped after any rating is saved, and when Activity is opened, so My
/// bookings / My rides re-read their "Rated ★ 5" state straight away.
final ratingsChanged = ValueNotifier<int>(0);

/// Two-way ratings after a completed ride (within 7 days, anonymous).
class RatingService {
  RatingService({SupabaseClient? client})
    : _supabase = client ?? Supabase.instance.client;

  final SupabaseClient _supabase;

  static const driverGoodTags = [
    'On time',
    'Safe driving',
    'Friendly',
    'Clean car',
    'Good music',
  ];
  static const driverBadTags = [
    'Late',
    'Unsafe driving',
    'Rude',
    'Did not show up',
  ];
  static const riderTags = ['On time', 'Polite', 'Ready at pickup'];

  String get _me {
    final id = _supabase.auth.currentUser?.id;
    if (id == null) throw const AuthException('Please sign in again.');
    return id;
  }

  /// People I already rated on this ride (their user ids).
  Future<Set<String>> alreadyRated(String rideId) async {
    final rows = await _supabase
        .from('ratings')
        .select('ratee_id')
        .eq('ride_id', rideId)
        .eq('rater_id', _me);
    return rows.map((r) => r['ratee_id'].toString()).toSet();
  }

  Future<void> rate({
    required String rideId,
    required String rateeId,
    required int stars,
    List<String> tags = const [],
    String? comment,
  }) async {
    await _supabase.from('ratings').insert({
      'ride_id': rideId,
      'rater_id': _me,
      'ratee_id': rateeId,
      'stars': stars,
      'tags': tags,
      if (comment != null && comment.trim().isNotEmpty)
        'comment': comment.trim(),
    });
  }

  /// Stars I gave on each of these rides: ride id → ratee id → stars.
  Future<Map<String, Map<String, int>>> myRatingsFor(List<String> rideIds) async {
    final out = <String, Map<String, int>>{};
    if (rideIds.isEmpty || _supabase.auth.currentUser == null) return out;
    final rows = await _supabase
        .from('ratings')
        .select('ride_id, ratee_id, stars')
        .eq('rater_id', _me)
        .inFilter('ride_id', rideIds);
    for (final r in rows) {
      out.putIfAbsent(r['ride_id'].toString(), () => {})[r['ratee_id'].toString()] =
          (r['stars'] as num?)?.toInt() ?? 0;
    }
    return out;
  }

  /// Several ratings in one go (one request: all are saved or none).
  Future<void> rateMany({
    required String rideId,
    required List<({String rateeId, int stars, List<String> tags})> items,
  }) async {
    if (items.isEmpty) return;
    await _supabase.from('ratings').insert([
      for (final i in items)
        {
          'ride_id': rideId,
          'rater_id': _me,
          'ratee_id': i.rateeId,
          'stars': i.stars,
          'tags': i.tags,
        },
    ]);
  }

  /// Accepted riders on one of my rides (for "Rate your riders").
  Future<List<Map<String, dynamic>>> ridersOf(String rideId) async {
    final rows = await _supabase
        .from('bookings')
        .select('passenger_id')
        .eq('ride_id', rideId)
        .inFilter('status', ['accepted', 'completed']);
    final ids = rows.map((r) => r['passenger_id'].toString()).toSet().toList();
    if (ids.isEmpty) return [];
    final profiles = await _supabase
        .from('profiles')
        .select('id, full_name, gender')
        .inFilter('id', ids);
    return List<Map<String, dynamic>>.from(profiles);
  }

  /// Reviews about a user in one role. Falls back to all reviews if the
  /// role-split function hasn't been added in Supabase yet.
  Future<List<Map<String, dynamic>>> reviews(
    String userId, {
    required bool asDriver,
  }) async {
    try {
      final rows = await _supabase.rpc(
        'get_reviews_by_role',
        params: {'p_user_id': userId, 'p_as_driver': asDriver},
      );
      return List<Map<String, dynamic>>.from(rows as List);
    } catch (_) {
      final rows = await _supabase.rpc(
        'get_reviews',
        params: {'p_user_id': userId},
      );
      return List<Map<String, dynamic>>.from(rows as List);
    }
  }

  /// true if the ride ended less than 7 days ago.
  static bool withinRatingWindow(Map<String, dynamic> ride) {
    final done = DateTime.tryParse(
      (ride['completed_at'] ?? ride['departure_time'])?.toString() ?? '',
    );
    if (done == null) return false;
    return DateTime.now().difference(done.toLocal()).inDays < 7;
  }
}
