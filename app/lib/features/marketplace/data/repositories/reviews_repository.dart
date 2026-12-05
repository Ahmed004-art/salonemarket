import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/constants/app_constants.dart';

/// A published product review with the reviewer's public name and picture.
class ProductReview {
  const ProductReview({
    required this.id,
    required this.customerId,
    required this.rating,
    required this.createdAt,
    this.title,
    this.comment,
    this.reviewerName,
    this.reviewerAvatarUrl,
  });

  final String id;
  final String customerId;
  final int rating;
  final String? title;
  final String? comment;
  final DateTime createdAt;
  final String? reviewerName;
  final String? reviewerAvatarUrl;

  ProductReview withReviewer(String? name, String? avatar) => ProductReview(
        id: id,
        customerId: customerId,
        rating: rating,
        title: title,
        comment: comment,
        createdAt: createdAt,
        reviewerName: name,
        reviewerAvatarUrl: avatar,
      );
}

/// Reads product reviews. Reviewer names/pictures come from the
/// `public_profiles` view (name + picture only; phone/email stay private).
class ReviewsRepository {
  ReviewsRepository({SupabaseClient? client}) : _client = client;

  final SupabaseClient? _client;

  SupabaseClient get _db {
    if (_client != null) return _client;
    if (AppConstants.isSupabaseConfigured) return Supabase.instance.client;
    throw StateError('Backend not configured.');
  }

  Future<List<ProductReview>> productReviews(String productId, {int limit = 20}) async {
    final rows = await _db
        .from('reviews')
        .select('id, customer_id, rating, title, comment, created_at')
        .eq('product_id', productId)
        .eq('is_visible', true)
        .order('created_at', ascending: false)
        .limit(limit);

    final reviews = (rows as List).cast<Map<String, dynamic>>().map((r) {
      return ProductReview(
        id: r['id'].toString(),
        customerId: r['customer_id'].toString(),
        rating: (r['rating'] as num?)?.toInt() ?? 0,
        title: r['title']?.toString(),
        comment: r['comment']?.toString(),
        createdAt: DateTime.tryParse(r['created_at']?.toString() ?? '')?.toLocal() ?? DateTime.now(),
      );
    }).toList();
    if (reviews.isEmpty) return reviews;

    // Attach public profile cards. If unavailable (e.g. browsing as a guest),
    // reviews still show as "Verified buyer".
    try {
      final ids = reviews.map((r) => r.customerId).toSet().toList();
      final profiles = await _db
          .from('public_profiles')
          .select('id, full_name, avatar_url')
          .inFilter('id', ids);
      final byId = {
        for (final p in (profiles as List).cast<Map<String, dynamic>>()) p['id'].toString(): p,
      };
      return reviews
          .map((r) => r.withReviewer(
                byId[r.customerId]?['full_name']?.toString(),
                byId[r.customerId]?['avatar_url']?.toString(),
              ))
          .toList();
    } catch (_) {
      return reviews;
    }
  }
}
