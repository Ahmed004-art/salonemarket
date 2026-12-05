import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/salone_states.dart';
import '../controllers/auth_notifier.dart';

/// "Check your email" screen shown after sign-up or a password-reset request.
///
/// The email contains a link. Tapping it on this phone opens SaloneMarket via
/// the `login-callback` deep link; Supabase signs the user in and the router
/// moves them on automatically (Home after sign-up, Reset Password after a
/// reset request). Nothing needs to be typed.
class VerifyEmailScreen extends StatefulWidget {
  const VerifyEmailScreen({
    super.key,
    this.email,
    this.isPasswordReset = false,
  });

  final String? email;
  final bool isPasswordReset;

  @override
  State<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends State<VerifyEmailScreen> {
  static const _resendCooldown = 60;

  Timer? _timer;
  int _secondsLeft = _resendCooldown;
  bool _resending = false;

  String get _email => widget.email?.trim() ?? '';

  @override
  void initState() {
    super.initState();
    _startCooldown();
  }

  void _startCooldown() {
    _timer?.cancel();
    setState(() => _secondsLeft = _resendCooldown);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      if (_secondsLeft <= 1) {
        t.cancel();
        setState(() => _secondsLeft = 0);
      } else {
        setState(() => _secondsLeft--);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _resend() async {
    if (_email.isEmpty) {
      SaloneToast.show(context, 'Email address missing. Please start again.', isError: true);
      return;
    }
    setState(() => _resending = true);
    final auth = context.read<AuthNotifier>();
    final ok = widget.isPasswordReset
        ? await auth.sendPasswordReset(email: _email)
        : await auth.resendSignupEmail(email: _email);
    if (!mounted) return;
    setState(() => _resending = false);
    if (ok) {
      _startCooldown();
      SaloneToast.show(context, 'A new email has been sent to $_email');
    } else {
      SaloneToast.show(context, auth.errorMessage ?? 'Could not send a new email.', isError: true);
    }
  }

  Widget _step(int n, String text) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: SaloneColors.primary, shape: BoxShape.circle),
            child: Text(
              '$n',
              style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(text, style: GoogleFonts.inter(fontSize: 14, height: 1.45)),
            ),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final reset = widget.isPasswordReset;
    final linkError = context.watch<AuthNotifier>().linkErrorMessage;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
          tooltip: 'Back',
          onPressed: () => context.canPop() ? context.pop() : context.go(Routes.login),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.md, AppSpacing.xl, AppSpacing.xl),
          children: [
            Center(
              child: Container(
                width: 88,
                height: 88,
                decoration: BoxDecoration(
                  gradient: SaloneColors.skyGradient,
                  borderRadius: BorderRadius.circular(28),
                  boxShadow: [
                    BoxShadow(
                      color: SaloneColors.primary.withValues(alpha: 0.25),
                      blurRadius: 20,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: Icon(
                  reset ? Icons.lock_reset_rounded : Icons.mark_email_unread_rounded,
                  size: 42,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            Text(
              'Check your email',
              textAlign: TextAlign.center,
              style: GoogleFonts.manrope(fontSize: 25, fontWeight: FontWeight.w800, letterSpacing: -0.4),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text.rich(
              TextSpan(
                text: 'We sent ${reset ? 'a password reset link' : 'a confirmation link'} to\n',
                children: [
                  TextSpan(
                    text: _email.isEmpty ? 'your email' : _email,
                    style: const TextStyle(fontWeight: FontWeight.w700, color: SaloneColors.textPrimary),
                  ),
                ],
              ),
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(fontSize: 14.5, height: 1.5, color: SaloneColors.textSecondary),
            ),
            const SizedBox(height: AppSpacing.xl),
            Container(
              padding: const EdgeInsets.all(AppSpacing.lg),
              decoration: BoxDecoration(
                color: SaloneColors.surface,
                borderRadius: BorderRadius.circular(AppRadius.xl),
                border: Border.all(color: SaloneColors.border),
                boxShadow: AppShadows.card,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _step(1, 'Open the email on this phone.'),
                  const SizedBox(height: 14),
                  _step(
                    2,
                    reset
                        ? 'Tap the reset link.'
                        : 'Tap "Confirm your email".',
                  ),
                  const SizedBox(height: 14),
                  _step(
                    3,
                    reset
                        ? 'SaloneMarket opens so you can choose a new password.'
                        : 'SaloneMarket opens and signs you in automatically.',
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Waiting for you to tap the link…',
                          style: GoogleFonts.inter(fontSize: 12.5, color: SaloneColors.textSecondary),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (linkError != null) ...[
              const SizedBox(height: AppSpacing.lg),
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: SaloneColors.warning.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(AppRadius.large),
                  border: Border.all(color: SaloneColors.warning.withValues(alpha: 0.35)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.link_off_rounded, size: 19, color: SaloneColors.warning),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        linkError,
                        style: GoogleFonts.inter(fontSize: 13, height: 1.45, color: SaloneColors.textPrimary),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            if (!reset) ...[
              SizedBox(
                height: 52,
                child: ElevatedButton.icon(
                  onPressed: () {
                    context.read<AuthNotifier>().clearLinkError();
                    context.go(Routes.login);
                  },
                  icon: const Icon(Icons.login_rounded, size: 19),
                  label: const Text("I've confirmed — Sign in"),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
            SizedBox(
              height: 52,
              child: OutlinedButton.icon(
                onPressed: (_secondsLeft > 0 || _resending) ? null : _resend,
                icon: _resending
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded, size: 19),
                label: Text(
                  _secondsLeft > 0
                      ? 'Resend email in 0:${_secondsLeft.toString().padLeft(2, '0')}'
                      : 'Resend email',
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: SaloneColors.primaryTint,
                borderRadius: BorderRadius.circular(AppRadius.large),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.info_outline_rounded, size: 18, color: SaloneColors.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Can\'t find it? Check your Spam or Promotions folder. '
                      'If your phone asks which app to open the link with, choose SaloneMarket.',
                      style: GoogleFonts.inter(fontSize: 12.5, height: 1.45, color: SaloneColors.primaryDark),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            if (reset)
              TextButton(
                onPressed: () => context.go(Routes.login),
                child: const Text('Back to Sign In'),
              ),
            TextButton(
              onPressed: () => context.go(reset ? Routes.forgotPassword : Routes.register),
              child: Text(
                reset ? 'Use a different email' : 'Wrong email? Sign up again',
                style: GoogleFonts.inter(fontSize: 13, color: SaloneColors.textSecondary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
