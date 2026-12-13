import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../delivery/data/delivery_repository.dart';
import '../../../delivery/presentation/location_picker_screen.dart';
import '../../../wallet/data/wallet_repository.dart' show friendlyError;
import '../controllers/vendor_notifier.dart';

/// Shop delivery settings: fee per zone or area (paid in cash to the rider),
/// areas not served and shop location. Customers reach the shop through the in-app chat.
class VendorDeliverySettingsScreen extends StatefulWidget {
  const VendorDeliverySettingsScreen({super.key});
  @override
  State<VendorDeliverySettingsScreen> createState() =>
      _VendorDeliverySettingsScreenState();
}

class _VendorDeliverySettingsScreenState
    extends State<VendorDeliverySettingsScreen> {
  final _repo = DeliveryRepository();
  final _whatsapp = TextEditingController();
  List<DeliveryArea> _areas = [];
  Map<String, FeeSetting> _fees = {};
  final Map<String, FeeSetting?> _changes = {};
  PickedLocation? _shopPin;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  String? _vendorId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _whatsapp.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final id =
        _vendorId ??= await context.read<VendorNotifier>().ensureStoreId();
    if (!mounted) return;
    if (id == null) {
      setState(() {
        _loading = false;
        _error = 'Shop not found.';
      });
      return;
    }
    try {
      final r = await Future.wait(
          [_repo.getAreas(), _repo.getShopFees(id), _repo.getShopContact(id)]);
      if (!mounted) return;
      final areas = r[0] as List<DeliveryArea>;
      final contact = r[2] as Map<String, dynamic>?;
      setState(() {
        _areas = areas;
        _fees = r[1] as Map<String, FeeSetting>;
        if (contact != null && _whatsapp.text.isEmpty)
          _whatsapp.text = contact['whatsapp_number']?.toString() ?? '';
        final areaId = contact?['area_id']?.toString();
        if (_shopPin == null && areaId != null) {
          final match = areas.where((a) => a.id == areaId);
          _shopPin = PickedLocation(
            latitude: (contact!['latitude'] as num?)?.toDouble() ?? 0,
            longitude: (contact['longitude'] as num?)?.toDouble() ?? 0,
            areaId: areaId,
            areaName: match.isEmpty ? areaId : match.first.name,
          );
        }
        _loading = false;
      });
    } catch (e) {
      if (mounted)
        setState(() {
          _loading = false;
          _error = friendlyError(e);
        });
    }
  }

  FeeSetting? _effective(String id) =>
      _changes.containsKey(id) ? _changes[id] : _fees[id];

  Future<void> _editFee(DeliveryArea a) async {
    final current = _effective(a.id);
    final ctrl = TextEditingController(
        text: current == null
            ? ''
            : current.fee.toStringAsFixed(current.fee % 1 == 0 ? 0 : 2));
    var available = current?.available ?? true;
    final result = await showDialog<String>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: Text(a.isZone ? 'All of ${a.name}' : a.name),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('I deliver here'),
              value: available,
              onChanged: (v) => set(() => available = v),
            ),
            if (available)
              TextField(
                controller: ctrl,
                autofocus: true,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                    labelText: 'Delivery fee (SLE, 0 = free)',
                    prefixText: 'SLE '),
              ),
            if (a.isZone)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                    'Applies to every area in this zone unless you set that area separately.',
                    style: TextStyle(fontSize: 12)),
              ),
          ]),
          actions: [
            if (current != null)
              TextButton(
                  onPressed: () => Navigator.pop(d, 'remove'),
                  child: const Text('Clear')),
            TextButton(
                onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
            ElevatedButton(
                onPressed: () => Navigator.pop(d, 'save'),
                child: const Text('OK')),
          ],
        ),
      ),
    );
    if (result == null) return;
    setState(() {
      if (result == 'remove') {
        _changes[a.id] = null;
      } else {
        final fee = double.tryParse(ctrl.text.trim()) ?? 0;
        _changes[a.id] = FeeSetting(
            areaId: a.id,
            fee: fee.clamp(0, 10000).toDouble(),
            available: available);
      }
    });
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _repo.saveShopFees(_changes);
      await _repo.updateShopContact(
        whatsapp: _whatsapp.text.trim().isEmpty ? null : _whatsapp.text.trim(),
        areaId: _shopPin?.areaId,
        lat: _shopPin?.latitude,
        lng: _shopPin?.longitude,
      );
      _changes.clear();
      await _load();
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Delivery settings saved')));
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
    if (mounted) setState(() => _saving = false);
  }

  String _label(FeeSetting? s, {FeeSetting? inherited}) {
    if (s == null) {
      if (inherited == null) return 'Not set';
      return inherited.available
          ? 'Zone fee: SLE ${inherited.fee.toStringAsFixed(0)}'
          : 'Zone: not delivered';
    }
    if (!s.available) return 'Not delivered';
    return s.fee == 0
        ? 'Free'
        : 'SLE ${s.fee.toStringAsFixed(s.fee % 1 == 0 ? 0 : 2)}';
  }

  @override
  Widget build(BuildContext context) {
    final zones = _areas.where((a) => a.isZone).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Delivery & contact')),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: SizedBox(
            height: 52,
            child: ElevatedButton(
              onPressed: _saving || _loading ? null : _save,
              child: Text(_changes.isEmpty
                  ? 'Save'
                  : 'Save ${_changes.length} change${_changes.length == 1 ? '' : 's'}'),
            ),
          ),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_error != null)
                  Text(_error!,
                      style: const TextStyle(color: SaloneColors.error)),
                const Text('Shop location',
                    style:
                        TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                const SizedBox(height: 4),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.storefront_rounded,
                      color: SaloneColors.primary),
                  title: Text(_shopPin == null
                      ? 'Pin your shop location'
                      : 'Shop area: ${_shopPin!.areaName}'),
                  subtitle: const Text('Helps customers nearby find you'),
                  trailing: const Icon(Icons.map_outlined),
                  onTap: () async {
                    final p = await LocationPickerScreen.open(context,
                        title: 'Pin your shop');
                    if (p != null) setState(() => _shopPin = p);
                  },
                ),
                const Divider(height: 32),
                const Text('Delivery fees',
                    style:
                        TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                const SizedBox(height: 4),
                const Text(
                  'Customers pay the delivery fee to your rider in cash. Set one fee for a whole zone, then change '
                  'single areas if needed. Areas marked "Not delivered" can\'t order from you.',
                  style: TextStyle(
                      fontSize: 12.5, color: SaloneColors.textSecondary),
                ),
                const SizedBox(height: 8),
                for (final z in zones)
                  Card(
                    child: ExpansionTile(
                      title: Text(z.name,
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text(_label(_effective(z.id))),
                      children: [
                        ListTile(
                          leading: const Icon(Icons.select_all_rounded),
                          title: Text('Whole ${z.name}'),
                          trailing: Text(_label(_effective(z.id)),
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700)),
                          onTap: () => _editFee(z),
                        ),
                        for (final a in _areas.where((a) => a.zoneId == z.id))
                          ListTile(
                            contentPadding:
                                const EdgeInsets.only(left: 32, right: 16),
                            title: Text(a.name),
                            trailing: Text(
                              _label(_effective(a.id),
                                  inherited: _effective(z.id)),
                              style: TextStyle(
                                fontWeight: _effective(a.id) != null
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                                color: _effective(a.id)?.available == false
                                    ? SaloneColors.error
                                    : null,
                              ),
                            ),
                            onTap: () => _editFee(a),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}
