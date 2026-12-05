import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../../data/models/product_model.dart';

/// Product photos: swipe between them, tap a thumbnail to jump, tap the photo
/// to open a full-screen viewer with pinch and double-tap zoom.
class ProductImageGallery extends StatefulWidget {
  const ProductImageGallery({super.key, required this.images});

  final List<ProductImage> images;

  @override
  State<ProductImageGallery> createState() => _ProductImageGalleryState();
}

class _ProductImageGalleryState extends State<ProductImageGallery> {
  int _currentIndex = 0;
  final _pageController = PageController();

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _goTo(int i) {
    _pageController.animateToPage(i, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  Future<void> _openViewer(int start) async {
    final ended = await Navigator.of(context).push<int>(
      PageRouteBuilder(
        opaque: false,
        barrierColor: Colors.black,
        pageBuilder: (_, __, ___) => _FullScreenGallery(images: widget.images, initialIndex: start),
        transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
      ),
    );
    if (ended != null && ended != _currentIndex && mounted) _pageController.jumpToPage(ended);
  }

  Widget _image(String url, BoxFit fit) => CachedNetworkImage(
        imageUrl: url,
        fit: fit,
        placeholder: (context, url) => const ColoredBox(
          color: SaloneMarketTheme.background,
          child: Center(
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation<Color>(SaloneMarketTheme.accent),
            ),
          ),
        ),
        errorWidget: (context, url, error) => const ColoredBox(
          color: SaloneMarketTheme.background,
          child: Center(child: Icon(Icons.broken_image_outlined, size: 48, color: SaloneMarketTheme.muted)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (widget.images.isEmpty) {
      return Container(
        height: 320,
        color: SaloneMarketTheme.background,
        child: const Center(child: Icon(Icons.image_outlined, size: 64, color: SaloneMarketTheme.muted)),
      );
    }
    final many = widget.images.length > 1;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 340,
          child: Stack(
            children: [
              PageView.builder(
                controller: _pageController,
                itemCount: widget.images.length,
                onPageChanged: (idx) => setState(() => _currentIndex = idx),
                itemBuilder: (context, index) => GestureDetector(
                  onTap: () => _openViewer(index),
                  child: Hero(tag: 'product-photo-${widget.images[index].url}', child: _image(widget.images[index].url, BoxFit.cover)),
                ),
              ),
              Positioned(
                right: 12,
                bottom: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(20)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.zoom_out_map_rounded, size: 14, color: Colors.white),
                    if (many) ...[
                      const SizedBox(width: 6),
                      Text('${_currentIndex + 1}/${widget.images.length}',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12)),
                    ],
                  ]),
                ),
              ),
            ],
          ),
        ),
        if (many)
          SizedBox(
            height: 72,
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              scrollDirection: Axis.horizontal,
              itemCount: widget.images.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, i) => GestureDetector(
                onTap: () => _goTo(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 64,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: i == _currentIndex ? SaloneMarketTheme.accent : SaloneColors.border,
                      width: i == _currentIndex ? 2.5 : 1,
                    ),
                  ),
                  child: ClipRRect(borderRadius: BorderRadius.circular(8), child: _image(widget.images[i].url, BoxFit.cover)),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Black full-screen viewer: swipe between photos, pinch or double-tap to zoom.
class _FullScreenGallery extends StatefulWidget {
  const _FullScreenGallery({required this.images, required this.initialIndex});
  final List<ProductImage> images;
  final int initialIndex;
  @override
  State<_FullScreenGallery> createState() => _FullScreenGalleryState();
}

class _FullScreenGalleryState extends State<_FullScreenGallery> {
  late final PageController _pc = PageController(initialPage: widget.initialIndex);
  late int _index = widget.initialIndex;
  final Map<int, TransformationController> _zoom = {};
  bool _zoomed = false;
  TapDownDetails? _tap;

  TransformationController _ctl(int i) => _zoom.putIfAbsent(i, TransformationController.new);

  @override
  void dispose() {
    _pc.dispose();
    for (final c in _zoom.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _toggleZoom(int i) {
    final c = _ctl(i);
    if (c.value.getMaxScaleOnAxis() > 1.01) {
      c.value = Matrix4.identity();
      setState(() => _zoomed = false);
    } else {
      final p = _tap?.localPosition ?? Offset.zero;
      c.value = Matrix4.identity()
        ..translateByDouble(-p.dx * 1.5, -p.dy * 1.5, 0, 1)
        ..scaleByDouble(2.5, 2.5, 1, 1);
      setState(() => _zoomed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(children: [
        PageView.builder(
          controller: _pc,
          physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
          itemCount: widget.images.length,
          onPageChanged: (i) => setState(() { _index = i; _zoomed = false; }),
          itemBuilder: (context, i) => GestureDetector(
            onDoubleTapDown: (d) => _tap = d,
            onDoubleTap: () => _toggleZoom(i),
            child: InteractiveViewer(
              transformationController: _ctl(i),
              minScale: 1,
              maxScale: 5,
              onInteractionEnd: (_) => setState(() => _zoomed = _ctl(i).value.getMaxScaleOnAxis() > 1.01),
              child: Center(
                child: Hero(
                  tag: 'product-photo-${widget.images[i].url}',
                  child: CachedNetworkImage(
                    imageUrl: widget.images[i].url,
                    fit: BoxFit.contain,
                    placeholder: (_, __) => const Center(child: CircularProgressIndicator(color: Colors.white)),
                    errorWidget: (_, __, ___) => const Icon(Icons.broken_image_outlined, color: Colors.white54, size: 64),
                  ),
                ),
              ),
            ),
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(children: [
              IconButton(
                onPressed: () => Navigator.pop(context, _index),
                icon: const Icon(Icons.close_rounded, color: Colors.white, size: 28),
                tooltip: 'Close',
              ),
              const Spacer(),
              if (widget.images.length > 1)
                Text('${_index + 1} / ${widget.images.length}',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              const SizedBox(width: 12),
            ]),
          ),
        ),
        const Positioned(
          left: 0, right: 0, bottom: 24,
          child: SafeArea(
            child: Text('Pinch or double-tap to zoom', textAlign: TextAlign.center, style: TextStyle(color: Colors.white54, fontSize: 12)),
          ),
        ),
      ]),
    );
  }
}
