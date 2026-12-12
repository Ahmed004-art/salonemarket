import 'package:supabase_flutter/supabase_flutter.dart';

/// Reads admin-controlled numbers (e.g. withdrawal minimums) from the
/// `platform_settings` table, so the app always shows the same limit the
/// server enforces. Falls back to [fallback] when offline.
class PlatformSettings {
  PlatformSettings._();

  static const minVendorPayout = 'min_vendor_payout';
  static const minCustomerWithdrawal = 'min_customer_withdrawal';

  static Future<double> number(String key, double fallback) async {
    try {
      final row = await Supabase.instance.client
          .from('platform_settings')
          .select('value')
          .eq('key', key)
          .maybeSingle()
          .timeout(const Duration(seconds: 8));
      final v = row?['value'];
      if (v is num) return v.toDouble();
      if (v is String) return double.tryParse(v) ?? fallback;
    } catch (_) {}
    return fallback;
  }
}

/// "SLE 1" / "SLE 1.50" — no trailing zeros for whole amounts.
String sleMin(double v) =>
    'SLE ${v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2)}';
