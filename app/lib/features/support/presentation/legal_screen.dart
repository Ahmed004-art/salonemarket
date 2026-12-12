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
const _effectiveDate = '12 December 2026';

const _terms = <_Section>[
  _Section(
      '1. About SaloneMarket',
      'SaloneMarket is an online marketplace that lets customers in Sierra Leone buy products from independent sellers ("shops"). '
          'Each product is sold by the shop shown on the product page. SaloneMarket provides the platform, the wallet, payment processing and support.'),
  _Section(
      '2. Your account',
      'You must give accurate information when you register and keep your login details private. '
          'You are responsible for activity on your account. We may suspend accounts used for fraud or abuse; while an account is suspended '
          'its wallet is frozen but the balance is kept safe.'),
  _Section(
      '3. Your SaloneMarket wallet',
      'You pay for orders from your SaloneMarket wallet. You add money (top up) with Orange Money or Africell Money through our payment partner Monime, '
          'approving each top-up on your own phone with your PIN. Top-ups are limited to SLE 50,000 each and SLE 100,000 per day. '
          'Your wallet balance does not earn interest.'),
  _Section(
      '4. Orders, prices and promo codes',
      'Prices are in Sierra Leonean Leone (SLE). Price, stock and delivery fee are confirmed by our system when you pay. '
          'Delivery fees are set by each shop for your delivery area. One promo code can be used per order; it applies to the items '
          'from every shop in your cart that offers that code, and the discount is paid by the shop.'),
  _Section(
      '5. Your money is held until delivery',
      'When you pay, the money is held by SaloneMarket, not sent to the shop. You receive a 6-digit delivery code for each shop. '
          'Give the code to the shop only when you have your items: entering it releases the payment to the shop. '
          'Never share your code before you receive your order.'),
  _Section(
      '6. Delivery',
      'Shops are responsible for preparing and delivering orders. Order status is shown in the app, and a shop may share its live location '
          'while your order is on its way. If a shop does not send a paid order within 72 hours, the order is cancelled automatically and you are refunded.'),
  _Section(
      '7. Cancellations, refunds and disputes',
      'You can cancel a paid order in the app before the shop sends it; the money goes back to your wallet straight away. '
          'After that, you can ask the shop to cancel, or report a problem. If you and the shop do not agree, SaloneMarket reviews the case and decides. '
          'Refunds are paid into your SaloneMarket wallet.'),
  _Section(
      '8. Withdrawing your wallet balance',
      'You can withdraw your wallet balance to your Orange Money or Africell Money number. Withdrawals are checked by SaloneMarket before they are sent, '
          'usually within 24 hours, and are limited to SLE 20,000 per day. The minimum withdrawal is shown in the app. '
          'If a withdrawal cannot be sent, the money is returned to your wallet.'),
  _Section(
      '9. Shops',
      'Shops must be approved before selling, describe products honestly, honour paid orders, deliver to the address given and comply with the law. '
          'SaloneMarket keeps a 5% commission on each delivered order (after any promo discount). A shop\'s earnings become available '
          'when the customer\'s delivery code is entered, and shops request payouts to their mobile money in the app.'),
  _Section('10. Reviews',
      'Customers can review products and rate shops after a delivered order. Reviews are public. We may hide reviews that are abusive, false or off-topic.'),
  _Section(
      '11. Prohibited use',
      'You may not use SaloneMarket for illegal or dangerous goods, people or animals, fraud, harassment, or to interfere with the service. '
          'We may remove listings and suspend accounts that break these rules.'),
  _Section('12. Changes',
      'We may update these terms. The effective date at the top shows the latest version. Continuing to use the app means you accept the updated terms.'),
  _Section('13. Contact',
      'Questions about these terms can be sent through Account → Help & Support in the app.'),
];

const _privacy = <_Section>[
  _Section(
      'What we collect',
      'Your name, phone number and account email; delivery addresses you save, including the map pin you choose; your orders, wallet top-ups, '
          'withdrawals, refunds and support requests; reviews you write; and, for shops, shop details, product photos and payout details.'),
  _Section(
      'Location',
      'Customers: we store the delivery location you pick on the map. Shops: when a shop taps "Share location" for an order that is out for delivery, '
          'its position is sent to that order\'s customer only. Sharing stops when the order is delivered or cancelled, or after 6 hours, '
          'and the last position is then deleted. We do not track you in the background otherwise.'),
  _Section(
      'Device and app data',
      'A notification token, so we can send you order and wallet alerts, and crash reports (through Google Firebase) so we can fix problems. '
          'Crash reports do not include your payments or PIN.'),
  _Section('What we do not collect',
      'We never receive or store your Mobile Money PIN. Payments and top-ups are approved on your phone through your mobile money provider.'),
  _Section(
      'How we use it',
      'To create and manage your account, run your wallet, process and deliver orders, hold payments until delivery, send receipts and alerts, '
          'handle refunds and disputes, pay shops, and prevent fraud.'),
  _Section(
      'Who we share it with',
      'The shop you order from receives what it needs to deliver (your name, phone number, delivery address and map pin). '
          'Monime processes top-ups, withdrawals and payouts. Supabase hosts our database, and Google Firebase delivers notifications and crash reports. '
          'We do not sell your personal data.'),
  _Section(
      'Security',
      'Data is sent over encrypted connections and protected by access rules, so customers only see their own orders and wallet, '
          'and shops only see the orders placed with them.'),
  _Section(
      'Your choices and deleting your account',
      'You can update your profile and addresses at any time. To get a copy of your data or delete your account, contact us through Help & Support. '
          'Records of payments, wallet transactions and payouts must be kept for accounting and legal reasons even after an account is deleted.'),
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
      appBar:
          AppBar(title: Text(isTerms ? 'Terms of Service' : 'Privacy Policy')),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        children: [
          Text(
            'Effective $_effectiveDate',
            style: GoogleFonts.inter(
                fontSize: 12.5, color: SaloneColors.textSecondary),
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
                    style: GoogleFonts.manrope(
                        fontSize: 15.5, fontWeight: FontWeight.w800),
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
