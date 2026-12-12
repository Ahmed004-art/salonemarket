import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../features/cart/presentation/controllers/cart_notifier.dart';
import '../theme/app_theme.dart';

/// Persistent customer shell: keeps the bottom navigation bar visible across
/// Home, Categories, Cart, Orders and Account, and preserves each tab's state
/// (scroll position, filters) when switching between them.
class MainShell extends StatelessWidget {
  const MainShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  void _onTap(int index) {
    HapticFeedback.selectionClick();
    navigationShell.goBranch(
      index,
      // Tapping the active tab again returns it to its first screen.
      initialLocation: index == navigationShell.currentIndex,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cartCount = context.watch<CartNotifier>().itemCount;

    return Scaffold(
      body: navigationShell,
      bottomNavigationBar: DecoratedBox(
        decoration: const BoxDecoration(
          color: SaloneColors.surface,
          border: Border(top: BorderSide(color: SaloneColors.border)),
          boxShadow: [
            BoxShadow(
              color: Color(0x0F0B2A6F),
              blurRadius: 20,
              offset: Offset(0, -4),
            ),
          ],
        ),
        child: NavigationBar(
          selectedIndex: navigationShell.currentIndex,
          onDestinationSelected: _onTap,
          destinations: [
            const NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home_rounded),
              label: 'Home',
            ),
            const NavigationDestination(
              icon: Icon(Icons.grid_view_outlined),
              selectedIcon: Icon(Icons.grid_view_rounded),
              label: 'Categories',
            ),
            NavigationDestination(
              icon: Badge(
                isLabelVisible: cartCount > 0,
                label: Text(cartCount > 99 ? '99+' : '$cartCount'),
                child: const Icon(Icons.shopping_bag_outlined),
              ),
              selectedIcon: Badge(
                isLabelVisible: cartCount > 0,
                label: Text(cartCount > 99 ? '99+' : '$cartCount'),
                child: const Icon(Icons.shopping_bag_rounded),
              ),
              label: 'Cart',
            ),
            const NavigationDestination(
              icon: Icon(Icons.receipt_long_outlined),
              selectedIcon: Icon(Icons.receipt_long_rounded),
              label: 'Orders',
            ),
            const NavigationDestination(
              icon: Icon(Icons.person_outline_rounded),
              selectedIcon: Icon(Icons.person_rounded),
              label: 'Account',
            ),
          ],
        ),
      ),
    );
  }
}

enum ShellRole { vendor, admin }

/// Bottom navigation for shop and admin accounts. Only features that
/// concern that account type are shown; shops keep Home and Categories to
/// see the marketplace as customers do.
class RoleShell extends StatelessWidget {
  const RoleShell({super.key, required this.navigationShell, required this.role});

  final StatefulNavigationShell navigationShell;
  final ShellRole role;

  static const _vendorTabs = [
    (Icons.home_outlined, Icons.home_rounded, 'Home'),
    (Icons.grid_view_outlined, Icons.grid_view_rounded, 'Categories'),
    (Icons.receipt_long_outlined, Icons.receipt_long_rounded, 'Orders'),
    (Icons.inventory_2_outlined, Icons.inventory_2_rounded, 'Products'),
    (Icons.storefront_outlined, Icons.storefront_rounded, 'My Shop'),
  ];

  static const _adminTabs = [
    (Icons.space_dashboard_outlined, Icons.space_dashboard_rounded, 'Dashboard'),
    (Icons.receipt_long_outlined, Icons.receipt_long_rounded, 'Orders'),
    (Icons.account_balance_outlined, Icons.account_balance_rounded, 'Money'),
    (Icons.people_outline_rounded, Icons.people_rounded, 'Users'),
    (Icons.person_outline_rounded, Icons.person_rounded, 'Account'),
  ];

  @override
  Widget build(BuildContext context) {
    final tabs = role == ShellRole.vendor ? _vendorTabs : _adminTabs;
    return Scaffold(
      body: navigationShell,
      bottomNavigationBar: DecoratedBox(
        decoration: const BoxDecoration(
          color: SaloneColors.surface,
          border: Border(top: BorderSide(color: SaloneColors.border)),
        ),
        child: NavigationBar(
          selectedIndex: navigationShell.currentIndex,
          onDestinationSelected: (i) {
            HapticFeedback.selectionClick();
            navigationShell.goBranch(i, initialLocation: i == navigationShell.currentIndex);
          },
          destinations: [
            for (final t in tabs) NavigationDestination(icon: Icon(t.$1), selectedIcon: Icon(t.$2), label: t.$3),
          ],
        ),
      ),
    );
  }
}
