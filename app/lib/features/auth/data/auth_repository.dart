import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'dart:typed_data';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/constants/app_constants.dart';

// ── Result type ────────────────────────────────────────────────────────────

/// A lightweight discriminated-union result type.
///
/// Use [AuthSuccess] for the happy path and [AuthFailure] for errors,
/// so callers never need to catch exceptions from repository methods.
sealed class AuthResult<T> {
  const AuthResult();
}

final class AuthSuccess<T> extends AuthResult<T> {
  const AuthSuccess(this.value);
  final T value;
}

final class AuthFailure<T> extends AuthResult<T> {
  const AuthFailure(this.message);
  final String message;
}

// ── Profile model ──────────────────────────────────────────────────────────

/// Lightweight profile row returned from the `profiles` table.
class UserProfile {
  const UserProfile({
    required this.id,
    required this.fullName,
    required this.role,
    this.phone,
    this.avatarUrl,
    this.isActive = true,
    this.signupCompleted = true,
  });

  factory UserProfile.fromMap(Map<String, dynamic> map) => UserProfile(
        id: map['id'] as String,
        fullName: (map['full_name'] as String?) ?? '',
        role: (map['role'] as String?) ?? 'customer',
        phone: map['phone'] as String?,
        avatarUrl: map['avatar_url'] as String?,
        isActive: (map['is_active'] as bool?) ?? true,
        // Unfinished only when the server says so (first Google sign-in).
        signupCompleted: !map.containsKey('signup_completed_at') || map['signup_completed_at'] != null,
      );

  final String id;
  final String fullName;
  final String role;
  final String? phone;
  final String? avatarUrl;
  final bool isActive;

  /// False after a first Google sign-in until "Finish setting up" is done.
  final bool signupCompleted;
}

/// Message of the [AuthFailure] returned when the user closes the Google
/// account picker: not an error, nothing to show.
const String kGoogleSignInCancelled = '__google_sign_in_cancelled__';

// ── Repository ────────────────────────────────────────────────────────────

/// Data-layer wrapper around Supabase Auth and the `profiles` table.
///
/// All methods return [AuthResult] — callers should handle both
/// [AuthSuccess] and [AuthFailure] without catching exceptions.
class AuthRepository {
  AuthRepository({SupabaseClient? client})
      : _client = client;

  final SupabaseClient? _client;

  SupabaseClient get _effectiveClient =>
      _client ?? Supabase.instance.client;

  GoTrueClient get _auth => _effectiveClient.auth;

  // ── Session & User Accessors ──────────────────────────────────────────────

  /// The currently signed-in [User], or `null` if no active session.
  User? get currentUser {
    try {
      return _auth.currentUser;
    } catch (_) {
      return null;
    }
  }

  /// The active [Session], or `null` if unauthenticated.
  Session? get currentSession {
    try {
      return _auth.currentSession;
    } catch (_) {
      return null;
    }
  }

  /// Whether there is an active authenticated session.
  bool get isAuthenticated => currentUser != null;

  // ── Authentication ───────────────────────────────────────────────────────

  /// Creates a new account with [email] and [password].
  ///
  /// On success the returned value is the Supabase [AuthResponse].
  /// A database trigger automatically creates the `profiles` row.
  Future<AuthResult<AuthResponse>> signUpWithEmail({
    required String email,
    required String password,
    String? fullName,
    String? phone,
    Map<String, dynamic> extraMetadata = const {},
  }) async {
    try {
      // Read by the database when the account is created (handle_new_user):
      // account type and, for shops, the pending shop's details.
      final metadata = <String, dynamic>{...extraMetadata};
      if (fullName != null && fullName.isNotEmpty) {
        metadata['full_name'] = fullName;
      }
      if (phone != null && phone.isNotEmpty) {
        metadata['phone'] = phone;
      }

      final response = await _auth.signUp(
        email: email.trim(),
        password: password,
        emailRedirectTo: AppConstants.authRedirectUrl,
        data: metadata.isNotEmpty ? metadata : null,
      );
      return AuthSuccess(response);
    } on AuthException catch (e) {
      return AuthFailure(_mapAuthErrorMessage(e.message));
    } catch (e) {
      return AuthFailure(_mapGenericErrorMessage(e));
    }
  }

