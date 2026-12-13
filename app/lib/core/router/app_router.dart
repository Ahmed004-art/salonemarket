import '../../features/auth/presentation/screens/complete_signup_screen.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/address/data/models/address_model.dart';
import '../../features/address/presentation/screens/address_form_screen.dart';
import '../../features/address/presentation/screens/saved_addresses_screen.dart';
import '../../features/auth/presentation/controllers/auth_notifier.dart';
import '../../features/auth/presentation/screens/forgot_password_screen.dart';
import '../../features/auth/presentation/screens/login_screen.dart';
import '../../features/auth/presentation/screens/onboarding_screen.dart';
import '../../features/auth/presentation/screens/register_screen.dart';
import '../../features/auth/presentation/screens/reset_password_screen.dart';
import '../../features/auth/presentation/screens/splash_screen.dart';
import '../../features/auth/presentation/screens/verify_email_screen.dart';
import '../../features/auth/presentation/screens/welcome_screen.dart';
import '../../features/cart/presentation/screens/cart_screen.dart';
import '../../features/checkout/data/models/checkout_result_model.dart';
import '../../features/checkout/presentation/screens/checkout_screen.dart';
import '../../features/checkout/presentation/screens/order_confirmation_screen.dart';
import '../../features/marketplace/data/models/product_model.dart';
import '../../features/marketplace/presentation/screens/home_screen.dart';
import '../../features/marketplace/presentation/screens/product_catalog_screen.dart';
import '../../features/marketplace/presentation/screens/product_details_screen.dart';
import '../../features/payment/presentation/screens/receipt_screen.dart';
import '../../features/vendor/presentation/screens/vendor_apply_screen.dart';
import '../../features/vendor/presentation/screens/vendor_dashboard_screen.dart';
import '../../features/vendor/presentation/screens/vendor_order_detail_screen.dart';
import '../../features/vendor/presentation/screens/vendor_orders_screen.dart';
import '../../features/vendor/presentation/screens/vendor_product_form_screen.dart';
import '../../features/vendor/presentation/screens/vendor_products_screen.dart';
import '../../features/admin/presentation/screens/admin_dashboard_screen.dart';
import '../../features/admin/presentation/screens/admin_orders_screen.dart';
import '../../features/admin/presentation/screens/admin_payouts_screen.dart';
import '../../features/admin/presentation/screens/admin_products_screen.dart';
import '../../features/admin/presentation/screens/admin_transactions_screen.dart';
import '../../features/admin/presentation/screens/admin_users_screen.dart';
import '../../features/admin/presentation/screens/admin_vendors_screen.dart';
import '../../features/notifications/presentation/screens/notifications_screen.dart';
import '../../features/orders/presentation/screens/customer_order_detail_screen.dart';
import '../../features/orders/presentation/screens/customer_orders_screen.dart';
import '../../features/profile/presentation/screens/profile_edit_screen.dart';
import '../../features/profile/presentation/screens/profile_screen.dart';
import '../../features/profile/presentation/screens/settings_screen.dart';
import '../../features/admin/presentation/screens/admin_money_screen.dart';
import '../../features/admin/presentation/screens/admin_reviews_screen.dart';
import '../../features/vendor/presentation/screens/vendor_delivery_settings_screen.dart';
import '../../features/vendor/presentation/screens/vendor_promotions_screen.dart';
import '../../features/vendor/presentation/screens/vendor_shop_profile_screen.dart';
import '../../features/vendor/presentation/screens/vendor_reviews_screen.dart';
import '../../features/delivery/presentation/live_tracking_screen.dart';
import '../../features/wallet/presentation/wallet_screen.dart';
import '../../features/vendor/presentation/screens/vendor_payouts_screen.dart';
import '../../features/wishlist/presentation/screens/wishlist_screen.dart';
import '../constants/app_constants.dart';
import '../widgets/main_shell.dart';
import '../../features/support/presentation/help_center_screen.dart';
import '../../features/support/presentation/legal_screen.dart';
import '../../features/chat/presentation/chat_screen.dart';
import '../../features/chat/presentation/chats_screen.dart';
import '../../features/chat/presentation/support_chat_screen.dart';
import '../widgets/salone_states.dart';
import '../../features/marketplace/presentation/screens/shop_detail_screen.dart';
import '../../features/marketplace/presentation/screens/shops_screen.dart';

