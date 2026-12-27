// Matric No. (item 59): every student signs up with a UPSI siswa email, and
// the Matric No. is simply the part before "@", uppercased
// (d20231077777@siswa.upsi.edu.my → D20231077777). No format check.
// Corrections are made by NexRide Admin in Supabase.

String normaliseMatric(String? v) =>
    (v ?? '').replaceAll(RegExp(r'\s+'), '').toUpperCase();

/// True for a UPSI student email (…@siswa.upsi.edu.my, any case).
bool isSiswaEmail(String? email) =>
    (email ?? '').trim().toLowerCase().endsWith('@siswa.upsi.edu.my');

/// The Matric No. from a UPSI siswa email (part before "@", uppercased),
/// or '' for any other email.
String matricFromUpsiEmail(String? email) {
  final e = (email ?? '').trim();
  if (!isSiswaEmail(e)) return '';
  return normaliseMatric(e.substring(0, e.indexOf('@')));
}

/// UPSI staff email (@upsi.edu.my, not @siswa…): no Matric No. needed.
bool isUpsiStaffEmail(String? email) =>
    (email ?? '').trim().toLowerCase().endsWith('@upsi.edu.my');
