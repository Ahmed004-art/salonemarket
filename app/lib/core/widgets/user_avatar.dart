import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme/app_theme.dart';

/// A person's profile picture, or their initials on a blue gradient when they
/// have not uploaded one (or it fails to load).
///
/// Each upload gets a new file name, so a changed picture has a new URL and
/// other users see the update instead of a cached old image.
class UserAvatar extends StatelessWidget {
  const UserAvatar({
    super.key,
    required this.name,
    this.imageUrl,
    this.size = 40,
  });

  final String? name;
  final String? imageUrl;
  final double size;

  String get _initials {
    final parts = (name ?? '')
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '?';
    final first = parts.first[0];
    final last = parts.length > 1 ? parts.last[0] : '';
    return (first + last).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        gradient: SaloneColors.skyGradient,
        shape: BoxShape.circle,
      ),
      child: Text(
        _initials,
        style: GoogleFonts.manrope(
          fontSize: size * 0.38,
          fontWeight: FontWeight.w800,
          color: Colors.white,
        ),
      ),
    );

    final url = imageUrl;
    final avatar = (url == null || url.isEmpty)
        ? fallback
        : ClipOval(
            child: CachedNetworkImage(
              imageUrl: url,
              width: size,
              height: size,
              fit: BoxFit.cover,
              placeholder: (_, __) => fallback,
              errorWidget: (_, __, ___) => fallback,
            ),
          );

    return Semantics(
      label: name == null || name!.isEmpty
          ? 'Profile picture'
          : '$name profile picture',
      image: true,
      child: avatar,
    );
  }
}
