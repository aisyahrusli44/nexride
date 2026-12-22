/// One place search used by the admin Locations page and every location
/// picker in the app, so a place is found the same way everywhere.
///
/// Matching is case-insensitive and on part of the text, and ignores
/// punctuation and extra spaces: "zaba", "Za'ba", "za’ba" and "ZA BA" all
/// find "Kolej Za'ba". It looks at the name, short code, aliases and area
/// (KSAS / KSAJS / Town / Tanjong Malim).
library;

/// Area value in campus_locations.campus → words it can be searched by.
const Map<String, String> _areaWords = {
  'KSAS': 'KSAS Kampus Sultan Azlan Shah',
  'KSAJS': 'KSAJS Kampus Sultan Abdul Jalil Shah',
  'OTHER': 'Town Tanjong Malim Around Tanjong Malim',
};

/// Lowercase, curly quotes straightened, apostrophes dropped, every other
/// non letter/digit turned into one space.
String normalizePlaceText(String text) => text
    .toLowerCase()
    .replaceAll(RegExp(r"['’‘`´]"), '')
    .replaceAll(RegExp(r'[^a-z0-9\u00C0-\u024F]+'), ' ')
    .trim();

/// Aliases as plain strings, whether the column is a list, JSON text or
/// comma-separated text.
List<String> placeAliases(Object? value) {
  if (value == null) return const [];
  if (value is List) return [for (final a in value) a.toString()];
  final s = value.toString().replaceAll(RegExp(r'[\[\]{}"]'), '');
  return s.split(',').map((a) => a.trim()).where((a) => a.isNotEmpty).toList();
}

/// Everything a place can be found by, normalized.
String placeSearchText(Map<String, dynamic> place) {
  final campus = place['campus']?.toString().trim().toUpperCase() ?? '';
  final area = _areaWords[campus] ?? _areaWords['OTHER']!;
  return normalizePlaceText([
    place['location_name'] ?? '',
    place['location_code'] ?? '',
    ...placeAliases(place['aliases']),
    area,
  ].join(' '));
}

/// True when [query] is empty or every word of it is part of the place's
/// name, code, aliases or area.
bool placeMatches(Map<String, dynamic> place, String query) {
  final q = normalizePlaceText(query);
  if (q.isEmpty) return true;
  final text = placeSearchText(place);
  final squashed = text.replaceAll(' ', '');
  // Every typed word must appear; also allow the words typed without spaces.
  return q.split(' ').every(text.contains) ||
      squashed.contains(q.replaceAll(' ', ''));
}
