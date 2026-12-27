import 'package:flutter_test/flutter_test.dart';
import 'package:nexride/features/safety/emergency_contact.dart';

void main() {
  test('old free-text relationship maps to the dropdown', () {
    final d = EmergencyContactDraft();
    d.fill(const EmergencyContact('Rohana', '0198765432', relationship: 'mother'));
    expect(d.relationshipChoice, 'Mother');
    expect(d.relationship.text, '');

    d.fill(const EmergencyContact('Ali', '0198765432', relationship: 'Uncle'));
    expect(d.relationshipChoice, 'Other');
    expect(d.relationship.text, 'Uncle');

    d.fill(const EmergencyContact('Ali', '0198765432'));
    expect(d.relationshipChoice, isNull);
  });

  test('relationship is required, Other needs text', () {
    final d = EmergencyContactDraft()
      ..name.text = 'Rohana'
      ..phone.text = '019-876 5432';
    expect(d.validate(), isNull);
    expect(d.relationshipError, 'Please choose a Relationship.');

    d.chooseRelationship('Other');
    expect(d.validate(), isNull);
    expect(d.relationshipError, 'Please type the Relationship.');

    d.relationship.text = 'aunt';
    expect(d.validate()?.relationship, 'Aunt');

    d.chooseRelationship('Roommate');
    expect(d.validate()?.relationship, 'Roommate');
  });
}
