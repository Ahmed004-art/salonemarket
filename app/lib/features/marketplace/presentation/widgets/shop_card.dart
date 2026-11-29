import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../data/models/vendor_model.dart';

/// Shop avatar: uploaded logo, or a gradient monogram fallback.
class ShopAvatar extends StatelessWidget {
  const ShopAvatar({super.key, required this.vendor, this.size = 52});

  final Vendor vendor;
  final double size;

  @override
  Widget build(BuildContext context) {
    final initials = vendor.shopName
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .take(2)
        .map((w) => w[0].toUpperCase())
        .join();
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: SaloneColors.skyGradient,
        borderRadius: BorderRadius.circular(size * 0.32),
      ),
      alignment: Alignment.center,
      child: Text(
        initials.isEmpty ? 'S' : initials,
        style: GoogleFonts.manrope(
          fontSize: size * 0.36,
          fontWeight: FontWeight.w800,
          color: Colors.white,
        ),
      ),
    );
    final url = vendor.logoUrl;
    if (url == null || url.isEmpty) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.32),
      child: CachedNetworkImage(
        imageUrl: url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorWidget: (_, __, ___) => fallback,
        placeholder: (_, __) => fallback,
      ),
    );
  }
}

/// Compact shop card (horizontal carousels) and list row (shop directory).
class ShopCard extends StatelessWidget {
  const ShopCard({
    super.key,
    required this.vendor,
    required this.onTap,
    this.layout = ShopCardLayout.compact,
  });

  final Vendor vendor;
  final VoidCallback onTap;
  final ShopCardLayout layout;

  Widget _rating() {
    if (vendor.ratingCount == 0) {
      return Text(
        'New shop',
        style: GoogleFonts.inter(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: SaloneColors.primary,
        ),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.star_rounded, size: 14, color: SaloneColors.gold),
        const SizedBox(width: 2),
        Text(
          '${vendor.ratingAvg.toStringAsFixed(1)} (${vendor.ratingCount})',
          style: GoogleFonts.inter(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: SaloneColors.textSecondary,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final name = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            vendor.shopName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.manrope(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: SaloneColors.textPrimary,
            ),
          ),
        ),
        if (vendor.isVerified) ...[
          const SizedBox(width: 4),
          const Icon(Icons.verified_rounded, size: 15, color: SaloneColors.secondary),
        ],
      ],
    );

    final location = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.location_on_outlined, size: 13, color: SaloneColors.textSecondary),
        const SizedBox(width: 2),
        Flexible(
          child: Text(
            vendor.location ?? 'Sierra Leone',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(fontSize: 11.5, color: SaloneColors.textSecondary),
          ),
        ),
      ],
    );

    final decoration = BoxDecoration(
      color: SaloneColors.surface,
      borderRadius: BorderRadius.circular(AppRadius.xl),
      border: Border.all(color: SaloneColors.border.withValues(alpha: 0.7)),
      boxShadow: AppShadows.card,
    );

    final Widget content = layout == ShopCardLayout.compact
        ? Container(
            width: 170,
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: decoration,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ShopAvatar(vendor: vendor, size: 46),
                const SizedBox(height: 10),
                name,
                const SizedBox(height: 3),
                location,
                const Spacer(),
                _rating(),
              ],
            ),
          )
        : Container(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: decoration,
            child: Row(
              children: [
                ShopAvatar(vendor: vendor, size: 56),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      name,
                      const SizedBox(height: 3),
                      location,
                      if ((vendor.description ?? '').isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          vendor.description!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: SaloneColors.textSecondary,
                          ),
                        ),
                      ],
                      const SizedBox(height: 6),
                      _rating(),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: SaloneColors.textSecondary),
              ],
            ),
          );

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        child: content,
      ),
    );
  }
}

enum ShopCardLayout { compact, row }