  /// Signs in with [email] and [password].
  Future<AuthResult<AuthResponse>> signInWithEmail({
    required String email,
    required String password,
  }) async {
    try {
      final response = await _auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );
      return AuthSuccess(response);
    } on AuthException catch (e) {
      return AuthFailure(_mapAuthErrorMessage(e.message));
    } catch (e) {
      return AuthFailure(_mapGenericErrorMessage(e));
    }
  }

  /// Signs out the current user and clears the session.
  // ── Google ──────────────────────────────────────────────────────────────
  static Future<void>? _googleReady;

  Future<void> _initGoogle() => _googleReady ??= GoogleSignIn.instance
      .initialize(serverClientId: AppConstants.googleWebClientId)
      .catchError((Object e) {
    _googleReady = null; // allow a retry next time
    throw e;
  });

  /// Native Google account picker, then a Supabase session from Google's
  /// ID token (no browser). New users get an unfinished account that the
  /// app completes on the "Finish setting up" screen.
  Future<AuthResult<AuthResponse>> signInWithGoogle() async {
    if (!AppConstants.googleSignInEnabled) {
      return const AuthFailure('Google sign-in is not available in this version of the app.');
    }
    try {
      await _initGoogle();
      final account = await GoogleSignIn.instance.authenticate(scopeHint: const ['email', 'profile']);
      final idToken = account.authentication.idToken;
      if (idToken == null) {
        return const AuthFailure('Google did not confirm your account. Please try again.');
      }
      final response = await _auth.signInWithIdToken(provider: OAuthProvider.google, idToken: idToken);
      return AuthSuccess(response);
    } on GoogleSignInException catch (e) {
      switch (e.code) {
        case GoogleSignInExceptionCode.canceled:
        case GoogleSignInExceptionCode.interrupted:
          return const AuthFailure(kGoogleSignInCancelled);
        case GoogleSignInExceptionCode.uiUnavailable:
          return const AuthFailure('Google sign-in is not available on this phone. Please use your email instead.');
        case GoogleSignInExceptionCode.clientConfigurationError:
        case GoogleSignInExceptionCode.providerConfigurationError:
          debugPrint('Google sign-in configuration problem: ${e.description}');
          return const AuthFailure('Google sign-in is not set up for this version of the app yet. Please use your email.');
        default:
          debugPrint('Google sign-in failed: ${e.code} ${e.description}');
          return const AuthFailure('Could not sign in with Google. Check your connection and try again.');
      }
    } on AuthException catch (e) {
      debugPrint('Supabase Google sign-in failed: ${e.message}');
      final m = e.message.toLowerCase();
      if (m.contains('provider') && (m.contains('not enabled') || m.contains('disabled'))) {
        return const AuthFailure('Google sign-in is not switched on yet. Please use your email.');
      }
      return AuthFailure(_mapAuthErrorMessage(e.message));
    } catch (e) {
      return AuthFailure(_mapGenericErrorMessage(e));
    }
  }

  /// Saves the details asked after a first Google sign-in (buy or sell,
  /// name, phone, shop). Allowed once.
  Future<AuthResult<void>> completeSignup({
    required bool asShop,
    required String fullName,
    String? phone,
    String? shopName,
    String? shopDescription,
    String? shopLocation,
  }) async {
    try {
      await _effectiveClient.rpc('complete_signup', params: {
        'p_account_type': asShop ? 'vendor' : 'customer',
        'p_full_name': fullName,
        'p_phone': phone,
        'p_shop_name': shopName,
        'p_shop_description': shopDescription,
        'p_shop_location': shopLocation,
      });
      return const AuthSuccess(null);
    } on PostgrestException catch (e) {
      return AuthFailure(e.message);
    } catch (e) {
      return AuthFailure(_mapGenericErrorMessage(e));
    }
  }

  Future<AuthResult<void>> signOut() async {
    try {
      // Also forget the Google account, so the next person on this phone
      // gets the account picker instead of being signed in as this user.
      if (AppConstants.googleSignInEnabled && _googleReady != null) {
        try {
          await GoogleSignIn.instance.signOut();
        } catch (_) {}
      }
      await _auth.signOut();
      return const AuthSuccess(null);
    } on AuthException catch (e) {
      return AuthFailure(_mapAuthErrorMessage(e.message));
    } catch (e) {
      return AuthFailure(_mapGenericErrorMessage(e));
    }
  }

  /// Re-sends the sign-up confirmation email (link opens the app).
  Future<AuthResult<void>> resendSignupEmail({required String email}) async {
    try {
      await _auth.resend(
        type: OtpType.signup,
        email: email.trim(),
        emailRedirectTo: AppConstants.authRedirectUrl,
      );
      return const AuthSuccess(null);
    } on AuthException catch (e) {
      return AuthFailure(_mapAuthErrorMessage(e.message));
    } catch (e) {
      return AuthFailure(_mapGenericErrorMessage(e));
    }
  }

  /// Sends a password-reset email to [email].
  Future<AuthResult<void>> resetPasswordForEmail({
    required String email,
    String? redirectTo,
  }) async {
    try {
      await _auth.resetPasswordForEmail(
        email.trim(),
        redirectTo: redirectTo ?? AppConstants.authRedirectUrl,
      );
      return const AuthSuccess(null);
    } on AuthException catch (e) {
      return AuthFailure(_mapAuthErrorMessage(e.message));
    } catch (e) {
      return AuthFailure(_mapGenericErrorMessage(e));
    }
  }

  /// Updates the currently signed-in user's password.
  Future<AuthResult<UserResponse>> updatePassword({
    required String newPassword,
  }) async {
    try {
      final response = await _auth.updateUser(
        UserAttributes(password: newPassword),
      );
      return AuthSuccess(response);
    } on AuthException catch (e) {
      return AuthFailure(_mapAuthErrorMessage(e.message));
    } catch (e) {
      return AuthFailure(_mapGenericErrorMessage(e));
    }
  }

  // ── Profile ──────────────────────────────────────────────────────────────

  /// Updates the `profiles` row for [userId].
  Future<AuthResult<UserProfile>> updateUserProfile({
    required String userId,
    required String fullName,
    String? phone,
    String? avatarUrl,
  }) async {
    try {
      final updates = <String, dynamic>{
        'full_name': fullName,
        'phone': phone,
        'updated_at': DateTime.now().toIso8601String(),
      };
      if (avatarUrl != null) {
        updates['avatar_url'] = avatarUrl;
      }
      final data = await _effectiveClient
          .from('profiles')
          .update(updates)
          .eq('id', userId)
          .select()
          .single();
      return AuthSuccess(UserProfile.fromMap(data));
    } on PostgrestException catch (e) {
      return AuthFailure(e.message);
    } catch (e) {
      return AuthFailure(_mapGenericErrorMessage(e));
    }
  }

  /// Uploads avatar image bytes to the 'avatars' storage bucket and returns its public URL.
  Future<String?> uploadAvatar({
    required String userId,
    required Uint8List bytes,
    required String fileExtension,
  }) async {
    try {
      final ext = fileExtension.replaceAll('.', '').toLowerCase();
      final fileName = '$userId/avatar_${DateTime.now().millisecondsSinceEpoch}.$ext';
      final mime = ext == 'png' ? 'image/png' : (ext == 'webp' ? 'image/webp' : 'image/jpeg');
      await _effectiveClient.storage.from('avatars').uploadBinary(
        fileName,
        bytes,
        fileOptions: FileOptions(
          contentType: mime,
          upsert: true,
        ),
      );
      return _effectiveClient.storage.from('avatars').getPublicUrl(fileName);
    } catch (_) {
      return null;
    }
  }

  /// Fetches the `profiles` row for [userId].
  ///
  /// Returns [AuthFailure] when the row is not found or on network error.
  Future<AuthResult<UserProfile>> getUserProfile(String userId) async {
    try {
      final data = await _effectiveClient
          .from('profiles')
          .select()
          .eq('id', userId)
          .single();
      return AuthSuccess(UserProfile.fromMap(data));
    } on PostgrestException catch (e) {
      return AuthFailure(e.message);
    } catch (e) {
      return AuthFailure(_mapGenericErrorMessage(e));
    }
  }

  // ── Auth state stream ────────────────────────────────────────────────────

  /// Emits [AuthState] events whenever the user signs in or out.
  Stream<AuthState> watchAuthState() => _auth.onAuthStateChange;

  // ── Helpers ──────────────────────────────────────────────────────────────

  /// Converts technical Supabase error strings into friendly user messages.
  static String _mapAuthErrorMessage(String rawMessage) {
    final lower = rawMessage.toLowerCase();
    if (lower.contains('invalid login credentials') ||
        lower.contains('invalid email or password')) {
      return 'Incorrect email or password. Please verify and try again.';
    }
    if (lower.contains('user already registered') ||
        lower.contains('already in use')) {
      return 'An account with this email address already exists.';
    }
    if (lower.contains('for security purposes') || lower.contains('after') && lower.contains('seconds')) {
      return 'Please wait a minute before requesting another email.';
    }
    if (lower.contains('email not confirmed')) {
      return 'Please verify your email address before signing in.';
    }
    if (lower.contains('password should be at least')) {
      return 'Password must be at least 8 characters long.';
    }
    if (lower.contains('rate limit')) {
      return 'Too many attempts. Please wait a moment and try again.';
    }
    return rawMessage;
  }

  /// Converts low-level network and system errors into friendly user messages.
  static String _mapGenericErrorMessage(Object error) {
    final str = error.toString().toLowerCase();
    if (str.contains('socketexception') ||
        str.contains('failed host lookup') ||
        str.contains('no address associated with hostname') ||
        str.contains('network') ||
        str.contains('clientexception')) {
      return 'Unable to connect to SaloneMarket servers. Please check your internet connection and try again.';
    }
    return 'Unexpected error occurred: $error';
  }
}
