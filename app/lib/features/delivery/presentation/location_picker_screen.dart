import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../data/delivery_repository.dart';

/// Result of pinning a location: the point and the confirmed delivery area.
class PickedLocation {
  const PickedLocation({required this.latitude, required this.longitude, required this.areaId, required this.areaName});
  final double latitude, longitude;
  final String areaId, areaName;
}

const _freetown = LatLng(8.4840, -13.2340);

/// OpenStreetMap tiles. Requires attribution (shown on the map) and a real
/// app id in the User-Agent. Switch to a keyed tile provider before a large launch.
TileLayer saloneTileLayer() => TileLayer(
      urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
      userAgentPackageName: 'com.salonemarket.salonemarket',
      maxZoom: 19,
    );

Widget osmAttribution() => const SimpleAttributionWidget(source: Text('OpenStreetMap contributors'));

/// Makes sure location is on and permitted, asking once if needed.
/// Returns null when ready, or a message explaining what to do.
Future<String?> ensureLocationReady() async {
  if (!await Geolocator.isLocationServiceEnabled()) {
    await Geolocator.openLocationSettings();
    if (!await Geolocator.isLocationServiceEnabled()) {
      return "Turn on your phone's location (GPS), then try again.";
    }
  }
  var perm = await Geolocator.checkPermission();
  if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
  if (perm == LocationPermission.deniedForever) {
    await Geolocator.openAppSettings();
    return 'Allow location for SaloneMarket in Settings, then try again.';
  }
  if (perm == LocationPermission.denied) return 'Location permission is needed to share your position.';
  return null;
}

/// Asks for location permission and returns the current position, or a
/// message explaining why it isn't available.
Future<(Position?, String?)> currentPosition() async {
  if (!await Geolocator.isLocationServiceEnabled()) {
    return (null, 'Turn on your phone\'s location (GPS) and try again.');
  }
  var perm = await Geolocator.checkPermission();
  if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
  if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
    return (null, 'Location permission is off. You can drag the map or choose your area from the list.');
  }
  try {
    final p = await Geolocator.getCurrentPosition(
      desiredAccuracy: LocationAccuracy.high,
      timeLimit: const Duration(seconds: 20),
    );
    return (p, null);
  } catch (_) {
    return (null, 'Could not get your location. Drag the map to your place instead.');
  }
}

/// Full-screen map: drag the map so the pin sits on the delivery spot, or
/// tap "My location". The nearest area is suggested and can be changed.
class LocationPickerScreen extends StatefulWidget {
  const LocationPickerScreen({super.key, this.initial, this.initialAreaId, this.title = 'Pin delivery location'});
  final LatLng? initial;
  final String? initialAreaId;
  final String title;

  static Future<PickedLocation?> open(BuildContext context, {LatLng? initial, String? initialAreaId, String? title}) =>
      Navigator.of(context).push<PickedLocation>(MaterialPageRoute(
        builder: (_) => LocationPickerScreen(initial: initial, initialAreaId: initialAreaId, title: title ?? 'Pin delivery location'),
      ));

  @override
  State<LocationPickerScreen> createState() => _LocationPickerScreenState();
}

class _LocationPickerScreenState extends State<LocationPickerScreen> {
  final _map = MapController();
  final _repo = DeliveryRepository();
  late LatLng _center = widget.initial ?? _freetown;
  Timer? _debounce;
  List<NearbyArea> _nearby = [];
  DeliveryArea? _chosen;  // set when picked from the list
  bool _locating = false;
  String? _hint;

