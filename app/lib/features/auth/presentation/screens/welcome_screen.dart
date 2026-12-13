import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/salone_buttons.dart';
import '../../../../core/widgets/salone_logo.dart';
import '../../../../core/widgets/salone_motion.dart';

/// Welcome screen for signed-out users: brand hero with an illustration of
/// the shopping flow, and Sign In / Create Account / Guest actions.
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent),
      child: Scaffold(
        backgroundColor: SaloneColors.primaryDark,
        body: DecoratedBox(
          decoration: const BoxDecoration(gradient: SaloneColors.brandGradient),
          child: LayoutBuilder(
            builder: (context, constraints) {
              // Illustration takes whatever height is left; hidden on short screens.
              final heroHeight = (constraints.maxHeight - 470).clamp(0.0, 320.0);
              return SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: EdgeInsets.fromLTRB(AppSpacing.xl, topInset + 16, AppSpacing.xl, 0),
                        child: const Align(
                          alignment: Alignment.centerLeft,
                          child: SaloneLogo(
                            variant: SaloneLogoVariant.compact,
                            tone: SaloneLogoTone.darkBackground,
                            markSize: 36,
                          ),
                        ),
                      ),
                      if (heroHeight >= 160)
                        SizedBox(height: heroHeight, child: const _HeroIllustration())
                      else
                        const SizedBox(height: AppSpacing.xl),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
                        child: SaloneFadeIn(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(AppRadius.pill),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 7,
                                      height: 7,
                                      decoration: const BoxDecoration(
                                        color: SaloneColors.sky,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                      'Trusted Sierra Leone Commerce',
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.inter(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.white,
                                      ),
                                    ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: AppSpacing.md),
                              Text(
                                'Direct from local vendors to your door.',
                                style: GoogleFonts.manrope(
                                  fontSize: 30,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                  height: 1.15,
                                  letterSpacing: -0.7,
                                ),
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              Text(
                                'Shop approved local sellers and pay securely with Orange Money or AfriMoney.',
                                style: GoogleFonts.inter(
                                  fontSize: 14.5,
                                  height: 1.5,
                                  color: Colors.white.withValues(alpha: 0.8),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xl),
                      Container(
                        padding: const EdgeInsets.fromLTRB(
                            AppSpacing.xl, AppSpacing.xl, AppSpacing.xl, AppSpacing.lg),
                        decoration: const BoxDecoration(
                          color: SaloneColors.surface,
                          borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
                        ),
                        child: SafeArea(
                          top: false,
                          child: Column(
                            children: [
                              SalonePrimaryButton(
                                label: 'Sign In',
                                icon: Icons.login_rounded,
                                onPressed: () => context.push(Routes.login),
                              ),
                              const SizedBox(height: AppSpacing.md),
                              SaloneSecondaryButton(
                                label: 'Create Account',
                                onPressed: () => context.push(Routes.register),
                                borderColor: SaloneColors.primary,
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              SaloneGhostButton(
                                label: 'Sell on SaloneMarket — open a shop',
                                icon: Icons.storefront_outlined,
                                onPressed: () => context.push('${Routes.register}?as=shop'),
                              ),
                              SaloneGhostButton(
                                label: 'Browse Marketplace as Guest',
                                icon: Icons.arrow_forward_rounded,
                                onPressed: () => context.go(Routes.home),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
              ),
            );
            },
          ),
        ),
      ),
    );
  }
}

/// Decorative composition: a phone-style card with floating "how it works"
/// chips. Purely illustrative — no figures or claims.
class _HeroIllustration extends StatelessWidget {
  const _HeroIllustration();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final h = c.maxHeight.clamp(180.0, 320.0);
        return Center(
          child: SizedBox(
            width: 300,
            height: h,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: h * 0.85,
                  height: h * 0.85,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.06),
                  ),
                ),
                Container(
                  width: h * 0.58,
                  height: h * 0.58,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                ),
                Container(
                  width: h * 0.38,
                  height: h * 0.38,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(h * 0.12),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.18),
                        blurRadius: 30,
                        offset: const Offset(0, 14),
                      ),
                    ],
                  ),
                  child: Icon(Icons.shopping_bag_rounded,
                      size: h * 0.18, color: SaloneColors.primary),
                ),
                Positioned(
                  left: 0,
                  top: h * 0.14,
                  child: const _FloatingChip(icon: Icons.storefront_rounded, label: 'Local sellers'),
                ),
                Positioned(
                  right: 0,
                  top: h * 0.40,
                  child: const _FloatingChip(icon: Icons.phone_iphone_rounded, label: 'Mobile Money'),
                ),
                Positioned(
                  left: 14,
                  bottom: h * 0.08,
                  child: const _FloatingChip(icon: Icons.local_shipping_rounded, label: 'Order tracking'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _FloatingChip extends StatelessWidget {
  const _FloatingChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 7, 12, 7),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.15),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 26,
            height: 26,
            decoration: const BoxDecoration(
              color: SaloneColors.primaryTint,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 15, color: SaloneColors.primary),
          ),
          const SizedBox(width: 7),
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: SaloneColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
