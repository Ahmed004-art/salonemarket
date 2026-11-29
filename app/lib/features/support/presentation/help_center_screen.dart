import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/router/app_router.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';

class _Faq {
  const _Faq(this.q, this.a);
  final String q;
  final String a;
}

const _sections = <String, List<_Faq>>{
  'Paying with Mobile Money': [
    _Faq('How do I pay?',
        'After placing your order, choose Orange Money or AfriMoney and enter the number you will pay from. '
            'Tap "Dial Now" to open your phone dialer with the payment code, then approve with your Mobile Money PIN. '
            'Come back to the app — your payment is confirmed automatically.'),
    _Faq('The payment code expired. What now?',
        'Payment codes are valid for a limited time (shown as a countdown). If it expires before you approve, '
            'nothing is charged. Open the order from My Orders and tap "Retry Payment" to get a new code.'),
    _Faq('I approved the payment but the order still says "processing".',
        'Confirmation from the mobile money network can take a minute. Keep the app open or tap '
            '"I\'ve Paid — Check Status". Never pay a second time for the same order while it is processing.'),
    _Faq('Was I charged twice?',
        'Each order can only be paid once — the system blocks duplicate payments for the same order. '
            'If you believe you were charged twice, contact support with the order number and we will investigate.'),
    _Faq('Does SaloneMarket see my PIN?',
        'No. You approve payments on your own phone through your mobile money provider. '
            'SaloneMarket never asks for, sees, or stores your PIN.'),
  ],
  'Orders & delivery': [
    _Faq('How do I track my order?',
        'Open Orders, choose the order and tap "Track Order" to see each step from confirmation to delivery.'),
    _Faq('Can I cancel an order?',
        'Unpaid orders can be cancelled from My Orders at any time. For paid orders, contact support '
            'and the seller will be asked to review the request.'),
    _Faq('Where can I find my receipt?',
        'Once payment is confirmed, open the order and tap "View Receipt". You can share it from there.'),
  ],
  'Refunds & problems': [
    _Faq('How do I request a refund?',
        'Go to Account → Help & Support → Contact Support, choose "Payment or refund", select the order and describe the issue. '
            'You will see our reply under My Support Requests.'),
    _Faq('An item arrived damaged or wrong.',
        'Send a "Product problem" request with the order selected and a clear description. '
            'We will follow up with you and the seller.'),
  ],
  'Selling on SaloneMarket': [
    _Faq('How do I become a seller?',
        'Go to Account → Become a Seller and submit your shop details. Shops can sell once an administrator approves them.'),
    _Faq('How do sellers get paid?',
        'When a customer\'s payment is confirmed, the seller\'s earnings (after the platform commission) are added to their balance. '
            'Sellers can request a withdrawal to a mobile money or bank account from the Vendor Portal.'),
  ],
};

/// Searchable FAQ describing how the app actually works, with a path to support.
class HelpCenterScreen extends StatefulWidget {
  const HelpCenterScreen({super.key});

  @override
  State<HelpCenterScreen> createState() => _HelpCenterScreenState();
}

class _HelpCenterScreenState extends State<HelpCenterScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final q = _query.toLowerCase();
    final filtered = <String, List<_Faq>>{};
    _sections.forEach((title, faqs) {
      final matches = q.isEmpty
          ? faqs
          : faqs.where((f) => f.q.toLowerCase().contains(q) || f.a.toLowerCase().contains(q)).toList();
      if (matches.isNotEmpty) filtered[title] = matches;
    });

    return Scaffold(
      appBar: AppBar(title: const Text('Help Center')),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          TextField(
            onChanged: (v) => setState(() => _query = v.trim()),
            decoration: const InputDecoration(
              hintText: 'Search help topics',
              prefixIcon: Icon(Icons.search_rounded),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
              child: Text(
                'No answers match "$_query". Contact support below and we will help.',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(color: SaloneColors.textSecondary),
              ),
            ),
          ...filtered.entries.expand((section) => [
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 8, top: 4),
                  child: Text(
                    section.key.toUpperCase(),
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                      color: SaloneColors.textSecondary,
                    ),
                  ),
                ),
                Container(
                  clipBehavior: Clip.antiAlias,
                  margin: const EdgeInsets.only(bottom: AppSpacing.lg),
                  decoration: BoxDecoration(
                    color: SaloneColors.surface,
                    borderRadius: BorderRadius.circular(AppRadius.xl),
                    border: Border.all(color: SaloneColors.border.withValues(alpha: 0.7)),
                  ),
                  child: Column(
                    children: section.value
                        .map(
                          (f) => Theme(
                            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                            child: ExpansionTile(
                              initiallyExpanded: q.isNotEmpty,
                              title: Text(
                                f.q,
                                style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w600),
                              ),
                              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                              expandedAlignment: Alignment.centerLeft,
                              children: [
                                Text(
                                  f.a,
                                  style: GoogleFonts.inter(
                                    fontSize: 13.5,
                                    height: 1.55,
                                    color: SaloneColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                        .toList(),
                  ),
                ),
              ]),
          Container(
            padding: const EdgeInsets.all(AppSpacing.lg),
            decoration: BoxDecoration(
              gradient: SaloneColors.brandGradient,
              borderRadius: BorderRadius.circular(AppRadius.xl),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Still need help?',
                  style: GoogleFonts.manrope(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Send a request and our team will reply in the app.',
                  style: GoogleFonts.inter(fontSize: 13, color: Colors.white.withValues(alpha: 0.85)),
                ),
                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: SaloneColors.primary,
                        ),
                        onPressed: () => context.push(Routes.feedback),
                        child: const Text('Contact Support'),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white70),
                        ),
                        onPressed: () => context.push(Routes.supportRequests),
                        child: const Text('My Requests'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