// ── Route path constants ───────────────────────────────────────────────────

/// All named route paths in one place. Import this class wherever you push
/// or redirect so that path strings are never duplicated.
class Routes {
  Routes._();

  // ── Auth ──────────────────────────────────────────────────────────────────
  static const String splash = '/';
  static const String onboarding = '/onboarding';
  static const String welcome = '/welcome';
  static const String login = '/login';
  static const String register = '/register';
  static const String forgotPassword = '/forgot-password';
  static const String resetPassword = '/reset-password';
  static const String emailVerification = '/verify-email';

  // ── Customer — shell ──────────────────────────────────────────────────────
  static const String home = '/home';
  static const String search = '/search';
  static const String cart = '/cart';
  static const String orders = '/orders';
  static const String profile = '/profile';
  // Account screen for shop and admin accounts (outside the customer tabs).
  static const String account = '/account';

  // ── Customer — browse ─────────────────────────────────────────────────────
  static const String categories = '/categories';
  static const String categoryDetail = '/categories/:categoryId';
  static const String vendorList = '/vendors';
  static const String vendorDetail = '/vendors/:vendorId';
  static const String productDetail = '/products/:productId';
  static const String wishlist = '/wishlist';

  // ── Customer — checkout & orders ──────────────────────────────────────────
  static const String checkout = '/checkout';
  static const String checkoutAddress = '/checkout/address';
  static const String checkoutPayment = '/checkout/payment';
  static const String checkoutReview = '/checkout/review';
  static const String orderConfirmation = '/orders/:orderId/confirmation';
  static const String orderDetail = '/orders/:orderId';
  static const String orderTracking = '/orders/:orderId/tracking';
  static const String receipt = '/orders/:orderId/receipt';

  // ── Customer — account ────────────────────────────────────────────────────
  static const String profileEdit = '/profile/edit';
  static const String addresses = '/profile/addresses';
  static const String addressNew = '/profile/addresses/new';
  static const String addressEdit = '/profile/addresses/:addressId';
  static const String notifications = '/notifications';
  static const String wallet = '/wallet';
  static const String deliveryCodes = '/wallet/delivery-codes';
  static const String liveTracking = '/track/:vendorOrderId';
  static const String settings = '/settings';
  static const String feedback = '/profile/feedback';
  static const String supportRequests = '/profile/support';
  static const String helpCenter = '/help';
  static const String terms = '/legal/terms';
  static const String privacy = '/legal/privacy';

  // ── Vendor portal ─────────────────────────────────────────────────────────
  static const String vendorDashboard = '/vendor/dashboard';
  static const String vendorHome = '/vendor/home';
  static const String vendorCategories = '/vendor/categories';
  static const String vendorShopProfile = '/vendor/shop-profile';
  static const String vendorOrders = '/vendor/orders';
  static const String vendorOrderDetail = '/vendor/orders/:vendorOrderId';
  static const String vendorProducts = '/vendor/products';
  static const String vendorProductCreate = '/vendor/products/create';
  static const String vendorProductEdit = '/vendor/products/:productId/edit';
  static const String vendorShopSettings = '/vendor/settings';
  static const String vendorAnalytics = '/vendor/analytics';
  static const String vendorApplication = '/vendor/apply';
  static const String vendorPayouts = '/vendor/payouts';
  static const String vendorPromotions = '/vendor/promotions';
  static const String vendorDelivery = '/vendor/delivery';
  static const String vendorReviews = '/vendor/reviews';

