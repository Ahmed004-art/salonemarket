import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/salone_motion.dart';
import '../../../../core/widgets/salone_states.dart';
import '../../data/models/vendor_model.dart';
import '../../data/repositories/marketplace_repository.dart';
import '../controllers/marketplace_notifier.dart';
import '../widgets/shop_card.dart';

/// Directory of verified shops with live name search.
class ShopsScreen extends StatefulWidget {
  const ShopsScreen({super.key, this.repository});

  final MarketplaceRepository? repository;

  @override
  State<ShopsScreen> createState() => _ShopsScreenState();
}

class _ShopsScreenState extends State<ShopsScreen> {
  late final MarketplaceRepository _repo;
  final _searchController = TextEditingController();
  Timer? _debounce;
  List<Vendor> _shops = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    MarketplaceRepository? fromProvider;
    try {
      fromProvider = context.read<MarketplaceNotifier>().repository;
    } catch (_) {}
    _repo = widget.repository ?? fromProvider ?? MarketplaceRepository();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final result = await _repo.getVendors(searchQuery: _searchController.text);
    if (!mounted) return;
    setState(() {
      _loading = false;
      switch (result) {
        case MarketplaceSuccess(:final value):
          _shops = value;
        case MarketplaceFailure(:final message):
          _error = message;
      }
    });
  }

  void _onSearchChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _load);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Shops')),
      body: Column(
        children: [
          Container(
            color: SaloneColors.surface,
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg, AppSpacing.xs, AppSpacing.lg, AppSpacing.md),
            child: TextField(
              controller: _searchController,
              onChanged: _onSearchChanged,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Search shops by name',
                prefixIcon: const Icon(Icons.search_rounded),
                filled: true,
                fillColor: SaloneColors.background,
                suffixIcon: _searchController.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded),
                        tooltip: 'Clear',
                        onPressed: () {
                          _searchController.clear();
                          _load();
                        },
                      ),
              ),
            ),
          ),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_loading && _shops.isEmpty) return const SaloneListSkeleton(itemCount: 6);
    if (_error != null) {
      return SaloneErrorState(
        title: 'Could not load shops',
        error: 'Check your internet connection and try again.',
        onRetry: _load,
      );
    }
    if (_shops.isEmpty) {
      return SaloneEmptyState(
        icon: Icons.storefront_outlined,
        title: _searchController.text.isEmpty ? 'No shops yet' : 'No matching shops',
        message: _searchController.text.isEmpty
            ? 'Verified sellers will appear here as they join SaloneMarket.'
            : 'Try a different name or check the spelling.',
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.all(AppSpacing.lg),
        itemCount: _shops.length,
        separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.md),
        itemBuilder: (context, i) => SaloneFadeIn(
          delayMs: (i * 30).clamp(0, 300),
          child: ShopCard(
            vendor: _shops[i],
            layout: ShopCardLayout.row,
            onTap: () => context.push('/vendors/${_shops[i].id}'),
          ),
        ),
      ),
    );
  }
}
