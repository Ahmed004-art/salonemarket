import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../../../../core/theme/app_spacing.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/salone_states.dart';
import '../controllers/marketplace_notifier.dart';
import '../widgets/category_chip_bar.dart';
import '../widgets/empty_state_view.dart';
import '../widgets/product_card.dart';
import '../widgets/product_filter_sheet.dart';

/// Product Catalog & Search screen supporting filtering, searching, and sorting.
class ProductCatalogScreen extends StatefulWidget {
  const ProductCatalogScreen({
    super.key,
    this.initialCategoryId,
    this.initialQuery,
  });

  final String? initialCategoryId;
  final String? initialQuery;

  @override
  State<ProductCatalogScreen> createState() => _ProductCatalogScreenState();
}

class _ProductCatalogScreenState extends State<ProductCatalogScreen> {
  late final TextEditingController _searchController;
  Timer? _debounce;

  /// Live search: query as the customer types (debounced).
  void _onQueryChanged(String query) {
    setState(() {}); // toggles the clear button
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (mounted) context.read<MarketplaceNotifier>().setSearchQuery(query);
    });
  }

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(text: widget.initialQuery ?? '');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final notifier = context.read<MarketplaceNotifier>();
      // Ensure categories are loaded for filter bar
      if (notifier.categories.isEmpty) {
        notifier.loadHome();
      }
      notifier.loadCatalog(
        categoryId: widget.initialCategoryId,
        search: widget.initialQuery,
      );
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _openSortSheet(BuildContext context) {
    final notifier = context.read<MarketplaceNotifier>();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => ProductFilterSheet(
        selectedSort: notifier.sortBy,
        onSortSelected: (sort) => notifier.setSortBy(sort),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final notifier = context.watch<MarketplaceNotifier>();
    final products = notifier.catalogProducts;
    final categories = notifier.categories;
    final isLoading = notifier.isCatalogLoading;
    final selectedCategoryId = notifier.selectedCategoryId;
    final error = notifier.catalogError;

    // Find category title if active
    final activeCategory = categories.cast<dynamic>().firstWhere(
          (c) => c.id == selectedCategoryId,
          orElse: () => null,
        );

    // As a bottom-nav tab this screen is a root page (no back arrow); when
    // pushed for search or a specific category it shows one.
    final canGoBack = Navigator.of(context).canPop();
    final title = activeCategory != null
        ? activeCategory.name as String
        : (widget.initialQuery != null ? 'Search' : 'Categories');

    return Scaffold(
      backgroundColor: SaloneMarketTheme.background,
      appBar: AppBar(
        automaticallyImplyLeading: canGoBack,
        title: Text(title),
        actions: [
          IconButton(
            tooltip: 'Browse shops',
            icon: const Icon(Icons.storefront_outlined),
            onPressed: () => context.push(Routes.vendorList),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          // Search & Filter header
          Container(
            color: SaloneMarketTheme.surface,
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Container(
                    height: 46,
                    decoration: BoxDecoration(
                      color: SaloneMarketTheme.background,
                      borderRadius: BorderRadius.circular(AppRadius.large),
                      border: Border.all(color: SaloneMarketTheme.border),
                    ),
                    child: TextField(
                      controller: _searchController,
                      autofocus: widget.initialQuery != null &&
                          widget.initialQuery!.isEmpty,
                      textInputAction: TextInputAction.search,
                      onChanged: _onQueryChanged,
                      onSubmitted: (query) {
                        _debounce?.cancel();
                        notifier.setSearchQuery(query);
                      },
                      decoration: InputDecoration(
                        filled: false,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        hintText: 'Search products...',
                        hintStyle: GoogleFonts.dmSans(
                          fontSize: 13,
                          color: SaloneMarketTheme.muted,
                        ),
                        prefixIcon: const Icon(
                          Icons.search,
                          size: 18,
                          color: SaloneMarketTheme.muted,
                        ),
                        suffixIcon: _searchController.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 16),
                                onPressed: () {
                                  _debounce?.cancel();
                                  _searchController.clear();
                                  setState(() {});
                                  notifier.setSearchQuery('');
                                },
                              )
                            : null,
                        border: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.sm,
                          vertical: 10,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                InkWell(
                  onTap: () => _openSortSheet(context),
                  borderRadius: BorderRadius.circular(AppRadius.large),
                  child: Container(
                    height: 46,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                    ),
                    decoration: BoxDecoration(
                      color: SaloneColors.primaryTint,
                      borderRadius: BorderRadius.circular(AppRadius.large),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.tune_rounded,
                          size: 18,
                          color: SaloneMarketTheme.primary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Sort',
                          style: GoogleFonts.dmSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: SaloneMarketTheme.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Horizontal Category Filter Pills
          if (categories.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            CategoryChipBar(
              categories: categories,
              selectedCategoryId: selectedCategoryId,
              onCategorySelected: (catId) => notifier.selectCategory(catId),
            ),
          ],
          const SizedBox(height: AppSpacing.xs),

          // Results summary bar
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.xs,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  isLoading
                      ? 'Loading items...'
                      : notifier.hasMoreCatalog
                          ? 'Showing ${products.length} products · scroll for more'
                          : '${products.length} products available',
                  style: GoogleFonts.dmSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: SaloneMarketTheme.muted,
                  ),
                ),
                if (selectedCategoryId != null ||
                    _searchController.text.isNotEmpty)
                  GestureDetector(
                    onTap: () {
                      _searchController.clear();
                      notifier.clearFilters();
                    },
                    child: Text(
                      'Clear all',
                      style: GoogleFonts.dmSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: SaloneMarketTheme.accent,
                      ),
                    ),
                  ),
              ],
            ),
          ),

          // Product Grid or Empty/Loading States
          Expanded(
            child: isLoading
                ? const SingleChildScrollView(
                    padding: EdgeInsets.only(top: AppSpacing.md),
                    child: SaloneProductGridSkeleton(itemCount: 6),
                  )
                : error != null
                    ? SaloneErrorState(
                        title: 'Unable to load products',
                        error: 'Check your internet connection and try again.',
                        onRetry: () => notifier.loadCatalog(),
                      )
                    : products.isEmpty
                        ? EmptyStateView(
                            title: 'No Products Found',
                            message:
                                'Try clearing your search terms or selecting a different category.',
                            actionLabel: 'Browse All Products',
                            onAction: () {
                              _searchController.clear();
                              notifier.clearFilters();
                            },
                          )
                        : RefreshIndicator(
                            color: SaloneMarketTheme.primary,
                            onRefresh: () => notifier.loadCatalog(),
                            child: NotificationListener<ScrollNotification>(
                              // Infinite scroll: fetch the next page near the end.
                              onNotification: (n) {
                                if (n.metrics.axis == Axis.vertical &&
                                    n.metrics.extentAfter < 500) {
                                  notifier.loadMoreCatalog();
                                }
                                return false;
                              },
                              child: CustomScrollView(
                                physics: const AlwaysScrollableScrollPhysics(),
                                slivers: [
                                  SliverPadding(
                                    padding: const EdgeInsets.fromLTRB(
                                        AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, 0),
                                    sliver: SliverGrid(
                                      gridDelegate:
                                          const SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: 2,
                                        childAspectRatio: 0.64,
                                        crossAxisSpacing: AppSpacing.md,
                                        mainAxisSpacing: AppSpacing.md,
                                      ),
                                      delegate: SliverChildBuilderDelegate(
                                        (context, index) =>
                                            ProductCard(product: products[index]),
                                        childCount: products.length,
                                      ),
                                    ),
                                  ),
                                  SliverToBoxAdapter(
                                    child: Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                          AppSpacing.lg, AppSpacing.lg, AppSpacing.lg, AppSpacing.xxl),
                                      child: Center(
                                        child: notifier.isLoadingMoreCatalog
                                            ? const SizedBox(
                                                width: 22,
                                                height: 22,
                                                child: CircularProgressIndicator(strokeWidth: 2),
                                              )
                                            : notifier.hasMoreCatalog
                                                ? TextButton(
                                                    onPressed: notifier.loadMoreCatalog,
                                                    child: const Text('Load more'),
                                                  )
                                                : Text(
                                                    products.length > 4
                                                        ? "You've seen all ${products.length} products"
                                                        : '',
                                                    style: GoogleFonts.dmSans(
                                                      fontSize: 12,
                                                      color: SaloneMarketTheme.muted,
                                                    ),
                                                  ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
          ),
        ],
      ),
    );
  }
}
