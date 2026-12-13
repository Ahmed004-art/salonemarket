import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:salonemarket/core/theme/app_theme.dart';
import 'package:salonemarket/features/marketplace/data/models/category_model.dart';
import 'package:salonemarket/features/marketplace/data/models/product_model.dart';
import 'package:salonemarket/features/marketplace/data/models/vendor_model.dart';
import 'package:salonemarket/features/vendor/data/models/vendor_dashboard_stats.dart';
import 'package:salonemarket/features/vendor/data/models/vendor_order_model.dart';
import 'package:salonemarket/features/vendor/data/repositories/vendor_repository.dart';
import 'package:salonemarket/features/vendor/presentation/controllers/vendor_notifier.dart';
import 'package:salonemarket/features/vendor/presentation/screens/vendor_dashboard_screen.dart';
import 'package:salonemarket/features/vendor/presentation/screens/vendor_order_detail_screen.dart';
import 'package:salonemarket/features/vendor/presentation/screens/vendor_product_form_screen.dart';
import 'package:salonemarket/features/vendor/presentation/screens/vendor_products_screen.dart';

class _FakeVendorRepository implements VendorRepository {
  @override
  Future<int> clearCancelledOrders() async => 0;

  @override
  Future<void> setProductImages(String productId, List<String> urls) async {}

  @override
  String? get currentUserId => 'user-1';

  @override
  Future<Vendor?> getMyVendorStore() async => const Vendor(
        id: 'vendor-1',
        profileId: 'user-1',
        shopName: 'Freetown Fresh Market & Electronics',
        slug: 'freetown-fresh-market',
        status: 'active',
      );

  @override
  Future<VendorDashboardStats> getDashboardStats(String vendorId) async =>
      VendorDashboardStats(
        vendorId: vendorId,
        shopName: 'Freetown Fresh Market & Electronics',
        status: 'active',
        totalProducts: 42,
        activeProducts: 38,
        pendingOrders: 7,
        completedOrders: 128,
        totalSales: 125430.50,
        todaySales: 3450.00,
        weekSales: 18900.00,
        monthSales: 64200.00,
        recentOrders: [
          VendorRecentOrder(
            id: 'vo-1',
            customerOrderId: '12345678-abcd-ef00-1234-567890abcdef',
            status: 'processing',
            paymentStatus: 'paid',
            subtotal: 1250.00,
            vendorPayout: 1187.50,
            customerName: 'Aminata Bangura-Kamara',
            itemCount: 3,
            createdAt: DateTime(2026, 11, 20),
          ),
        ],
      );

  @override
  Future<List<Category>> getCategories() async => const [
        Category(id: 'cat-1', name: 'Electronics & Mobile', slug: 'electronics'),
        Category(id: 'cat-2', name: 'Fresh Produce', slug: 'fresh-produce'),
      ];

  @override
  Future<Map<String, dynamic>> applyForVendor({
    required String shopName,
    required String slug,
    String? description,
    String? phone,
    String? location,
    String? email,
  }) async =>
      {'success': true};

  @override
  Future<void> deactivateProduct(String vendorId, String productId) async {}

  @override
  Future<VendorOrder?> getVendorOrderDetail(String vendorOrderId) async =>
      VendorOrder(
        id: vendorOrderId,
        customerOrderId: '12345678-abcd-ef00-1234-567890abcdef',
        vendorId: 'vendor-1',
        customerId: 'cust-1',
        status: 'confirmed',
        paymentStatus: 'paid',
        subtotal: 500.0,
        deliveryFee: 25.0,
        commissionAmount: 25.0,
        vendorPayout: 475.0,
        createdAt: DateTime(2026, 11, 20),
        customerName: 'Mariama Sesay',
        customerPhone: '076123456',
        shippingAddress: '12 Wilkinson Road, Freetown',
        items: const [
          VendorOrderItem(
            id: 'item-1',
            productName: 'Sierra Leone Coffee Beans',
            quantity: 2,
            unitPrice: 250.0,
            lineTotal: 500.0,
          ),
        ],
      );

  @override
  Future<List<VendorOrder>> getVendorOrders(
    String vendorId, {
    String? statusFilter,
  }) async =>
      [];

  @override
  Future<List<Product>> getVendorProducts(String vendorId) async => const [
        Product(
          id: 'prod-1',
          vendorId: 'vendor-1',
          name: 'Premium Sierra Leone Roasted Coffee Beans 500g',
          slug: 'coffee-beans',
          price: 250.0,
          stockQuantity: 15,
          sku: 'SL-COFFEE-500G',
          categoryId: 'cat-2',
        ),
      ];

