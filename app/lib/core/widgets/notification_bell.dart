import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../features/notifications/presentation/controllers/notifications_notifier.dart';
import '../router/app_router.dart';

/// Unread notifications for the signed-in account (0 when unavailable).
int unreadNotifications(BuildContext context) {
  try {
    return context.select<NotificationsNotifier, int>((n) => n.unreadCount);
  } on ProviderNotFoundException {
    return 0;
  }
}

/// Red count badge ("1"… "9+") over [child]; hidden when [count] is 0.
class UnreadBadge extends StatelessWidget {
  const UnreadBadge({super.key, required this.count, required this.child});

  final int count;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Badge(
      isLabelVisible: count > 0,
      backgroundColor: const Color(0xFFE5484D),
      textColor: Colors.white,
      offset: const Offset(2, -2),
      label: Text(count > 9 ? '9+' : '$count',
          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800)),
      child: child,
    );
  }
}

/// App-bar bell that shows the unread count and opens the inbox.
class NotificationBell extends StatelessWidget {
  const NotificationBell({super.key});

  @override
  Widget build(BuildContext context) {
    final count = unreadNotifications(context);
    return IconButton(
      tooltip: count > 0 ? '$count unread notifications' : 'Notifications',
      onPressed: () => context.push(Routes.notifications),
      icon: UnreadBadge(
        count: count,
        child: Icon(count > 0
            ? Icons.notifications_active_rounded
            : Icons.notifications_none_rounded),
      ),
    );
  }
}