  // ── Admin portal ──────────────────────────────────────────────────────────
  static const String adminDashboard = '/admin/dashboard';
  static const String adminAccount = '/admin/account';
  static const String adminUsers = '/admin/users';
  static const String adminUserDetail = '/admin/users/:userId';
  static const String adminVendors = '/admin/vendors';
  static const String adminVendorDetail = '/admin/vendors/:vendorId';
  static const String adminProducts = '/admin/products';
  static const String adminOrders = '/admin/orders';
  static const String adminTransactions = '/admin/transactions';
  static const String adminPayouts = '/admin/payouts';
  static const String adminMoney = '/admin/money';
  static const String adminReviews = '/admin/reviews';
  static const String adminSettings = '/admin/settings';
  static const String adminSupport = '/admin/support';

  // Chat
  static const String chats = '/chats';
  static const String vendorChats = '/vendor/chats';
  static const String adminChats = '/admin/chats';
  static const String chat = '/chat/:conversationId';
  static const String supportChat = '/support-chat';

  // After a first Google sign-in
  static const String completeSignup = '/complete-signup';

  // ── Misc ──────────────────────────────────────────────────────────────────
  static const String notFound = '/404';
}

// ── Not found screen ─────────────────────────────────────────────────────

/// Friendly 404 page for broken or outdated links.
class _NotFoundScreen extends StatelessWidget {
  const _NotFoundScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(),
      body: SaloneEmptyState(
        icon: Icons.explore_off_outlined,
        title: 'Page not found',
        message: 'This link may be outdated or the item is no longer available.',
        actionLabel: 'Back to Home',
        onAction: () => context.go(Routes.home),
      ),
    );
  }
}

// ── Router ────────────────────────────────────────────────────────────────

/// Central GoRouter configuration for SaloneMarket.
class AppRouter {
  AppRouter._();

  static AuthNotifier? _authNotifier;

  /// The app's auth state (for services without a BuildContext).
  static AuthNotifier? get authNotifier => _authNotifier;
  static GoRouter? _routerInstance;

  /// Injects an [AuthNotifier] so that [GoRouter] can react to auth state changes.
  static void setAuthNotifier(AuthNotifier notifier) {
    _authNotifier = notifier;
    _routerInstance = null; // Forces recreate with listenable
  }

  /// Default router instance used by [MaterialApp.router].
  static GoRouter get router {
    _routerInstance ??= createRouter(authNotifier: _authNotifier);
    return _routerInstance!;
  }