  @override
  void initState() {
    super.initState();
    if (widget.initial == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _goToMe());
    } else {
      _lookup();
    }
  }

  @override
  void dispose() { _debounce?.cancel(); super.dispose(); }

  Future<void> _goToMe() async {
    setState(() { _locating = true; _hint = null; });
    final (pos, msg) = await currentPosition();
    if (!mounted) return;
    setState(() { _locating = false; _hint = msg; });
    if (pos != null) {
      _center = LatLng(pos.latitude, pos.longitude);
      _map.move(_center, 17);
      _lookup();
    } else {
      _lookup();
    }
  }

  void _onMoved(MapCamera camera, bool hasGesture) {
    _center = camera.center;
    if (!hasGesture) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), _lookup);
  }

  Future<void> _lookup() async {
    try {
      final n = await _repo.nearest(_center.latitude, _center.longitude);
      if (mounted) setState(() { _nearby = n; _chosen = null; });
    } catch (_) {}
  }

  Future<void> _chooseFromList() async {
    final area = await showAreaPicker(context, title: 'Choose your area');
    if (area == null || !mounted) return;
    setState(() => _chosen = area);
    // Move the map to the area if the pin is far from it.
    final d = const Distance().as(LengthUnit.Kilometer, _center, LatLng(area.latitude, area.longitude));
    if (d > 3) {
      _center = LatLng(area.latitude, area.longitude);
      _map.move(_center, 15);
    }
  }

  @override
  Widget build(BuildContext context) {
    final best = _nearby.isEmpty ? null : _nearby.first;
    final areaName = _chosen?.name ?? best?.name;
    final areaId = _chosen?.id ?? best?.id;
    final far = _chosen == null && best != null && !best.inside;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _map,
            options: MapOptions(
              initialCenter: _center,
              initialZoom: widget.initial != null ? 17 : 13,
              onPositionChanged: _onMoved,
            ),
            children: [saloneTileLayer(), osmAttribution()],
          ),
          // The pin is fixed in the middle; the map moves under it.
          IgnorePointer(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 74),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: SaloneColors.textPrimary,
                      borderRadius: BorderRadius.circular(10),
                      boxShadow: AppShadows.card,
                    ),
                    child: Text(widget.title.contains('shop') ? 'Your shop' : 'Deliver here',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12)),
                  ),
                  const Icon(Icons.location_on_rounded, size: 48, color: SaloneColors.error),
                ]),
              ),
            ),
          ),
          Positioned(
            right: 16,
            top: 16,
            child: FloatingActionButton.small(
              heroTag: 'me',
              onPressed: _locating ? null : _goToMe,
              child: _locating
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.my_location_rounded),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: const BoxDecoration(color: SaloneColors.surface, boxShadow: AppShadows.elevated),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_hint != null)
                Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_hint!, style: const TextStyle(color: SaloneColors.warning, fontSize: 12.5))),
              const Text('Drag the map so the pin is on your door or a nearby landmark.',
                  style: TextStyle(fontSize: 12.5, color: SaloneColors.textSecondary)),
              const SizedBox(height: 8),
              Row(children: [
                const Icon(Icons.place_outlined, color: SaloneColors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    areaName == null ? 'Finding your area…' : 'Area: $areaName',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                  ),
                ),
                TextButton(onPressed: _chooseFromList, child: const Text('Change')),
              ]),
              if (far)
                const Text('This pin is outside our listed areas. Choose the closest area so shops can set a fee.',
                    style: TextStyle(fontSize: 12, color: SaloneColors.warning)),
              const SizedBox(height: 8),
              SizedBox(
                height: 52,
                child: ElevatedButton(
                  onPressed: areaId == null
                      ? null
                      : () => Navigator.pop(
                            context,
                            PickedLocation(latitude: _center.latitude, longitude: _center.longitude, areaId: areaId, areaName: areaName!),
                          ),
                  child: const Text('Use this location'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Searchable list of zones and areas. Returns an area (or a zone when
/// [allowZones] is true).
Future<DeliveryArea?> showAreaPicker(BuildContext context, {String title = 'Choose area', bool allowZones = false}) {
  return showModalBottomSheet<DeliveryArea>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => _AreaPicker(title: title, allowZones: allowZones, scroll: scroll),
    ),
  );
}

class _AreaPicker extends StatefulWidget {
  const _AreaPicker({required this.title, required this.allowZones, required this.scroll});
  final String title;
  final bool allowZones;
  final ScrollController scroll;
  @override
  State<_AreaPicker> createState() => _AreaPickerState();
}

class _AreaPickerState extends State<_AreaPicker> {
  late final Future<List<DeliveryArea>> _f = DeliveryRepository().getAreas();
  String _q = '';

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<DeliveryArea>>(
      future: _f,
      builder: (context, s) {
        if (!s.hasData) {
          return s.hasError
              ? const Center(child: Text('Could not load areas. Check your connection.'))
              : const Center(child: CircularProgressIndicator());
        }
        final all = s.data!;
        final zones = all.where((a) => a.isZone).toList();
        final q = _q.trim().toLowerCase();
        return Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(widget.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              TextField(
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search area or town'),
                onChanged: (v) => setState(() => _q = v),
              ),
            ]),
          ),
          Expanded(
            child: ListView(
              controller: widget.scroll,
              padding: EdgeInsets.only(bottom: 16 + MediaQuery.of(context).padding.bottom),
              children: q.isNotEmpty
                  ? [
                      for (final a in all.where((a) => !a.isZone && a.name.toLowerCase().contains(q)))
                        ListTile(
                          title: Text(a.name),
                          subtitle: Text(zones.firstWhere((z) => z.id == a.zoneId, orElse: () => a).name),
                          onTap: () => Navigator.pop(context, a),
                        ),
                    ]
                  : [
                      for (final z in zones)
                        ExpansionTile(
                          title: Text(z.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: Text(z.district, style: const TextStyle(fontSize: 12)),
                          initiallyExpanded: z.id == 'fn-central' || z.id == 'fn-west',
                          children: [
                            if (widget.allowZones)
                              ListTile(
                                leading: const Icon(Icons.select_all_rounded),
                                title: Text('All of ${z.name}'),
                                onTap: () => Navigator.pop(context, z),
                              ),
                            for (final a in all.where((a) => a.zoneId == z.id))
                              ListTile(
                                contentPadding: const EdgeInsets.only(left: 32, right: 16),
                                title: Text(a.name),
                                trailing: a.isPopular ? const Icon(Icons.star_rounded, size: 16, color: SaloneColors.gold) : null,
                                onTap: () => Navigator.pop(context, a),
                              ),
                          ],
                        ),
                    ],
            ),
          ),
        ]);
      },
    );
  }
}
