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