  /// Creates a configured [GoRouter] with reactive guards.
  static GoRouter createRouter({AuthNotifier? authNotifier}) {
    final notifier = authNotifier ?? _authNotifier;
    return GoRouter(
      initialLocation: Routes.splash,
      refreshListenable: notifier,
      redirect: (context, state) => _guard(context, state, notifier),
      errorBuilder: (context, state) =>
          const _NotFoundScreen(),
      routes: [
        // ── Auth ────────────────────────────────────────────────────────────
        GoRoute(
          path: Routes.splash,
          builder: (context, state) => const SplashScreen(),
        ),
        GoRoute(
          path: Routes.onboarding,
          builder: (context, state) => const OnboardingScreen(),
        ),
        GoRoute(
          path: Routes.welcome,
          builder: (context, state) => const WelcomeScreen(),
        ),
        GoRoute(
          path: Routes.login,
          builder: (context, state) => const LoginScreen(),
        ),
        GoRoute(
          path: Routes.register,
          // /register?as=shop opens on "I want to sell".
          builder: (context, state) => RegisterScreen(
            initialAsShop: state.uri.queryParameters['as'] == 'shop',
          ),
        ),
        GoRoute(
          path: Routes.forgotPassword,
          builder: (context, state) => const ForgotPasswordScreen(),
        ),
        GoRoute(
          path: Routes.resetPassword,
          builder: (context, state) => const ResetPasswordScreen(),
        ),
        GoRoute(
          path: Routes.emailVerification,
          builder: (context, state) => VerifyEmailScreen(
            email: state.extra is String
                ? state.extra as String
                : state.uri.queryParameters['email'],
            isPasswordReset: state.uri.queryParameters['purpose'] == 'recovery',
          ),
        ),

        // ── Customer — browse ────────────────────────────────────────────────
        // Persistent bottom-navigation shell for the main customer tabs.
        StatefulShellRoute.indexedStack(
          builder: (context, state, navigationShell) =>
              MainShell(navigationShell: navigationShell),
          branches: [
            StatefulShellBranch(routes: [
              GoRoute(
                path: Routes.home,
                builder: (context, state) => const HomeScreen(),
              ),
            ]),
            StatefulShellBranch(routes: [
              GoRoute(
                path: Routes.chats,
                builder: (context, state) => const ChatsScreen(),
              ),
            ]),
            StatefulShellBranch(routes: [
              GoRoute(
                path: Routes.cart,
                builder: (context, state) => const CartScreen(),
              ),
            ]),
            StatefulShellBranch(routes: [
              GoRoute(
                path: Routes.orders,
                builder: (context, state) => const CustomerOrdersScreen(),
              ),
            ]),
            StatefulShellBranch(routes: [
              GoRoute(
                path: Routes.profile,
                builder: (context, state) => const ProfileScreen(),
              ),
            ]),
          ],
        ),
        // ── Shop (vendor) shell ─────────────────────────────────────────────
        // Shops browse the marketplace but never see customer features
        // (cart, wallet, delivery codes, customer orders).
        StatefulShellRoute.indexedStack(
          builder: (context, state, navigationShell) =>
              RoleShell(navigationShell: navigationShell, role: ShellRole.vendor),
          branches: [
            StatefulShellBranch(routes: [
              GoRoute(path: Routes.vendorHome, builder: (context, state) => const HomeScreen()),
            ]),
            StatefulShellBranch(routes: [
              GoRoute(path: Routes.vendorChats, builder: (context, state) => const ChatsScreen()),
            ]),
            StatefulShellBranch(routes: [
              GoRoute(path: Routes.vendorOrders, builder: (context, state) => const VendorOrdersScreen()),
            ]),
            StatefulShellBranch(routes: [
              GoRoute(path: Routes.vendorProducts, builder: (context, state) => const VendorProductsScreen()),
            ]),
            StatefulShellBranch(routes: [
              GoRoute(path: Routes.vendorDashboard, builder: (context, state) => const VendorDashboardScreen()),
            ]),
          ],
        ),

        // ── Admin shell ─────────────────────────────────────────────────────
        StatefulShellRoute.indexedStack(
          builder: (context, state, navigationShell) =>
              RoleShell(navigationShell: navigationShell, role: ShellRole.admin),
          branches: [
            StatefulShellBranch(routes: [
              GoRoute(path: Routes.adminDashboard, builder: (context, state) => const AdminDashboardScreen()),
            ]),
            StatefulShellBranch(routes: [
              GoRoute(path: Routes.adminChats, builder: (context, state) => const ChatsScreen()),
            ]),
            StatefulShellBranch(routes: [
              GoRoute(path: Routes.adminOrders, builder: (context, state) => const AdminOrdersScreen()),
            ]),
            StatefulShellBranch(routes: [
              GoRoute(path: Routes.adminMoney, builder: (context, state) => const AdminMoneyScreen()),
            ]),
            StatefulShellBranch(routes: [
              GoRoute(path: Routes.adminAccount, builder: (context, state) => const ProfileScreen()),
            ]),
          ],
        ),
        GoRoute(path: Routes.account, builder: (context, state) => const ProfileScreen()),
        GoRoute(path: Routes.categories, builder: (context, state) => const ProductCatalogScreen()),
        GoRoute(path: Routes.vendorCategories, builder: (context, state) => const ProductCatalogScreen()),
        GoRoute(path: Routes.adminUsers, builder: (context, state) => const AdminUsersScreen()),
        GoRoute(
          path: Routes.chat,
          builder: (context, state) => ChatScreen(
            conversationId: state.pathParameters['conversationId'] ?? '',
            productId: state.uri.queryParameters['product'],
          ),
        ),
        GoRoute(path: Routes.supportChat, builder: (context, state) => const SupportChatScreen()),
        GoRoute(path: Routes.completeSignup, builder: (context, state) => const CompleteSignupScreen()),
        GoRoute(path: Routes.vendorShopProfile, builder: (context, state) => const VendorShopProfileScreen()),
        GoRoute(
          path: Routes.search,
          builder: (context, state) => ProductCatalogScreen(
            initialQuery: state.uri.queryParameters['q'],
          ),
        ),
        GoRoute(
          path: Routes.categoryDetail,
          builder: (context, state) => ProductCatalogScreen(
            initialCategoryId: state.pathParameters['categoryId'],
          ),
        ),
        GoRoute(
          path: Routes.vendorList,
          builder: (context, state) => const ShopsScreen(),
        ),
        GoRoute(
          path: Routes.vendorDetail,
          builder: (context, state) => ShopDetailScreen(
            vendorId: state.pathParameters['vendorId'] ?? '',
          ),
        ),
        GoRoute(
          path: Routes.productDetail,
          builder: (context, state) => ProductDetailsScreen(
            productId: state.pathParameters['productId'] ?? '',
          ),
        ),
        GoRoute(
          path: Routes.wishlist,
          builder: (context, state) => const WishlistScreen(),
        ),

        // ── Customer — checkout ──────────────────────────────────────────────
        GoRoute(
          path: Routes.checkout,
          builder: (context, state) => const CheckoutScreen(),
        ),
        GoRoute(
          path: Routes.checkoutAddress,
          // Checkout is a single screen; legacy step URLs land there.
          redirect: (context, state) => Routes.checkout,
        ),
        GoRoute(
          path: Routes.checkoutPayment,
          // Checkout is a single screen; legacy step URLs land there.
          redirect: (context, state) => Routes.checkout,
        ),
        GoRoute(
          path: Routes.checkoutReview,
          // Checkout is a single screen; legacy step URLs land there.
          redirect: (context, state) => Routes.checkout,
        ),
        GoRoute(
          path: Routes.orderConfirmation,
          builder: (context, state) => OrderConfirmationScreen(
            orderId: state.pathParameters['orderId'] ?? '',
            checkoutResult: state.extra as CheckoutResult?,
          ),
        ),
        GoRoute(
          path: Routes.orderDetail,
          builder: (context, state) => CustomerOrderDetailScreen(
            orderId: state.pathParameters['orderId'] ?? '',
          ),
        ),
        // The order chat and live tracking replaced the old tracking page.
        GoRoute(
          path: Routes.orderTracking,
          redirect: (context, state) =>
              Routes.orderDetail.replaceFirst(':orderId', state.pathParameters['orderId'] ?? ''),
        ),
        GoRoute(
          path: Routes.receipt,
          builder: (context, state) => ReceiptScreen(
            orderId: state.pathParameters['orderId'] ?? '',
            initialData: state.extra is Map<String, dynamic>
                ? state.extra as Map<String, dynamic>
                : null,
          ),
        ),

        // ── Customer — account ───────────────────────────────────────────────
        GoRoute(
          path: Routes.profileEdit,
          builder: (context, state) => const ProfileEditScreen(),
        ),
        GoRoute(
          path: Routes.addresses,
          builder: (context, state) => const SavedAddressesScreen(),
        ),
        GoRoute(
          path: Routes.addressNew,
          builder: (context, state) => const AddressFormScreen(),
        ),
        GoRoute(
          path: Routes.addressEdit,
          builder: (context, state) => AddressFormScreen(
            existingAddress: state.extra as Address?,
          ),
        ),
        GoRoute(
          path: Routes.notifications,
          builder: (context, state) => const NotificationsScreen(),
        ),
        GoRoute(
          path: Routes.settings,
          builder: (context, state) => const SettingsScreen(),
        ),
        // Support requests and feedback now happen in the support chat.
        GoRoute(path: Routes.feedback, redirect: (context, state) => Routes.supportChat),
        GoRoute(path: Routes.supportRequests, redirect: (context, state) => Routes.supportChat),
        GoRoute(
          path: Routes.helpCenter,
          builder: (context, state) => const HelpCenterScreen(),
        ),
        GoRoute(
          path: Routes.terms,
          builder: (context, state) => const LegalScreen(document: LegalDocument.terms),
        ),
        GoRoute(
          path: Routes.privacy,
          builder: (context, state) => const LegalScreen(document: LegalDocument.privacy),
        ),
        GoRoute(path: Routes.adminSupport, redirect: (context, state) => Routes.adminChats),

        // ── Vendor portal ────────────────────────────────────────────────────
        GoRoute(
          path: Routes.vendorOrderDetail,
          builder: (context, state) => VendorOrderDetailScreen(
            vendorOrderId: state.pathParameters['vendorOrderId'] ?? '',
          ),
        ),
        GoRoute(
          path: Routes.vendorProductCreate,
          builder: (context, state) => const VendorProductFormScreen(),
        ),
        GoRoute(
          path: Routes.vendorProductEdit,
          builder: (context, state) => VendorProductFormScreen(
            existingProduct: state.extra as Product?,
          ),
        ),
        GoRoute(
          path: Routes.vendorShopSettings,
          builder: (context, state) => const VendorApplyScreen(),
        ),
        GoRoute(
          path: Routes.vendorAnalytics,
          builder: (context, state) => const VendorDashboardScreen(),
        ),
        GoRoute(
          path: Routes.vendorApplication,
          builder: (context, state) => const VendorApplyScreen(),
        ),
        GoRoute(
          path: Routes.vendorPayouts,
          builder: (context, state) => const VendorPayoutsScreen(),
        ),
        GoRoute(
          path: Routes.vendorPromotions,
          builder: (context, state) => const VendorPromotionsScreen(),
        ),
        GoRoute(
          path: Routes.vendorDelivery,
          builder: (context, state) => const VendorDeliverySettingsScreen(),
        ),
        GoRoute(
          path: Routes.vendorReviews,
          builder: (context, state) => const VendorReviewsScreen(),
        ),

        // ── Wallet ──────────────────────────────────────────────────────────
        GoRoute(
          path: Routes.wallet,
          builder: (context, state) => const WalletScreen(),
        ),
        GoRoute(
          path: Routes.deliveryCodes,
          builder: (context, state) => const DeliveryCodesScreen(),
        ),
        GoRoute(
          path: Routes.liveTracking,
          builder: (context, state) => LiveTrackingScreen(vendorOrderId: state.pathParameters['vendorOrderId'] ?? ''),
        ),

        // ── Admin portal ─────────────────────────────────────────────────────
        GoRoute(
          path: Routes.adminUserDetail,
          builder: (context, state) => const AdminUsersScreen(),
        ),
        GoRoute(
          path: Routes.adminVendors,
          builder: (context, state) => const AdminVendorsScreen(),
        ),
        GoRoute(
          path: Routes.adminVendorDetail,
          builder: (context, state) => const AdminVendorsScreen(),
        ),
        GoRoute(
          path: Routes.adminProducts,
          builder: (context, state) => const AdminProductsScreen(),
        ),
        GoRoute(
          path: Routes.adminTransactions,
          builder: (context, state) => const AdminTransactionsScreen(),
        ),
        GoRoute(
          path: Routes.adminPayouts,
          builder: (context, state) => const AdminPayoutsScreen(),
        ),
        GoRoute(
          path: Routes.adminReviews,
          builder: (context, state) => const AdminReviewsScreen(),
        ),
        GoRoute(
          path: Routes.adminSettings,
          redirect: (context, state) => Routes.adminDashboard,
        ),

        // ── 404 ─────────────────────────────────────────────────────────────
        GoRoute(
          path: Routes.notFound,
          builder: (context, state) =>
              const _NotFoundScreen(),
        ),
      ],
    );
  }

