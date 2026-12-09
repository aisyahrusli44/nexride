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
    test('VO-03 Default owner is the student', () {
      final d = VerificationDraft();
      expect(d.ownsCar, isTrue);
      expect(d.ownerLabel, 'Me');
    });

    test('VO-04 Choosing a family member changes the label', () {
      final d = VerificationDraft()..ownerRelation = 'father';
      expect(d.ownsCar, isFalse);
      expect(d.ownerLabel, 'Father');
      expect(kOwnerRelations.keys, ['self', 'father', 'mother', 'family']);
    });
  });
}
