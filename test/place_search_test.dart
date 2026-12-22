import 'package:flutter_test/flutter_test.dart';
import 'package:nexride/core/utils/place_search.dart';

void main() {
  final zaba = {
    'location_name': "Kolej Za'ba",
    'location_code': 'KZ',
    'campus': 'KSAS',
    'aliases': ['Zaba College'],
  };
  final ktm = {'location_name': 'KTM Tanjong Malim', 'campus': 'OTHER', 'aliases': null};

  test('case-insensitive, part of the name', () {
    expect(placeMatches(zaba, 'kolej'), isTrue);
    expect(placeMatches(zaba, 'KOLEJ ZA'), isTrue);
  });
  test('punctuation and curly apostrophes ignored', () {
    expect(placeMatches(zaba, 'zaba'), isTrue);
    expect(placeMatches(zaba, 'za’ba'), isTrue);
    expect(placeMatches(zaba, "za'ba"), isTrue);
  });
  test('code, alias and area', () {
    expect(placeMatches(zaba, 'kz'), isTrue);
    expect(placeMatches(zaba, 'college'), isTrue);
    expect(placeMatches(zaba, 'ksas'), isTrue);
    expect(placeMatches(ktm, 'town'), isTrue);
    expect(placeMatches(ktm, 'ksas'), isFalse);
  });
  test('extra spaces and words in any order', () {
    expect(placeMatches(zaba, '  za   kolej '), isTrue);
    expect(placeMatches(zaba, 'library'), isFalse);
  });
  test('aliases stored as text', () {
    expect(placeMatches({'location_name': 'Blok 1', 'campus': 'KSAJS', 'aliases': '{"Block One"}'}, 'block one'), isTrue);
  });
}
