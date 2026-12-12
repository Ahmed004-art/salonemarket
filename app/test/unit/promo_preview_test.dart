import 'package:flutter_test/flutter_test.dart';
import 'package:salonemarket/features/wallet/data/wallet_repository.dart';

void main() {
  test('A code shared by two shops in the cart lists both, as checkout applies both', () {
    final p = PromoPreview.fromMap({
      'valid': true,
      'code': 'SHARE10',
      'vendor_id': 'a',
      'shop_name': 'Shop A',
      'discount_amount': 10,
      'total_discount': 20,
      'message': 'SLE 20.00 off your items from 2 shops',
      'shops': [
        {'vendor_id': 'a', 'shop_name': 'Shop A', 'code': 'SHARE10', 'discount_amount': 10},
        {'vendor_id': 'b', 'shop_name': 'Shop B', 'code': 'SHARE10', 'discount_amount': 10},
      ],
    });
    expect(p.perShop.map((s) => s.vendorId), ['a', 'b']);
    expect(p.perShop.fold<double>(0, (t, s) => t + s.discount), 20);
  });

  test('Older single-shop answers still work', () {
    final p = PromoPreview.fromMap({
      'valid': true, 'code': 'X', 'vendor_id': 'a', 'shop_name': 'Shop A', 'discount_amount': 5, 'message': 'ok',
    });
    expect(p.perShop.single.discount, 5);
  });

  test('Invalid codes apply to no shop', () {
    final p = PromoPreview.fromMap({'valid': false, 'message': 'This code is not valid for the shops in your cart.'});
    expect(p.valid, isFalse);
    expect(p.perShop, isEmpty);
  });
}
