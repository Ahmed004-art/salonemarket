import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/contact_links.dart';
import 'location_picker_screen.dart' show osmAttribution, saloneTileLayer;

/// Customer view of the rider on the way. Refreshes every 5 seconds and
/// glides the rider icon between updates. Shows no map while the shop isn't
/// sharing, and stops when the order is delivered or cancelled.
class LiveTrackingScreen extends StatefulWidget {
  const LiveTrackingScreen({super.key, required this.vendorOrderId});
  final String vendorOrderId;
  @override
  State<LiveTrackingScreen> createState() => _LiveTrackingScreenState();
}

class _LiveTrackingScreenState extends State<LiveTrackingScreen> {
  final _map = MapController();
  Timer? _poll;
  Map<String, dynamic>? _order;
  Map<String, dynamic>? _track;
  LatLng? _from; // previous rider point, for the glide animation
  LatLng? _to;
  bool _loading = true;
  bool _follow = true;
  bool _fitted = false;
  bool _mapReady = false;

  SupabaseClient get _db => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    _refresh();
    _poll = Timer.periodic(const Duration(seconds: 5), (_) => _refresh());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final results = await Future.wait([
        _db.from('vendor_orders')
            .select('id, status, vendors(shop_name, phone, whatsapp_number, logo_url), '
                'customer_orders(addresses:shipping_address_id(latitude, longitude, address_line_1))')
            .eq('id', widget.vendorOrderId).maybeSingle(),
        _db.from('delivery_tracking').select().eq('vendor_order_id', widget.vendorOrderId).maybeSingle(),
      ]);
      if (!mounted) return;
      final track = results[1];
      final active = track != null && track['is_active'] == true && track['latitude'] != null;
      final next = active ? LatLng((track['latitude'] as num).toDouble(), (track['longitude'] as num).toDouble()) : null;
      setState(() {
        _order = results[0];
        _track = active ? track : null;
        _from = _to ?? next;
        _to = next;
        _loading = false;
        if (results[0]?['status'] != 'shipped') _poll?.cancel(); // delivered/cancelled: stop polling
      });
      _moveCamera();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  LatLng? get _destination {
    final a = (_order?['customer_orders'] as Map?)?['addresses'] as Map?;
    if (a == null || a['latitude'] == null) return null;
    return LatLng((a['latitude'] as num).toDouble(), (a['longitude'] as num).toDouble());
  }

  void _moveCamera() {
    final r = _to;
    if (r == null || !_mapReady) return;
    final d = _destination;
    if (!_fitted && d != null) {
      _map.fitCamera(CameraFit.bounds(bounds: LatLngBounds(r, d), padding: const EdgeInsets.fromLTRB(60, 80, 60, 60)));
      _fitted = true;
    } else if (_follow) {
      _map.move(r, _map.camera.zoom);
    }
  }

  String _ago(DateTime t) {
    final s = DateTime.now().difference(t).inSeconds;
    if (s < 15) return 'just now';
    if (s < 60) return '$s seconds ago';
    final m = s ~/ 60;
    return m == 1 ? '1 minute ago' : '$m minutes ago';
  }

