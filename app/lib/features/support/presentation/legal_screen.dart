import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';

enum LegalDocument { terms, privacy }

class _Section {
  const _Section(this.title, this.body);
  final String title;
  final String body;
}

// Plain-language documents describing how the app actually operates.
// The business owner should review these with a legal adviser before launch
// and update the effective date when they change.
const _effectiveDate = '29 November 2026';

const _terms = <_Section>[
  _Section('1. About SaloneMarket',
      'SaloneMarket is an online marketplace that lets customers in Sierra Leone buy products from independent sellers ("vendors"). '
          'Each product is sold by the vendor shown on the product page. SaloneMarket provides the platform, payment processing and support.'),
  _Section('2. Your account',
      'You must give accurate information when you register and keep your login details private. '
          'You are responsible for activity on your account. We may suspend accounts used for fraud or abuse.'),
  _Section('3. Orders and prices',
      'Prices are shown in Sierra Leonean Leone (SLE). The price and stock are confirmed by our system when you place an order. '
          'An order is only confirmed once payment has been received.'),
  _Section('4. Payments',
      'Payments are made with Orange Money or AfriMoney through our payment partner Monime. You approve each payment on your own phone with your PIN. '
          'Each order can be paid only once. Unpaid orders may be cancelled automatically after a period of time and stock is released.'),
  _Section('5. Delivery',
      'Vendors are responsible for preparing and delivering orders. Order status is shown in the app. '
          'Delivery times may vary by location.'),
  _Section('6. Cancellations and refunds',
      'You can cancel an unpaid order at any time. For paid orders, refunds or replacements for missing, damaged or incorrect items '
          'can be requested through Help & Support in the app. Approved refunds are returned to the original payment method where possible.'),
  _Section('7. Vendors',
      'Vendors must be approved before selling and must describe products honestly, honour confirmed orders and comply with the law. '
          'SaloneMarket deducts a platform commission from each sale before paying out vendor earnings.'),
  _Section('8. Prohibited use',
      'You may not use SaloneMarket for illegal goods, fraud, harassment, or to interfere with the service.'),
  _Section('9. Changes',
      'We may update these terms. The effective date at the top shows the latest version. Continuing to use the app means you accept the updated terms.'),
  _Section('10. Contact',
      'Questions about these terms can be sent through Account → Help & Support in the app.'),
];

const _privacy = <_Section>[
  _Section('What we collect',
      'Your name, phone number and account email; delivery addresses you save; your orders, payments and support requests; '
          'and, for sellers, shop and payout details.'),
  _Section('What we do not collect',
      'We never receive or store your Mobile Money PIN. Payments are approved on your phone through your mobile money provider.'),
  _Section('How we use it',
      'To create and manage your account, process and deliver orders, confirm payments, provide receipts, respond to support requests, '
          'pay sellers, and prevent fraud.'),
  _Section('Who we share it with',
      'The seller of your order receives what they need to fulfil it (such as your name, phone number and delivery address). '
          'Our payment partner Monime processes payments. Our hosting provider stores data securely on our behalf. We do not sell your personal data.'),
  _Section('Security',
      'Data is transmitted over encrypted connections and protected by access rules so that customers can only see their own orders and messages.'),
  _Section('Your choices',
      'You can update your profile and addresses in the app at any time. To request a copy or deletion of your data, '
          'contact us through Help & Support. Some records (such as payment transactions) must be kept for accounting and legal reasons.'),
  _Section('Changes to this policy',
      'We will update the effective date when this policy changes.'),
];

/// Terms of Service / Privacy Policy reader.
class LegalScreen extends StatelessWidget {
  const LegalScreen({super.key, required this.document});

  final LegalDocument document;

  @override
  Widget build(BuildContext context) {
    final isTerms = document == LegalDocument.terms;
    final sections = isTerms ? _terms : _privacy;
    return Scaffold(
      appBar: AppBar(title: Text(isTerms ? 'Terms of Service' : 'Privacy Policy')),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          Text(
            'Effective $_effectiveDate',
            style: GoogleFonts.inter(fontSize: 12.5, color: SaloneColors.textSecondary),
          ),
          const SizedBox(height: AppSpacing.md),
          ...sections.map(
            (s) => Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.title,
                    style: GoogleFonts.manrope(fontSize: 15.5, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    s.body,
                    style: GoogleFonts.inter(
                      fontSize: 13.5,
                      height: 1.6,
                      color: SaloneColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
