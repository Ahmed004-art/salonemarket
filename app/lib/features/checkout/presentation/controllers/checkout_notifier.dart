import 'package:flutter/foundation.dart';
import '../../../cart/data/models/cart_item_model.dart';
import '../../data/models/checkout_result_model.dart';
import '../../data/repositories/checkout_repository.dart';
import '../../../wallet/data/wallet_repository.dart';

/// Central state manager for checkout preparation and order initiation.
class CheckoutNotifier extends ChangeNotifier {
  CheckoutNotifier({CheckoutRepository? repository})
      : _repository = repository ?? CheckoutRepository();

  final CheckoutRepository _repository;

  bool _isProcessing = false;
  String? _errorMessage;
  CheckoutResult? _lastResult;

  bool get isProcessing => _isProcessing;
  String? get errorMessage => _errorMessage;
  CheckoutResult? get lastResult => _lastResult;

  /// Prepares and executes the authoritative checkout initialization.
  Future<bool> processCheckout({
    required List<CartItem> items,
    required String addressId,
    String? notes,
  }) async {
    _isProcessing = true;
    _errorMessage = null;
    notifyListeners();

    // 1. Sync cart to backend
    final synced = await _repository.syncCartToSupabase(items);
    if (!synced) {
      _errorMessage =
          'Could not synchronize cart items with backend. Please try again.';
      _isProcessing = false;
      notifyListeners();
      return false;
    }

    // 2. Call initiate-checkout Edge Function
    final result = await _repository.initiateCheckout(
      shippingAddressId: addressId,
      notes: notes,
    );

    _lastResult = result;
    if (result.isSuccess) {
      _errorMessage = null;
      _isProcessing = false;
      notifyListeners();
      return true;
    } else {
      _errorMessage = result.errorMessage ?? 'Checkout preparation failed.';
      _isProcessing = false;
      notifyListeners();
      return false;
    }
  }

  /// Result of the last wallet checkout (customer_order_id, total, wallet_balance...).
  Map<String, dynamic>? lastWalletOrder;

  /// True when the last failure was a low wallet balance.
  bool lastFailureWasBalance = false;

  /// Pays for the cart from the SaloneMarket wallet. The server recomputes
  /// prices, applies promo codes, holds the money until delivery and creates
  /// one delivery code per shop. Reuse [idempotencyKey] for retries so a
  /// double tap or a timeout never charges twice.
  Future<bool> processWalletCheckout({
    required List<CartItem> items,
    required String addressId,
    required String idempotencyKey,
    String? notes,
    List<String> promoCodes = const [],
    Map<String, dynamic>? delivery,
  }) async {
    _isProcessing = true;
    _errorMessage = null;
    lastFailureWasBalance = false;
    notifyListeners();

    try {
      final synced = await _repository.syncCartToSupabase(items);
      if (!synced) {
        throw StateError(
            'Could not save your cart. Check your connection and try again.');
      }
      lastWalletOrder = await WalletRepository().walletCheckout(
        idempotencyKey: idempotencyKey,
        addressId: addressId,
        notes: notes,
        promoCodes: promoCodes,
        delivery: delivery,
      );
      // A retry after a lost response replays the original order. The sync
      // above put the bought items back in the server cart, so empty it.
      if (lastWalletOrder?['idempotent_replay'] == true) {
        await _repository.syncCartToSupabase(const []);
      }
      _isProcessing = false;
      notifyListeners();
      return true;
    } catch (e) {
      _errorMessage = e is StateError ? e.message : friendlyError(e);
      lastFailureWasBalance = (_errorMessage ?? '')
          .toLowerCase()
          .contains('insufficient wallet balance');
      _isProcessing = false;
      notifyListeners();
      return false;
    }
  }

  void clearError() {
    _errorMessage = null;
    notifyListeners();
  }

  void reset() {
    _isProcessing = false;
    _errorMessage = null;
    _lastResult = null;
    notifyListeners();
  }
}
