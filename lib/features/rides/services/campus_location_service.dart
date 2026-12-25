import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/utils/place_search.dart';

class CampusLocationService {
  CampusLocationService({SupabaseClient? client})
    : _supabase = client ?? Supabase.instance.client;

  final SupabaseClient _supabase;

  static const List<String> _validCampuses = ['KSAJS', 'KSAS', 'OTHER'];

  /// KSAS / KSAJS, anything else = OTHER (around Tanjong Malim).
  static String _areaOf(Object? campus) {
    final v = (campus ?? '').toString().trim().toUpperCase();
    return (v == 'KSAS' || v == 'KSAJS') ? v : 'OTHER';
  }

  String _normaliseCampus(String campus) {
    final value = campus.trim().toUpperCase();

    if (!_validCampuses.contains(value)) {
      throw ArgumentError('Please select a valid UPSI campus.');
    }

    return value;
  }

  /// Resolve a location name, code, or alias to its canonical record.
  Future<Map<String, dynamic>?> resolveLocation({
    required String campus,
    required String input,
  }) async {
    final selectedCampus = _normaliseCampus(campus);
    final query = input.trim().toLowerCase();

    if (query.isEmpty) return null;

    final locations = await getLocations(campus: selectedCampus);

    for (final location in locations) {
      final name = (location['location_name'] ?? '')
          .toString()
          .trim()
          .toLowerCase();

      final code = (location['location_code'] ?? '')
          .toString()
          .trim()
          .toLowerCase();

      final aliases = location['aliases'] is List
          ? (location['aliases'] as List)
                .map((alias) => alias.toString().trim().toLowerCase())
                .toList()
          : <String>[];

      // Accept either a canonical name/code or a displayed "CODE - Name".
      final displayedLocation = code.isEmpty ? name : '$code - $name';

      if (query == name ||
          query == code ||
          query == displayedLocation ||
          aliases.contains(query)) {
        return location;
      }
    }

    return null;
  }

  /// Get all locations belonging to a campus.
  Future<List<Map<String, dynamic>>> getLocations({
    required String campus,
  }) async {
    final selectedCampus = _normaliseCampus(campus);

    final all = await getAllCampusLocations();
    return all.where((l) => l['campus'] == selectedCampus).toList();
  }

  /// Get all locations (KSAS, KSAJS and around Tanjong Malim).
  ///
  /// Every place is returned, with its area tidied the same way the admin
  /// Locations page shows it ("ksas " → KSAS, anything else → OTHER), so a
  /// place the admin can see is never missing from the app.
  Future<List<Map<String, dynamic>>> getAllCampusLocations() async {
    try {
      final response = await _supabase
          .from('campus_locations')
          .select('id, campus, location_name, location_code, aliases, is_active, latitude, longitude')
          .order('location_name');

      return [
        for (final row in List<Map<String, dynamic>>.from(response))
          // Only places shown in the app with a pin (RLS does the same).
          if (row['is_active'] != false &&
              row['latitude'] != null &&
              row['longitude'] != null)
          {
            ...row,
            'campus': _areaOf(row['campus']),
            'location_name':
                (row['location_name'] ?? '').toString().trim().replaceAll(RegExp(r'\s+'), ' '),
          },
      ];
    } catch (e) {
      throw Exception('Failed to retrieve all campus locations: $e');
    }
  }

  /// Server search (search_locations RPC): name, Short Code or any Also
  /// Known As, case-insensitive; exact code first, then names starting with
  /// the text, then Busy Places. Falls back to searching [fallback] here if
  /// the RPC is not there yet.
  Future<List<Map<String, dynamic>>> searchPlaces(
    String query, {
    List<Map<String, dynamic>> fallback = const [],
  }) async {
    final q = query.trim();
    try {
      final rows = await _supabase.rpc('search_locations', params: {'q': q});
      return [
        for (final r in List<Map<String, dynamic>>.from(rows as List))
          {
            ...r,
            'campus': _areaOf(r['campus']),
            'location_name': (r['location_name'] ?? '')
                .toString()
                .trim()
                .replaceAll(RegExp(r'\s+'), ' '),
          },
      ];
    } catch (e) {
      debugPrint('search_locations: $e');
      return fallback.where((l) => placeMatches(l, q)).toList();
    }
  }

  /// Calls [onChange] whenever an admin adds, edits or deletes a place.
  /// Cancel with [RealtimeChannel.unsubscribe].
  RealtimeChannel watchPlaces(VoidCallback onChange) {
    final ch = _supabase.channel(
        'places-${DateTime.now().microsecondsSinceEpoch}');
    ch
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'campus_locations',
          callback: (_) => onChange(),
        )
        .subscribe();
    return ch;
  }

  /// Search locations by name, code, or alias.
  Future<List<Map<String, dynamic>>> searchLocations({
    required String campus,
    required String query,
  }) async {
    final locations = await getLocations(campus: campus);
    final searchQuery = query.trim().toLowerCase();

    if (searchQuery.isEmpty) return locations;

    return locations.where((location) {
      final name = (location['location_name'] ?? '')
          .toString()
          .trim()
          .toLowerCase();

      final code = (location['location_code'] ?? '')
          .toString()
          .trim()
          .toLowerCase();

      final aliases = location['aliases'] is List
          ? (location['aliases'] as List)
                .map((alias) => alias.toString().trim().toLowerCase())
                .toList()
          : <String>[];

      return name.contains(searchQuery) ||
          code.contains(searchQuery) ||
          aliases.any((alias) => alias.contains(searchQuery));
    }).toList();
  }

  /// Add a new location to the selected area.
  Future<Map<String, dynamic>> addLocation({
    required String campus,
    required String locationName,
    String? locationCode,
  }) async {
    final selectedCampus = _normaliseCampus(campus);
    final name = locationName.trim();
    final code = locationCode?.trim();

    if (name.isEmpty) {
      throw ArgumentError('Location name cannot be empty.');
    }

    try {
      final existingLocations = await _supabase
          .from('campus_locations')
          .select('id, campus, location_name, location_code, aliases')
          .eq('campus', selectedCampus)
          .ilike('location_name', name)
          .limit(1);

      if (existingLocations.isNotEmpty) {
        return Map<String, dynamic>.from(existingLocations.first);
      }

      final response = await _supabase
          .from('campus_locations')
          .insert({
            'campus': selectedCampus,
            'location_name': name,
            'location_code': code == null || code.isEmpty ? null : code,
          })
          .select('id, campus, location_name, location_code, aliases')
          .single();

      return Map<String, dynamic>.from(response);
    } on PostgrestException catch (e) {
      if (e.code == '23505') {
        final existing = await _supabase
            .from('campus_locations')
            .select('id, campus, location_name, location_code, aliases')
            .eq('campus', selectedCampus)
            .ilike('location_name', name)
            .limit(1);

        if (existing.isNotEmpty) {
          return Map<String, dynamic>.from(existing.first);
        }
      }

      throw Exception('Failed to add campus location: ${e.message}');
    } catch (e) {
      throw Exception('Failed to add campus location: $e');
    }
  }
}
