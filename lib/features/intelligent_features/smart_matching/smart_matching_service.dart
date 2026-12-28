import 'package:flutter/foundation.dart';
import '../../../core/services/time_rules.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/utils/fare.dart';
import '../../../core/utils/route_geo.dart';
import '../../../core/utils/text_format.dart';

/// Finds rides around the time a student wants to leave (± a time window),
/// ranks them by how close they are to that time, and adds driver details.
class SmartMatchingService {
  SmartMatchingService({SupabaseClient? client})
    : _supabase = client ?? Supabase.instance.client;

  final SupabaseClient _supabase;

  /// Booking closes this many minutes before departure.
  static const int bookingCutoffMinutes = 10;

  Future<List<Map<String, dynamic>>> findMatchingRides({
    required String pickupLocationId,
    required String destinationLocationId,
    required DateTime preferredDeparture,
    int timeWindowMinutes = 30,
  }) async {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) {
      throw const AuthException('Please sign in to find rides.');
    }

    final pickupId = pickupLocationId.trim();
    final destinationId = destinationLocationId.trim();
    debugPrint('SEARCH START pickup=$pickupId dest=$destinationId wanted=$preferredDeparture');
    if (pickupId.isEmpty || destinationId.isEmpty) {
      throw ArgumentError('Please select a valid pickup and destination.');
    }
    if (pickupId == destinationId) {
      throw ArgumentError('Pickup and destination must be different.');
    }

    // Fetch the whole chosen day on this route. Rides within the time window
    // are marked as best matches; the rest show as "Other rides" that day.
    final dayStart = DateTime(
      preferredDeparture.year,
      preferredDeparture.month,
      preferredDeparture.day,
    ).toUtc();
    final windowEnd = dayStart.add(const Duration(days: 1));

    // Never show rides that have already left.
    final nowUtc = DateTime.now().toUtc();
    final from = dayStart.isAfter(nowUtc) ? dayStart : nowUtc;
    if (!from.isBefore(windowEnd)) return [];

    // The same place can exist more than once (same name, different id).
    // Search all of them so no ride at that place is missed.
    final pickupIds = await _sameNameIds(pickupId);
    final destinationIds = await _sameNameIds(destinationId);

    final response = await _supabase
        .from('rides')
        .select(
          'id, driver_id, vehicle_id, pickup_location, destination, '
          'departure_time, available_seats, fare, notes, status, trip_status, '
          'pickup_location_id, destination_location_id, '
          'women_only, wait_minutes, distance_km',
        )
        .eq('status', 'available')
        .inFilter('pickup_location_id', pickupIds)
        .inFilter('destination_location_id', destinationIds)
        .gt('available_seats', 0)
        .neq('driver_id', userId)
        .gte('departure_time', from.toIso8601String())
        .lte('departure_time', windowEnd.toIso8601String())
        .order('departure_time', ascending: true);
    debugPrint('RIDES LOADED (exact pickup + destination): ${(response as List).length}');

    final rides = List<Map<String, dynamic>>.from(response).map((original) {
      final ride = Map<String, dynamic>.from(original);
      final departure = DateTime.tryParse(
        ride['departure_time']?.toString() ?? '',
      )?.toLocal();

      if (departure != null) {
        // Positive = later than wanted, negative = earlier.
        final diff = departure.difference(preferredDeparture).inMinutes;
        ride['minutes_from_wanted'] = diff;
        ride['in_window'] = diff.abs() <= timeWindowMinutes;
        ride['booking_closed'] = !TimeRules.bookingOpen(
          departure,
          tripStatus: ride['trip_status']?.toString(),
        );
        ride['match_score'] =
            (100 -
                    diff.abs() *
                        100 /
                        (timeWindowMinutes == 0 ? 1 : timeWindowMinutes))
                .clamp(0, 100)
                .round();
      }
      return ride;
    }).toList();