  Widget _label(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(10), boxShadow: AppShadows.card),
        child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
      );

  @override
  Widget build(BuildContext context) {
    final shop = (_order?['vendors'] as Map?) ?? const {};
    final status = _order?['status']?.toString();
    final dest = _destination;
    final updated = _track == null ? null : DateTime.tryParse('${_track!['updated_at']}')?.toLocal();
    final speed = (_track?['speed_mps'] as num?)?.toDouble() ?? 0;
    final heading = (_track?['heading'] as num?)?.toDouble();
    final stale = updated != null && DateTime.now().difference(updated).inMinutes >= 2;
    final km = (_to != null && dest != null) ? const Distance().as(LengthUnit.Meter, _to!, dest) / 1000 : null;
    // City traffic: assume about 18 km/h unless the rider is clearly faster.
    final kmh = speed > 2 ? math.max(18.0, speed * 3.6) : 18.0;
    final etaMin = km == null ? null : math.max(1, (km / kmh * 60).ceil());
    final contact = (shop['whatsapp_number'] ?? shop['phone'])?.toString();

    return Scaffold(
      appBar: AppBar(title: const Text('Track your order')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Stack(children: [
              FlutterMap(
                mapController: _map,
                options: MapOptions(
                  initialCenter: _to ?? dest ?? const LatLng(8.4840, -13.2340),
                  initialZoom: 15,
                  onMapReady: () { _mapReady = true; _moveCamera(); },
                  onPositionChanged: (_, gesture) {
                    if (gesture && _follow) setState(() => _follow = false);
                  },
                ),
                children: [
                  saloneTileLayer(),
                  if (_to != null && dest != null)
                    PolylineLayer(polylines: [
                      Polyline(
                        points: [_to!, dest],
                        strokeWidth: 4,
                        color: SaloneColors.primary.withValues(alpha: 0.7),
                        pattern: StrokePattern.dashed(segments: const [12, 8]),
                      ),
                    ]),
                  MarkerLayer(markers: [
                    if (dest != null)
                      Marker(
                        point: dest,
                        width: 70,
                        height: 70,
                        alignment: Alignment.topCenter,
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          _label('You', SaloneColors.primary),
                          const Icon(Icons.location_on_rounded, size: 40, color: SaloneColors.primary),
                        ]),
                      ),
                  ]),
                  // Rider glides from the previous to the new point.
                  if (_to != null)
                    TweenAnimationBuilder<double>(
                      key: ValueKey(_to),
                      tween: Tween(begin: 0, end: 1),
                      duration: const Duration(milliseconds: 1500),
                      curve: Curves.easeInOut,
                      builder: (context, t, _) {
                        final a = _from ?? _to!;
                        final p = LatLng(a.latitude + (_to!.latitude - a.latitude) * t,
                            a.longitude + (_to!.longitude - a.longitude) * t);
                        return MarkerLayer(markers: [
                          Marker(
                            point: p,
                            width: 80,
                            height: 84,
                            child: Column(mainAxisSize: MainAxisSize.min, children: [
                              _label(stale ? 'Rider (last seen)' : 'Rider', stale ? Colors.grey : SaloneColors.success),
                              const SizedBox(height: 2),
                              Stack(alignment: Alignment.center, children: [
                                if (heading != null && speed > 1)
                                  Transform.rotate(
                                    angle: heading * math.pi / 180,
                                    child: const Icon(Icons.navigation_rounded, size: 58, color: Color(0x5516A34A)),
                                  ),
                                Container(
                                  width: 46,
                                  height: 46,
                                  decoration: BoxDecoration(
                                    color: stale ? Colors.grey : SaloneColors.success,
                                    shape: BoxShape.circle,
                                    border: Border.all(color: Colors.white, width: 3),
                                    boxShadow: AppShadows.elevated,
                                  ),
                                  child: const Icon(Icons.delivery_dining_rounded, color: Colors.white, size: 26),
                                ),
                              ]),
                            ]),
                          ),
                        ]);
                      },
                    ),
                  osmAttribution(),
                ],
              ),
              Positioned(left: 12, right: 12, top: 12, child: _StatusSteps(status: status)),
              if (_to != null && !_follow)
                Positioned(
                  right: 16,
                  top: 76,
                  child: FloatingActionButton.small(
                    heroTag: 'follow',
                    onPressed: () { setState(() => _follow = true); _moveCamera(); },
                    child: const Icon(Icons.my_location_rounded),
                  ),
                ),
            ]),
      bottomNavigationBar: _loading
          ? null
          : Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              decoration: const BoxDecoration(color: SaloneColors.surface, boxShadow: AppShadows.elevated),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (status == 'delivered')
                    const Text('Delivered. Live location has ended.', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))
                  else if (status == 'cancelled')
                    const Text('This order was cancelled.', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))
                  else if (_to == null) ...[
                    const Text("The shop hasn't shared the rider's location yet",
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                    const SizedBox(height: 4),
                    const Text('This page updates by itself as soon as they do. You can message them meanwhile.',
                        style: TextStyle(fontSize: 12.5, color: SaloneColors.textSecondary)),
                  ] else ...[
                    Text(
                      km == null
                          ? 'Your rider is on the way'
                          : km < 0.15
                              ? 'Your rider is arriving now'
                              : 'About $etaMin min away · ${km.toStringAsFixed(1)} km',
                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18),
                    ),
                    if (updated != null)
                      Text(
                        stale
                            ? 'Last update ${_ago(updated)}. The rider may have weak signal.'
                            : 'Location updated ${_ago(updated)}${speed > 1 ? ' · moving' : ''}',
                        style: TextStyle(fontSize: 12.5, color: stale ? SaloneColors.warning : SaloneColors.textSecondary),
                      ),
                    const SizedBox(height: 6),
                    const Text('Check your items first, then give the rider your delivery code.',
                        style: TextStyle(fontSize: 12.5)),
                  ],
                  const Divider(height: 20),
                  Row(children: [
                    CircleAvatar(
                      radius: 20,
                      backgroundColor: SaloneColors.primaryTint,
                      backgroundImage: (shop['logo_url'] ?? '').toString().isNotEmpty
                          ? CachedNetworkImageProvider('${shop['logo_url']}')
                          : null,
                      child: (shop['logo_url'] ?? '').toString().isEmpty
                          ? const Icon(Icons.storefront_rounded, color: SaloneColors.primary)
                          : null,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(child: Text('${shop['shop_name'] ?? 'Shop'}', style: const TextStyle(fontWeight: FontWeight.w700))),
                    if (contact != null) ...[
                      IconButton(
                        tooltip: 'WhatsApp',
                        onPressed: () => openWhatsApp(context, contact,
                            'Hello, I am tracking my SaloneMarket order #${widget.vendorOrderId.substring(0, 8).toUpperCase()}.'),
                        icon: const Icon(Icons.chat_rounded, color: Color(0xFF25D366)),
                      ),
                      IconButton(
                        tooltip: 'Call',
                        onPressed: () => launchUrl(Uri(scheme: 'tel', path: contact.replaceAll(RegExp(r'[^0-9+]'), ''))),
                        icon: const Icon(Icons.call_rounded, color: SaloneColors.primary),
                      ),
                    ],
                  ]),
                ],
              ),
            ),
    );
  }
}

/// Paid → Packed → On the way → Delivered, as a simple progress bar.
class _StatusSteps extends StatelessWidget {
  const _StatusSteps({required this.status});
  final String? status;

  @override
  Widget build(BuildContext context) {
    const steps = ['Paid', 'Packed', 'On the way', 'Delivered'];
    final at = switch (status) {
      'confirmed' || 'processing' => 0,
      'ready_for_pickup' => 1,
      'shipped' => 2,
      'delivered' => 3,
      _ => -1,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(color: SaloneColors.surface, borderRadius: BorderRadius.circular(14), boxShadow: AppShadows.card),
      child: Row(children: [
        for (var i = 0; i < steps.length; i++) ...[
          Expanded(
            child: Column(children: [
              Icon(i <= at ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                  size: 18, color: i <= at ? SaloneColors.success : SaloneColors.border),
              const SizedBox(height: 2),
              Text(steps[i], textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 10.5, fontWeight: i == at ? FontWeight.w800 : FontWeight.w500)),
            ]),
          ),
        ],
      ]),
    );
  }
}
