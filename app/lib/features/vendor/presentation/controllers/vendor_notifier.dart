import 'package:flutter/foundation.dart' hide Category;

import '../../../marketplace/data/models/category_model.dart';
import '../../../marketplace/data/models/product_model.dart';
import '../../../marketplace/data/models/vendor_model.dart';
import '../../data/models/vendor_dashboard_stats.dart';
import '../../data/models/vendor_order_model.dart';
import '../../data/repositories/vendor_repository.dart';

enum VendorStatusState { initial, loading, loaded, error }

class VendorNotifier extends ChangeNotifier {
  VendorNotifier({VendorRepository? repository})
      : _repository = repository ?? VendorRepository() {
    current = this;
  }

  /// The live instance for the signed-in account (used when a "shop
  /// approved" alert arrives, so the dashboard updates at once).
  static VendorNotifier? current;
  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    if (identical(current, this)) current = null;
    super.dispose();
  }

  final VendorRepository _repository;

  VendorStatusState _status = VendorStatusState.initial;
  Vendor? _vendorStore;
  VendorDashboardStats? _dashboardStats;
  List<Product> _products = [];
  List<Category> _categories = [];
  List<VendorOrder> _orders = [];
  VendorOrder? _currentOrder;
  String? _errorMessage;
  // The Orders tab opens on orders that still need work.
  String _orderFilter = 'active';

  // Getters
  VendorStatusState get status => _status;
  bool get isLoading => _status == VendorStatusState.loading;
  Vendor? get vendorStore => _vendorStore;
  Vendor? get vendor => _vendorStore;
  VendorDashboardStats? get dashboardStats => _dashboardStats;
  List<Product> get products => _products;
  List<Category> get categories => _categories;
  List<VendorOrder> get orders => _orders;
  VendorOrder? get currentOrder => _currentOrder;
  String? get errorMessage => _errorMessage;
  String get orderFilter => _orderFilter;

  bool get isApproved => _vendorStore?.status == 'active';
  bool get isPending => _vendorStore?.status == 'pending';
  bool get isSuspended => _vendorStore?.status == 'suspended';
  bool get hasStore => _vendorStore != null;

  /// Makes sure the shop is known before loading its data. Any vendor tab can
  /// be opened first (Home is the first tab), so every loader calls this
  /// instead of assuming the dashboard already ran. One request is shared if
  /// several tabs ask at the same time.
  Future<bool> _ensureStore() async {
    if (_vendorStore != null) return true;
    _storeFetch ??=
        _repository.getMyVendorStore().whenComplete(() => _storeFetch = null);
    try {
      _vendorStore = await _storeFetch;
      if (_vendorStore != null) notifyListeners();
    } catch (e) {
      _errorMessage = e.toString();
    }
    return _vendorStore != null;
  }

  Future<Vendor?>? _storeFetch;

  /// The signed-in shop's id, loading the shop first if needed.
  Future<String?> ensureStoreId() async =>
      await _ensureStore() ? _vendorStore!.id : null;

  /// Loads the active vendor profile and initial dashboard data
  Future<void> loadVendorProfile() async {
    _status = VendorStatusState.loading;
    _errorMessage = null;
    notifyListeners();

    try {
      _vendorStore = await _repository.getMyVendorStore();
      if (_vendorStore != null && _vendorStore!.status == 'active') {
        _dashboardStats = await _repository.getDashboardStats(_vendorStore!.id);
      }
      _status = VendorStatusState.loaded;
    } catch (e) {
      _status = VendorStatusState.error;
      _errorMessage = e.toString();
    }
    notifyListeners();
  }

  /// Refreshes dashboard statistics
  Future<void> refreshDashboard() async {
    if (!await _ensureStore()) return;
    try {
      _dashboardStats = await _repository.getDashboardStats(_vendorStore!.id);
      notifyListeners();
    } catch (e) {
      debugPrint('Error refreshing vendor dashboard: $e');
    }
  }

  /// Submits application for a new vendor store
  Future<bool> applyForVendor({
    required String shopName,
    required String slug,
    String? description,
    String? phone,
    String? location,
    String? email,
  }) async {
    _status = VendorStatusState.loading;
    _errorMessage = null;
    notifyListeners();

    try {
      final res = await _repository.applyForVendor(
        shopName: shopName,
        slug: slug,
        description: description,
        phone: phone,
        location: location,
        email: email,
      );

      // Re-fetch store
      _vendorStore = await _repository.getMyVendorStore();
      _status = VendorStatusState.loaded;
      notifyListeners();
      return res['success'] == true;
    } catch (e) {
      _status = VendorStatusState.error;
      _errorMessage = e.toString();
      notifyListeners();
      return false;
    }
  }

  /// Loads products for this vendor
  Future<void> loadProducts() async {
    _status = VendorStatusState.loading;
    _errorMessage = null;
    notifyListeners();
    if (!await _ensureStore()) {
      _status = _errorMessage == null
          ? VendorStatusState.loaded
          : VendorStatusState.error;
      notifyListeners();
      return;
    }

    try {
      _products = await _repository.getVendorProducts(_vendorStore!.id);
      _status = VendorStatusState.loaded;
    } catch (e) {
      _status = VendorStatusState.error;
      _errorMessage = e.toString();
    }
    notifyListeners();
  }

  /// Loads active categories for product assignment.
  Future<void> loadCategories({bool force = false}) async {
    if (_categories.isNotEmpty && !force) return;
    try {
      _categories = await _repository.getCategories();
      notifyListeners();
    } catch (e) {
      debugPrint('Error loading categories: $e');
    }
  }

  /// Saves or creates a product
  Future<bool> saveProduct({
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
    if (!await _ensureStore()) return false;
    try {
      final res = await _repository.saveProduct(
        vendorId: _vendorStore!.id,
        productId: productId,
        name: name,
        description: description,
        price: price,
        compareAtPrice: compareAtPrice,
        costPrice: costPrice,
        stockQuantity: stockQuantity,
        categoryId: categoryId,
        sku: sku,
        status: status,
        imageUrl: imageUrl,
      );

      lastSavedProductId = res['product_id']?.toString() ?? productId;
      await loadProducts();
      await refreshDashboard();
      return res['success'] == true;
    } catch (e) {
      _errorMessage = e.toString();
      notifyListeners();
      return false;
    }
  }

  /// Id of the product created or updated by the last [saveProduct].
  String? lastSavedProductId;

  /// Saves the full photo list for a product (main photo first).
  Future<bool> setProductImages(String productId, List<String> urls) async {
    try {
      await _repository.setProductImages(productId, urls);
      await loadProducts();
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      notifyListeners();
      return false;
    }
  }

  /// Uploads product image
  Future<String?> uploadImage(
    Uint8List bytes,
    String fileName, {
    String mimeType = 'image/jpeg',
  }) async {
    if (!await _ensureStore()) return null;
    try {
      return await _repository.uploadProductImage(
        vendorId: _vendorStore!.id,
        bytes: bytes,
        fileName: fileName,
        mimeType: mimeType,
      );
    } catch (e) {
      _errorMessage = e.toString();
      notifyListeners();
      return null;
    }
  }

  /// Deactivates product
  Future<bool> deactivateProduct(String productId) async {
    if (!await _ensureStore()) return false;
    try {
      await _repository.deactivateProduct(_vendorStore!.id, productId);
      await loadProducts();
      await refreshDashboard();
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      notifyListeners();
      return false;
    }
  }

  /// Loads vendor orders
  Future<void> loadOrders({String? status}) async {
    _status = VendorStatusState.loading;
    _errorMessage = null;
    if (status != null) _orderFilter = status;
    notifyListeners();
    if (!await _ensureStore()) {
      _status = _errorMessage == null
          ? VendorStatusState.loaded
          : VendorStatusState.error;
      notifyListeners();
      return;
    }

    try {
      _orders = await _repository.getVendorOrders(_vendorStore!.id,
          statusFilter: _orderFilter);
      _status = VendorStatusState.loaded;
    } catch (e) {
      _status = VendorStatusState.error;
      _errorMessage = e.toString();
    }
    notifyListeners();
  }

  /// "Clear all" on the Cancelled filter. Returns how many were cleared,
  /// or null on failure.
  Future<int?> clearCancelledOrders() async {
    try {
      final n = await _repository.clearCancelledOrders();
      await loadOrders();
      return n;
    } catch (e) {
      _errorMessage = 'Could not clear cancelled orders. Check your connection and try again.';
      notifyListeners();
      return null;
    }
  }

  /// Loads a single order detail
  Future<void> loadOrderDetail(String vendorOrderId) async {
    _status = VendorStatusState.loading;
    _errorMessage = null;
    notifyListeners();

    try {
      _currentOrder = await _repository.getVendorOrderDetail(vendorOrderId);
      _status = VendorStatusState.loaded;
    } catch (e) {
      _status = VendorStatusState.error;
      _errorMessage = e.toString();
    }
    notifyListeners();
  }

  /// Updates an order fulfillment status
  Future<bool> updateOrderStatus(String vendorOrderId, String newStatus,
      {String? notes}) async {
    try {
      final res = await _repository.updateOrderStatus(
        vendorOrderId: vendorOrderId,
        newStatus: newStatus,
        notes: notes,
      );

      // Refresh current order and order list
      await loadOrderDetail(vendorOrderId);
      await loadOrders();
      await refreshDashboard();
      return res['success'] == true;
    } catch (e) {
      _errorMessage = e.toString();
      notifyListeners();
      return false;
    }
  }
}
