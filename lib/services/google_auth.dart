import 'package:google_sign_in/google_sign_in.dart';

/// The student taking an encrypted exam, as Google identified them.
class StudentIdentity {
  const StudentIdentity({
    required this.idToken,
    required this.email,
    required this.name,
  });

  /// A Google ID token for the exam web app's client; the exam page signs in
  /// with it.
  final String idToken;
  final String email;
  final String name;
}

/// Google sign-in for encrypted exams. It happens natively, before the exam,
/// because Google doesn't allow signing in inside a webview.
class GoogleAuth {
  /// The exam web app's OAuth client, whose ID tokens its backend accepts. The
  /// Android client (package com.aegisexam.aegis with the signing key's SHA-1)
  /// is registered in the same Firebase project; a build signed with another
  /// key must have its SHA-1 added there too.
  static const webClientId =
      '992899252996-pcubqq0u87o98cd4si4s1ldhj7smikqa.apps.googleusercontent.com';

  static bool _initialized = false;

  /// Asks the student to choose their Google account, every time, so a phone
  /// lent to someone else never reuses the previous student's account.
  static Future<StudentIdentity> signIn() async {
    final google = GoogleSignIn.instance;
    if (!_initialized) {
      await google.initialize(serverClientId: webClientId);
      _initialized = true;
    }
    await google.signOut();
    final account = await google.authenticate(scopeHint: const ['email']);
    final token = account.authentication.idToken;
    if (token == null) {
      throw const GoogleSignInException(
        code: GoogleSignInExceptionCode.unknownError,
        description: 'Google tidak memberikan token.',
      );
    }
    return StudentIdentity(
      idToken: token,
      email: account.email,
      name: account.displayName ?? account.email,
    );
  }
}
