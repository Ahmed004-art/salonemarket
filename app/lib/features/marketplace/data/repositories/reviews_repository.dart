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
    this.vendorReply,
  });

  final String id;
  final String customerId;
  final int rating;
  final String? title;
  final String? comment;
  final DateTime createdAt;
  final String? reviewerName;
  final String? reviewerAvatarUrl;
  final String? vendorReply;

  ProductReview withReviewer(String? name, String? avatar) => ProductReview(
        id: id,
        customerId: customerId,
        rating: rating,
        title: title,
        comment: comment,
        createdAt: createdAt,
        reviewerName: name,
        reviewerAvatarUrl: avatar,
        vendorReply: vendorReply,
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
        .select('id, customer_id, rating, title, comment, created_at, vendor_reply')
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
        vendorReply: r['vendor_reply']?.toString(),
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

  Future<Map<String, Map<String, dynamic>>> _cards(Iterable<String> ids) async {
    if (ids.isEmpty) return {};
    try {
      final rows = await _db.from('public_profiles').select('id, full_name, avatar_url').inFilter('id', ids.toSet().toList());
      return {for (final p in (rows as List).cast<Map<String, dynamic>>()) p['id'].toString(): p};
    } catch (_) {
      return {};
    }
  }

  /// Public ratings of a shop's deliveries.
  Future<List<ShopRating>> shopRatings(String vendorId, {int limit = 30}) async {
    final rows = await _db.from('shop_ratings')
        .select('id, vendor_order_id, customer_id, rating, tags, comment, vendor_reply, created_at')
        .eq('vendor_id', vendorId).eq('is_visible', true)
        .order('created_at', ascending: false).limit(limit);
    final list = (rows as List).cast<Map<String, dynamic>>();
    final cards = await _cards(list.map((r) => r['customer_id'].toString()));
    return list.map((r) => ShopRating.fromMap(r, cards[r['customer_id'].toString()])).toList();
  }

  /// Delivered shop orders the signed-in customer hasn't rated/reviewed yet.
  Future<List<PendingReview>> pendingReviews() async {
    final res = await _db.rpc('my_pending_reviews');
    return (res as List).map((m) => PendingReview.fromMap(Map<String, dynamic>.from(m as Map))).toList();
  }

  Future<void> rateShop(String vendorOrderId, int rating, {String? comment, List<String> tags = const []}) =>
      _db.rpc('rate_shop_order', params: {'p_vendor_order_id': vendorOrderId, 'p_rating': rating, 'p_comment': comment, 'p_tags': tags});

  Future<void> reviewProduct(String productId, int rating, {String? comment}) =>
      _db.rpc('submit_product_review', params: {'p_product_id': productId, 'p_rating': rating, 'p_comment': comment});

  /// For the shop owner: all product reviews and shop ratings, newest first.
  Future<List<ShopFeedback>> myShopFeedback(String vendorId) async {
    final results = await Future.wait([
      _db.from('reviews').select('id, customer_id, rating, comment, vendor_reply, created_at, is_visible, products(name)')
          .eq('vendor_id', vendorId).order('created_at', ascending: false).limit(100),
      _db.from('shop_ratings').select('id, customer_id, rating, tags, comment, vendor_reply, created_at, is_visible')
          .eq('vendor_id', vendorId).order('created_at', ascending: false).limit(100),
    ]);
    final all = <ShopFeedback>[
      for (final r in (results[0] as List).cast<Map<String, dynamic>>())
        ShopFeedback(
          id: '${r['id']}', isShopRating: false, customerId: '${r['customer_id']}', rating: (r['rating'] as num).toInt(),
          comment: r['comment']?.toString(), reply: r['vendor_reply']?.toString(),
          subject: (r['products'] is Map) ? '${r['products']['name']}' : 'Product',
          createdAt: DateTime.tryParse('${r['created_at']}')?.toLocal() ?? DateTime.now(), hidden: r['is_visible'] == false,
        ),
      for (final r in (results[1] as List).cast<Map<String, dynamic>>())
        ShopFeedback(
          id: '${r['id']}', isShopRating: true, customerId: '${r['customer_id']}', rating: (r['rating'] as num).toInt(),
          comment: r['comment']?.toString(), reply: r['vendor_reply']?.toString(), subject: 'Delivery & service',
          tags: ((r['tags'] as List?) ?? const []).map((t) => '$t').toList(),
          createdAt: DateTime.tryParse('${r['created_at']}')?.toLocal() ?? DateTime.now(), hidden: r['is_visible'] == false,
        ),
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final cards = await _cards(all.map((f) => f.customerId));
    for (final f in all) {
      f.reviewerName = cards[f.customerId]?['full_name']?.toString();
    }
    return all;
  }

  Future<void> reply(ShopFeedback f, String text) => f.isShopRating
      ? _db.rpc('vendor_reply_shop_rating', params: {'p_rating_id': f.id, 'p_reply': text})
      : _db.rpc('vendor_reply_review', params: {'p_review_id': f.id, 'p_reply': text});
}

/// Tags a customer can add to a shop rating (must match the server list).
const kPositiveRatingTags = ['On time', 'Friendly rider', 'Well packed', 'As described', 'Great value', 'Quick replies'];
const kNegativeRatingTags = ['Late delivery', 'Poor packaging', 'Not as described', 'Hard to reach'];

class ShopRating {
  ShopRating.fromMap(Map<String, dynamic> m, Map<String, dynamic>? card)
      : id = '${m['id']}',
        rating = (m['rating'] as num).toInt(),
        tags = ((m['tags'] as List?) ?? const []).map((t) => '$t').toList(),
        comment = m['comment']?.toString(),
        reply = m['vendor_reply']?.toString(),
        createdAt = DateTime.tryParse('${m['created_at']}')?.toLocal() ?? DateTime.now(),
        reviewerName = card?['full_name']?.toString(),
        reviewerAvatarUrl = card?['avatar_url']?.toString();
  final String id;
  final int rating;
  final List<String> tags;
  final String? comment, reply, reviewerName, reviewerAvatarUrl;
  final DateTime createdAt;
}

class PendingReviewProduct {
  PendingReviewProduct.fromMap(Map<String, dynamic> m)
      : productId = '${m['product_id']}',
        name = '${m['name']}',
        image = m['image']?.toString(),
        reviewed = m['reviewed'] == true;
  final String productId, name;
  final String? image;
  final bool reviewed;
}

class PendingReview {
  PendingReview.fromMap(Map<String, dynamic> m)
      : vendorOrderId = '${m['vendor_order_id']}',
        customerOrderId = '${m['customer_order_id']}',
        shopName = '${m['shop_name']}',
        shopRated = m['shop_rated'] == true,
        products = ((m['products'] as List?) ?? const [])
            .map((p) => PendingReviewProduct.fromMap(Map<String, dynamic>.from(p as Map))).toList();
  final String vendorOrderId, customerOrderId, shopName;
  final bool shopRated;
  final List<PendingReviewProduct> products;
}

class ShopFeedback {
  ShopFeedback({
    required this.id, required this.isShopRating, required this.customerId, required this.rating,
    required this.subject, required this.createdAt, this.comment, this.reply, this.tags = const [], this.hidden = false,
  });
  final String id, customerId, subject;
  final bool isShopRating, hidden;
  final int rating;
  final String? comment;
  String? reply;
  final List<String> tags;
  final DateTime createdAt;
  String? reviewerName;
}
