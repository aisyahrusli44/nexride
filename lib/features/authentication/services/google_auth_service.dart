import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/google_auth_config.dart';
import '../../../core/push/push_service.dart';

/// What happened after "Continue with Google".
enum GoogleSignInOutcome {
  /// Signed in, profile has a name and phone: go to Home.
  home,

  /// Signed in, but name or phone is missing: ask for them first.
  completeProfile,

  /// The student closed the Google window. Show nothing.
  cancelled,
}

/// Friendly error for the red popup.
class GoogleSignInFailure implements Exception {
  const GoogleSignInFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Native Google sign-in (Android Credential Manager) + Supabase session.
/// Only @siswa.upsi.edu.my accounts are let in.
class GoogleAuthService {
  GoogleAuthService._();
  static final instance = GoogleAuthService._();

  bool _initialised = false;

  SupabaseClient get _db => Supabase.instance.client;

  static bool isUpsiStudent(String? email) =>
      (email ?? '').trim().toLowerCase().endsWith('@$kUpsiStudentDomain');

  Future<void> _init() async {
    if (_initialised) return;
    await GoogleSignIn.instance.initialize(
      serverClientId: kGoogleWebClientId,
      hostedDomain: kUpsiStudentDomain, // hint: shows UPSI accounts first
    );
    _initialised = true;
  }

  /// Signs out of Google and Supabase (used when the account is not allowed).
  Future<void> signOutAll() async {
    await PushService.instance.unregister();
    try {
      await GoogleSignIn.instance.signOut();
    } catch (_) {}
    try {
      await _db.auth.signOut();
    } catch (_) {}
  }

  Future<GoogleSignInOutcome> signIn() async {
    if (kGoogleWebClientId.isEmpty) {
      throw const GoogleSignInFailure(
        'Google sign-in is not set up yet. Please sign in with your email.',
      );
    }
    await _init();

    final GoogleSignInAccount account;
    try {
      account = await GoogleSignIn.instance.authenticate(
        scopeHint: const ['email', 'profile'],
      );
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled ||
          e.code == GoogleSignInExceptionCode.interrupted) {
        return GoogleSignInOutcome.cancelled;
      }
      debugPrint('Google sign-in: ${e.code} ${e.description}');
      throw const GoogleSignInFailure(
        'Google sign-in failed. Please try again.',
      );
    }

    // UPSI student accounts only.
    if (!isUpsiStudent(account.email)) {
      await signOutAll();
      throw const GoogleSignInFailure(
        'Please use your UPSI student Google account.',
      );
    }

    final idToken = account.authentication.idToken;
    if (idToken == null) {
      await signOutAll();
      throw const GoogleSignInFailure(
        'Google sign-in failed. Please try again.',
      );
    }

    String? accessToken;
    try {
      const scopes = ['email', 'profile'];
      final auth =
          await account.authorizationClient.authorizationForScopes(scopes) ??
          await account.authorizationClient.authorizeScopes(scopes);
      accessToken = auth.accessToken;
    } catch (_) {
      // Supabase accepts the ID token on its own.
    }

    final AuthResponse res;
    try {
      res = await _db.auth.signInWithIdToken(
        provider: OAuthProvider.google,
        idToken: idToken,
        accessToken: accessToken,
      );
    } on AuthException catch (e) {
      debugPrint('Supabase Google sign-in: ${e.message}');
      await signOutAll();
      throw const GoogleSignInFailure(
        'Google sign-in failed. Please try again.',
      );
    }

    final user = res.user;
    if (user == null || !isUpsiStudent(user.email)) {
      await signOutAll();
      throw const GoogleSignInFailure(
        'Please use your UPSI student Google account.',
      );
    }

    // Profile row: created by the same database trigger as email sign-up.
    // If it is not there yet, create it (role comes from the column default,
    // the same as a normal sign-up).
    var profile = await _db
        .from('profiles')
        .select('role, phone, full_name')
        .eq('id', user.id)
        .maybeSingle();
    final googleName = account.displayName?.trim() ?? '';
    if (profile == null) {
      try {
        await _db.from('profiles').insert({
          'id': user.id,
          'full_name': googleName,
        });
      } catch (e) {
        debugPrint('Create profile: $e');
      }
      profile = await _db
          .from('profiles')
          .select('role, phone, full_name')
          .eq('id', user.id)
          .maybeSingle();
    } else if ((profile['full_name']?.toString().trim() ?? '').isEmpty &&
        googleName.isNotEmpty) {
      try {
        await _db
            .from('profiles')
            .update({'full_name': googleName})
            .eq('id', user.id);
        profile = {...profile, 'full_name': googleName};
      } catch (_) {}
    }

    // Admins use the email + password admin sign in only.
    if (profile?['role'] == 'admin') {
      await signOutAll();
      throw const GoogleSignInFailure(
        'Admins sign in with email and password on the admin page.',
      );
    }

    final name = profile?['full_name']?.toString().trim() ?? '';
    final phone = profile?['phone']?.toString().trim() ?? '';
    return name.length < 3 || phone.isEmpty
        ? GoogleSignInOutcome.completeProfile
        : GoogleSignInOutcome.home;
  }
}