  // ── Auth guard ───────────────────────────────────────────────────────────

  static final _publicRoutes = {
    Routes.splash,
    Routes.onboarding,
    Routes.welcome,
    Routes.login,
    Routes.register,
    Routes.forgotPassword,
    Routes.resetPassword,
    Routes.emailVerification,
    Routes.home,
    Routes.search,
    Routes.categories,
    Routes.categoryDetail,
    Routes.vendorList,
    Routes.vendorDetail,
    Routes.productDetail,
    Routes.cart,
    Routes.helpCenter,
    Routes.terms,
    Routes.privacy,
  };

  /// Landing tab for each account type.
  static String homeFor(AuthNotifier n) =>
      n.isAdmin ? Routes.adminDashboard : n.isVendor ? Routes.vendorHome : Routes.home;

  /// Where a shop/admin goes instead of a customer-only screen.
  static String _roleEquivalent(String pattern, AuthNotifier n) {
    if (n.isAdmin) {
      if (pattern == Routes.profile) return Routes.adminAccount;
      if (pattern == Routes.orders) return Routes.adminOrders;
      if (pattern == Routes.chats) return Routes.adminChats;
      return Routes.adminDashboard;
    }
    if (pattern == Routes.categories) return Routes.vendorCategories;
    if (pattern == Routes.profile) return Routes.account;
    if (pattern == Routes.orders) return Routes.vendorOrders;
    if (pattern == Routes.chats) return Routes.vendorChats;
    return Routes.vendorHome;
  }

