import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/salone_motion.dart';

class _PromoSlide {
  const _PromoSlide({
    required this.tag,
    required this.title,
    required this.body,
    required this.icon,
    required this.gradient,
  });

  final String tag;
  final String title;
  final String body;
  final IconData icon;
  final LinearGradient gradient;
}

const _slides = [
  _PromoSlide(
    tag: 'PAY WITH MOBILE MONEY',
    title: 'Orange Money &\nAfriMoney accepted',
    body: 'Approve with your PIN in seconds. Secured by Monime.',
    icon: Icons.phone_iphone_rounded,
    gradient: SaloneColors.brandGradient,
  ),
  _PromoSlide(
    tag: 'VERIFIED SELLERS',
    title: 'Direct from local\nmerchants & makers',
    body: 'Every shop is approved by our team before it can sell.',
    icon: Icons.verified_user_rounded,
    gradient: LinearGradient(
      colors: [Color(0xFF0EA5E9), Color(0xFF1A56DB)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
  ),
  _PromoSlide(
    tag: 'TRACK EVERY ORDER',
    title: 'Know where your\norder is',
    body: 'Follow each step from payment to delivery, with a receipt for every purchase.',
    icon: Icons.local_shipping_rounded,
    gradient: LinearGradient(
      colors: [Color(0xFF6366F1), Color(0xFF1E3A8A)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
  ),
];

/// Auto-advancing hero carousel highlighting payment, trust and delivery.
class PromotionalCarousel extends StatefulWidget {
  const PromotionalCarousel({super.key});

  @override
  State<PromotionalCarousel> createState() => _PromotionalCarouselState();
}

class _PromotionalCarouselState extends State<PromotionalCarousel> {
  final _controller = PageController(viewportFraction: 0.92);
  Timer? _timer;
  int _index = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _timer?.cancel();
    if (!SaloneMotion.reduceMotion(context)) {
      _timer = Timer.periodic(const Duration(seconds: 5), (_) {
        if (!mounted || !_controller.hasClients) return;
        final next = (_index + 1) % _slides.length;
        _controller.animateToPage(
          next,
          duration: const Duration(milliseconds: 450),
          curve: Curves.easeOutCubic,
        );
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6);
    return Column(
      children: [
        SizedBox(
          height: 156 * textScale,
          child: PageView.builder(
            controller: _controller,
            itemCount: _slides.length,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (context, i) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5),
              child: _SlideCard(slide: _slides[i]),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.sm + 2),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(_slides.length, (i) {
            final active = i == _index;
            return AnimatedContainer(
              duration: SaloneMotion.medium,
              margin: const EdgeInsets.symmetric(horizontal: 3),
              width: active ? 20 : 6,
              height: 6,
              decoration: BoxDecoration(
                color: active ? SaloneColors.primary : SaloneColors.border,
                borderRadius: BorderRadius.circular(AppRadius.pill),
              ),
            );
          }),
        ),
      ],
    );
  }
}

class _SlideCard extends StatelessWidget {
  const _SlideCard({required this.slide});

  final _PromoSlide slide;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: slide.gradient,
        borderRadius: BorderRadius.circular(AppRadius.xl + 2),
        boxShadow: [
          BoxShadow(
            color: SaloneColors.primary.withValues(alpha: 0.22),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned(
            right: -26,
            top: -26,
            child: Container(
              width: 130,
              height: 130,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.08),
              ),
            ),
          ),
          Positioned(
            right: 18,
            bottom: 18,
            child: Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Icon(slide.icon, color: Colors.white, size: 30),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 90, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                  ),
                  child: Text(
                    slide.tag,
                    style: GoogleFonts.inter(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  slide.title,
                  maxLines: 2,
                  style: GoogleFonts.manrope(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  slide.body,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    color: Colors.white.withValues(alpha: 0.85),
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
