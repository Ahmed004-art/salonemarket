import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/constants/app_constants.dart';
import '../../data/models/notification_model.dart';
import '../../data/repositories/notifications_repository.dart';

/// The signed-in account's notifications and unread count.
///
/// Created once per account (see `_UserScope` in main.dart). It loads as soon
/// as the account is signed in, not only when the Notifications screen is
/// opened, so the bell badge is right from the first screen. It stays live:
/// new and read notifications arrive over Supabase Realtime, and the list is
/// re-checked whenever the app returns to the foreground.
class NotificationsNotifier extends ChangeNotifier with WidgetsBindingObserver {
  NotificationsNotifier(
      {NotificationsRepository? repository, bool autoStart = true})
      : _repository = repository ?? NotificationsRepository() {
    if (autoStart) _start();
  }

  /// The live instance for the signed-in account (used by push handling).
  static NotificationsNotifier? current;

  final NotificationsRepository _repository;
  RealtimeChannel? _channel;
  bool _disposed = false;
  bool _observing = false;

  List<AppNotification> _notifications = [];
  bool _isLoading = false;
  bool _loadedOnce = false;

  List<AppNotification> get notifications => _notifications;
  bool get isLoading => _isLoading;
  bool get loadedOnce => _loadedOnce;
  int get unreadCount => _notifications.where((n) => !n.isRead).length;

  void _start() {
    final uid = _repository.currentUserId;
    if (!AppConstants.isSupabaseConfigured || uid == null) return;
    current = this;
    WidgetsBinding.instance.addObserver(this);
    _observing = true;
    unawaited(loadNotifications());
    try {
      _channel = Supabase.instance.client
          .channel('notifications:$uid')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'notifications',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'user_id',
              value: uid,
            ),
            callback: _onChange,
          )
          .subscribe();
    } catch (e) {
      debugPrint('Notifications realtime unavailable: $e');
    }
  }

  void _onChange(PostgresChangePayload payload) {
    if (_disposed) return;
    final row = payload.newRecord;
    if (payload.eventType == PostgresChangeEvent.delete) {
      final id = payload.oldRecord['id']?.toString();
      _notifications = _notifications.where((n) => n.id != id).toList();
    } else if (row.isNotEmpty) {
      final n = AppNotification.fromMap(Map<String, dynamic>.from(row));
      final rest = _notifications.where((x) => x.id != n.id);
      _notifications = n.dismissedAt != null
          ? rest.toList()
          : ([n, ...rest]..sort((a, b) => b.createdAt.compareTo(a.createdAt)));
    }
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Catch anything that arrived while the app was in the background.
    if (state == AppLifecycleState.resumed)
      unawaited(loadNotifications(quiet: true));
  }

  /// Reloads from the server. [quiet] skips the loading skeleton.
  Future<void> loadNotifications({bool quiet = false}) async {
    if (!quiet) {
      _isLoading = true;
      _safeNotify();
    }
    try {
      _notifications = await _repository.getNotifications();
      _loadedOnce = true;
    } catch (_) {
    } finally {
      _isLoading = false;
      _safeNotify();
    }
  }

  AppNotification _read(AppNotification n) => AppNotification(
        id: n.id,
        userId: n.userId,
        type: n.type,
        title: n.title,
        body: n.body,
        data: n.data,
        isRead: true,
        createdAt: n.createdAt,
      );

  Future<void> markAsRead(String id) async {
    final index = _notifications.indexWhere((n) => n.id == id);
    if (index != -1 && _notifications[index].isRead) return;
    if (index != -1) {
      _notifications[index] = _read(_notifications[index]);
      _safeNotify();
    }
    // Also called for a tapped push whose row may not be loaded yet.
    await _repository.markAsRead(id);
  }

  Future<void> markAllAsRead() async {
    _notifications = _notifications.map(_read).toList();
    _safeNotify();
    await _repository.markAllAsRead();
  }

  Future<void> dismissNotification(String id) async {
    _notifications = _notifications.where((n) => n.id != id).toList();
    _safeNotify();
    await _repository.dismissNotification(id);
  }

  Future<void> clearReadNotifications() async {
    _notifications = _notifications.where((n) => !n.isRead).toList();
    _safeNotify();
    await _repository.clearReadNotifications();
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    if (identical(current, this)) current = null;
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    final ch = _channel;
    if (ch != null) unawaited(Supabase.instance.client.removeChannel(ch));
    super.dispose();
  }
}
