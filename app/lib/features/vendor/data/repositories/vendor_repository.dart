import 'package:flutter/foundation.dart' hide Category;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../marketplace/data/models/category_model.dart';
import '../../../marketplace/data/models/product_model.dart';
import '../../../marketplace/data/models/vendor_model.dart';
import '../models/vendor_dashboard_stats.dart';
import '../models/vendor_order_model.dart';

class VendorRepository {
  VendorRepository({SupabaseClient? client})
      : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  String? get currentUserId => _client.auth.currentUser?.id;

  /// Fetches the vendor profile owned by the currently authenticated user.
  Future<Vendor?> getMyVendorStore() async {
    final uid = currentUserId;
    if (uid == null) return null;

    final response = await _client
        .from('vendors')
        .select()
        .eq('profile_id', uid)
        .maybeSingle();

    if (response == null) return null;
    return Vendor.fromMap(response);
  }

  /// Submits an application to become a verified vendor.
  Future<Map<String, dynamic>> applyForVendor({
    required String shopName,
    required String slug,
    String? description,
    String? phone,
    String? location,
    String? email,
  }) async {
    final response = await _client.rpc(
      'apply_for_vendor',
      params: {
        'p_shop_name': shopName,
        'p_slug': slug,
        'p_description': description,
        'p_phone': phone,
        'p_location': location ?? 'Freetown, Sierra Leone',
        'p_email': email,
      },
    );

    return Map<String, dynamic>.from(response as Map);
  }

  /// Fetches real-time dashboard analytics for the vendor.
  Future<VendorDashboardStats> getDashboardStats(String vendorId) async {
    final response = await _client.rpc(
      'vendor_get_dashboard_stats',
      params: {'p_vendor_id': vendorId},
    );

    return VendorDashboardStats.fromMap(
        Map<String, dynamic>.from(response as Map));
  }

  /// Fetches all products owned by this vendor.
  Future<List<Product>> getVendorProducts(String vendorId) async {
    final response = await _client.from('products').select('''
          *,
          categories:category_id (name),
          product_images (id, product_id, url, alt_text, sort_order, is_primary)
        ''').eq('vendor_id', vendorId).order('created_at', ascending: false);

    return (response as List)
        .whereType<Map<String, dynamic>>()
        .map(Product.fromMap)
        .toList();
  }

  /// Fetches active marketplace categories for product assignment.
  Future<List<Category>> getCategories() async {
    final response = await _client
        .from('categories')
        .select()
        .eq('is_active', true)
        .order('sort_order', ascending: true);

    return (response as List)
        .whereType<Map<String, dynamic>>()
        .map(Category.fromMap)
        .toList();
  }

  /// Creates or updates a product via trusted server RPC.
  Future<Map<String, dynamic>> saveProduct({
    required String vendorId,
    required String name,
    required double price,
    required int stockQuantity,
    String? productId,
    String? description,
    double? compareAtPrice,
    double? costPrice,
    String? categoryId,
    String? sku,
    String status = 'draft',
    String? imageUrl,
  }) async {
    final response = await _client.rpc(
      'vendor_save_product',
      params: {
        'p_vendor_id': vendorId,
        'p_product_id': productId,
        'p_name': name,
        'p_description': description,
        'p_price': price,
        'p_compare_at_price': compareAtPrice,
        'p_cost_price': costPrice,
        'p_stock_quantity': stockQuantity,
        'p_category_id': categoryId,
        'p_sku': sku,
        'p_status': status,
        'p_image_url': imageUrl,
      },
    );

    return Map<String, dynamic>.from(response as Map);
  }

  /// Replaces a product's photo list (max 5); the first is the main photo.
  Future<void> setProductImages(String productId, List<String> urls) async {
    await _client.rpc('vendor_set_product_images',
        params: {'p_product_id': productId, 'p_urls': urls});
  }

