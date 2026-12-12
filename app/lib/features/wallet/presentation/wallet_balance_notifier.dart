import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_theme.dart';
import '../data/wallet_repository.dart';
import 'wallet_widgets.dart' show sle;

/// The signed-in customer's wallet balance, shown at the top of the app.
/// Created per user (see the user scope in main.dart), so it never shows
/// another account's balance.
class WalletBalanceNotifier extends ChangeNotifier {
  WalletBalanceNotifier() {
    current = this;
    refresh();
  }

  /// Lets push notifications refresh the balance without a BuildContext.
  static WalletBalanceNotifier? current;

  double? _balance;
  bool _loading = false;
  bool _disposed = false;

  double? get balance => _balance;

  Future<void> refresh() async {
    if (_loading || !AppConstants.isSupabaseConfigured) return;
    _loading = true;
    try {
      final w = await WalletRepository().getWallet();
      _balance = w.balance;
      if (!_disposed) notifyListeners();
    } catch (_) {
      // Not signed in or offline: keep the last known value.
    } finally {
      _loading = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (identical(current, this)) current = null;
    super.dispose();
  }
}

/// Compact balance pill for app bars; opens the wallet.
class WalletBalanceChip extends StatelessWidget {
  const WalletBalanceChip({super.key, this.onDark = false});
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final balance = context.watch<WalletBalanceNotifier>().balance;
    final fg = onDark ? Colors.white : SaloneColors.primary;
    return Material(
      color: onDark ? Colors.white.withValues(alpha: 0.16) : SaloneColors.primaryTint,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => context.push(Routes.wallet),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.account_balance_wallet_rounded, size: 17, color: fg),
            const SizedBox(width: 6),
            Text(
              balance == null ? 'Wallet' : sle(balance),
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: fg),
            ),
          ]),
        ),
      ),
    );
  }
}
