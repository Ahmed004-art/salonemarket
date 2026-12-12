import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../../core/router/app_router.dart';
import 'package:provider/provider.dart';

import '../../../../core/services/push_service.dart';

import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/salone_states.dart';
import '../controllers/notifications_notifier.dart';
import '../../data/models/notification_model.dart';

/// Screen listing customer notifications with read/unread indicators and mark-all-read.
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final n = context.read<NotificationsNotifier>();
      // Already loaded at sign-in: refresh quietly instead of a skeleton.
      n.loadNotifications(quiet: n.loadedOnce);
      // The user is looking at their alerts: clear them from the phone's
      // tray and the dot on the app icon.
      PushService.instance.clearTray();
    });
  }

  @override
  Widget build(BuildContext context) {
    final notifier = context.watch<NotificationsNotifier>();
    final notifications = notifier.notifications;
    final isLoading = notifier.isLoading;

    return Scaffold(
      backgroundColor: SaloneMarketTheme.background,
      appBar: AppBar(
        title: Text(
          'Notifications',
          style: GoogleFonts.plusJakartaSans(
            fontWeight: FontWeight.w700,
            fontSize: 18,
          ),
        ),
        actions: [
          if (notifier.unreadCount > 0)
            TextButton(
              onPressed: () => notifier.markAllAsRead(),
              child: Text(
                'Mark all read',
                style: GoogleFonts.dmSans(
                  color: SaloneMarketTheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          if (notifications.any((n) => n.isRead))
            TextButton(
              onPressed: () => notifier.clearReadNotifications(),
              child: Text(
                'Clear read',
                style: GoogleFonts.dmSans(
                  color: SaloneMarketTheme.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.xs,
            ),
            color: SaloneMarketTheme.surfaceContainer,
            child: Text(
              'Swipe or tap delete to dismiss in-app messages. Financial records and carrier SMS messages are not affected.',
              style: GoogleFonts.dmSans(
                fontSize: 11,
                color: SaloneMarketTheme.textSecondary,
              ),
            ),
          ),
          Expanded(
            child: isLoading && notifications.isEmpty
                ? const SaloneListSkeleton(itemCount: 5)
                : RefreshIndicator(
                    onRefresh: () => notifier.loadNotifications(),
                    color: SaloneMarketTheme.primary,
                    child: notifications.isEmpty
                        ? _buildEmptyState()
                        : ListView.separated(
                            padding: const EdgeInsets.all(AppSpacing.md),
                            itemCount: notifications.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: AppSpacing.xs),
                            itemBuilder: (context, index) {
                              final notification = notifications[index];
                              return Dismissible(
                                key: ValueKey(notification.id),
                                direction: DismissDirection.endToStart,
                                background: Container(
                                  alignment: Alignment.centerRight,
                                  padding: const EdgeInsets.only(right: 20),
                                  decoration: BoxDecoration(
                                    color: SaloneMarketTheme.error
                                        .withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: const Icon(
                                    Icons.delete_outline,
                                    color: SaloneMarketTheme.error,
                                  ),
                                ),
                                onDismissed: (_) => notifier
                                    .dismissNotification(notification.id),
                                child: _buildNotificationTile(
                                  context,
                                  notification,
                                  notifier,
                                ),
                              );
                            },
                          ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildNotificationTile(
    BuildContext context,
    AppNotification notification,
    NotificationsNotifier notifier,
  ) {
    return Card(
      elevation: 0,
      color: notification.isRead
          ? SaloneMarketTheme.surface
          : Colors.blue.shade50.withValues(alpha: 0.5),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: notification.isRead
              ? SaloneMarketTheme.border
              : Colors.blue.shade200,
        ),
      ),
      child: ListTile(
        onTap: () {
          if (!notification.isRead) {
            notifier.markAsRead(notification.id);
          }
          // Open what the alert is about (order, wallet, payout…).
          final target = PushService.targetFor(
              {...notification.data, 'type': notification.type});
          if (target != null) context.openRoute(target);
        },
        leading: _buildIcon(notification.type),
        title: Text(
          notification.title,
          style: GoogleFonts.plusJakartaSans(
            fontWeight: notification.isRead ? FontWeight.w600 : FontWeight.w700,
            fontSize: 14,
          ),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (notification.body != null) ...[
              const SizedBox(height: 4),
              Text(
                notification.body!,
                style: GoogleFonts.dmSans(
                  fontSize: 12,
                  color: SaloneMarketTheme.textSecondary,
                ),
              ),
            ],
            const SizedBox(height: 6),
            Text(
              notification.timeAgo,
              style: GoogleFonts.dmSans(
                fontSize: 11,
                color: SaloneMarketTheme.textSecondary,
              ),
            ),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!notification.isRead)
              Container(
                width: 8,
                height: 8,
                margin: const EdgeInsets.only(right: 4),
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: SaloneMarketTheme.primary,
                ),
              ),
            IconButton(
              icon: const Icon(Icons.close, size: 18),
              color: SaloneMarketTheme.textSecondary,
              tooltip: 'Dismiss message',
              onPressed: () => notifier.dismissNotification(notification.id),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildIcon(String type) {
    IconData icon;
    Color color;

    switch (type) {
      case 'order_placed':
      case 'order_confirmed':
      case 'order_shipped':
      case 'order_delivered':
        icon = Icons.local_shipping_outlined;
        color = SaloneMarketTheme.primary;
        break;
      case 'payment_received':
        icon = Icons.check_circle_outline;
        color = Colors.green;
        break;
      case 'payment_failed':
        icon = Icons.error_outline;
        color = SaloneMarketTheme.error;
        break;
      case 'vendor_approved':
        icon = Icons.storefront_outlined;
        color = SaloneMarketTheme.accent;
        break;
      default:
        icon = Icons.notifications_none;
        color = SaloneMarketTheme.textSecondary;
    }

    return CircleAvatar(
      radius: 18,
      backgroundColor: color.withValues(alpha: 0.12),
      child: Icon(icon, color: color, size: 18),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.notifications_off_outlined,
              size: 56,
              color: SaloneMarketTheme.textSecondary,
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'No notifications yet',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Updates about your orders and account will appear here.',
              textAlign: TextAlign.center,
              style: GoogleFonts.dmSans(
                fontSize: 13,
                color: SaloneMarketTheme.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