  static bool isTabRoot(String route) => _roleScopedRoutes.contains(route);

  static final _customerOnlyRoutes = {
    Routes.home,
    Routes.chats,
    Routes.categories,
    Routes.cart,
    Routes.orders,
    Routes.profile,
    Routes.checkout,
    Routes.checkoutAddress,
    Routes.checkoutPayment,
    Routes.checkoutReview,
    Routes.orderConfirmation,
    Routes.orderDetail,
    Routes.orderTracking,
    Routes.receipt,
    Routes.wallet,
    Routes.deliveryCodes,
    Routes.liveTracking,
    Routes.wishlist,
    Routes.addresses,
    Routes.addressNew,
    Routes.addressEdit,
  };

  /// Tab roots of all three shells (may not be shown before the role is known).
  static final _roleScopedRoutes = {
    Routes.home,
    Routes.chats,
    Routes.cart,
    Routes.orders,
    Routes.profile,
    Routes.vendorHome,
    Routes.vendorChats,
    Routes.vendorOrders,
    Routes.vendorProducts,
    Routes.vendorDashboard,
    Routes.adminDashboard,
    Routes.adminChats,
    Routes.adminOrders,
    Routes.adminMoney,
    Routes.adminAccount,
  };

  static final _vendorRoutes = {
    Routes.vendorDashboard,
    Routes.vendorChats,
    Routes.vendorOrders,
    Routes.vendorOrderDetail,
    Routes.vendorProducts,
    Routes.vendorProductCreate,
    Routes.vendorProductEdit,
    Routes.vendorShopSettings,
    Routes.vendorAnalytics,
    Routes.vendorPayouts,
    Routes.vendorHome,
    Routes.vendorCategories,
    Routes.vendorShopProfile,
    Routes.vendorPromotions,
    Routes.vendorDelivery,
    Routes.vendorReviews,
  };

