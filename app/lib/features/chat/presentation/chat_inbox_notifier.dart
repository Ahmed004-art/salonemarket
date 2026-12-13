import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/constants/app_constants.dart';
import '../data/chat_models.dart';
import '../data/chat_repository.dart';

/// The signed-in account's chats and unread count, kept live.
///
/// Created once per account (see `_UserScope` in main.dart). It reloads
/// when a message the account can see arrives (Supabase Realtime) and when
/// the app comes back to the foreground.
class ChatInboxNotifier extends ChangeNotifier with WidgetsBindingObserver {
  ChatInboxNotifier({ChatRepository? repository, bool autoStart = true})
      : _repo = repository ?? ChatRepository() {
    if (autoStart) _start();
  }

  /// The live instance for the signed-in account (used by push handling).
  static ChatInboxNotifier? current;

  /// The chat on screen right now (its pushes aren't shown as alerts).
  static String? openConversationId;

  final ChatRepository _repo;
  RealtimeChannel? _channel;
  Timer? _debounce;
  bool _disposed = false;
  bool _observing = false;

  List<ChatConversation> _items = [];
  bool _loading = false;
  bool _loadedOnce = false;
  String? _error;

  List<ChatConversation> get conversations => _items;
  bool get isLoading => _loading;
  bool get loadedOnce => _loadedOnce;
  String? get error => _error;
  int get totalUnread => _items.fold(0, (s, c) => s + c.unread);

  void _start() {
    if (!AppConstants.isSupabaseConfigured || _repo.currentUserId == null)
      return;
    current = this;
    WidgetsBinding.instance.addObserver(this);
    _observing = true;
    unawaited(load());
    try {
      _channel = _repo.watchMessages((_) => refreshSoon());
    } catch (e) {
      debugPrint('Chat realtime unavailable: $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(load(quiet: true));
  }

  /// Reload shortly (several messages arriving together cause one reload).
  void refreshSoon() {
    _debounce?.cancel();
    _debounce =
        Timer(const Duration(milliseconds: 400), () => load(quiet: true));
  }

  Future<void> load({bool quiet = false}) async {
    if (!quiet) {
      _loading = true;
      _safeNotify();
    }
    try {
      final items = await _repo.myConversations();
      // A chat on screen is being read: don't flash its badge.
      _items = [
        for (final c in items)
          c.id == openConversationId ? c.copyWith(unread: 0) : c,
      ];
      _loadedOnce = true;
      _error = null;
    } catch (e) {
      _error = 'Could not load your chats.';
    } finally {
      _loading = false;
      _safeNotify();
    }
  }

  /// Called by the chat screen after marking a chat read.
  void markLocallyRead(String conversationId) {
    final i = _items.indexWhere((c) => c.id == conversationId);
    if (i != -1 && _items[i].unread > 0) {
      _items = List.of(_items)..[i] = _items[i].copyWith(unread: 0);
      _safeNotify();
    }
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    if (identical(current, this)) current = null;
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    final ch = _channel;
    if (ch != null) unawaited(_repo.stop(ch));
    super.dispose();
  }
}
