import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../wallet/data/wallet_repository.dart' show friendlyError;
import '../../data/repositories/vendor_repository.dart';
import '../controllers/vendor_notifier.dart';

/// The shop's public face: logo, cover photo, description, area and phone.
/// Customers see these on shop cards, the shop page and order screens.
class VendorShopProfileScreen extends StatefulWidget {
  const VendorShopProfileScreen({super.key});
  @override
  State<VendorShopProfileScreen> createState() =>
      _VendorShopProfileScreenState();
}

class _VendorShopProfileScreenState extends State<VendorShopProfileScreen> {
  final _picker = ImagePicker();
  final _desc = TextEditingController();
  final _location = TextEditingController();
  final _phone = TextEditingController();
  String? _logoUrl, _coverUrl;
  Uint8List? _logoBytes, _coverBytes;
  bool _saving = false;
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    final v = context.read<VendorNotifier>().vendorStore;
    if (v != null) {
      _desc.text = v.description ?? '';
      _location.text = v.location ?? '';
      _phone.text = v.phone ?? '';
      _logoUrl = v.logoUrl;
      _coverUrl = v.coverImageUrl;
    }
    _loaded = true;
  }

  @override
  void dispose() {
    _desc.dispose();
    _location.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _pick(bool logo) async {
    final f = await _picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 85,
        maxWidth: logo ? 600 : 1600);
    if (f == null) return;
    final bytes = await f.readAsBytes();
    if (bytes.lengthInBytes > 10 * 1024 * 1024) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Choose an image under 10 MB')));
      return;
    }
    setState(() => logo ? _logoBytes = bytes : _coverBytes = bytes);
  }

  Future<void> _save() async {
    final vendor = context.read<VendorNotifier>();
    final store = vendor.vendorStore;
    if (store == null) return;
    setState(() => _saving = true);
    try {
      final repo = VendorRepository();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      if (_logoBytes != null) {
        _logoUrl = await repo.uploadProductImage(
            vendorId: store.id,
            bytes: _logoBytes!,
            fileName: 'shop-logo-$stamp.jpg');
      }
      if (_coverBytes != null) {
        _coverUrl = await repo.uploadProductImage(
            vendorId: store.id,
            bytes: _coverBytes!,
            fileName: 'shop-cover-$stamp.jpg');
      }
      await Supabase.instance.client.rpc('vendor_update_shop_profile', params: {
        'p_description': _desc.text.trim(),
        'p_location': _location.text.trim(),
        'p_phone': _phone.text.trim(),
        'p_logo_url': _logoUrl,
        'p_cover_url': _coverUrl,
      });
      await vendor.loadVendorProfile();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Shop profile saved')));
      Navigator.of(context).maybePop();
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
    if (mounted) setState(() => _saving = false);
  }

  Widget _image(Uint8List? bytes, String? url, {required BoxFit fit}) {
    if (bytes != null) return Image.memory(bytes, fit: fit);
    if (url != null && url.isNotEmpty)
      return CachedNetworkImage(imageUrl: url, fit: fit);
    return const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<VendorNotifier>().vendorStore;
    final hasLogo = _logoBytes != null || (_logoUrl ?? '').isNotEmpty;
    final hasCover = _coverBytes != null || (_coverUrl ?? '').isNotEmpty;
    return Scaffold(
      appBar: AppBar(title: const Text('Shop profile')),
      bottomNavigationBar: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: SizedBox(
          height: 52,
          child: ElevatedButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                        strokeWidth: 2.4, color: Colors.white))
                : const Text('Save'),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Cover with logo overlapping, as customers see it.
          SizedBox(
            height: 200,
            child: Stack(clipBehavior: Clip.none, children: [
              GestureDetector(
                onTap: () => _pick(false),
                child: Container(
                  height: 150,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    gradient: hasCover ? null : SaloneColors.brandGradient,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: hasCover
                      ? _image(_coverBytes, _coverUrl, fit: BoxFit.cover)
                      : const Center(
                          child:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.add_photo_alternate_outlined,
                                color: Colors.white, size: 32),
                            Text('Add a cover photo',
                                style: TextStyle(color: Colors.white)),
                          ]),
                        ),
                ),
              ),
              Positioned(
                left: 16,
                top: 100,
                child: GestureDetector(
                  onTap: () => _pick(true),
                  child: Container(
                    width: 92,
                    height: 92,
                    decoration: BoxDecoration(
                      color: SaloneColors.surface,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 4),
                      boxShadow: AppShadows.elevated,
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: hasLogo
                        ? _image(_logoBytes, _logoUrl, fit: BoxFit.cover)
                        : const Icon(Icons.add_a_photo_outlined,
                            color: SaloneColors.primary, size: 30),
                  ),
                ),
              ),
              Positioned(
                left: 120,
                top: 158,
                right: 0,
                child: Text(store?.shopName ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w900)),
              ),
            ]),
          ),
          const Text(
              'Tap the circle to set your logo and the banner to set a cover photo. '
              'Shops with a logo and description get more orders.',
              style:
                  TextStyle(fontSize: 12.5, color: SaloneColors.textSecondary)),
          const SizedBox(height: 16),
          TextField(
            controller: _desc,
            maxLines: 4,
            maxLength: 600,
            decoration: const InputDecoration(
                labelText: 'About your shop',
                hintText: 'What you sell, opening hours, where you are'),
          ),
          const SizedBox(height: 8),
          TextField(
              controller: _location,
              decoration: const InputDecoration(
                  labelText: 'Location',
                  hintText: 'e.g. Wilberforce, Freetown')),
          const SizedBox(height: 12),
          TextField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Shop phone')),
        ],
      ),
    );
  }
}
