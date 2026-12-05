import 'rate_order_sheet.dart' show ShopReplyBox;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/user_avatar.dart';
import '../../data/repositories/reviews_repository.dart';

/// Published reviews for a product, each with the reviewer's picture and name.
class ProductReviewsList extends StatefulWidget {
  const ProductReviewsList({super.key, required this.productId, this.repository});

  final String productId;
  final ReviewsRepository? repository;

  @override
  State<ProductReviewsList> createState() => ProductReviewsListState();
}

class ProductReviewsListState extends State<ProductReviewsList> {
  late final ReviewsRepository _repo = widget.repository ?? ReviewsRepository();
  List<ProductReview> _reviews = const [];
  bool _loading = true;
  bool _failed = false;
  bool _showAll = false;

  static final _dateFmt = DateFormat('d MMM yyyy');

  @override
  void initState() {
    super.initState();
    reload();
  }

  /// Re-fetch (e.g. after the user submits a review).
  Future<void> reload() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final reviews = await _repo.productReviews(widget.productId);
      if (!mounted) return;
      setState(() {
        _reviews = reviews;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
        child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
      );
    }
    if (_failed) {
      return TextButton.icon(
        onPressed: reload,
        icon: const Icon(Icons.refresh_rounded, size: 18),
        label: const Text('Could not load reviews — tap to retry'),
      );
    }
    if (_reviews.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
        child: Text(
          'No written reviews yet. Customers who bought this item can review it from their order.',
          style: GoogleFonts.inter(fontSize: 13, color: SaloneColors.textSecondary, height: 1.45),
        ),
      );
    }

    final visible = _showAll ? _reviews : _reviews.take(3).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...visible.map(_reviewTile),
        if (_reviews.length > 3)
          TextButton(
            onPressed: () => setState(() => _showAll = !_showAll),
            child: Text(_showAll ? 'Show fewer reviews' : 'Show all ${_reviews.length} reviews'),
          ),
      ],
    );
  }

  Widget _reviewTile(ProductReview r) {
    final name = (r.reviewerName ?? '').trim().isEmpty ? 'Verified buyer' : r.reviewerName!;
    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.md),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: SaloneColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: SaloneColors.border.withValues(alpha: 0.8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              UserAvatar(name: name, imageUrl: r.reviewerAvatarUrl, size: 38),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(fontSize: 13.5, fontWeight: FontWeight.w700),
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Icon(Icons.verified_rounded, size: 14, color: SaloneColors.success),
                      ],
                    ),
                    Text(
                      _dateFmt.format(r.createdAt),
                      style: GoogleFonts.inter(fontSize: 11.5, color: SaloneColors.textSecondary),
                    ),
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: List.generate(
                  5,
                  (i) => Icon(
                    i < r.rating ? Icons.star_rounded : Icons.star_outline_rounded,
                    size: 16,
                    color: SaloneColors.gold,
                  ),
                ),
              ),
            ],
          ),
          if ((r.title ?? '').isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(r.title!, style: GoogleFonts.manrope(fontSize: 14, fontWeight: FontWeight.w800)),
          ],
          if ((r.comment ?? '').isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              r.comment!,
              style: GoogleFonts.inter(fontSize: 13.5, height: 1.5, color: SaloneColors.textSecondary),
            ),
          ],
          if ((r.vendorReply ?? '').isNotEmpty) ShopReplyBox(text: r.vendorReply!),
        ],
      ),
    );
  }
}
