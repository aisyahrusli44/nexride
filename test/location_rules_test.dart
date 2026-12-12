import 'package:flutter_test/flutter_test.dart';
import 'package:nexride/features/rides/widgets/location_picker.dart';

Map<String, dynamic> place(String name, String campus, {String? code}) => {
  'location_name': name,
  'campus': campus,
  'location_code': code,
};

void main() {
  group('Trip rules', () {
    test('LR-01 Two places in the same campus are allowed', () {
      expect(
        isSameCampusTrip(place('Blok 1', 'KSAS'), place('PTB', 'KSAS')),
        isFalse,
      );
    });

    test('LR-02 KSAS to KSAJS is allowed', () {
      expect(
        isSameCampusTrip(place('Blok 1', 'KSAS'), place('SITC', 'KSAJS')),
        isFalse,
      );
    });

    test('LR-03 Two town places (Around Tanjong Malim) are allowed', () {
      expect(
        isSameCampusTrip(place('KTM', 'OTHER'), place('Proton City', 'OTHER')),
        isFalse,
      );
    });

    test('LR-04 No campus is hidden when choosing the destination', () {
      expect(blockedCampusFor(place('Blok 1', 'KSAS')), isNull);
      expect(blockedCampusFor(place('KTM', 'OTHER')), isNull);
      expect(blockedCampusFor(null), isNull);
    });
  });

  group('Labels', () {
    test('LR-05 Place label shows code, name and area', () {
      expect(locationLabel(place('Cafe KHAR', 'KSAS')), 'Cafe KHAR · KSAS');
      expect(
        locationLabel(place('Pusat Teknologi', 'KSAJS', code: 'PTB')),
        'PTB - Pusat Teknologi · KSAJS',
      );
      expect(
        locationLabel(place('KTM Tanjong Malim', 'OTHER')),
        'KTM Tanjong Malim · Tanjong Malim',
      );
    });

    test('LR-06 Date label says Today / Tomorrow', () {
      final now = DateTime.now();
      expect(nxDateLabel(now), startsWith('Today'));
      expect(
        nxDateLabel(now.add(const Duration(days: 1))),
        startsWith('Tomorrow'),
      );
    });
  });
}
