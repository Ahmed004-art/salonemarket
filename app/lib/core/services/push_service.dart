import '../../features/vendor/presentation/controllers/vendor_notifier.dart';
import '../../features/chat/presentation/chat_inbox_notifier.dart';
import '../../features/notifications/presentation/controllers/notifications_notifier.dart';
import '../../features/wallet/presentation/wallet_balance_notifier.dart';
import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../constants/app_constants.dart';
import '../router/app_router.dart';

/// Runs in a background isolate when a data message arrives with the app
/// closed. Notification messages are shown by Android itself, so nothing to do.
@pragma('vm:entry-point')
Future<void> _onBackgroundMessage(RemoteMessage message) async {}

/// Push notifications: device registration, foreground display and taps.
/// Every row the server adds to `notifications` is also pushed to the phone
/// (see migration 026 and the send-push function).
class PushService {
  PushService._();
  static final PushService instance = PushService._();

  final _local = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  String? _token;
  StreamSubscription<AuthState>? _authSub;

  static const _orders = AndroidNotificationChannel(
    'orders',
    'Orders & deliveries',
    description: 'New orders, deliveries, refunds and delivery codes',
    importance: Importance.high,
  );
  static const _chats = AndroidNotificationChannel(
    'chats', 'Chat messages',
    description: 'Messages from shops, customers and SaloneMarket Support',
    importance: Importance.high,
  );
  static const _general = AndroidNotificationChannel(
    'general',
    'Wallet & account',
    description: 'Top-ups, withdrawals, payouts and account messages',
    importance: Importance.defaultImportance,
  );

  Future<void> init() async {
    if (kIsWeb || !AppConstants.isSupabaseConfigured) return;
    try {
      await Firebase.initializeApp();
    } catch (e) {
      debugPrint('Push disabled: Firebase not configured ($e)');
      return;
    }
    FirebaseMessaging.onBackgroundMessage(_onBackgroundMessage);

    final android = _local.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(_orders);
    await android?.createNotificationChannel(_general);
    await android?.createNotificationChannel(_chats);
    await _local.initialize(
      const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher')),
      onDidReceiveNotificationResponse: (r) {
        if (r.payload != null)
          _open(Map<String, dynamic>.from(jsonDecode(r.payload!) as Map));
      },
    );

    // App open: Android doesn't show FCM notifications, so show them ourselves.
    FirebaseMessaging.onMessage.listen((m) {
      // Money changed (top-up, refund, withdrawal): update the balance shown on top.
      if (const {'wallet', 'refund', 'payment_received'}
          .contains(m.data['type'])) {
        WalletBalanceNotifier.current?.refresh();
      }
      // Shop approved/suspended or account status changed: reload the
      // profile so the app switches to the right layout immediately.
      if (const {'vendor_approved', 'vendor_suspended'}
              .contains(m.data['type']) ||
          m.data.containsKey('account_status')) {
        AppRouter.authNotifier?.refreshProfile();
        unawaited(VendorNotifier.current?.loadVendorProfile());
      }
      final isChat = m.data['type'] == 'chat';
      final conversation = m.data['conversation_id']?.toString();
      if (isChat) {
        ChatInboxNotifier.current?.refreshSoon();
        // Already reading that chat: the message appears on screen.
        if (conversation != null && conversation == ChatInboxNotifier.openConversationId) return;
      } else {
        unawaited(NotificationsNotifier.current?.loadNotifications(quiet: true));
      }
      final n = m.notification;
      if (n == null) return;
      final channelId = m.notification?.android?.channelId;
      final channel = isChat || channelId == 'chats'
          ? _chats
          : channelId == 'orders'
              ? _orders
              : _general;
      _local.show(
        // One alert per chat: a newer message replaces the previous one.
        isChat && conversation != null ? conversation.hashCode : m.hashCode,
        n.title,
        n.body,
        NotificationDetails(
          android: AndroidNotificationDetails(channel.id, channel.name,
              channelDescription: channel.description,
              importance: channel.importance,
              priority: Priority.high,
              styleInformation: BigTextStyleInformation(n.body ?? '')),
        ),
        payload: jsonEncode(m.data),
      );
    });
    FirebaseMessaging.onMessageOpenedApp.listen((m) => _open(m.data));
    final initial = await FirebaseMessaging.instance.getInitialMessage();
    if (initial != null) {
      // Let the router finish its first build.
      Future<void>.delayed(
          const Duration(milliseconds: 800), () => _open(initial.data));
    }

    FirebaseMessaging.instance.onTokenRefresh.listen((t) {
      _token = t;
      _register();
    });
    _authSub = Supabase.instance.client.auth.onAuthStateChange.listen((s) {
      if (s.event == AuthChangeEvent.signedIn ||
          s.event == AuthChangeEvent.initialSession) {
        if (s.session != null) _register();
      }
    });
    _ready = true;
  }