  /// Uploads product image to Supabase Storage 'product-images' bucket under `<vendor_id>/`.
  Future<String> uploadProductImage({
    required String vendorId,
    required Uint8List bytes,
    required String fileName,
    String mimeType = 'image/jpeg',
  }) async {
    final cleanFileName = '${DateTime.now().millisecondsSinceEpoch}_$fileName'
        .replaceAll(RegExp(r'[^a-zA-Z0-9_\.]'), '_');
    final storagePath = '$vendorId/$cleanFileName';

    await _client.storage.from('product-images').uploadBinary(
          storagePath,
          bytes,
          fileOptions: FileOptions(
            contentType: mimeType,
            upsert: true,
          ),
        );

    final publicUrl =
        _client.storage.from('product-images').getPublicUrl(storagePath);
    return publicUrl;
  }

  /// Safely deactivates or deletes a product.
  Future<void> deactivateProduct(String vendorId, String productId) async {
    await _client
        .from('products')
        .update({
          'status': 'inactive',
          'updated_at': DateTime.now().toIso8601String()
        })
        .eq('id', productId)
        .eq('vendor_id', vendorId);
  }

  /// Fetches orders belonging to this vendor.
  Future<List<VendorOrder>> getVendorOrders(String vendorId,
      {String? statusFilter}) async {
    var query = _client.from('vendor_orders').select('''
          *,
          profiles:customer_id (full_name, phone, avatar_url),
          customer_orders:customer_order_id (
            payment_status,
            payment_method,
            addresses:shipping_address_id (address_line_1, address_line_2, city, district, latitude, longitude)
          ),
          order_items (id, product_name, product_image_url, sku, quantity, unit_price, line_total)
        ''').eq('vendor_id', vendorId);

    // Orders the shop cleared from its list stay out of it.
    query = query.isFilter('vendor_hidden_at', null);
    if (statusFilter == 'active') {
      query = query.not('status', 'in', ['delivered', 'cancelled']);
    } else if (statusFilter != null && statusFilter != 'all') {
      query = query.eq('status', statusFilter);
    }

    final response = await query.order('created_at', ascending: false);

    final orders = (response as List)
        .whereType<Map<String, dynamic>>()
        .map(VendorOrder.fromMap)
        .toList();
    return _withCustomerCards(orders);
  }

  /// Fills in each customer's public name and picture (public_profiles view).
  /// Phone and address remain visible only for paid orders (database rules).
  Future<List<VendorOrder>> _withCustomerCards(List<VendorOrder> orders) async {
    final ids = orders
        .map((o) => o.customerId)
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();
    if (ids.isEmpty) return orders;
    try {
      final rows = await _client
          .from('public_profiles')
          .select('id, full_name, avatar_url')
          .inFilter('id', ids);
      final byId = {
        for (final p in (rows as List).cast<Map<String, dynamic>>())
          p['id'].toString(): p,
      };
      return orders.map((o) {
        final card = byId[o.customerId];
        if (card == null) return o;
        return o.withCustomerCard(
            card['full_name']?.toString(), card['avatar_url']?.toString());
      }).toList();
    } catch (_) {
      return orders;
    }
  }

  /// Fetches a single vendor order details.
  Future<VendorOrder?> getVendorOrderDetail(String vendorOrderId) async {
    final response = await _client.from('vendor_orders').select('''
          *,
          profiles:customer_id (full_name, phone, avatar_url),
          customer_orders:customer_order_id (
            payment_status,
            payment_method,
            addresses:shipping_address_id (address_line_1, address_line_2, city, district, latitude, longitude)
          ),
          order_items (id, product_name, product_image_url, sku, quantity, unit_price, line_total)
        ''').eq('id', vendorOrderId).maybeSingle();

    if (response == null) return null;
    final enriched = await _withCustomerCards([VendorOrder.fromMap(response)]);
    return enriched.first;
  }

  /// Advances an order's fulfillment status via server-verified RPC.
  Future<Map<String, dynamic>> updateOrderStatus({
    required String vendorOrderId,
    required String newStatus,
    String? notes,
  }) async {
    final response = await _client.rpc(
      'vendor_update_order_status',
      params: {
        'p_vendor_order_id': vendorOrderId,
        'p_new_status': newStatus,
        'p_notes': notes,
      },
    );

    return Map<String, dynamic>.from(response as Map);
  }

  /// Removes every cancelled order from the shop's list (records kept).
  Future<int> clearCancelledOrders() async {
    final res = await _client.rpc('vendor_clear_cancelled_orders');
    return ((res as Map?)?['cleared'] as num?)?.toInt() ?? 0;
  }
}
