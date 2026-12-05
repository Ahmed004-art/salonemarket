import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/contact_links.dart';
import 'location_picker_screen.dart' show osmAttribution, saloneTileLayer;

/// Customer view of the rider on the way, refreshed every 5 seconds.
/// Shows nothing while the shop isn't sharing.
class LiveTrackingScreen extends StatefulWidget {
  const LiveTrackingScreen({super.key, required this.vendorOrderId});
  final String vendorOrderId;
  @override
  State<LiveTrackingScreen> createState() => _LiveTrackingScreenState();
}

class _LiveTrackingScreenState extends State<LiveTrackingScreen> {
  final _map = MapController();
  Timer? _poll;
  Map<String, dynamic>? _order;   // vendor order + shop + destination
  Map<String, dynamic>? _track;   // live row, null when not sharing
  bool _loading = true;
  bool _follow = true;
  bool _fitted = false;

  SupabaseClient get _db => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    _refresh();
    _poll = Timer.periodic(const Duration(seconds: 5), (_) => _refresh());
  }

  @override
  void dispose() { _poll?.cancel(); super.dispose(); }

  Future<void> _refresh() async {
    try {
      final results = await Future.wait([
        _db.from('vendor_orders')
            .select('id, status, vendors(shop_name, phone, whatsapp_number), customer_orders(addresses:shipping_address_id(latitude, longitude, address_line_1))')
            .eq('id', widget.vendorOrderId).maybeSingle(),
        _db.from('delivery_tracking').select().eq('vendor_order_id', widget.vendorOrderId).maybeSingle(),
      ]);
      if (!mounted) return;
      final track = results[1];
      setState(() {
        _order = results[0];
        _track = (track != null && track['is_active'] == true && track['latitude'] != null) ? track : null;
        _loading = false;
      });
      _moveCamera();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  LatLng? get _rider => _track == null
      ? null
      : LatLng((_track!['latitude'] as num).toDouble(), (_track!['longitude'] as num).toDouble());

  LatLng? get _destination {
    final a = (_order?['customer_orders'] as Map?)?['addresses'] as Map?;
    if (a == null || a['latitude'] == null) return null;
    return LatLng((a['latitude'] as num).toDouble(), (a['longitude'] as num).toDouble());
  }

  void _moveCamera() {
    final r = _rider;
    if (r == null) return;
    final d = _destination;
    try {
      if (!_fitted && d != null) {
        _map.fitCamera(CameraFit.bounds(bounds: LatLngBounds(r, d), padding: const EdgeInsets.all(70)));
        _fitted = true;
      } else if (_follow) {
        _map.move(r, _map.camera.zoom);
      }
    } catch (_) {/* map not laid out yet */}
  }

  String _ago(DateTime t) {
    final s = DateTime.now().difference(t).inSeconds;
    if (s < 10) return 'just now';
    if (s < 60) return '$s seconds ago';
    return '${s ~/ 60} min ago';
  }

  @override
  Widget build(BuildContext context) {
    final shop = (_order?['vendors'] as Map?) ?? const {};
    final status = _order?['status']?.toString();
    final rider = _rider;
    final dest = _destination;
    final km = (rider != null && dest != null) ? const Distance().as(LengthUnit.Meter, rider, dest) / 1000 : null;
    // City traffic: assume about 18 km/h unless the rider is clearly moving faster.
    final speed = (_track?['speed_mps'] as num?)?.toDouble() ?? 0;
    final kmh = speed > 2 ? math.max(18, speed * 3.6) : 18;
    final etaMin = km == null ? null : (km / kmh * 60).ceil();
    final updated = _track == null ? null : DateTime.tryParse('${_track!['updated_at']}')?.toLocal();

    return Scaffold(
      appBar: AppBar(title: Text('Track ${shop['shop_name'] ?? 'order'}')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Stack(children: [
              FlutterMap(
                mapController: _map,
                options: MapOptions(
                  initialCenter: rider ?? dest ?? const LatLng(8.4840, -13.2340),
                  initialZoom: 15,
                  onPositionChanged: (_, gesture) { if (gesture && _follow) setState(() => _follow = false); },
                ),
                children: [
                  saloneTileLayer(),
                  MarkerLayer(markers: [
                    if (dest != null)
                      Marker(point: dest, width: 44, height: 44, alignment: Alignment.topCenter,
                          child: const Icon(Icons.home_rounded, size: 40, color: SaloneColors.primary)),
                    if (rider != null)
                      Marker(
                        point: rider,
                        width: 56,
                        height: 56,
                        child: Container(
                          decoration: BoxDecoration(
                            color: SaloneColors.success,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 3),
                            boxShadow: AppShadows.elevated,
                          ),
                          child: const Icon(Icons.delivery_dining_rounded, color: Colors.white, size: 30),
                        ),
                      ),
                  ]),
                  osmAttribution(),
                ],
              ),
              if (rider != null && !_follow)
                Positioned(
                  right: 16, top: 16,
                  child: FloatingActionButton.small(
                    heroTag: 'follow',
                    onPressed: () { setState(() => _follow = true); _moveCamera(); },
                    child: const Icon(Icons.my_location_rounded),
                  ),
                ),
            ]),
      bottomNavigationBar: _loading
          ? null
          : SafeArea(
              top: false,
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                decoration: const BoxDecoration(color: SaloneColors.surface, boxShadow: AppShadows.elevated),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (status == 'delivered')
                      const Text('Delivered. Sharing has ended.', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))
                    else if (status == 'cancelled')
                      const Text('This order was cancelled.', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))
                    else if (rider == null) ...[
                      const Text('The shop isn\'t sharing the rider\'s location right now.',
                          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                      const SizedBox(height: 4),
                      const Text('This page updates by itself when they start. You can also message them.',
                          style: TextStyle(fontSize: 12.5, color: SaloneColors.textSecondary)),
                    ] else ...[
                      Text(
                        km == null
                            ? 'Your rider is on the way'
                            : km < 0.15
                                ? 'Your rider is arriving'
                                : '${km.toStringAsFixed(1)} km away · about $etaMin min',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
                      ),
                      if (updated != null)
                        Text('Location updated ${_ago(updated)}',
                            style: const TextStyle(fontSize: 12.5, color: SaloneColors.textSecondary)),
                      const SizedBox(height: 4),
                      const Text('Check your items first, then give the rider your delivery code.',
                          style: TextStyle(fontSize: 12.5)),
                    ],
                    const SizedBox(height: AppSpacing.sm),
                    if ((shop['whatsapp_number'] ?? shop['phone']) != null)
                      OutlinedButton.icon(
                        onPressed: () => openWhatsApp(context, '${shop['whatsapp_number'] ?? shop['phone']}',
                            'Hello, I am tracking my SaloneMarket order #${widget.vendorOrderId.substring(0, 8).toUpperCase()}.'),
                        icon: const Icon(Icons.chat_rounded, color: Color(0xFF25D366)),
                        label: const Text('WhatsApp the shop'),
                      ),
                  ],
                ),
              ),
            ),
    );
  }
}