  static final _adminRoutes = {
    Routes.adminDashboard,
    Routes.adminChats,
    Routes.adminAccount,
    Routes.adminUsers,
    Routes.adminUserDetail,
    Routes.adminVendors,
    Routes.adminVendorDetail,
    Routes.adminProducts,
    Routes.adminOrders,
    Routes.adminTransactions,
    Routes.adminPayouts,
    Routes.adminMoney,
    Routes.adminReviews,
    Routes.adminSettings,
    Routes.adminSupport,
  };

  /// Redirect logic:
  /// 1. Unauthenticated users on protected routes → /login
  /// 2. Authenticated users on auth-only entry points → /home
  /// 3. Non-vendor users on vendor routes → /home
  /// 4. Non-admin users on admin routes → /home
  static String? _guard(
    BuildContext context,
    GoRouterState state,
    AuthNotifier? notifier,
  ) {
    // ── Determine logged-in status ──────────────────────────────────────────
    // Always use the live Supabase session as the source of truth for
    // "is there a session?".  This survives profile-reload transients where
    // notifier.isAuthenticated might momentarily be false while _status ==
    // AuthStatus.loading.
    final hasSupabaseSession = AppConstants.isSupabaseConfigured
        ? Supabase.instance.client.auth.currentSession != null
        : false;

    final isLoggedIn = notifier != null
        ? (notifier.isAuthenticated ||
            notifier.currentUserId != null ||
            hasSupabaseSession)
        : hasSupabaseSession;

    final location = state.matchedLocation;
    // Parameterised routes (e.g. /products/:productId) must be matched by
    // their pattern, not the concrete URL.
    final pattern = state.fullPath ?? location;
    bool inSet(Set<String> routes) =>
        routes.contains(location) || routes.contains(pattern);
    final isPublic = inSet(_publicRoutes);

    if (!isLoggedIn && !isPublic) return Routes.login;

    // Authenticated users should not see auth screens
    final isAuthScreen = {
      Routes.splash,
      Routes.onboarding,
      Routes.welcome,
      Routes.login,
      Routes.register,
      Routes.forgotPassword,
      Routes.resetPassword,
      // Once the confirmation link (or code) signs the user in, leave the
      // verification screen automatically.
      Routes.emailVerification,
    }.contains(location);

    // A password-reset link signs the user in temporarily; keep them on the
    // reset screen until a new password is set.
    if (notifier?.isPasswordRecovery == true) {
      return location == Routes.resetPassword ? null : Routes.resetPassword;
    }

    final roleKnown = notifier != null && notifier.profile != null;

    // Signed in but the account type isn't known yet: wait on the splash
    // screen rather than flashing another account type's home screen.
    if (isLoggedIn && notifier != null && !roleKnown) {
      if (location == Routes.splash) return null;
      if (inSet(_roleScopedRoutes)) return Routes.splash;
    }

    // First Google sign-in: finish setting up (buy or sell, phone, shop)
    // before anything else, and never come back here afterwards.
    if (isLoggedIn && roleKnown && notifier.needsSignupCompletion) {
      return location == Routes.completeSignup ? null : Routes.completeSignup;
    }
    if (location == Routes.completeSignup) {
      if (!isLoggedIn) return Routes.login;
      return roleKnown ? homeFor(notifier) : Routes.splash;
    }

    if (isLoggedIn && isAuthScreen) {
      if (notifier == null) return Routes.home;
      return roleKnown ? homeFor(notifier) : null;
    }

    if (inSet(_vendorRoutes) || inSet(_adminRoutes)) {
      if (!isLoggedIn) return Routes.login;
      if (!roleKnown) return null;
    }

    if (roleKnown) {
      final n = notifier;
      // Shops and admins never see customer screens (cart, wallet, orders…).
      if (!n.isCustomer && inSet(_customerOnlyRoutes)) {
        return _roleEquivalent(pattern, n);
      }
      if (inSet(_vendorRoutes) && !n.isVendor) return homeFor(n);
      if (inSet(_adminRoutes) && !n.isAdmin) return homeFor(n);
    }

    return null; // no redirect
  }
}

/// Opens a route the right way: tab roots switch tabs (go), everything else
/// opens on top (push), so a tab is never stacked on itself.
extension OpenRoute on BuildContext {
  void openRoute(String route) {
    if (AppRouter.isTabRoot(route)) {
      go(route);
    } else {
      push(route);
    }
  }
}
