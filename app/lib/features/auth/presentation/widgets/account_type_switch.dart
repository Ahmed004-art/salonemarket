import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../core/theme/app_theme.dart';

/// Two side-by-side choices: buy (customer) or sell (shop).
class AccountTypeSwitch extends StatelessWidget {
  const AccountTypeSwitch({required this.asShop, required this.onChanged});

  final bool asShop;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    Widget option(
        {required bool shop,
        required IconData icon,
        required String title,
        required String sub}) {
      final selected = asShop == shop;
      return Expanded(
        child: Semantics(
          button: true,
          selected: selected,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap:
                onChanged == null || selected ? null : () => onChanged!(shop),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
              decoration: BoxDecoration(
                color: selected ? SaloneColors.primary : SaloneColors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                    color:
                        selected ? SaloneColors.primary : SaloneColors.border,
                    width: 1.4),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon,
                      color: selected ? Colors.white : SaloneColors.primary,
                      size: 26),
                  const SizedBox(height: 8),
                  Text(
                    title,
                    style: GoogleFonts.manrope(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: selected ? Colors.white : SaloneColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    sub,
                    style: GoogleFonts.dmSans(
                      fontSize: 12,
                      color: selected
                          ? Colors.white.withValues(alpha: 0.85)
                          : SaloneColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        option(
            shop: false,
            icon: Icons.shopping_bag_outlined,
            title: 'I want to buy',
            sub: 'Customer account'),
        const SizedBox(width: 10),
        option(
            shop: true,
            icon: Icons.storefront_outlined,
            title: 'I want to sell',
            sub: 'Shop account'),
      ],
    );
  }
}
