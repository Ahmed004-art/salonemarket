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
  'Your wallet & paying': [
    _Faq('How do I pay for an order?',
        'You pay from your SaloneMarket wallet. Add money with Orange Money or Africell Money: open Wallet, tap Top up, '
            'choose the amount and approve on your phone with your PIN. Then check out — the order is paid from your wallet instantly.'),
    _Faq('Is my money safe?',
        'Yes. When you pay, SaloneMarket holds the money — the shop does not get it yet. You get a 6-digit delivery code. '
            'The shop is paid only when you give them that code after receiving your items.'),
    _Faq('Can I take money out of my wallet?',
        'Yes. Open Wallet and tap Withdraw. We check the request and send it to your Orange Money or Africell Money number, '
            'usually within 24 hours. If it can\'t be sent, the money comes back to your wallet.'),
    _Faq('Does SaloneMarket see my PIN?',
        'No. You approve top-ups on your own phone through your mobile money provider. SaloneMarket never asks for, sees or stores your PIN.'),
  ],
  'Chat, orders & delivery': [
    _Faq('How do I talk to a shop?',
        'Tap the chat button on a product ("Ask the shop") or "Message shop" on a shop page. Every order you place also appears '
            'in your chat with that shop, with updates such as "On the way". Find all chats in the Chats tab.'),
    _Faq('Where is my delivery code?',
        'In the chat with the shop, tap the order at the top and choose "Show my delivery code". Only you can see it. '
            'Give it to the shop only when you have your items.'),
    _Faq('How do I follow my delivery?',
        'When the order is on its way, a "Track live" button appears in the chat if the shop shares its location. '
            'You can also send the shop your location pin or a photo of your gate in the chat.'),
    _Faq('Can I cancel an order?',
        'Yes, from the chat with the shop: tap the order at the top. Before the shop sends it, you are refunded to your wallet straight away. '
            'After that, the shop must agree — if they decline, SaloneMarket decides.'),
    _Faq('Where can I find my receipt?',
        'Open Orders, choose the order and tap "View Receipt". You can share it from there.'),
  ],
  'Problems & refunds': [
    _Faq('My order didn\'t arrive, or something is wrong.',
        'Open the chat with the shop, tap the order at the top and choose "Get help from SaloneMarket". Our team joins the same chat, '
            'reads what happened and decides. Your money stays protected until then.'),
    _Faq('Someone asked me to pay outside the app.',
        'Don\'t. Payments outside SaloneMarket are not protected. Use "Report this chat" from the chat menu and our team will look at it.'),
    _Faq('Something else?',
        'Chat with SaloneMarket Support — tap the headset icon in the Chats tab or the button below.'),
  ],
  'Selling on SaloneMarket': [
    _Faq('How do I become a seller?',
        'Shops have their own account. Tap Create Account, choose "I want to sell" and enter your shop details. '
            'SaloneMarket reviews new shops, usually within 24 hours, and you can start adding products once approved.'),
    _Faq('When do sellers get paid?',
        'When the customer gives you their delivery code and you enter it, the payment (minus the 5% commission) moves to your earnings. '
            'Request a payout to your mobile money from My Shop → Earnings & payouts.'),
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
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: SaloneColors.primary,
                    ),
                    onPressed: () => context.push(Routes.supportChat),
                    icon: const Icon(Icons.forum_rounded),
                    label: const Text('Chat with SaloneMarket Support'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
