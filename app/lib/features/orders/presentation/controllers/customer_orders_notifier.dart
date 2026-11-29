import 'package:flutter/foundation.dart';
import '../../data/models/customer_order_model.dart';
import '../../data/repositories/customer_orders_repository.dart';

class CustomerOrdersNotifier extends ChangeNotifier {
  CustomerOrdersNotifier({CustomerOrdersRepository? repository})
      : _repository = repository ?? CustomerOrdersRepository();

  final CustomerOrdersRepository _repository;

  List<CustomerOrder> _orders = [];
  bool _isLoading = false;
  bool _isMutating = false;
  String? _errorMessage;
  String _currentFilter = 'all';

  List<CustomerOrder> get orders => _orders;
  bool get isLoading => _isLoading;
  bool get isMutating => _isMutating;
  String? get errorMessage => _errorMessage;
  String get currentFilter => _currentFilter;

  Future<void> loadOrders({String? filter}) async {
    if (filter != null) {
      _currentFilter = filter;
    }

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _orders = await _repository.getOrders(statusFilter: _currentFilter);
    } catch (e) {
      _errorMessage = 'Failed to load order history.';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  void setFilter(String filter) {
    if (_currentFilter == filter) return;
    loadOrders(filter: filter);
  }

  /// Safely cancels an eligible unpaid order and refreshes the order list.
  Future<bool> cancelOrder(String orderId, {String? reason}) async {
    if (_isMutating) return false;
    _isMutating = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final res = await _repository.cancelUnpaidOrder(orderId, reason: reason);
      if (res['success'] == true) {
        await loadOrders();
        return true;
      }
      _errorMessage = res['error']?.toString() ?? 'Unable to cancel order.';
      return false;
    } catch (e) {
      _errorMessage = 'Unable to cancel order: $e';
      return false;
    } finally {
      _isMutating = false;
      notifyListeners();
    }
  }

  /// Soft-hides a closed (cancelled, refunded, or fulfilled) order from customer history.
  Future<bool> archiveOrder(String orderId) async {
    if (_isMutating) return false;
    _isMutating = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final ok = await _repository.archiveOrder(orderId);
      if (ok) {
        _orders = _orders.where((o) => o.id != orderId).toList();
        return true;
      }
      _errorMessage = 'Only cancelled or completed orders can be hidden.';
      return false;
    } catch (e) {
      _errorMessage = 'Could not hide order: $e';
      return false;
    } finally {
      _isMutating = false;
      notifyListeners();
    }
  }
}
