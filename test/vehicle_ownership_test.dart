import 'package:flutter_test/flutter_test.dart';
import 'package:nexride/features/verification/services/verification_service.dart';

void main() {
  group('Vehicle ownership - owner phone', () {
    test('VO-01 Malaysian mobile numbers are accepted', () {
      expect(nxValidPhone('012-345 6789'), isTrue);
      expect(nxValidPhone('0123456789'), isTrue);
      expect(nxValidPhone('011-2345 6789'), isTrue);
      expect(nxValidPhone('+6012 345 6789'), isTrue);
    });

    test('VO-02 Too short, empty or letters are rejected', () {
      expect(nxValidPhone(''), isFalse);
      expect(nxValidPhone('12345'), isFalse);
      expect(nxValidPhone('012-ABC 6789'), isFalse);
    });
  });

  group('Vehicle ownership - draft', () {
    test('VO-03 Owner must be chosen (no default)', () {
      final d = VerificationDraft();
      expect(d.vehicleOwner, isNull);
      expect(d.ownsCar, isFalse);
    });

    test('VO-04 Choosing a family member changes the label', () {
      final d = VerificationDraft()..vehicleOwner = 'parent';
      expect(d.ownsCar, isFalse);
      expect(d.ownerLabel, 'Parent');
      expect(kVehicleOwners.keys, [
        'self',
        'parent',
        'sibling',
        'other_family',
      ]);
    });

    test('VO-05 Admin label works for new and older requests', () {
      expect(vehicleOwnerAdminLabel('self', null), 'Self');
      expect(vehicleOwnerAdminLabel('sibling', 'family'), 'Sibling');
      expect(vehicleOwnerAdminLabel(null, 'father'), 'Parent');
      expect(vehicleOwnerAdminLabel(null, 'family'), 'Other family');
    });
  });
}
