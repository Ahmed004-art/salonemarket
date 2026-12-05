import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/constants/app_constants.dart';

class DeliveryArea {
  DeliveryArea.fromMap(Map<String, dynamic> m)
      : id = '${m['id']}',
        name = '${m['name']}',
        zoneId = m['zone_id']?.toString(),
        district = '${m['district']}',
        latitude = (m['latitude'] as num).toDouble(),
        longitude = (m['longitude'] as num).toDouble(),
        isPopular = m['is_popular'] == true,
        sortOrder = (m['sort_order'] as num?)?.toInt() ?? 100;
  final String id, name, district;
  final String? zoneId;
  final double latitude, longitude;
  final bool isPopular;
  final int sortOrder;
  bool get isZone => zoneId == null;
}

class NearbyArea {
  NearbyArea.fromMap(Map<String, dynamic> m)
      : id = '${m['id']}',
        name = '${m['name']}',
        zoneId = '${m['zone_id']}',
        distanceKm = (m['distance_km'] as num).toDouble(),
        inside = m['inside'] == true;
  final String id, name, zoneId;
  final double distanceKm;
  final bool inside;
}

/// A shop's delivery fee for the customer's area.
class ShopDeliveryQuote {
  ShopDeliveryQuote.fromMap(Map<String, dynamic> m)
      : vendorId = '${m['vendor_id']}',
        shopName = '${m['shop_name']}',
        status = '${m['status']}',
        fee = (m['fee'] as num?)?.toDouble();
  final String vendorId, shopName, status;
  final double? fee;
  bool get unavailable => status == 'unavailable';
}

class FeeSetting {
  FeeSetting({required this.areaId, required this.fee, required this.available});
  final String areaId;
  double fee;
  bool available;
}

class DeliveryRepository {
  static List<DeliveryArea>? _cache;

  SupabaseClient get _db {
    if (!AppConstants.isSupabaseConfigured) throw StateError('Supabase is not configured.');
    return Supabase.instance.client;
  }

  /// Zones and areas, cached for the app session (the list rarely changes).
  Future<List<DeliveryArea>> getAreas() async {
    if (_cache != null) return _cache!;
    final rows = await _db.from('delivery_areas').select().order('sort_order');
    _cache = (rows as List).map((r) => DeliveryArea.fromMap(r as Map<String, dynamic>)).toList();
    return _cache!;
  }

  Future<List<NearbyArea>> nearest(double lat, double lng, {int limit = 3}) async {
    final res = await _db.rpc('nearest_delivery_areas', params: {'p_lat': lat, 'p_lng': lng, 'p_limit': limit});
    return (res as List).map((r) => NearbyArea.fromMap(Map<String, dynamic>.from(r as Map))).toList();
  }

  /// Fees for every shop in the signed-in customer's (server) cart.
  Future<List<ShopDeliveryQuote>> quoteForCart(String? areaId) async {
    final res = await _db.rpc('delivery_quote', params: {'p_area_id': areaId});
    return (res as List).map((r) => ShopDeliveryQuote.fromMap(Map<String, dynamic>.from(r as Map))).toList();
  }

  Future<Map<String, dynamic>> feeForShop(String vendorId, String areaId) async {
    final res = await _db.rpc('delivery_fee_for', params: {'p_vendor_id': vendorId, 'p_area_id': areaId});
    return Map<String, dynamic>.from(res as Map);
  }

  Future<Map<String, FeeSetting>> getShopFees(String vendorId) async {
    final rows = await _db.from('vendor_delivery_fees').select().eq('vendor_id', vendorId);
    return {
      for (final r in (rows as List).cast<Map<String, dynamic>>())
        '${r['area_id']}': FeeSetting(
          areaId: '${r['area_id']}',
          fee: (r['fee'] as num).toDouble(),
          available: r['is_available'] == true,
        ),
    };
  }

  /// [changes]: area id -> setting, or null to remove that setting.
  Future<void> saveShopFees(Map<String, FeeSetting?> changes) async {
    if (changes.isEmpty) return;
    await _db.rpc('vendor_set_delivery_fees', params: {
      'p_fees': [
        for (final e in changes.entries)
          e.value == null
              ? {'area_id': e.key, 'remove': true}
              : {'area_id': e.key, 'fee': e.value!.fee, 'available': e.value!.available},
      ],
    });
  }

  Future<Map<String, dynamic>?> getShopContact(String vendorId) async {
    return await _db.from('vendors').select('whatsapp_number, area_id, latitude, longitude').eq('id', vendorId).maybeSingle();
  }

  Future<void> updateShopContact({String? whatsapp, String? areaId, double? lat, double? lng}) async {
    await _db.rpc('vendor_update_contact', params: {
      'p_whatsapp': whatsapp,
      'p_area_id': areaId,
      'p_latitude': lat,
      'p_longitude': lng,
    });
  }
}
