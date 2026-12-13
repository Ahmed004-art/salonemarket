import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show RealtimeChannel;
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../../../core/router/app_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/user_avatar.dart';
import '../../delivery/presentation/location_picker_screen.dart'
    show LocationPickerScreen, currentPosition;
import '../../marketplace/data/repositories/reviews_repository.dart';
import '../../marketplace/presentation/widgets/rate_order_sheet.dart';
import '../../wallet/data/wallet_repository.dart' show friendlyError;
import '../../wallet/presentation/wallet_widgets.dart' show sle;
import '../data/chat_models.dart';
import '../data/chat_repository.dart';
import 'chat_inbox_notifier.dart';
import 'chat_widgets.dart';

/// One conversation: messages, order updates and the actions that go with
/// them (cancel, get help, accept/decline, SaloneMarket decisions).
class ChatScreen extends StatefulWidget {
  const ChatScreen(
      {super.key,
      required this.conversationId,
      this.productId,
      this.repository});

  final String conversationId;

  /// Product the customer tapped "Ask the shop" on; sent as a card with
  /// their first message.
  final String? productId;
  final ChatRepository? repository;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _Pending {
  _Pending({required this.kind, this.body, this.meta = const {}, this.bytes});
  final String kind;
  final String? body;
  final Map<String, dynamic> meta;
  final Uint8List? bytes;
  String? path;
}

class _ChatScreenState extends State<ChatScreen> {
  late ChatRepository _repo = widget.repository ?? ChatRepository();
  final _text = TextEditingController();
  final _scroll = ScrollController();
  final List<ChatMessage> _messages = []; // newest first
  final Map<String, _Pending> _pending = {}; // by client id

  ChatInfo? _info;
  ChatProductSummary? _askAbout;
  String? _error;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  bool _busy = false;
  RealtimeChannel? _msgChannel;
  RealtimeChannel? _readChannel;
  Timer? _readTimer;
  Timer? _infoTimer;

  String? get _me => _repo.currentUserId;
  ChatRole get _role => _info?.myRole ?? ChatRole.customer;
  String get _roleName => switch (_role) {
        ChatRole.shop => 'shop',
        ChatRole.admin => 'admin',
        _ => 'customer'
      };

