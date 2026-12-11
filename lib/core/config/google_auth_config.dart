/// Google sign-in (student app).
///
/// Paste the **Web application** OAuth client ID from Google Cloud here
/// (APIs & Services → Credentials). It ends with .apps.googleusercontent.com.
/// A client ID is not a secret, but never put the client *secret* in the app:
/// that goes only in Supabase (Authentication → Providers → Google).
const String kGoogleWebClientId =
    '821044768213-nedi0jr5v0fqdvmbh9pod5tnb21bth8e.apps.googleusercontent.com';

/// Only UPSI student Google accounts can sign in.
const String kUpsiStudentDomain = 'siswa.upsi.edu.my';
