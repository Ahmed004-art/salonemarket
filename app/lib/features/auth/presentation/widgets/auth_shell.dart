import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/salone_logo.dart';
import '../../../../core/widgets/salone_motion.dart';

/// Shared layout for authentication screens: a brand-gradient header with
/// logo, title and subtitle, and a white rounded panel holding the form.
class AuthShell extends StatelessWidget {
  const AuthShell({
    super.key,
    required this.title,
    required this.subtitle,
    required this.child,
    this.icon,
    this.backFallbackRoute = Routes.welcome,
    this.showBack = true,
  });

  final String title;
  final String subtitle;
  final Widget child;

  /// Optional icon shown instead of the logo (e.g. a lock for password reset).
  final IconData? icon;
  final String backFallbackRoute;
  final bool showBack;

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent),
      child: Scaffold(
        backgroundColor: SaloneColors.surface,
        body: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Gradient header ─────────────────────────────────────────
              Container(
                padding: EdgeInsets.fromLTRB(AppSpacing.lg, topInset + 8, AppSpacing.xl, 56),
                decoration: const BoxDecoration(gradient: SaloneColors.brandGradient),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    const Positioned(right: -70, top: -30, child: _Ring(size: 190)),
                    const Positioned(right: 40, top: 70, child: _Ring(size: 70, opacity: 0.10)),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          height: 44,
                          child: showBack
                              ? IconButton(
                                  tooltip: 'Back',
                                  style: IconButton.styleFrom(
                                    backgroundColor: Colors.white.withValues(alpha: 0.15),
                                  ),
                                  icon: const Icon(Icons.arrow_back_ios_new_rounded,
                                      size: 18, color: Colors.white),
                                  onPressed: () => context.canPop()
                                      ? context.pop()
                                      : context.go(backFallbackRoute),
                                )
                              : null,
                        ),
                        const SizedBox(height: AppSpacing.lg),
                        SaloneFadeIn(
                          child: icon == null
                              ? const SaloneLogo(
                                  variant: SaloneLogoVariant.iconOnly,
                                  tone: SaloneLogoTone.darkBackground,
                                  markSize: 52,
                                )
                              : Container(
                                  width: 52,
                                  height: 52,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: Icon(icon, color: Colors.white, size: 28),
                                ),
                        ),
                        const SizedBox(height: AppSpacing.lg),
                        Text(
                          title,
                          style: GoogleFonts.manrope(
                            fontSize: 28,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                            letterSpacing: -0.6,
                            height: 1.15,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          subtitle,
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            height: 1.5,
                            color: Colors.white.withValues(alpha: 0.82),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              // ── White form panel overlapping the header ─────────────────
              Transform.translate(
                offset: const Offset(0, -28),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(
                      AppSpacing.xl, AppSpacing.xl, AppSpacing.xl, AppSpacing.md),
                  decoration: const BoxDecoration(
                    color: SaloneColors.surface,
                    borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
                  ),
                  child: SafeArea(top: false, child: child),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Ring extends StatelessWidget {
  const _Ring({required this.size, this.opacity = 0.08});

  final double size;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white.withValues(alpha: opacity), width: 18),
        ),
      ),
    );
  }
}

/// Inline error banner used across auth forms.
class AuthErrorBanner extends StatelessWidget {
  const AuthErrorBanner({super.key, required this.message, required this.onClose});

  final String message;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      decoration: BoxDecoration(
        color: SaloneColors.error.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadius.large),
        border: Border.all(color: SaloneColors.error.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(Icons.error_outline_rounded, size: 18, color: SaloneColors.error),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: GoogleFonts.inter(fontSize: 13, height: 1.4, color: SaloneColors.error),
            ),
          ),
          InkWell(
            onTap: onClose,
            customBorder: const CircleBorder(),
            child: const Padding(
              padding: EdgeInsets.all(4),
              child: Icon(Icons.close_rounded, size: 16, color: SaloneColors.error),
            ),
          ),
        ],
      ),
    );
  }
}
