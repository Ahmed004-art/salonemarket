import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/salone_buttons.dart';
import '../../../../core/widgets/salone_logo.dart';
import '../../../../core/widgets/salone_motion.dart';
import 'splash_screen.dart';

class _ChipData {
  const _ChipData(this.icon, this.label);
  final IconData icon;
  final String label;
}

class _OnboardingSlideData {
  const _OnboardingSlideData({
    required this.eyebrow,
    required this.headline,
    required this.description,
    required this.icon,
    required this.chips,
  });

  final String eyebrow;
  final String headline;
  final String description;
  final IconData icon;
  final List<_ChipData> chips;
}

/// First-launch onboarding: three illustrated slides on a blue stage with a
/// white content panel, animated indicator, Skip, Next and Get Started.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final PageController _pageController = PageController();
  int _currentPage = 0;
  double _pageOffset = 0.0;

  // Copy describes what the app actually does today.
  static const List<_OnboardingSlideData> _slides = [
    _OnboardingSlideData(
      eyebrow: 'DISCOVER',
      headline: 'Shop from local sellers',
      description:
          'Browse groceries, fashion, electronics and more from shops approved by the SaloneMarket team — all in one app.',
      icon: Icons.storefront_rounded,
      chips: [
        _ChipData(Icons.verified_rounded, 'Approved shops'),
        _ChipData(Icons.search_rounded, 'Search & categories'),
        _ChipData(Icons.favorite_rounded, 'Wishlist'),
      ],
    ),
    _OnboardingSlideData(
      eyebrow: 'PAY SECURELY',
      headline: 'Pay with Mobile Money',
      description:
          'Check out with Orange Money or AfriMoney. You approve every payment on your own phone with your PIN — we never see it.',
      icon: Icons.phone_iphone_rounded,
      chips: [
        _ChipData(Icons.lock_rounded, 'PIN stays private'),
        _ChipData(Icons.account_balance_wallet_rounded, 'Orange · AfriMoney'),
        _ChipData(Icons.receipt_long_rounded, 'Instant receipt'),
      ],
    ),
    _OnboardingSlideData(
      eyebrow: 'STAY IN CONTROL',
      headline: 'Track every order',
      description:
          'Follow each order from payment to delivery, get notified of updates, and contact support from the order if anything goes wrong.',
      icon: Icons.local_shipping_rounded,
      chips: [
        _ChipData(Icons.timeline_rounded, 'Order status'),
        _ChipData(Icons.notifications_rounded, 'Updates'),
        _ChipData(Icons.support_agent_rounded, 'In-app support'),
      ],
    ),
  ];

  @override
  void initState() {
    super.initState();
    _pageController.addListener(() {
      if (_pageController.hasClients) {
        setState(() => _pageOffset = _pageController.page ?? _currentPage.toDouble());
      }
    });
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _completeAndGo(String route) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(kOnboardingCompletedKey, true);
    } catch (_) {
      // Storage failure only means onboarding may show again; continue.
    }
    if (mounted) context.go(route);
  }

  void _nextPage() {
    if (_currentPage < _slides.length - 1) {
      _pageController.nextPage(duration: SaloneMotion.medium, curve: SaloneMotion.easeOut);
    } else {
      _completeAndGo(Routes.home);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduce = SaloneMotion.reduceMotion(context);
    final isLast = _currentPage == _slides.length - 1;
    final topInset = MediaQuery.paddingOf(context).top;
    final slide = _slides[_currentPage];

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent),
      child: Scaffold(
        backgroundColor: SaloneColors.surface,
        body: Column(
          children: [
            // ── Blue illustrated stage ─────────────────────────────────────
            Expanded(
              child: Container(
                decoration: const BoxDecoration(gradient: SaloneColors.brandGradient),
                padding: EdgeInsets.only(top: topInset),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.sm, 0),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Flexible(
                            child: SaloneLogo(
                              variant: SaloneLogoVariant.compact,
                              tone: SaloneLogoTone.darkBackground,
                              markSize: 32,
                            ),
                          ),
                          if (!isLast)
                            TextButton(
                              onPressed: () => _completeAndGo(Routes.welcome),
                              style: TextButton.styleFrom(foregroundColor: Colors.white),
                              child: const Text('Skip'),
                            )
                          else
                            const SizedBox(height: 40),
                        ],
                      ),
                    ),
                    Expanded(
                      child: PageView.builder(
                        controller: _pageController,
                        itemCount: _slides.length,
                        onPageChanged: (i) {
                          HapticFeedback.selectionClick();
                          setState(() => _currentPage = i);
                        },
                        itemBuilder: (context, index) => _SlideStage(
                          slide: _slides[index],
                          parallax: reduce ? 0 : (_pageOffset - index),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // ── White content panel ────────────────────────────────────────
            // Capped so the illustration keeps some room; scrolls on very small
            // screens or with large accessibility text.
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.72,
              ),
              child: SingleChildScrollView(
              child: Container(
              transform: Matrix4.translationValues(0, -24, 0),
              padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.xl, AppSpacing.xl, 0),
              decoration: const BoxDecoration(
                color: SaloneColors.surface,
                borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
              ),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AnimatedSwitcher(
                      duration: SaloneMotion.medium,
                      transitionBuilder: (child, anim) => FadeTransition(
                        opacity: anim,
                        child: SlideTransition(
                          position: Tween(begin: const Offset(0, 0.08), end: Offset.zero).animate(anim),
                          child: child,
                        ),
                      ),
                      child: Column(
                        key: ValueKey(_currentPage),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${(_currentPage + 1).toString().padLeft(2, '0')}  •  ${slide.eyebrow}',
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.2,
                              color: SaloneColors.primary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            slide.headline,
                            style: GoogleFonts.manrope(
                              fontSize: 27,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.6,
                              height: 1.15,
                              color: SaloneColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            slide.description,
                            style: GoogleFonts.inter(
                              fontSize: 14.5,
                              height: 1.55,
                              color: SaloneColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    Row(
                      children: List.generate(_slides.length, (i) {
                        final active = i == _currentPage;
                        return AnimatedContainer(
                          duration: SaloneMotion.fast,
                          margin: const EdgeInsets.only(right: 6),
                          width: active ? 26 : 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: active ? SaloneColors.primary : SaloneColors.border,
                            borderRadius: BorderRadius.circular(AppRadius.pill),
                          ),
                        );
                      }),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    if (!isLast)
                      SalonePrimaryButton(
                        label: 'Next',
                        icon: Icons.arrow_forward_rounded,
                        onPressed: _nextPage,
                      )
                    else ...[
                      SalonePrimaryButton(
                        label: 'Get Started',
                        icon: Icons.shopping_bag_outlined,
                        onPressed: () => _completeAndGo(Routes.home),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Row(
                        children: [
                          Expanded(
                            child: SaloneSecondaryButton(
                              label: 'Sign In',
                              onPressed: () => _completeAndGo(Routes.login),
                              height: 46,
                            ),
                          ),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: SaloneSecondaryButton(
                              label: 'Create Account',
                              onPressed: () => _completeAndGo(Routes.register),
                              height: 46,
                              borderColor: SaloneColors.primary,
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: AppSpacing.sm),
                  ],
                ),
              ),
            ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Illustration for one slide: concentric glow, a white icon tile, and three
/// floating feature chips with a gentle parallax while swiping.
class _SlideStage extends StatelessWidget {
  const _SlideStage({required this.slide, required this.parallax});

  final _OnboardingSlideData slide;
  final double parallax;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final size = c.maxHeight.clamp(160.0, 360.0);
        final shift = parallax * 40;
        return Center(
          child: SizedBox(
            width: 320,
            height: size,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: size * 0.9,
                  height: size * 0.9,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.06),
                  ),
                ),
                Container(
                  width: size * 0.62,
                  height: size * 0.62,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                ),
                Transform.translate(
                  offset: Offset(-shift * 0.3, 0),
                  child: Container(
                    width: size * 0.36,
                    height: size * 0.36,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(size * 0.11),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.2),
                          blurRadius: 30,
                          offset: const Offset(0, 14),
                        ),
                      ],
                    ),
                    child: Icon(slide.icon, size: size * 0.17, color: SaloneColors.primary),
                  ),
                ),
                Positioned(
                  left: 4 - shift,
                  top: size * 0.12,
                  child: _chip(slide.chips[0]),
                ),
                Positioned(
                  right: 0 - shift * 0.6,
                  top: size * 0.44,
                  child: _chip(slide.chips[1]),
                ),
                Positioned(
                  left: 22 - shift * 1.2,
                  bottom: size * 0.10,
                  child: _chip(slide.chips[2]),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _chip(_ChipData chip) {
    return Container(
      padding: const EdgeInsets.fromLTRB(7, 6, 12, 6),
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
            width: 24,
            height: 24,
            decoration: const BoxDecoration(color: SaloneColors.primaryTint, shape: BoxShape.circle),
            child: Icon(chip.icon, size: 14, color: SaloneColors.primary),
          ),
          const SizedBox(width: 6),
          Text(
            chip.label,
            style: GoogleFonts.inter(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: SaloneColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
