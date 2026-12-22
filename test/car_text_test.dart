import 'package:flutter_test/flutter_test.dart';
import 'package:nexride/core/utils/text_format.dart';

void main() {
  test('car brand, model and colour', () {
    expect(nxCar('MAZDA'), 'Mazda');
    expect(nxCar('PERODUA MYVI'), 'Perodua Myvi');
    expect(nxCar('silver'), 'Silver');
    expect(nxCar('mazda cx-5'), 'Mazda CX-5');
    expect(nxCar('MAZDA 3'), 'Mazda 3');
    expect(nxCar('proton x70'), 'Proton X70');
    expect(nxCar('  dark   BLUE '), 'Dark Blue');
    expect(nxCar(null), '');
  });
  test('plate and old rows', () {
    expect(nxPlate('pkn4821'), 'PKN 4821');
    final row = nxTidyCar({
      'vehicle_model': 'PERODUA MYVI',
      'color': 'silver',
      'registration_number': 'pkn4821',
      'seat_capacity': 4,
    });
    expect(row['vehicle_model'], 'Perodua Myvi');
    expect(row['color'], 'Silver');
    expect(row['registration_number'], 'PKN 4821');
    expect(row['seat_capacity'], 4);
  });
}
