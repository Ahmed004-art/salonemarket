import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../features/cart/presentation/controllers/cart_notifier.dart';
import '../theme/app_theme.dart';
import '../../features/chat/presentation/chat_inbox_notifier.dart';
import 'notification_bell.dart';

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

    return ShellBackHandler(
      navigationShell: navigationShell,
      child: Scaffold(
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
                icon: _ChatsBadge(child: Icon(Icons.forum_outlined)),
                selectedIcon: _ChatsBadge(child: Icon(Icons.forum_rounded)),
                label: 'Chats',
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
                icon: _AlertDot(child: Icon(Icons.person_outline_rounded)),
                selectedIcon: _AlertDot(child: Icon(Icons.person_rounded)),
                label: 'Account',
              ),
            ],
          ),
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
  const RoleShell(
      {super.key, required this.navigationShell, required this.role});

  final StatefulNavigationShell navigationShell;
  final ShellRole role;

  static const _vendorTabs = [
    (Icons.home_outlined, Icons.home_rounded, 'Home'),
    (Icons.forum_outlined, Icons.forum_rounded, 'Chats'),
    (Icons.receipt_long_outlined, Icons.receipt_long_rounded, 'Orders'),
    (Icons.inventory_2_outlined, Icons.inventory_2_rounded, 'Products'),
    (Icons.storefront_outlined, Icons.storefront_rounded, 'My Shop'),
  ];

  static const _adminTabs = [
    (
      Icons.space_dashboard_outlined,
      Icons.space_dashboard_rounded,
      'Dashboard'
    ),
    (Icons.forum_outlined, Icons.forum_rounded, 'Help chats'),
    (Icons.receipt_long_outlined, Icons.receipt_long_rounded, 'Orders'),
    (Icons.account_balance_outlined, Icons.account_balance_rounded, 'Money'),
    (Icons.person_outline_rounded, Icons.person_rounded, 'Account'),
  ];

  @override
  Widget build(BuildContext context) {
    final tabs = role == ShellRole.vendor ? _vendorTabs : _adminTabs;
    return ShellBackHandler(
      navigationShell: navigationShell,
      child: Scaffold(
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
              navigationShell.goBranch(i,
                  initialLocation: i == navigationShell.currentIndex);
            },
            destinations: [
              for (final (i, t) in tabs.indexed)
                NavigationDestination(
                  // Last tab (My Shop / Account) holds the notifications inbox.
                  // Second tab is Chats.
                  icon: i == tabs.length - 1
                      ? _AlertDot(child: Icon(t.$1))
                      : i == 1
                          ? _ChatsBadge(child: Icon(t.$1))
                          : Icon(t.$1),
                  selectedIcon: i == tabs.length - 1
                      ? _AlertDot(child: Icon(t.$2))
                      : i == 1
                          ? _ChatsBadge(child: Icon(t.$2))
                          : Icon(t.$2),
                  label: t.$3,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Android back button for the bottom-tab shells. Back first closes any open
/// page inside the tab (handled by the tab's own navigator); on a tab's first
/// screen it returns to the tab you came from, then to the first tab, and
/// only exits the app when pressed twice on the first tab.
class ShellBackHandler extends StatefulWidget {
  const ShellBackHandler(
      {super.key, required this.navigationShell, required this.child});

  final StatefulNavigationShell navigationShell;
  final Widget child;

  @override
  State<ShellBackHandler> createState() => _ShellBackHandlerState();
}

class _ShellBackHandlerState extends State<ShellBackHandler> {
  final List<int> _history = [];
  bool _goingBack = false;
  DateTime? _lastBackOnFirstTab;

  int? _current;

  /// Records tab switches (however they happen: tab bar, links, pushes).
  void _track(int to) {
    final from = _current;
    _current = to;
    if (from == null || from == to) return;
    if (!_goingBack) {
      _history.remove(from);
      _history.add(from);
    }
    _history.remove(to);
    _goingBack = false;
  }

  void _onBack() {
    final shell = widget.navigationShell;
    if (_history.isNotEmpty) {
      _goingBack = true;
      shell.goBranch(_history.removeLast());
      return;
    }
    if (shell.currentIndex != 0) {
      _goingBack = true;
      shell.goBranch(0);
      return;
    }
    final now = DateTime.now();
    if (_lastBackOnFirstTab != null &&
        now.difference(_lastBackOnFirstTab!) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _lastBackOnFirstTab = now;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(
        content: Text('Press back again to exit'),
        duration: Duration(seconds: 2),
      ));
  }

  @override
  Widget build(BuildContext context) {
    _track(widget.navigationShell.currentIndex);
    // BackButtonListener hears the back button before the router. If a page
    // is open (inside the tab or on top of the shell), let the router close
    // it; otherwise handle tab history here instead of closing the app.
    return BackButtonListener(
      onBackButtonPressed: () async {
        if (GoRouter.of(context).canPop()) return false;
        _onBack();
        return true;
      },
      child: widget.child,
    );
  }
}

/// Small red dot on a tab icon while there are unread notifications.
class _AlertDot extends StatelessWidget {
  const _AlertDot({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Badge(
      isLabelVisible: unreadNotifications(context) > 0,
      smallSize: 9,
      backgroundColor: const Color(0xFFE5484D),
      child: child,
    );
  }
}

/// Unread chat messages on the Chats tab.
class _ChatsBadge extends StatelessWidget {
  const _ChatsBadge({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    int n;
    try {
      n = context.select<ChatInboxNotifier, int>((c) => c.totalUnread);
    } on ProviderNotFoundException {
      n = 0;
    }
    return Badge(
      isLabelVisible: n > 0,
      backgroundColor: const Color(0xFF16A34A),
      label: Text(n > 99 ? '99+' : '$n', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800)),
      child: child,
    );
  }
}
