import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../core/theme/app_theme.dart';
import '../../data/models/category_model.dart';

/// Picks a recognisable icon for a category from its name/slug so category
/// tiles look intentional even when no icon image has been uploaded.
IconData categoryIconFor(String nameOrSlug) {
  final n = nameOrSlug.toLowerCase();
  bool has(List<String> keys) => keys.any(n.contains);
  if (has(['phone', 'electronic', 'mobile', 'gadget', 'tech'])) return Icons.smartphone_rounded;
  if (has(['computer', 'laptop'])) return Icons.laptop_mac_rounded;
  if (has(['fashion', 'cloth', 'apparel', 'wear', 'shoe'])) return Icons.checkroom_rounded;
  if (has(['beauty', 'cosmetic', 'hair', 'skin', 'health'])) return Icons.spa_rounded;
  if (has(['food', 'grocer', 'drink', 'beverage', 'kitchen'])) return Icons.shopping_basket_rounded;
  if (has(['home', 'furniture', 'decor', 'living'])) return Icons.chair_rounded;
  if (has(['craft', 'art', 'handmade', 'artisan'])) return Icons.palette_rounded;
  if (has(['baby', 'kid', 'toy', 'child'])) return Icons.child_friendly_rounded;
  if (has(['sport', 'fitness', 'outdoor'])) return Icons.sports_soccer_rounded;
  if (has(['book', 'station', 'school', 'office'])) return Icons.menu_book_rounded;
  if (has(['auto', 'car', 'vehicle', 'motor'])) return Icons.directions_car_rounded;
  if (has(['agri', 'farm', 'garden'])) return Icons.agriculture_rounded;
  if (has(['jewel', 'access', 'watch'])) return Icons.diamond_rounded;
  return Icons.category_rounded;
}

/// Round icon tile with label used for category shortcuts.
class CategoryTile extends StatelessWidget {
  const CategoryTile({
    super.key,
    required this.category,
    required this.onTap,
    this.selected = false,
  });

  final Category category;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: category.name,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: SizedBox(
          width: 78,
          child: Column(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  gradient: selected ? SaloneColors.skyGradient : null,
                  color: selected ? null : SaloneColors.primaryTint,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Icon(
                  categoryIconFor('${category.name} ${category.slug}'),
                  color: selected ? Colors.white : SaloneColors.primary,
                  size: 26,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                category.name,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                  color: SaloneColors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
