import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../presentation/location_picker_screen.dart' show ensureLocationReady;

/// Shares the rider's location for one order while it is out for delivery.
/// Runs as an Android foreground service (with a visible notification), so it
/// keeps working with the screen off. Stops itself when the server says the
/// order is closed (delivered, cancelled or 6-hour limit).
class LiveShareService {
  LiveShareService._();
  static final LiveShareService instance = LiveShareService._();

  /// Vendor order currently being shared, or null.
  final ValueNotifier<String?> activeOrder = ValueNotifier<String?>(null);
  final ValueNotifier<DateTime?> lastSent = ValueNotifier<DateTime?>(null);

  StreamSubscription<Position>? _sub;
  Timer? _heartbeat;
  Position? _last;
  bool _sending = false;

  SupabaseClient get _db => Supabase.instance.client;

  /// True while start() is running (for a spinner on the Share button).
  final ValueNotifier<bool> starting = ValueNotifier<bool>(false);

  /// Returns null on success, or a message to show. Starts immediately after
  /// permission: it does not wait for a precise GPS fix (that can take a
  /// minute indoors); the first precise point is sent as soon as it arrives.
  Future<String?> start(String vendorOrderId) async {
    if (activeOrder.value == vendorOrderId) return null;
    if (activeOrder.value != null) await stop();
    starting.value = true;
    try {
      final problem = await ensureLocationReady();
      if (problem != null) return problem;
      try {
        await _db.rpc('vendor_start_tracking', params: {'p_vendor_order_id': vendorOrderId});
      } on PostgrestException catch (e) {
        return e.message;
      } catch (_) {
        return 'Could not start sharing. Check your connection.';
      }
      activeOrder.value = vendorOrderId;
      // Last known position appears on the customer's map right away.
      final last = await Geolocator.getLastKnownPosition();
      if (last != null && DateTime.now().difference(last.timestamp).inMinutes < 10) {
        _last = last;
        await _send();
      }
      _listen();
      return null;
    } finally {
      starting.value = false;
    }
  }

  void _listen() {
    final settings = defaultTargetPlatform == TargetPlatform.android
        ? AndroidSettings(
            accuracy: LocationAccuracy.high,
            distanceFilter: 15,
            intervalDuration: const Duration(seconds: 5),
            foregroundNotificationConfig: const ForegroundNotificationConfig(
              notificationTitle: 'Sharing your location',
              notificationText: 'Your customer can see you on the map until the delivery is done.',
              notificationChannelName: 'Live delivery',
              enableWakeLock: true,
              setOngoing: true,
            ),
          )
        : const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 15);
    _sub = Geolocator.getPositionStream(locationSettings: settings).listen(
      (p) { _last = p; _send(); },
      onError: (_) {},
    );
    // Also send every 20 s when standing still, so "updated x ago" stays fresh.
    _heartbeat = Timer.periodic(const Duration(seconds: 20), (_) => _send());
  }

  Future<void> _send() async {
    final id = activeOrder.value;
    final p = _last;
    if (id == null || p == null || _sending) return;
    _sending = true;
    try {
      final res = await _db.rpc('vendor_update_location', params: {
        'p_vendor_order_id': id,
        'p_latitude': p.latitude,
        'p_longitude': p.longitude,
        'p_heading': p.heading.isNaN ? null : p.heading,
        'p_speed': p.speed.isNaN ? null : p.speed,
        'p_accuracy': p.accuracy,
      });
      if (res is Map && res['active'] == false) {
        await _shutdown();
      } else {
        lastSent.value = DateTime.now();
      }
    } catch (_) {
      // Network blip: the next update retries.
    } finally {
      _sending = false;
    }
  }

  Future<void> stop() async {
    final id = activeOrder.value;
    await _shutdown();
    if (id != null) {
      try { await _db.rpc('vendor_stop_tracking', params: {'p_vendor_order_id': id}); } catch (_) {}
    }
  }

  Future<void> _shutdown() async {
    await _sub?.cancel();
    _sub = null;
    _heartbeat?.cancel();
    _heartbeat = null;
    _last = null;
    activeOrder.value = null;
    lastSent.value = null;
  }
}
