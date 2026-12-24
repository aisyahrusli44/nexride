// Small helpers that tidy up what students type before it is saved.

/// Removes extra spaces: "  perodua   myvi " → "perodua myvi".
String nxSpaces(String text) => text.trim().replaceAll(RegExp(r'\s+'), ' ');

/// First letter of every word in capitals, the rest kept as typed.
/// "perodua myvi" → "Perodua Myvi", "dark blue" → "Dark Blue", "BMW x5" → "BMW X5".
String nxTitleCase(String text) => nxSpaces(text)
    .split(' ')
    .map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1))
    .join(' ');

/// Plate number in the standard Malaysian format: capitals, one space
/// between letters and numbers. "wxy2048" → "WXY 2048", "pkn1234a" → "PKN 1234 A".
String nxPlate(String text) => text
    .toUpperCase()
    .replaceAll(RegExp(r'\s+'), '')
    .replaceAllMapped(RegExp(r'([A-Z])(\d)'), (m) => '${m[1]} ${m[2]}')
    .replaceAllMapped(RegExp(r'(\d)([A-Z])'), (m) => '${m[1]} ${m[2]}');

/// Only the first letter in capitals: "pickup at the main gate" → "Pickup at the main gate".
String nxSentence(String text) {
  final t = text.trim();
  if (t.isEmpty) return t;
  return t[0].toUpperCase() + t.substring(1);
}

/// Car brand / model / colour: every letters-only word gets a capital first
/// letter and the rest small; words with a number or a dash stay capitals.
/// "PERODUA MYVI" → "Perodua Myvi", "silver" → "Silver", "mazda cx-5" →
/// "Mazda CX-5", "proton x70" → "Proton X70".
String nxCar(String? text) {
  final t = nxSpaces(text ?? '');
  if (t.isEmpty) return t;
  return t.split(' ').map((w) {
    if (RegExp(r'[0-9-]').hasMatch(w)) return w.toUpperCase();
    return w[0].toUpperCase() + w.substring(1).toLowerCase();
  }).join(' ');
}

/// Tidies the car fields of a row in place (whichever keys it has):
/// model / colour with [nxCar], plate with [nxPlate]. Returns the same map.
Map<String, dynamic> nxTidyCar(Map<String, dynamic> row) {
  for (final k in const [
    'vehicle_model', 'color', 'colour', 'vehicle_color', 'car_model',
    'car_color', 'brand', 'model',
  ]) {
    final v = row[k];
    if (v is String && v.trim().isNotEmpty) row[k] = nxCar(v);
  }
  for (final k in const ['registration_number', 'plate']) {
    final v = row[k];
    if (v is String && v.trim().isNotEmpty) row[k] = nxPlate(v);
  }
  return row;
}

/// Malaysian phone for display: "0198765432" → "019-876 5432",
/// "01123456789" → "011-2345 6789", "+60198765432" → "+60 19-876 5432".
/// Anything else is shown as typed.
String nxPhone(String raw) {
  final t = raw.trim();
  var d = t.replaceAll(RegExp(r'[^0-9]'), '');
  var prefix = '';
  if (d.startsWith('60') && (t.startsWith('+') || d.length >= 11)) {
    prefix = '+60 ';
    d = d.substring(2);
  } else if (d.startsWith('0')) {
    d = d.substring(1);
    prefix = '0';
  } else {
    return t;
  }
  // d is now without the leading 0 / 60, e.g. 198765432 or 1123456789.
  if (d.startsWith('1') && (d.length == 9 || d.length == 10)) {
    final a = d.substring(0, 2), rest = d.substring(2);
    final cut = rest.length - 4;
    return '$prefix$a-${rest.substring(0, cut)} ${rest.substring(cut)}';
  }
  if (d.length >= 8 && d.length <= 9) {
    // landline: 3-1234 5678 / 5-123 4567
    final a = d.substring(0, 1), rest = d.substring(1);
    final cut = rest.length - 4;
    return '$prefix$a-${rest.substring(0, cut)} ${rest.substring(cut)}';
  }
  return t;
}