  @override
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
  }) async =>
      {'success': true};

  @override
  Future<Map<String, dynamic>> updateOrderStatus({
    required String vendorOrderId,
    required String newStatus,
    String? notes,
  }) async =>
      {'success': true};

  @override
  Future<String> uploadProductImage({
    required String vendorId,
    required Uint8List bytes,
    required String fileName,
    String mimeType = 'image/jpeg',
  }) async =>
      'https://example.com/product-images/$vendorId/$fileName';
}

Widget _wrapWithTextScale(Widget child, {double textScale = 1.0}) {
  return Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(textScale),
      ),
      child: child,
    ),
  );
}

void main() {
  // Home is the shop's first tab, so Orders/Products can be opened before the
  // dashboard ever loads the shop. They must load it themselves.
  test('Vendor Products and Orders load without visiting the dashboard first', () async {
    final products = VendorNotifier(repository: _FakeVendorRepository());
    await products.loadProducts();
    expect(products.vendorStore?.id, 'vendor-1');
    expect(products.products, isNotEmpty);

    final orders = VendorNotifier(repository: _FakeVendorRepository());
    await Future.wait([orders.loadOrders(), orders.loadProducts()]);
    expect(orders.status, VendorStatusState.loaded);
    expect(await orders.ensureStoreId(), 'vendor-1');
  });

  testWidgets(
      'VendorDashboardScreen renders without overflow on narrow screens and large text',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final notifier = VendorNotifier(repository: _FakeVendorRepository());

    await tester.pumpWidget(
      ChangeNotifierProvider<VendorNotifier>.value(
        value: notifier,
        child: MaterialApp(
          theme: SaloneMarketTheme.lightTheme,
          home: _wrapWithTextScale(
            const VendorDashboardScreen(),
            textScale: 1.3,
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Store Overview'), findsOneWidget);
    expect(find.text('Completed Orders'), findsOneWidget);
    expect(find.text('Add Product'), findsOneWidget);
    expect(find.text('Manage Orders'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'VendorProductsScreen renders without overflow on narrow screens and large text',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final notifier = VendorNotifier(repository: _FakeVendorRepository());
    await notifier.loadVendorProfile();

    await tester.pumpWidget(
      ChangeNotifierProvider<VendorNotifier>.value(
        value: notifier,
        child: MaterialApp(
          theme: SaloneMarketTheme.lightTheme,
          home: _wrapWithTextScale(
            const VendorProductsScreen(),
            textScale: 1.3,
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('My Products'), findsOneWidget);
    expect(
      find.text('Premium Sierra Leone Roasted Coffee Beans 500g'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'VendorProductFormScreen uses device upload, loads categories, and omits URL field',
      (WidgetTester tester) async {
    final notifier = VendorNotifier(repository: _FakeVendorRepository());

    await tester.pumpWidget(
      ChangeNotifierProvider<VendorNotifier>.value(
        value: notifier,
        child: MaterialApp(
          theme: SaloneMarketTheme.lightTheme,
          home: _wrapWithTextScale(
            const VendorProductFormScreen(),
            textScale: 1.3,
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Upload from Device'), findsOneWidget);
    expect(find.text('Tap to upload product image from device'), findsOneWidget);
    expect(find.text('Publish immediately'), findsOneWidget);
    expect(find.text('Optional Details (Discount Price & SKU)'), findsOneWidget);
    expect(find.text('Category'), findsOneWidget);
    expect(find.text('Product Image URL'), findsNothing);
    expect(notifier.categories.length, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'VendorOrderDetailScreen shows intuitive next action and Call button',
      (WidgetTester tester) async {
    final notifier = VendorNotifier(repository: _FakeVendorRepository());

    await tester.pumpWidget(
      ChangeNotifierProvider<VendorNotifier>.value(
        value: notifier,
        child: MaterialApp(
          theme: SaloneMarketTheme.lightTheme,
          home: _wrapWithTextScale(
            const VendorOrderDetailScreen(vendorOrderId: 'vo-1'),
            textScale: 1.2,
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Start preparing'), findsOneWidget);
    // Delivery needs the customer's code; cancelling (with refund) is only
    // offered on wallet-paid orders, so this older order has neither button.
    expect(find.text('Out for delivery'), findsOneWidget);
    expect(find.text('Cancel Order'), findsNothing);
    expect(find.text('Call'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
