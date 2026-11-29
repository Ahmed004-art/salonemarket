import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../marketplace/data/models/product_model.dart';
import '../controllers/vendor_notifier.dart';

class VendorProductFormScreen extends StatefulWidget {
  const VendorProductFormScreen({super.key, this.existingProduct});

  final Product? existingProduct;

  @override
  State<VendorProductFormScreen> createState() => _VendorProductFormScreenState();
}

class _VendorProductFormScreenState extends State<VendorProductFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _picker = ImagePicker();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _descCtrl;
  late final TextEditingController _priceCtrl;
  late final TextEditingController _comparePriceCtrl;
  late final TextEditingController _stockCtrl;
  late final TextEditingController _skuCtrl;

  static const int _maxImageBytes = 10 * 1024 * 1024; // 10MB bucket limit

  String? _existingImageUrl;
  Uint8List? _selectedImageBytes;
  String? _selectedImageName;
  String? _selectedImageMimeType;
  String? _selectedCategoryId;
  String _status = 'draft';
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    final p = widget.existingProduct;
    _nameCtrl = TextEditingController(text: p?.name ?? '');
    _descCtrl = TextEditingController(text: p?.description ?? '');
    _priceCtrl = TextEditingController(text: p != null ? p.price.toString() : '');
    _comparePriceCtrl = TextEditingController(
      text: p?.compareAtPrice != null ? p!.compareAtPrice.toString() : '',
    );
    _stockCtrl = TextEditingController(text: p != null ? p.stockQuantity.toString() : '10');
    _skuCtrl = TextEditingController(text: p?.sku ?? '');
    _existingImageUrl = (p?.images.isNotEmpty == true) ? p!.images.first.url : null;
    _selectedCategoryId = p?.categoryId;
    _status = p?.status ?? 'active';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<VendorNotifier>().loadCategories();
      }
    });
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _priceCtrl.dispose();
    _comparePriceCtrl.dispose();
    _stockCtrl.dispose();
    _skuCtrl.dispose();
    super.dispose();
  }

  String _mimeTypeForFileName(String fileName) {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    return 'image/jpeg';
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final file = await _picker.pickImage(
        source: source,
        maxWidth: 1200,
        maxHeight: 1200,
        imageQuality: 85,
      );
      if (file == null) return;

      final bytes = await file.readAsBytes();
      if (!mounted) return;

      if (bytes.lengthInBytes > _maxImageBytes) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Image exceeds 10MB limit. Please choose a smaller image.'),
            backgroundColor: SaloneMarketTheme.error,
          ),
        );
        return;
      }

      setState(() {
        _selectedImageBytes = bytes;
        _selectedImageName = file.name.isNotEmpty ? file.name : 'product.jpg';
        _selectedImageMimeType = _mimeTypeForFileName(_selectedImageName!);
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to select image: $e'),
            backgroundColor: SaloneMarketTheme.error,
          ),
        );
      }
    }
  }

  void _showImageSourceSheet() {
    if (kIsWeb) {
      _pickImage(ImageSource.gallery);
      return;
    }

    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from Gallery'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _pickImage(ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text('Take a Photo'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                _pickImage(ImageSource.camera);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _clearImage() {
    setState(() {
      _selectedImageBytes = null;
      _selectedImageName = null;
      _selectedImageMimeType = null;
      _existingImageUrl = null;
    });
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSaving = true);
    final notifier = context.read<VendorNotifier>();

    String? imageUrl = _existingImageUrl;
    if (_selectedImageBytes != null) {
      final uploadedUrl = await notifier.uploadImage(
        _selectedImageBytes!,
        _selectedImageName ?? 'product.jpg',
        mimeType: _selectedImageMimeType ?? 'image/jpeg',
      );
      if (uploadedUrl == null) {
        if (mounted) {
          setState(() => _isSaving = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(notifier.errorMessage ?? 'Failed to upload product image'),
              backgroundColor: Colors.red,
            ),
          );
        }
        return;
      }
      imageUrl = uploadedUrl;
    }

    final price = double.tryParse(_priceCtrl.text.trim()) ?? 0.0;
    final comparePrice = double.tryParse(_comparePriceCtrl.text.trim());
    final stock = int.tryParse(_stockCtrl.text.trim()) ?? 0;

    final success = await notifier.saveProduct(
      productId: widget.existingProduct?.id,
      name: _nameCtrl.text.trim(),
      description: _descCtrl.text.trim(),
      price: price,
      compareAtPrice: comparePrice,
      stockQuantity: stock,
      categoryId: _selectedCategoryId,
      sku: _skuCtrl.text.trim().isNotEmpty ? _skuCtrl.text.trim() : null,
      status: _status,
      imageUrl: imageUrl,
    );

    if (!mounted) return;
    setState(() => _isSaving = false);

    if (success) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(widget.existingProduct != null ? 'Product updated!' : 'Product created!'),
        ),
      );
      context.pop();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(notifier.errorMessage ?? 'Failed to save product'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Widget _buildImagePickerSection() {
    final hasImage =
        _selectedImageBytes != null || (_existingImageUrl != null && _existingImageUrl!.isNotEmpty);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Product Image',
          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        ),
        const SizedBox(height: AppSpacing.xs),
        InkWell(
          onTap: _isSaving ? null : _showImageSourceSheet,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: double.infinity,
            height: 180,
            decoration: BoxDecoration(
              color: SaloneMarketTheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.grey.shade300),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(11),
              child: _selectedImageBytes != null
                  ? Image.memory(_selectedImageBytes!, fit: BoxFit.cover, width: double.infinity)
                  : (_existingImageUrl != null && _existingImageUrl!.isNotEmpty)
                      ? CachedNetworkImage(
                          imageUrl: _existingImageUrl!,
                          fit: BoxFit.cover,
                          width: double.infinity,
                          placeholder: (_, __) => const Center(child: CircularProgressIndicator()),
                          errorWidget: (_, __, ___) => _buildImagePlaceholder(),
                        )
                      : _buildImagePlaceholder(),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _isSaving ? null : _showImageSourceSheet,
                icon: Icon(hasImage ? Icons.swap_horiz : Icons.upload_file),
                label: Text(
                  hasImage ? 'Change Image' : 'Upload from Device',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            if (hasImage) ...[
              const SizedBox(width: AppSpacing.sm),
              IconButton(
                onPressed: _isSaving ? null : _clearImage,
                tooltip: 'Remove image',
                icon: const Icon(Icons.delete_outline, color: Colors.red),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildImagePlaceholder() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.add_photo_alternate_outlined, size: 40, color: Colors.grey.shade500),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'Tap to upload product image from device',
          style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
        ),
        const SizedBox(height: 2),
        Text(
          'JPG, PNG, or WebP (max 10MB)',
          style: TextStyle(color: Colors.grey.shade400, fontSize: 11),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existingProduct != null;

    return Scaffold(
      backgroundColor: SaloneMarketTheme.background,
      appBar: AppBar(
        title: Text(isEdit ? 'Edit Product' : 'New Product'),
        backgroundColor: SaloneMarketTheme.surface,
        elevation: 0,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildImagePickerSection(),
              const SizedBox(height: AppSpacing.md),

              TextFormField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Product Name *',
                  hintText: 'e.g., Premium Sierra Leone Coffee Beans',
                ),
                validator: (v) => v == null || v.trim().isEmpty ? 'Product name is required' : null,
              ),
              const SizedBox(height: AppSpacing.md),

              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _priceCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Price (SLE) *',
                        hintText: '250.00',
                        prefixText: 'SLE ',
                      ),
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      validator: (v) {
                        if (v == null || v.trim().isEmpty) return 'Price required';
                        final val = double.tryParse(v);
                        if (val == null || val < 0) return 'Invalid price';
                        return null;
                      },
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: TextFormField(
                      controller: _stockCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Stock Quantity *',
                        hintText: '10',
                      ),
                      keyboardType: TextInputType.number,
                      validator: (v) {
                        if (v == null || v.trim().isEmpty) return 'Stock required';
                        final val = int.tryParse(v);
                        if (val == null || val < 0) return 'Invalid stock';
                        return null;
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),

              if (isEdit) ...[
                DropdownButtonFormField<String>(
                  value: _status,
                  decoration: const InputDecoration(labelText: 'Status'),
                  items: const [
                    DropdownMenuItem(value: 'draft', child: Text('Draft (Unlisted)')),
                    DropdownMenuItem(value: 'active', child: Text('Active (Live in Store)')),
                    DropdownMenuItem(value: 'inactive', child: Text('Inactive (Archived)')),
                  ],
                  onChanged: (val) {
                    if (val != null) setState(() => _status = val);
                  },
                ),
                const SizedBox(height: AppSpacing.md),
              ] else ...[
                Material(
                  color: SaloneMarketTheme.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: Colors.grey.shade200),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: SwitchListTile(
                    title: const Text(
                      'Publish immediately',
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    subtitle: const Text(
                      'Make this product visible in the marketplace right away',
                      style: TextStyle(fontSize: 12),
                    ),
                    activeColor: SaloneMarketTheme.primary,
                    value: _status == 'active',
                    onChanged: (val) => setState(() => _status = val ? 'active' : 'draft'),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
              ],

              Builder(
                builder: (context) {
                  final categories = context.watch<VendorNotifier>().categories;
                  final validValue = categories.any((c) => c.id == _selectedCategoryId)
                      ? _selectedCategoryId
                      : null;
                  return DropdownButtonFormField<String>(
                    value: validValue,
                    decoration: const InputDecoration(
                      labelText: 'Category',
                      hintText: 'Select a category',
                    ),
                    items: categories
                        .map(
                          (cat) => DropdownMenuItem<String>(
                            value: cat.id,
                            child: Text(cat.name, overflow: TextOverflow.ellipsis),
                          ),
                        )
                        .toList(),
                    onChanged: (val) => setState(() => _selectedCategoryId = val),
                  );
                },
              ),
              const SizedBox(height: AppSpacing.md),

              TextFormField(
                controller: _descCtrl,
                decoration: const InputDecoration(
                  labelText: 'Product Description',
                  hintText: 'Describe ingredients, dimensions, origin...',
                ),
                maxLines: 4,
              ),
              const SizedBox(height: AppSpacing.md),

              Material(
                color: SaloneMarketTheme.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: Colors.grey.shade200),
                ),
                clipBehavior: Clip.antiAlias,
                child: ExpansionTile(
                  title: const Text(
                    'Optional Details (Discount Price & SKU)',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  childrenPadding: const EdgeInsets.fromLTRB(
                    AppSpacing.md,
                    0,
                    AppSpacing.md,
                    AppSpacing.md,
                  ),
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _comparePriceCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Original Price',
                              hintText: '300.00',
                              prefixText: 'SLE ',
                            ),
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: TextFormField(
                            controller: _skuCtrl,
                            decoration: const InputDecoration(
                              labelText: 'SKU Code',
                              hintText: 'CF-SL-001',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.xl),

              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: _isSaving ? null : _save,
                  style: ElevatedButton.styleFrom(backgroundColor: SaloneMarketTheme.primary),
                  child: _isSaving
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                        )
                      : Text(
                          isEdit ? 'Update Product' : 'Publish Product',
                          style: const TextStyle(fontSize: 16),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