  Future<void> _register() async {
    try {
      final client = Supabase.instance.client;
      if (client.auth.currentUser == null) return;
      // Android 13+ asks the user once; earlier versions allow by default.
      await FirebaseMessaging.instance.requestPermission();
      _token ??= await FirebaseMessaging.instance.getToken();
      if (_token == null) return;
      await client.rpc('register_device_token',
          params: {'p_token': _token, 'p_platform': 'android'});
    } catch (e) {
      debugPrint('Push registration failed: $e');
    }
  }

  /// Call before signing out so the next user of this phone doesn't get the
  /// previous user's notifications.
  Future<void> unregister() async {
    if (!_ready) return;
    try {
      final t = _token ?? await FirebaseMessaging.instance.getToken();
      if (t != null)
        await Supabase.instance.client
            .rpc('unregister_device_token', params: {'p_token': t});
      await FirebaseMessaging.instance.deleteToken();
      _token = null;
    } catch (e) {
      debugPrint('Push unregister failed: $e');
    }
  }

  void dispose() => _authSub?.cancel();

  /// Opens the screen a notification is about (push tap or inbox tap) and
  /// marks it read. Stays on the inbox when there is nothing more specific.
  void open(Map<String, dynamic> d) => _open(d);

  /// Removes this app's notifications from the phone's tray (and so the
  /// dot on the app icon), e.g. once the user has seen them in the app.
  Future<void> clearTray() async {
    if (!_ready) return;
    try {
      await _local.cancelAll();
    } catch (_) {}
  }

  /// Where a notification should take this account, or null for the inbox.
  /// Values may come from FCM (strings) or from the database (JSON), so
  /// everything is compared as text. Uses the account type, not guesses from
  /// which ids happen to be present.
  static String? targetFor(Map<String, dynamic> d) {
    String? s(String k) {
      final v = d[k];
      if (v == null) return null;
      final t = v.toString();
      return t.isEmpty || t == 'null' ? null : t;
    }

    final conversation = s('conversation_id');
    if (conversation != null) {
      return Routes.chat.replaceFirst(':conversationId', conversation);
    }

    final auth = AppRouter.authNotifier;
    final isVendor = auth?.isVendor ?? false;
    final isAdmin = auth?.isAdmin ?? false;
    final type = s('type');
    final customerOrder = s('customer_order_id');
    final vendorOrder = s('vendor_order_id');

    if (isAdmin) {
      if (s('refund_request_id') != null || s('withdrawal_id') != null)
        return Routes.adminMoney;
      if (s('payout_id') != null) return Routes.adminPayouts;
      // New shop application or shop status change.
      if (s('vendor_id') != null) return Routes.adminVendors;
      if (customerOrder != null || vendorOrder != null)
        return Routes.adminOrders;
      return null;
    }
    if (isVendor) {
      if (type == 'vendor_approved') return Routes.vendorDashboard;
      if (s('payout_id') != null) return Routes.vendorPayouts;
      if (vendorOrder != null)
        return Routes.vendorOrderDetail
            .replaceFirst(':vendorOrderId', vendorOrder);
      if (type != null && type.contains('review')) return Routes.vendorReviews;
      return null;
    }
    // Customer.
    if (s('track') == 'true' && vendorOrder != null) {
      return Routes.liveTracking.replaceFirst(':vendorOrderId', vendorOrder);
    }
    if (s('topup_id') != null || s('withdrawal_id') != null || type == 'wallet')
      return Routes.wallet;
    if (customerOrder != null)
      return Routes.orderDetail.replaceFirst(':orderId', customerOrder);
    return null;
  }

  void _open(Map<String, dynamic> d) {
    final type = d['type']?.toString();
    if (type == 'vendor_approved' ||
        type == 'vendor_suspended' ||
        d.containsKey('account_status')) {
      AppRouter.authNotifier?.refreshProfile();
      unawaited(VendorNotifier.current?.loadVendorProfile());
    }
    final id = d['notification_id']?.toString();
    if (id != null && id.isNotEmpty) {
      unawaited(NotificationsNotifier.current?.markAsRead(id));
    }
    final router = AppRouter.router;
    final target = targetFor(d) ?? Routes.notifications;
    if (AppRouter.isTabRoot(target)) {
      router.go(target);
    } else {
      router.push(target);
    }
  }
}
