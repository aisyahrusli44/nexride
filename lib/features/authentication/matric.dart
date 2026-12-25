// Matric No. rules (Item 54 · Part 9): one account per Matric No., and it
// must match the UPSI email (d20231077777@siswa.upsi.edu.my → D20231077777).

String normaliseMatric(String? v) =>
    (v ?? '').replaceAll(RegExp(r'\s+'), '').toUpperCase();

/// The Matric No. inside a UPSI student email, or '' if there is none.
String matricFromUpsiEmail(String? email) {
  final e = (email ?? '').trim().toLowerCase();
  if (!e.contains('@')) return '';
  return e.split('@').first.toUpperCase();
}

/// Form validator: required, and it must match the email (if one is typed).
String? validateMatric(String? v, String email) {
  final m = normaliseMatric(v);
  if (m.isEmpty) return 'Enter your Matric No.';
  if (!RegExp(r'^[A-Z][0-9]{6,12}$').hasMatch(m)) {
    return 'Enter a valid Matric No., e.g. D20231077777.';
  }
  final fromEmail = matricFromUpsiEmail(email);
  if (fromEmail.isNotEmpty && fromEmail != m) {
    return 'The Matric No. must match your UPSI email ($fromEmail).';
  }
  return null;
}