    // Closest to the wanted time first; closed rides at the bottom.
    rides.sort((a, b) {
      final closedA = a['booking_closed'] == true ? 1 : 0;
      final closedB = b['booking_closed'] == true ? 1 : 0;
      if (closedA != closedB) return closedA.compareTo(closedB);
      final da = ((a['minutes_from_wanted'] as num?) ?? 9999).abs();
      final db = ((b['minutes_from_wanted'] as num?) ?? 9999).abs();
      return da.compareTo(db);
    });

    return enrichRides(rides);
  }

  /// Rides passing my pickup AND destination along their route ("Rides
  /// Passing By"). Matching is done here on the phone from each ride's saved
  /// route (route_points, or the decoded Google polyline): both places within
  /// 500 m of a road segment, and my pickup BEFORE my destination along the
  /// route. Exact pickup + destination rides are left to [findMatchingRides].
  /// No Google call. Rides on the chosen day only.
  /// Each row: ride_id, driver_id, driver_name, pickup_location, destination,
  /// departure_time, available_seats, own_km, join_fare, join_at, women_only.
  Future<List<Map<String, dynamic>>> findRidesAlongRoute({
    required String pickupLocationId,
    required String destinationLocationId,
    required DateTime preferredDeparture,
    bool female = false,
  }) async {
    const maxOffM = 500.0;
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) return [];
    final pickupId = pickupLocationId.trim();
    final destinationId = destinationLocationId.trim();
    debugPrint('SEARCH START (along route) pickup=$pickupId dest=$destinationId');

    // My two places (lat/lng, not ids, are compared with the route).
    final places = await _supabase
        .from('campus_locations')
        .select('id, location_name, latitude, longitude')
        .inFilter('id', [pickupId, destinationId]);
    GeoPoint? pick, drop;
    for (final p in List<Map<String, dynamic>>.from(places)) {
      final lat = (p['latitude'] as num?)?.toDouble();
      final lng = (p['longitude'] as num?)?.toDouble();
      if (lat == null || lng == null) continue;
      if (p['id'].toString() == pickupId) pick = GeoPoint(lat, lng);
      if (p['id'].toString() == destinationId) drop = GeoPoint(lat, lng);
    }
    if (pick == null || drop == null) {
      debugPrint('ALONG ROUTE: pickup or destination has no lat/lng '
          '(pickup=${pick != null}, dest=${drop != null}). Nothing to match.');
      return [];
    }

    final dayStart = DateTime(
      preferredDeparture.year,
      preferredDeparture.month,
      preferredDeparture.day,
    );
    // Demo (strict_time_rules off): booking stays open until the trip starts.
    final earliest = TimeRules.isStrict
        ? DateTime.now().add(const Duration(minutes: bookingCutoffMinutes))
        : dayStart;
    final from = dayStart.isAfter(earliest) ? dayStart : earliest;
    final to = dayStart.add(const Duration(days: 1));
    if (!from.isBefore(to)) return [];

    final response = await _supabase
        .from('rides')
        .select(
          'id, driver_id, vehicle_id, pickup_location, destination, seats_offered, '
          'departure_time, available_seats, status, trip_status, '
          'pickup_location_id, destination_location_id, women_only, '
          'accept_along_route, route_points, route_polyline',
        )
        .eq('status', 'available')
        .gt('available_seats', 0)
        .neq('driver_id', userId)
        .gte('departure_time', from.toUtc().toIso8601String())
        .lt('departure_time', to.toUtc().toIso8601String())
        .order('departure_time', ascending: true);
    final candidates = List<Map<String, dynamic>>.from(response);
    debugPrint('RIDES LOADED: ${candidates.length}');

    final pickupIds = (await _sameNameIds(pickupId)).toSet();
    final destinationIds = (await _sameNameIds(destinationId)).toSet();

    final matched = <Map<String, dynamic>>[];
    for (final r in candidates) {
      final label = '${r['id']} (${r['pickup_location']} → ${r['destination']})';
      if (pickupIds.contains(r['pickup_location_id']?.toString()) &&
          destinationIds.contains(r['destination_location_id']?.toString())) {
        debugPrint('RIDE $label: exact match, shown in the normal list');
        continue;
      }
      final route = _routeOf(r);
      if (route.length < 2) {
        debugPrint('RIDE $label: no route saved → match=false');
        continue;
      }
      final hp = hitRoute(route, pick);
      final hd = hitRoute(route, drop);
      final inOrder = hd.alongMeters > hp.alongMeters;
      final along = r['accept_along_route'] != false;
      final scheduled = (r['trip_status']?.toString() ?? 'scheduled') == 'scheduled';
      final womenOk = female || r['women_only'] != true;
      final match = hp.meters <= maxOffM && hd.meters <= maxOffM && inOrder &&
          along && scheduled && womenOk;
      debugPrint('RIDE $label: points=${route.length} | '
          'pickup ${hp.meters.round()} m from route, idx ${hp.segmentIndex} | '
          'destination ${hd.meters.round()} m from route, idx ${hd.segmentIndex} | '
          'pickup before destination=$inOrder | acceptAlong=$along | '
          'scheduled=$scheduled | womenOk=$womenOk | match=$match');
      if (!match) continue;

      final dep = DateTime.tryParse(r['departure_time']?.toString() ?? '')?.toLocal();
      final ownKm = (hd.alongMeters - hp.alongMeters) / 1000;
      matched.add({
        ...r,
        'ride_id': r['id'],
        'own_km': double.parse(ownKm.toStringAsFixed(2)),
        'join_fare': Fare.tripFareFor(ownKm),
        'pickup_off_m': hp.meters.round(),
        'dropoff_off_m': hd.meters.round(),
        'join_at': dep
            ?.add(Duration(seconds: (hp.alongMeters / 8.33).round())) // 30 km/h
            .toIso8601String(),
      });
    }
    debugPrint('ALONG ROUTE MATCHES: ${matched.length}');
    if (matched.isEmpty) return [];

    // Server check (same rules: 500 m, Pickup before Drop, seats, time,
    // Gender Safety Rules) + the Passenger's own segment fare. When the server
    // answers, only rides it confirms are shown, so Request to Join is never
    // refused afterwards. If it can't be reached, the phone's matches are
    // shown (the Join Request is checked on the server again).
    try {
      final rows = await _supabase.rpc('search_rides_along', params: {
        'p_pickup': pickupId,
        'p_dropoff': destinationId,
      });
      final server = {
        for (final s in List<Map<String, dynamic>>.from(rows as List))
          s['ride_id'].toString(): s,
      };
      debugPrint('SERVER CONFIRMED: ${server.length} ride(s)');
      if (server.length != matched.length) {
        await _debugServerReasons(pickupId, destinationId);
      }
      matched.removeWhere((m) => !server.containsKey(m['ride_id'].toString()));
      for (final m in matched) {
        final s = server[m['ride_id'].toString()]!;
        if (s['join_fare'] != null) m['join_fare'] = s['join_fare'];
        if (s['own_km'] != null) m['own_km'] = s['own_km'];
        if (s['join_at'] != null) m['join_at'] = s['join_at'];
      }
    } catch (e) {
      debugPrint('search_rides_along (server check) failed, showing phone matches: $e');
    }

    return enrichRides(matched);
  }

  /// TEMPORARY: prints why the server did or didn't match each ride.
  Future<void> _debugServerReasons(String pickupId, String destinationId) async {
    try {
      final rows = await _supabase.rpc('search_rides_along_debug', params: {
        'p_pickup': pickupId,
        'p_dropoff': destinationId,
      });
      for (final r in List<Map<String, dynamic>>.from(rows as List)) {
        debugPrint('SERVER RIDE ${r['ride_id']} (${r['route']}): points=${r['route_points']} | '
            'pickup ${r['pickup_off_m']} m, idx ${r['pickup_idx']} | '
            'destination ${r['dropoff_off_m']} m, idx ${r['dropoff_idx']} | '
            'match=${r['is_match']} (${r['reason']})');
      }
    } catch (e) {
      debugPrint('search_rides_along_debug failed: $e');
    }
  }

  /// A ride's route as points: route_points, else the decoded polyline.
  List<GeoPoint> _routeOf(Map<String, dynamic> ride) {
    final pts = ride['route_points'];
    if (pts is List && pts.length >= 2) {
      final out = <GeoPoint>[];
      for (final p in pts) {
        if (p is List && p.length >= 2 && p[0] is num && p[1] is num) {
          out.add(GeoPoint((p[0] as num).toDouble(), (p[1] as num).toDouble()));
        }
      }
      if (out.length >= 2) return out;
    }
    final line = ride['route_polyline']?.toString() ?? '';
    if (line.isEmpty) return const [];
    try {
      return decodeRoute(line);
    } catch (_) {
      return const [];
    }
  }

  /// All open rides to [destinationLocationId] from any pickup, leaving
  /// within ± [windowMinutes] of [wanted]. Not full, not cancelled, not
  /// already left or closed for booking, not my own. Women-only rides are
  /// shown to female students only. Closest time first.
  /// Each ride gets 'minutes_from_wanted' and 'trip_minutes' (if known).
  Future<List<Map<String, dynamic>>> findRidesToDestination({
    required String destinationLocationId,
    required DateTime wanted,
    int windowMinutes = 120,
  }) async {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) {
      throw const AuthException('Please sign in to find rides.');
    }
    final destinationIds = await _sameNameIds(destinationLocationId.trim());

    var from = wanted.subtract(Duration(minutes: windowMinutes));
    if (TimeRules.isStrict) {
      final earliestBookable = DateTime.now().add(
        const Duration(minutes: bookingCutoffMinutes),
      );
      if (from.isBefore(earliestBookable)) from = earliestBookable;
    }
    final to = wanted.add(Duration(minutes: windowMinutes));
    if (!from.isBefore(to)) return [];

    final response = await _supabase
        .from('rides')
        .select(
          'id, driver_id, vehicle_id, pickup_location, destination, '
          'departure_time, available_seats, fare, notes, status, trip_status, '
          'pickup_location_id, destination_location_id, '
          'women_only, wait_minutes, distance_km',
        )
        .eq('status', 'available')
        .inFilter('destination_location_id', destinationIds)
        .gt('available_seats', 0)
        .neq('driver_id', userId)
        .gte('departure_time', from.toUtc().toIso8601String())
        .lte('departure_time', to.toUtc().toIso8601String());

    var rides = List<Map<String, dynamic>>.from(response);

    // Women-only rides: female students only.
    var female = false;
    try {
      final me = await _supabase
          .from('profiles')
          .select('gender')
          .eq('id', userId)
          .maybeSingle();
      female = me?['gender'] == 'female';
    } on PostgrestException {
      // Unknown gender: treat as not female.
    }
    if (!female) rides = rides.where((r) => r['women_only'] != true).toList();

    // Trip time from the Google route cache, else from the distance.
    final durations = <String, int>{};
    final pickupIds = rides
        .map((r) => r['pickup_location_id']?.toString())
        .whereType<String>()
        .toSet()
        .toList();
    if (pickupIds.isNotEmpty) {
      try {
        final rows = await _supabase
            .from('route_cache')
            .select('from_location_id, to_location_id, duration_s')
            .inFilter('from_location_id', pickupIds)
            .inFilter('to_location_id', destinationIds);
        for (final r in rows) {
          final s = (r['duration_s'] as num?)?.toDouble();
          if (s != null) {
            durations['${r['from_location_id']}>${r['to_location_id']}'] =
                (s / 60).round();
          }
        }
      } catch (_) {
        // Optional.
      }
    }

    for (final ride in rides) {
      final dep = DateTime.tryParse(
        ride['departure_time']?.toString() ?? '',
      )?.toLocal();
      if (dep != null) {
        ride['minutes_from_wanted'] = dep.difference(wanted).inMinutes;
      }
      final cached =
          durations['${ride['pickup_location_id']}>${ride['destination_location_id']}'];
      final km = (ride['distance_km'] as num?)?.toDouble();
      ride['trip_minutes'] =
          cached ?? (km == null ? null : (km / 40 * 60).round().clamp(3, 600));
    }

    rides.sort(
      (a, b) => ((a['minutes_from_wanted'] as num?) ?? 9999).abs().compareTo(
        ((b['minutes_from_wanted'] as num?) ?? 9999).abs(),
      ),
    );
    return enrichRides(rides);
  }

  /// Ids of every place with the same name and area as [id] (always has [id]).
  Future<List<String>> _sameNameIds(String id) async {
    try {
      final row = await _supabase
          .from('campus_locations')
          .select('campus, location_name')
          .eq('id', id)
          .maybeSingle();
      final name = row?['location_name']?.toString().trim() ?? '';
      if (row == null || name.isEmpty) return [id];
      final rows = await _supabase
          .from('campus_locations')
          .select('id')
          .eq('campus', row['campus'])
          .ilike('location_name', name);
      return {id, for (final r in rows) r['id'].toString()}.toList();
    } on PostgrestException {
      return [id];
    }
  }

  /// Adds driver name, gender, rating and car details to each ride.
  /// Safe to call on rides that come from other screens too.
  Future<List<Map<String, dynamic>>> enrichRides(
    List<Map<String, dynamic>> rides,
  ) async {
    if (rides.isEmpty) return rides;

    final driverIds = rides
        .map((r) => r['driver_id']?.toString())
        .whereType<String>()
        .toSet()
        .toList();
    final vehicleIds = rides
        .map((r) => r['vehicle_id']?.toString())
        .whereType<String>()
        .toSet()
        .toList();

    final profiles = <String, Map<String, dynamic>>{};
    final ratings = <String, Map<String, dynamic>>{};
    final vehicles = <String, Map<String, dynamic>>{};

    if (driverIds.isNotEmpty) {
      try {
        final rows = await _supabase
            .from('profiles')
            .select('id, full_name, gender, is_verified_driver')
            .inFilter('id', driverIds);
        for (final row in rows) {
          profiles[row['id'].toString()] = Map<String, dynamic>.from(row);
        }
      } on PostgrestException {
        // Optional.
      }
      try {
        final rows = await _supabase
            .from('rating_summary')
            .select('user_id, avg_stars, rating_count')
            .inFilter('user_id', driverIds);
        for (final row in rows) {
          ratings[row['user_id'].toString()] = Map<String, dynamic>.from(row);
        }
      } on PostgrestException {
        // Optional.
      }
    }

    if (vehicleIds.isNotEmpty) {
      try {
        final rows = await _supabase
            .from('vehicles')
            .select(
              'id, vehicle_model, registration_number, color, seat_capacity',
            )
            .inFilter('id', vehicleIds);
        for (final row in rows) {
          vehicles[row['id'].toString()] = nxTidyCar(Map<String, dynamic>.from(row));
        }
      } on PostgrestException {
        // Optional.
      }
    }

    return rides.map((original) {
      final ride = Map<String, dynamic>.from(original);
      final driverId = ride['driver_id']?.toString();
      final profile = profiles[driverId];
      final rating = ratings[driverId];
      ride['driver_name'] = profile?['full_name']?.toString() ?? 'Driver';
      ride['driver_gender'] = profile?['gender'];
      ride['driver_verified'] = profile?['is_verified_driver'] == true;
      ride['driver_avg'] = rating?['avg_stars'];
      ride['driver_rating_count'] =
          (rating?['rating_count'] as num?)?.toInt() ?? 0;
      ride['vehicle'] = vehicles[ride['vehicle_id']?.toString()];
      return ride;
    }).toList();
  }
}