  @override
  void initState() {
    super.initState();
    ChatInboxNotifier.openConversationId = widget.conversationId;
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 300)
        _loadMore();
    });
    _text.addListener(() => setState(() {}));
    _load();
  }

  @override
  void didUpdateWidget(ChatScreen old) {
    super.didUpdateWidget(old);
    // The same screen reused for another chat: start over for that chat.
    if (old.conversationId != widget.conversationId ||
        old.repository != widget.repository) {
      _stopLive();
      _repo = widget.repository ?? ChatRepository();
      _messages.clear();
      _pending.clear();
      _info = null;
      _askAbout = null;
      _hasMore = true;
      ChatInboxNotifier.openConversationId = widget.conversationId;
      _load();
    }
  }

  void _stopLive() {
    for (final c in [_msgChannel, _readChannel]) {
      if (c != null) unawaited(_repo.stop(c));
    }
    _msgChannel = null;
    _readChannel = null;
  }

  @override
  void dispose() {
    if (ChatInboxNotifier.openConversationId == widget.conversationId)
      ChatInboxNotifier.openConversationId = null;
    _readTimer?.cancel();
    _infoTimer?.cancel();
    for (final c in [_msgChannel, _readChannel]) {
      if (c != null) unawaited(_repo.stop(c));
    }
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // ── Loading ───────────────────────────────────────────────────────────
  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        _repo.info(widget.conversationId),
        _repo.messages(widget.conversationId),
      ]);
      if (!mounted) return;
      final info = results[0] as ChatInfo;
      final msgs = results[1] as List<ChatMessage>;
      setState(() {
        _info = info;
        _messages
          ..clear()
          ..addAll(msgs);
        _hasMore = msgs.length >= 40;
        _loading = false;
      });
      _subscribe();
      _markRead();
      if (widget.productId != null &&
          info.myRole == ChatRole.customer &&
          !info.isSupport) {
        final p = await _repo.productSummary(widget.productId!);
        if (mounted && p != null) setState(() => _askAbout = p);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = friendlyError(e);
      });
    }
  }

  void _subscribe() {
    if (_msgChannel != null) return;
    try {
      _msgChannel = _repo.watchMessages(_onIncoming,
          conversationId: widget.conversationId);
      _readChannel = _repo.watchReads(widget.conversationId, (userId, at) {
        if (!mounted || userId == _me || _info == null) return;
        final prev = _info!.othersReadAt;
        if (prev == null || at.isAfter(prev))
          setState(() => _info!.othersReadAt = at);
      });
    } catch (e) {
      debugPrint('Chat live updates unavailable: $e');
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _loading) return;
    // Older than the oldest message the server has confirmed.
    final confirmed = _messages.where((m) => m.state == MessageState.sent);
    if (confirmed.isEmpty) return;
    final oldest = confirmed.last;
    setState(() => _loadingMore = true);
    try {
      final older =
          await _repo.messages(widget.conversationId, before: oldest.createdAt);
      if (!mounted) return;
      setState(() {
        final known = _messages.map((m) => m.id).toSet();
        _messages.addAll(older.where((m) => !known.contains(m.id)));
        _hasMore = older.length >= 40;
      });
    } catch (_) {
      // Scrolling up again retries.
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _onIncoming(ChatMessage m) {
    if (!mounted) return;
    setState(() {
      if (_messages.any((x) => x.id == m.id)) return;
      final local = m.clientId == null
          ? -1
          : _messages.indexWhere(
              (x) => x.clientId == m.clientId && x.senderId == m.senderId);
      if (local != -1) {
        _messages[local] = m;
        _pending.remove(m.clientId);
      } else {
        _insertSorted(m);
      }
    });
    if (m.senderId != _me) _markReadSoon();
    // Order and case updates change what the header and buttons show.
    if (m.isSystem) {
      _infoTimer?.cancel();
      _infoTimer = Timer(const Duration(milliseconds: 500), _refreshInfo);
    }
  }

  void _insertSorted(ChatMessage m) {
    final i = _messages.indexWhere((x) => x.createdAt.isBefore(m.createdAt));
    if (i == -1) {
      _messages.add(m);
    } else {
      _messages.insert(i, m);
    }
  }

  Future<void> _refreshInfo() async {
    try {
      final info = await _repo.info(widget.conversationId);
      if (mounted) setState(() => _info = info);
    } catch (_) {}
  }

  void _markReadSoon() {
    _readTimer?.cancel();
    _readTimer = Timer(const Duration(milliseconds: 600), _markRead);
  }

  Future<void> _markRead() async {
    try {
      await _repo.markRead(widget.conversationId);
      ChatInboxNotifier.current?.markLocallyRead(widget.conversationId);
    } catch (_) {}
  }

  // ── Sending ───────────────────────────────────────────────────────────
  Future<void> _sendText() async {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    _text.clear();
    final ask = _askAbout;
    if (ask != null) {
      setState(() => _askAbout = null);
      await _send(_Pending(kind: 'product', meta: {
        'product_id': ask.id,
        'name': ask.name,
        'price': ask.price,
        'image_url': ask.imageUrl
      }));
    }
    await _send(_Pending(kind: 'text', body: text));
  }

  Future<void> _send(_Pending p, {String? retryClientId}) async {
    final clientId = retryClientId ?? const Uuid().v4();
    _pending[clientId] = p;
    final local = ChatMessage(
      id: 'local-$clientId',
      conversationId: widget.conversationId,
      senderId: _me,
      senderRole: _roleName,
      kind: p.kind,
      body: p.body,
      meta: p.meta,
      clientId: clientId,
      createdAt: DateTime.now(),
      state: MessageState.sending,
      localBytes: p.bytes,
    );
    setState(() {
      _messages.removeWhere(
          (m) => m.clientId == clientId && m.state != MessageState.sent);
      _messages.insert(0, local);
    });
    if (_scroll.hasClients) {
      _scroll.animateTo(0,
          duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
    }
    try {
      if (p.kind == 'image' && p.path == null) {
        p.path = await _repo.uploadPhoto(widget.conversationId, p.bytes!);
      }
      final saved = await _repo.send(
        conversationId: widget.conversationId,
        kind: p.kind,
        clientId: clientId,
        body: p.body,
        meta:
            p.kind == 'product' ? {'product_id': p.meta['product_id']} : p.meta,
        attachmentPath: p.path,
      );
      if (!mounted) return;
      setState(() {
        _pending.remove(clientId);
        final i = _messages.indexWhere(
            (m) => m.clientId == clientId && m.state != MessageState.sent);
        if (_messages.any((m) => m.id == saved.id)) {
          if (i != -1) _messages.removeAt(i); // live update arrived first
        } else if (i != -1) {
          _messages[i] = saved;
        } else {
          _insertSorted(saved);
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        final i = _messages.indexWhere(
            (m) => m.clientId == clientId && m.state != MessageState.sent);
        if (i != -1) _messages[i].state = MessageState.failed;
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  void _retry(ChatMessage m) {
    final p = m.clientId == null ? null : _pending[m.clientId];
    if (p != null) _send(p, retryClientId: m.clientId);
  }

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      final file = await ImagePicker().pickImage(
          source: source, maxWidth: 1600, maxHeight: 1600, imageQuality: 70);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (bytes.length > 5 * 1024 * 1024) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('That photo is too large. Try another one.')));
        }
        return;
      }
      await _send(_Pending(kind: 'image', bytes: bytes));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not open your photos.')));
      }
    }
  }

  Future<void> _shareCurrentLocation() async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(const SnackBar(
        content: Text('Finding your location…'),
        duration: Duration(seconds: 2)));
    final (pos, problem) = await currentPosition();
    if (!mounted) return;
    if (pos == null) {
      messenger.showSnackBar(
          SnackBar(content: Text(problem ?? 'Could not get your location.')));
      return;
    }
    await _send(_Pending(kind: 'location', meta: {
      'lat': pos.latitude,
      'lng': pos.longitude,
      'label': 'My current location'
    }));
  }

  Future<void> _pickLocationOnMap() async {
    final picked =
        await LocationPickerScreen.open(context, title: 'Send a location');
    if (picked == null || !mounted) return;
    await _send(_Pending(kind: 'location', meta: {
      'lat': picked.latitude,
      'lng': picked.longitude,
      'label': picked.areaName
    }));
  }

  void _showAttachMenu() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.photo_camera_rounded,
                color: SaloneColors.primary),
            title: const Text('Take a photo'),
            onTap: () {
              Navigator.pop(sheet);
              _pickPhoto(ImageSource.camera);
            },
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_rounded,
                color: SaloneColors.primary),
            title: const Text('Photo from gallery'),
            onTap: () {
              Navigator.pop(sheet);
              _pickPhoto(ImageSource.gallery);
            },
          ),
          ListTile(
            leading: const Icon(Icons.my_location_rounded,
                color: SaloneColors.primary),
            title: const Text('Send my current location'),
            onTap: () {
              Navigator.pop(sheet);
              _shareCurrentLocation();
            },
          ),
          ListTile(
            leading: const Icon(Icons.map_rounded, color: SaloneColors.primary),
            title: const Text('Pick a place on the map'),
            onTap: () {
              Navigator.pop(sheet);
              _pickLocationOnMap();
            },
          ),
        ]),
      ),
    );
  }

  // ── Actions on orders and cases ───────────────────────────────────────
  Future<String?> _askText(
      {required String title,
      required String hint,
      String action = 'Send',
      bool required = true}) {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLines: 3,
          maxLength: 300,
          decoration: InputDecoration(hintText: hint),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d), child: const Text('Back')),
          FilledButton(
            onPressed: () {
              final v = c.text.trim();
              if (required && v.isEmpty) return;
              Navigator.pop(d, v);
            },
            child: Text(action),
          ),
        ],
      ),
    );
  }

  Future<void> _run(Future<Object?> Function() action, {String? done}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final res = await action();
      final msg = res is Map && res['message'] != null
          ? res['message'].toString()
          : done;
      if (msg != null) messenger.showSnackBar(SnackBar(content: Text(msg)));
      await _refreshInfo();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(friendlyError(e))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showCode(ChatOrderRef o) async {
    final code =
        await _repo.deliveryCode(o.vendorOrderId).catchError((_) => null);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Delivery code · #${o.shortId}'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(code ?? '—',
              style: const TextStyle(
                  fontSize: 36,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 8,
                  color: SaloneColors.primaryDark)),
          const SizedBox(height: 12),
          const Text(
            'Give this code to the shop only when you have your items. It releases your payment to them. '
            'SaloneMarket will never ask for it, and the shop can\'t see it in this chat.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: SaloneColors.textSecondary),
          ),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d), child: const Text('Close'))
        ],
      ),
    );
  }

  Future<void> _enterCode(ChatOrderRef o) async {
    final c = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Delivery code · #${o.shortId}'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text(
              'Ask the customer for their 6-digit code when you hand over the items.'),
          const SizedBox(height: 10),
          TextField(
            controller: c,
            autofocus: true,
            keyboardType: TextInputType.number,
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            textAlign: TextAlign.center,
            style: const TextStyle(
                fontSize: 26, letterSpacing: 8, fontWeight: FontWeight.w800),
          ),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d), child: const Text('Back')),
          FilledButton(
            onPressed: () =>
                c.text.length == 6 ? Navigator.pop(d, c.text) : null,
            child: const Text('Confirm delivery'),
          ),
        ],
      ),
    );
    if (code == null || !mounted) return;
    await _run(() async {
      final res = await _repo.confirmDelivery(o.vendorOrderId, code);
      if (res['success'] == false)
        return {'message': res['message'] ?? 'Wrong code.'};
      return {'message': 'Delivered! The payment is now in your earnings.'};
    });
  }

  void _orderSheet(ChatOrderRef o) {
    final customer = _role == ChatRole.customer;
    final shop = _role == ChatRole.shop;
    final instantCancel = o.status == 'confirmed' || o.status == 'processing';
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) {
        void go(VoidCallback f) {
          Navigator.pop(sheet);
          f();
        }

        return SafeArea(
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(
                      'Order #${o.shortId} · ${o.statusLabel} · ${sle(o.amount)}',
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 16)),
                ),
                if (customer)
                  ListTile(
                    leading: const Icon(Icons.pin_rounded,
                        color: SaloneColors.primary),
                    title: const Text('Show my delivery code'),
                    subtitle: const Text('Only you can see it'),
                    onTap: () => go(() => _showCode(o)),
                  ),
                if (customer && o.isOnTheWay)
                  ListTile(
                    leading: const Icon(Icons.delivery_dining_rounded,
                        color: SaloneColors.primary),
                    title: const Text('Track live'),
                    onTap: () => go(() => context.push(Routes.liveTracking
                        .replaceFirst(':vendorOrderId', o.vendorOrderId))),
                  ),
                if (shop)
                  ListTile(
                    leading: const Icon(Icons.verified_rounded,
                        color: SaloneColors.success),
                    title: const Text('Enter delivery code'),
                    subtitle: const Text('When you hand over the items'),
                    onTap: () => go(() => _enterCode(o)),
                  ),
                ListTile(
                  leading: const Icon(Icons.receipt_long_rounded,
                      color: SaloneColors.primary),
                  title: Text(shop
                      ? 'Open order (update status, share location)'
                      : 'Order details'),
                  onTap: () => go(() => context.push(shop
                      ? Routes.vendorOrderDetail
                          .replaceFirst(':vendorOrderId', o.vendorOrderId)
                      : _role == ChatRole.admin
                          ? Routes.adminOrders
                          : Routes.orderDetail
                              .replaceFirst(':orderId', o.customerOrderId))),
                ),
                if (customer && !o.openCase)
                  ListTile(
                    leading: const Icon(Icons.cancel_outlined,
                        color: SaloneColors.error),
                    title: Text(instantCancel
                        ? 'Cancel order'
                        : 'Ask the shop to cancel'),
                    subtitle: Text(instantCancel
                        ? 'Refunded to your wallet straight away'
                        : 'The shop must agree; your money stays safe'),
                    onTap: () => go(() async {
                      final reason = await _askText(
                          title: instantCancel
                              ? 'Cancel this order?'
                              : 'Ask to cancel',
                          hint: 'Why do you want to cancel?',
                          action:
                              instantCancel ? 'Cancel order' : 'Send request');
                      if (reason != null)
                        await _run(() =>
                            _repo.customerCancel(o.vendorOrderId, reason));
                    }),
                  ),
                if (customer && !o.openCase)
                  ListTile(
                    leading: const Icon(Icons.support_agent_rounded,
                        color: Color(0xFFD97706)),
                    title: const Text('Get help from SaloneMarket'),
                    subtitle: const Text(
                        'Not delivered, wrong item, shop not answering…'),
                    onTap: () => go(() async {
                      final reason = await _askText(
                          title: 'What went wrong?',
                          hint: 'Tell SaloneMarket what happened');
                      if (reason != null) {
                        await _run(
                            () => _repo.requestHelp(o.vendorOrderId, reason),
                            done:
                                'SaloneMarket will reply in this chat. Your money stays protected.');
                      }
                    }),
                  ),
                const SizedBox(height: 8),
              ]),
        );
      },
    );
  }

  /// Buttons on a case card: only on the newest card of an open case, and
  /// only for the person who has to act.
  List<ChatCardAction> _caseActions(ChatMessage m, bool latest) {
    final id = m.refundRequestId;
    if (!latest || id == null || _busy) return const [];
    if (_role == ChatRole.shop &&
        m.caseStatus == 'pending' &&
        m.caseKind == 'cancellation') {
      return [
        ChatCardAction('Decline', () async {
          final note = await _askText(
              title: 'Decline the cancellation',
              hint: 'Explain why (e.g. already delivered)',
              action: 'Decline');
          if (note != null)
            await _run(() =>
                _repo.respondToCancellation(id, accept: false, note: note));
        }, danger: true),
        ChatCardAction('Accept & refund', () async {
          final ok = await _confirm('Refund the customer?',
              'The order is cancelled and the customer gets their money back.');
          if (ok)
            await _run(() => _repo.respondToCancellation(id, accept: true),
                done: 'Order cancelled and refunded.');
        }, primary: true),
      ];
    }
    if (_role == ChatRole.admin && m.caseStatus == 'escalated') {
      Future<void> decide(String outcome, String title) async {
        final notes = await _askText(
            title: title,
            hint: 'Your decision, shown to both',
            action: 'Confirm');
        if (notes != null)
          await _run(
              () => _repo.resolveCase(id, outcome: outcome, notes: notes),
              done: 'Decision recorded.');
      }

      return [
        ChatCardAction(
            'Refund customer', () => decide('refund', 'Refund the customer'),
            primary: true),
        ChatCardAction('Pay the shop',
            () => decide('release', 'Release payment to the shop')),
        ChatCardAction('Order continues',
            () => decide('reject', 'Close the case; the order continues')),
      ];
    }
    return const [];
  }

  Future<bool> _confirm(String title, String body) async =>
      await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(d, false),
                child: const Text('Back')),
            FilledButton(
                onPressed: () => Navigator.pop(d, true),
                child: const Text('Yes')),
          ],
        ),
      ) ??
      false;

  List<ChatCardAction> _systemActions(ChatMessage m) {
    final vo = m.vendorOrderId;
    if (vo == null) return const [];
    final open = _info?.activeOrders.any((o) => o.vendorOrderId == vo) ?? false;
    if (_role == ChatRole.customer &&
        (m.event == 'shipped' || m.event == 'tracking') &&
        open) {
      return [
        ChatCardAction(
            'Track live',
            () => context
                .push(Routes.liveTracking.replaceFirst(':vendorOrderId', vo)),
            primary: true)
      ];
    }
    if (_role == ChatRole.customer && m.event == 'delivered') {
      return [ChatCardAction('Rate your order', () => _rate(vo))];
    }
    if (m.kind == 'order') {
      return [
        ChatCardAction('View order', () {
          if (_role == ChatRole.shop) {
            context.push(
                Routes.vendorOrderDetail.replaceFirst(':vendorOrderId', vo));
          } else if (_role == ChatRole.customer && m.customerOrderId != null) {
            context.push(Routes.orderDetail
                .replaceFirst(':orderId', m.customerOrderId!));
          }
        }),
      ];
    }
    return const [];
  }

  Future<void> _rate(String vendorOrderId) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final pending = (await ReviewsRepository().pendingReviews())
          .where((p) => p.vendorOrderId == vendorOrderId);
      if (!mounted) return;
      if (pending.isEmpty) {
        messenger.showSnackBar(const SnackBar(
            content: Text('You have already rated this order. Thank you!')));
      } else {
        await showRateOrderSheet(context, pending.first);
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  Future<void> _report() async {
    final reason = await _askText(
        title: 'Report this chat',
        hint: 'What happened? (scam attempt, abuse…)',
        action: 'Report');
    if (reason != null) {
      await _run(() => _repo.report(widget.conversationId, reason),
          done: 'Thank you. SaloneMarket will look at this chat.');
    }
  }

  // ── UI ────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final info = _info;
    return Scaffold(
      backgroundColor: const Color(0xFFF1F4FA),
      appBar: AppBar(
        backgroundColor: SaloneColors.surface,
        titleSpacing: 0,
        title: info == null
            ? const Text('Chat')
            : InkWell(
                onTap: info.myRole == ChatRole.customer && info.vendorId != null
                    ? () => context.push(Routes.vendorDetail
                        .replaceFirst(':vendorId', info.vendorId!))
                    : null,
                child: Row(children: [
                  info.isSupport && info.myRole != ChatRole.admin
                      ? const CircleAvatar(
                          radius: 19,
                          backgroundColor: SaloneColors.primary,
                          child: Icon(Icons.support_agent_rounded,
                              color: Colors.white, size: 20))
                      : UserAvatar(
                          name: info.title, imageUrl: info.avatarUrl, size: 38),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(info.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.w800)),
                          Text(
                            info.isSupport
                                ? (info.myRole == ChatRole.admin
                                    ? 'Support chat'
                                    : 'Usually replies within a few hours')
                                : info.myRole == ChatRole.customer
                                    ? (info.shopRatingCount > 0
                                        ? '★ ${info.shopRating!.toStringAsFixed(1)} · Tap for shop info'
                                        : 'Tap for shop info')
                                    : info.myRole == ChatRole.shop
                                        ? 'Customer'
                                        : 'You are helping in this chat',
                            style: const TextStyle(
                                fontSize: 12,
                                color: SaloneColors.textSecondary),
                          ),
                        ]),
                  ),
                ]),
              ),
        actions: [
          if (info?.callPhone != null)
            IconButton(
              tooltip: 'Call',
              icon: const Icon(Icons.call_rounded),
              onPressed: () =>
                  launchUrl(Uri(scheme: 'tel', path: info!.callPhone!)),
            ),
          if (info != null && info.myRole != ChatRole.admin && !info.isSupport)
            PopupMenuButton<String>(
              onSelected: (v) {
                if (v == 'report') _report();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'report', child: Text('Report this chat'))
              ],
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? _ErrorView(message: _error!, onRetry: _load)
              : Column(children: [
                  if (info != null && info.activeOrders.isNotEmpty)
                    _OrdersStrip(
                        orders: info.activeOrders,
                        role: _role,
                        onTap: _orderSheet),
                  Expanded(child: _buildMessages()),
                  _buildComposer(),
                ]),
    );
  }

  Widget _buildMessages() {
    if (_messages.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            _role == ChatRole.customer
                ? 'Say hello! Ask about sizes, colours, delivery time… Payments made in SaloneMarket stay protected until you receive your order.'
                : 'No messages yet.',
            textAlign: TextAlign.center,
            style:
                const TextStyle(color: SaloneColors.textSecondary, height: 1.4),
          ),
        ),
      );
    }
    // The newest card of each case is the one that can show buttons.
    final latestCase = <String, String>{};
    for (final m in _messages) {
      final id = m.refundRequestId;
      if (m.kind == 'case' && id != null)
        latestCase.putIfAbsent(id, () => m.id);
    }
    final readAt = _info?.othersReadAt;
    return ListView.builder(
      controller: _scroll,
      reverse: true,
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: _messages.length + (_loadingMore ? 1 : 0),
      itemBuilder: (_, i) {
        if (i == _messages.length) {
          return const Padding(
              padding: EdgeInsets.all(12),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)));
        }
        final m = _messages[i];
        final older = i + 1 < _messages.length ? _messages[i + 1] : null;
        final newDay = older == null ||
            older.createdAt.day != m.createdAt.day ||
            older.createdAt.month != m.createdAt.month ||
            older.createdAt.year != m.createdAt.year;

        Widget tile;
        if (m.kind == 'case') {
          tile = CaseCard(
              message: m,
              actions: _caseActions(m, latestCase[m.refundRequestId] == m.id));
        } else if (m.isSystem) {
          tile = SystemLine(message: m, actions: _systemActions(m));
        } else {
          final mine = m.senderId != null && m.senderId == _me;
          final sameSenderAsOlder = older != null &&
              !older.isSystem &&
              older.senderId == m.senderId &&
              !newDay;
          tile = MessageBubble(
            message: m,
            mine: mine,
            repository: _repo,
            read: mine && readAt != null && !m.createdAt.isAfter(readAt),
            senderLabel: mine || sameSenderAsOlder ? null : _labelFor(m),
            onRetry: () => _retry(m),
            onOpenProduct: (id) => context
                .push(Routes.productDetail.replaceFirst(':productId', id)),
          );
        }
        // Stretch so each bubble can sit at the left (theirs) or right (mine)
        // edge; a plain Column would centre it.
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [if (newDay) DaySeparator(m.createdAt), tile],
        );
      },
    );
  }

  String? _labelFor(ChatMessage m) {
    if (m.senderRole == 'admin') return 'SaloneMarket Support';
    // In a 2-person chat the name is in the header; label only when
    // SaloneMarket is also taking part.
    if (_info?.helpOpened == true || _role == ChatRole.admin) {
      return m.senderRole == 'shop' ? 'Shop' : 'Customer';
    }
    return null;
  }

  List<String> get _quickReplies => switch (_role) {
        ChatRole.customer when !(_info?.isSupport ?? false) => const [
            'Is this available?',
            'When can you deliver?',
            'I\'m at home now',
            'Please call me',
          ],
        ChatRole.shop => const [
            'Yes, it\'s available',
            'I\'m on my way',
            'I\'m outside',
            'Please send your location',
          ],
        _ => const [],
      };

  Widget _buildComposer() {
    final quick = _text.text.isEmpty ? _quickReplies : const <String>[];
    final ask = _askAbout;
    return Material(
      color: SaloneColors.surface,
      elevation: 6,
      child: SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (ask != null)
            Container(
              margin: const EdgeInsets.fromLTRB(10, 8, 10, 0),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                  color: SaloneColors.primaryTint,
                  borderRadius: BorderRadius.circular(10)),
              child: Row(children: [
                const Icon(Icons.shopping_bag_outlined,
                    color: SaloneColors.primary, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Asking about: ${ask.name} · ${sle(ask.price)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () => setState(() => _askAbout = null),
                ),
              ]),
            ),
          if (quick.isNotEmpty)
            SizedBox(
              height: 44,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                itemCount: quick.length,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (_, i) => ActionChip(
                  label: Text(quick[i], style: const TextStyle(fontSize: 12.5)),
                  onPressed: () {
                    _text.text = quick[i];
                    _sendText();
                  },
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 6, 6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              IconButton(
                tooltip: 'Photo or location',
                icon: const Icon(Icons.add_circle_outline_rounded,
                    color: SaloneColors.primary, size: 28),
                onPressed: _showAttachMenu,
              ),
              Expanded(
                child: TextField(
                  controller: _text,
                  minLines: 1,
                  maxLines: 5,
                  maxLength: 2000,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    hintText: 'Message',
                    counterText: '',
                    filled: true,
                    fillColor: SaloneColors.background,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(22),
                        borderSide: BorderSide.none),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filled(
                tooltip: 'Send',
                onPressed: _text.text.trim().isEmpty ? null : _sendText,
                icon: const Icon(Icons.send_rounded),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _OrdersStrip extends StatelessWidget {
  const _OrdersStrip(
      {required this.orders, required this.role, required this.onTap});

  final List<ChatOrderRef> orders;
  final ChatRole role;
  final void Function(ChatOrderRef) onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: SaloneColors.surface,
      height: 52,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        itemCount: orders.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final o = orders[i];
          return ActionChip(
            avatar: Icon(
              o.openCase
                  ? Icons.gavel_rounded
                  : role == ChatRole.customer
                      ? Icons.pin_rounded
                      : Icons.receipt_long_rounded,
              size: 18,
              color:
                  o.openCase ? const Color(0xFFD97706) : SaloneColors.primary,
            ),
            label: Text(
                '#${o.shortId} · ${o.statusLabel}${role == ChatRole.customer ? ' · code' : ''}',
                style: const TextStyle(
                    fontWeight: FontWeight.w700, fontSize: 12.5)),
            onPressed: () => onTap(o),
          );
        },
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.cloud_off_rounded,
                size: 56, color: SaloneColors.textSecondary),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Try again')),
          ]),
        ),
      );
}
