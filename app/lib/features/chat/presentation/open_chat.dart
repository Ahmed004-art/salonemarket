import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/app_router.dart';
import '../../wallet/data/wallet_repository.dart' show friendlyError;
import '../data/chat_repository.dart';

String chatRoute(String conversationId, {String? productId}) =>
    Routes.chat.replaceFirst(':conversationId', conversationId) +
    (productId == null ? '' : '?product=$productId');

Future<void> _open(BuildContext context, Future<String> Function() resolve,
    {String? productId}) async {
  final messenger = ScaffoldMessenger.of(context);
  final router = GoRouter.of(context);
  try {
    final id = await resolve();
    router.push(chatRoute(id, productId: productId));
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(friendlyError(e))));
  }
}

/// Customer: chat with a shop, optionally asking about a product.
Future<void> openShopChat(BuildContext context, String vendorId,
        {String? productId}) =>
    _open(context, () => ChatRepository().startShopConversation(vendorId),
        productId: productId);

/// Customer or shop: the chat for one order.
Future<void> openOrderChat(BuildContext context, String vendorOrderId) =>
    _open(context, () => ChatRepository().orderConversation(vendorOrderId));

/// Anyone but admins: the "SaloneMarket Support" chat.
Future<void> openSupportChat(BuildContext context) =>
    _open(context, () => ChatRepository().startSupportConversation());
