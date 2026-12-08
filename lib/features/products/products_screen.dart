// شاشة المنتجات والمخزون (الجزء ٢):
// إضافة/تعديل/حذف منتج، بحث بالاسم والباركود، عرض المخزون،
// وتنبيه نقص المخزون بقائمة منفصلة وشارة واضحة.
// المنتج له صورة (كاميرا أو معرض، تُحفظ محلياً) ووصف
// وسعر شراء اختياري.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import '../../app.dart';
import '../../core/formatting.dart';
import '../../core/local_store.dart';
import '../../core/models.dart';
import '../../core/product_image_store.dart';
import '../../core/product_image_sync.dart';
import 'product_image.dart';
import 'products_repository.dart';

const _units = ['قطعة', 'علبة', 'كجم', 'لتر', 'كيس', 'كرتون'];

class ProductsScreen extends StatefulWidget {
  const ProductsScreen({super.key});

  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends State<ProductsScreen> {
  final _repo = ProductsRepository();
  final _searchController = TextEditingController();
  var _query = '';
  var _lowStockOnly = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _refresh() => setState(() {});

  List<Product> get _visible {
    var items = _repo.search(_query);
    if (_lowStockOnly) {
      items = items.where((p) => p.isLowStock).toList();
    }
    return items;
  }

  Future<void> _showProductForm({Product? existing}) async {
    final categories = _repo.listCategories();
    // معرّف المنتج يُولَّد هنا قبل الحفظ، لأن اسم ملف صورته
    // يُبنى منه عند اختيار صورة قبل الضغط على «حفظ».
    final productId = existing?.id ?? LocalStore.instance.newId();
    final nameController = TextEditingController(text: existing?.name ?? '');
    final priceController = TextEditingController(
      text: existing == null ? '' : existing.priceYer.toStringAsFixed(0),
    );
    final costPriceController = TextEditingController(
      text: existing?.costPrice == null
          ? ''
          : existing!.costPrice!.toStringAsFixed(0),
    );
    final descriptionController =
        TextEditingController(text: existing?.description ?? '');
    final barcodeController =
        TextEditingController(text: existing?.barcode ?? '');
    final stockController = TextEditingController(
      text: existing == null ? '' : existing.stock.toStringAsFixed(0),
    );
    final thresholdController = TextEditingController(
      text: existing == null ? '' : existing.lowStockThreshold.toStringAsFixed(0),
    );
    var categoryId = existing?.categoryId ??
        (categories.isEmpty ? '' : categories.first.id);
    var unit = existing?.unit ?? _units.first;
    // صورة المنتج الحالية (مسار محفوظ) أو الملتقطة/المختارة
    // في هذا الحوار قبل الحفظ، وعلامة طلب إزالتها.
    var imagePath = existing?.imagePath ?? '';
    XFile? pickedImage;
    var removeImage = false;

    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          /// يختار صورة من الكاميرا أو المعرض.
          /// الكاميرا تُسبق برسالة واضحة تشرح سبب طلب الإذن،
          /// ورفض الإذن يُظهر رسالة توجّه إلى الإعدادات.
          Future<void> pickImage(ImageSource source) async {
            if (source == ImageSource.camera) {
              final proceed = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('التقاط صورة المنتج'),
                  content: const Text(
                    'سيطلب التطبيق إذن الكاميرا لالتقاط صورة '
                    'لهذا المنتج فقط، وتُحفظ الصورة على جهازك.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('إلغاء'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('متابعة'),
                    ),
                  ],
                ),
              );
              if (proceed != true) {
                return;
              }
            }
            try {
              final file = await ImagePicker().pickImage(
                source: source,
                maxWidth: 1024,
                imageQuality: 85,
              );
              if (file == null) {
                return;
              }
              setDialogState(() {
                pickedImage = file;
                removeImage = false;
              });
            } on PlatformException {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'تعذّر الوصول إلى الكاميرا أو المعرض — '
                      'فعّل الإذن من إعدادات التطبيق ثم أعد المحاولة',
                    ),
                  ),
                );
              }
            }
          }

          /// معاينة الصورة الحالية في الحوار: الملتقطة حديثاً،
          /// أو المحفوظة، أو الأيقونة الافتراضية عند غيابها.
          Widget imagePreview() {
            if (pickedImage != null) {
              return ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(
                  File(pickedImage!.path),
                  width: 72,
                  height: 72,
                  fit: BoxFit.cover,
                ),
              );
            }
            if (!removeImage && imagePath.isNotEmpty) {
              return ProductImageThumbnail(imagePath: imagePath, size: 72);
            }
            return const ProductImageThumbnail(imagePath: '', size: 72);
          }

          return AlertDialog(
          title: Text(existing == null ? 'إضافة منتج' : 'تعديل منتج'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    imagePreview(),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: () => pickImage(ImageSource.camera),
                            icon: const Icon(Icons.camera_alt),
                            label: const Text('التقاط صورة'),
                          ),
                          const SizedBox(height: 8),
                          FilledButton.tonalIcon(
                            onPressed: () => pickImage(ImageSource.gallery),
                            icon: const Icon(Icons.photo_library),
                            label: const Text('اختيار من المعرض'),
                          ),
                          if (pickedImage != null ||
                              (!removeImage && imagePath.isNotEmpty))
                            TextButton.icon(
                              onPressed: () => setDialogState(() {
                                pickedImage = null;
                                removeImage = true;
                                imagePath = '';
                              }),
                              icon: const Icon(Icons.delete_outline),
                              label: const Text('إزالة الصورة'),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(labelText: 'اسم المنتج'),
                ),
                TextField(
                  controller: descriptionController,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'الوصف (اختياري)',
                  ),
                ),
                TextField(
                  controller: priceController,
                  keyboardType: TextInputType.number,
                  decoration:
                      const InputDecoration(labelText: 'السعر (ريال يمني)'),
                ),
                TextField(
                  controller: costPriceController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'سعر الشراء / التكلفة (اختياري)',
                  ),
                ),
                TextField(
                  controller: barcodeController,
                  keyboardType: TextInputType.number,
                  decoration:
                      const InputDecoration(labelText: 'الباركود (اختياري)'),
                ),
                DropdownButtonFormField<String>(
                  initialValue: _units.contains(unit) ? unit : _units.first,
                  decoration: const InputDecoration(labelText: 'الوحدة'),
                  items: _units
                      .map((u) => DropdownMenuItem(value: u, child: Text(u)))
                      .toList(),
                  onChanged: (value) =>
                      setDialogState(() => unit = value ?? _units.first),
                ),
                if (categories.isNotEmpty)
                  DropdownButtonFormField<String>(
                    initialValue: categories.any((c) => c.id == categoryId)
                        ? categoryId
                        : categories.first.id,
                    decoration: const InputDecoration(labelText: 'التصنيف'),
                    items: categories
                        .map((c) =>
                            DropdownMenuItem(value: c.id, child: Text(c.name)))
                        .toList(),
                    onChanged: (value) => setDialogState(
                      () => categoryId = value ?? categories.first.id,
                    ),
                  ),
                TextField(
                  controller: stockController,
                  keyboardType: TextInputType.number,
                  decoration:
                      const InputDecoration(labelText: 'الكمية في المخزون'),
                ),
                TextField(
                  controller: thresholdController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'حد التنبيه عند نقص المخزون',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () async {
                final name = nameController.text.trim();
                final price = parseAmount(priceController.text);
                final stock = parseAmount(stockController.text) ?? 0;
                final threshold = parseAmount(thresholdController.text) ?? 0;
                final costText = costPriceController.text.trim();
                final costPrice =
                    costText.isEmpty ? null : parseAmount(costText);
                if (name.isEmpty || price == null || price < 0) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('أدخل اسماً وسعراً صحيحاً'),
                    ),
                  );
                  return;
                }
                if (costPrice == null && costText.isNotEmpty ||
                    (costPrice != null && costPrice < 0)) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('سعر الشراء غير صحيح'),
                    ),
                  );
                  return;
                }
                // حفظ الصورة الملتقطة/المختارة باسم آمن من معرّف
                // المنتج؛ وإن تعذّر الحفظ يُحفظ المنتج بلا صورة
                // جديدة بدل فشل الحفظ كله.
                var finalImagePath =
                    removeImage ? '' : existing?.imagePath ?? '';
                if (pickedImage != null) {
                  try {
                    finalImagePath =
                        await ProductImageStore().saveProductImage(
                      productId: productId,
                      source: pickedImage!,
                    );
                  } catch (_) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'تعذّر حفظ صورة المنتج — سيُحفظ المنتج بلا صورة',
                          ),
                        ),
                      );
                    }
                    finalImagePath = '';
                  }
                }
                // إزالة ملف الصورة القديمة عند استبدالها أو حذفها.
                final oldImagePath = existing?.imagePath ?? '';
                if (oldImagePath.isNotEmpty &&
                    oldImagePath != finalImagePath &&
                    !isRemoteImagePath(oldImagePath)) {
                  await ProductImageStore()
                      .deleteProductImage(oldImagePath);
                }
                // رفع الصورة المحفوظة إلى Storage إن كان التطبيق
                // مربوطاً: تُخزَّن حينها برابطها العام، وإن تعذّر
                // الرفع (بلا ربط أو بلا اتصال) يبقى المسار المحلي
                // وتُسجَّل مهمة رفع معلّقة لعند عودة الاتصال.
                // صورة مرفوعة سابقاً (رابط) لا تُرفع مجدداً.
                if (finalImagePath.isNotEmpty &&
                    !isRemoteImagePath(finalImagePath)) {
                  finalImagePath = await ProductImageSync().resolveImagePath(
                    productId: productId,
                    localPath: finalImagePath,
                  );
                }
                final product = Product(
                  id: productId,
                  categoryId: categoryId,
                  name: name,
                  priceYer: price,
                  barcode: barcodeController.text.trim(),
                  unit: unit,
                  stock: stock,
                  lowStockThreshold: threshold,
                  imagePath: finalImagePath,
                  description: descriptionController.text.trim(),
                  costPrice: costPrice,
                );
                if (existing == null) {
                  _repo.addProduct(product);
                } else {
                  _repo.updateProduct(product);
                }
                if (context.mounted) {
                  Navigator.pop(context, true);
                }
              },
              child: const Text('حفظ'),
            ),
          ],
        );
        },
      ),
    );
    if (saved == true) {
      _refresh();
    }
  }

  Future<void> _confirmDelete(Product product) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('حذف المنتج'),
        content: Text('هل تريد حذف «${product.name}» نهائياً؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _repo.deleteProduct(product.id);
      _refresh();
    }
  }

  Future<void> _addCategory() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('تصنيف جديد'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(labelText: 'اسم التصنيف'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
    if (name != null && name.isNotEmpty) {
      await _repo.addCategory(name);
      _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final products = _visible;
    final lowStock = _repo.lowStockProducts();
    final categories = {for (final c in _repo.listCategories()) c.id: c.name};
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              TextField(
                controller: _searchController,
                decoration: const InputDecoration(
                  labelText: 'بحث بالاسم أو الباركود',
                  prefixIcon: Icon(Icons.search),
                  border: OutlineInputBorder(),
                ),
                onChanged: (value) => setState(() => _query = value),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  FilterChip(
                    label: Text(
                      'ناقص المخزون (${formatCount(lowStock.length)})',
                    ),
                    selected: _lowStockOnly,
                    onSelected: (value) =>
                        setState(() => _lowStockOnly = value),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                      onPressed: () => _showProductForm(),
                      icon: const Icon(Icons.add),
                      label: const Text('إضافة منتج'),
                    ),
                  TextButton.icon(
                      onPressed: _addCategory,
                      icon: const Icon(Icons.category),
                      label: const Text('تصنيف جديد'),
                    ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: products.isEmpty
              ? Center(
                  child: Text(
                    _lowStockOnly
                        ? 'لا توجد منتجات ناقصة المخزون'
                        : 'لا توجد منتجات بعد — أضف أول منتج',
                  ),
                )
              : ListView.builder(
                  itemCount: products.length,
                  itemBuilder: (context, index) {
                    final product = products[index];
                    return ListTile(
                      leading: ProductImageThumbnail(
                        imagePath: product.imagePath,
                      ),
                      title: Text(product.name),
                      subtitle: Text(
                        '${formatYer(product.priceYer)} • '
                        'المخزون: ${formatQty(product.stock, product.unit)}'
                        '${product.barcode.isNotEmpty ? ' • ${product.barcode}' : ''}'
                        '${categories[product.categoryId] != null ? ' • ${categories[product.categoryId]}' : ''}'
                        '${product.description.isNotEmpty ? '\n${product.description}' : ''}',
                      ),
                      isThreeLine: product.description.isNotEmpty,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (product.isLowStock) const LowStockBadge(),
                          IconButton(
                            icon: const Icon(Icons.edit),
                              tooltip: 'تعديل',
                              onPressed: () =>
                                  _showProductForm(existing: product),
                            ),
                          IconButton(
                            icon: const Icon(Icons.delete),
                              tooltip: 'حذف',
                              onPressed: () => _confirmDelete(product),
                            ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
