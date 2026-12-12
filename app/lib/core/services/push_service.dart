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
    'orders', 'Orders & deliveries',
    description: 'New orders, deliveries, refunds and delivery codes',
    importance: Importance.high,
  );
  static const _general = AndroidNotificationChannel(
    'general', 'Wallet & account',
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

    final android = _local.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(_orders);
    await android?.createNotificationChannel(_general);
    await _local.initialize(
      const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')),
      onDidReceiveNotificationResponse: (r) {
        if (r.payload != null) _open(Map<String, dynamic>.from(jsonDecode(r.payload!) as Map));
      },
    );

    // App open: Android doesn't show FCM notifications, so show them ourselves.
    FirebaseMessaging.onMessage.listen((m) {
      // Money changed (top-up, refund, withdrawal): update the balance shown on top.
      if (const {'wallet', 'refund', 'payment_received'}.contains(m.data['type'])) {
        WalletBalanceNotifier.current?.refresh();
      }
      // Shop approved/suspended or account status changed: reload the
      // profile so the app switches to the right layout immediately.
      if (const {'vendor_approved', 'vendor_suspended'}.contains(m.data['type']) || m.data.containsKey('account_status')) {
        AppRouter.authNotifier?.refreshProfile();
      }
      final n = m.notification;
      if (n == null) return;
      final channel = m.notification?.android?.channelId == 'orders' ? _orders : _general;
      _local.show(
        m.hashCode,
        n.title,
        n.body,
        NotificationDetails(
          android: AndroidNotificationDetails(channel.id, channel.name,
              channelDescription: channel.description, importance: channel.importance, priority: Priority.high,
              styleInformation: BigTextStyleInformation(n.body ?? '')),
        ),
        payload: jsonEncode(m.data),
      );
    });
    FirebaseMessaging.onMessageOpenedApp.listen((m) => _open(m.data));
    final initial = await FirebaseMessaging.instance.getInitialMessage();
    if (initial != null) {
      // Let the router finish its first build.
      Future<void>.delayed(const Duration(milliseconds: 800), () => _open(initial.data));
    }

    FirebaseMessaging.instance.onTokenRefresh.listen((t) { _token = t; _register(); });
    _authSub = Supabase.instance.client.auth.onAuthStateChange.listen((s) {
      if (s.event == AuthChangeEvent.signedIn || s.event == AuthChangeEvent.initialSession) {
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
      await client.rpc('register_device_token', params: {'p_token': _token, 'p_platform': 'android'});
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
      if (t != null) await Supabase.instance.client.rpc('unregister_device_token', params: {'p_token': t});
      await FirebaseMessaging.instance.deleteToken();
      _token = null;
    } catch (e) {
      debugPrint('Push unregister failed: $e');
    }
  }

  void dispose() => _authSub?.cancel();

  /// Opens the screen a notification is about.
  void _open(Map<String, dynamic> d) {
    if (d['type'] == 'vendor_approved' || d['type'] == 'vendor_suspended' || d.containsKey('account_status')) {
      AppRouter.authNotifier?.refreshProfile();
    }
    final router = AppRouter.router;
    final type = d['type']?.toString();
    final customerOrder = d['customer_order_id']?.toString();
    final vendorOrder = d['vendor_order_id']?.toString();
    String target = Routes.notifications;

    if (d['track'] == 'true' && vendorOrder != null) {
      target = Routes.liveTracking.replaceFirst(':vendorOrderId', vendorOrder);
    } else if (d.containsKey('topup_id') || d.containsKey('withdrawal_id')) {
      target = Routes.wallet;
    } else if (d.containsKey('payout_id')) {
      target = Routes.vendorPayouts;
    } else if (d.containsKey('refund_request_id') && type == 'refund' && customerOrder == null && vendorOrder == null) {
      target = Routes.adminMoney;
    } else if (vendorOrder != null && type != 'delivery' && (type == 'order_placed' || customerOrder == null || d.containsKey('net'))) {
      // Shop-facing: new paid order, cancellation request, delivery confirmed.
      target = Routes.vendorOrderDetail.replaceFirst(':vendorOrderId', vendorOrder);
    } else if (customerOrder != null) {
      target = Routes.orderDetail.replaceFirst(':orderId', customerOrder);
    }
    if (AppRouter.isTabRoot(target)) {
      router.go(target);
    } else {
      router.push(target);
    }
  }
}
