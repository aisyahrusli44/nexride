/// UPSI Security Division (Bahagian Keselamatan) contacts.
/// Update the numbers here only; the SOS page reads them from this file.
class UpsiContact {
  const UpsiContact(this.label, this.display, this.uri);

  final String label;

  /// As shown on screen.
  final String display;

  /// tel: or mailto: link.
  final String uri;
}

abstract final class UpsiSecurity {
  static const hotlineKsajs = UpsiContact(
    'Hotline KSAJS',
    '+605-450 6969',
    'tel:+6054506969',
  );
  static const hotlineKsas = UpsiContact(
    'Hotline KSAS',
    '+6015-4879 7999',
    'tel:+60154879799',
  );
  static const officeKsajs = UpsiContact(
    'Office KSAJS',
    '+605-450 6809',
    'tel:+6054506809',
  );
  static const officeKsas = UpsiContact(
    'Office KSAS',
    '+6015-4879 7990',
    'tel:+60154879790',
  );
  static const email = UpsiContact(
    'Email',
    'adminbkes@upsi.edu.my',
    'mailto:adminbkes@upsi.edu.my',
  );

  static const emergency = UpsiContact(
    'Call 999',
    'Police / ambulance',
    'tel:999',
  );
}

/// Only this email domain may sign in to the admin console.
const kUpsiAdminDomain = '@upsi.edu.my';

bool isUpsiEmail(String? email) =>
    (email ?? '').trim().toLowerCase().endsWith(kUpsiAdminDomain);
