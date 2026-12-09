// شاشة المنتجات والمخزون (الجزء ٢):
// إضافة/تعديل/حذف منتج، بحث بالاسم والباركود، عرض المخزون،
// وتنبيه نقص المخزون بقائمة منفصلة وشارة واضحة.
// المنتج له صورة (كاميرا أو معرض، تُحفظ محلياً) ووصف
// وسعر شراء اختياري.
// نموذج الإضافة: الحقول الضرورية أولاً (الاسم والسعر والباركود
// — وبجانب الباركود زر مسح)، ثم المخزون والوحدة والتصنيف،
// والتفاصيل الثانوية (الوصف وسعر الشراء وحد التنبيه) في قسم
// قابل للطي حتى لا تطول خطوة الإضافة.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import '../../app.dart';
import '../../core/formatting.dart';
import '../../core/local_store.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/product_image_store.dart';
import '../../core/product_image_sync.dart';
import '../../core/sync_service.dart';
import '../barcode/barcode_lookup.dart';
import '../barcode/barcode_scanner_screen.dart';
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

  /// ينظّف صور Storage اليتيمة (المرحلة 9): بعد حوار تأكيد،
  /// يسحب أحدث كتالوج أولاً حتى تكون المقارنة كاملة، ثم
  /// يحذف من الحاوية ملفات الصور غير المرتبطة بأي منتج
  /// حالي فقط، ويعرض عدد المحذوفات. بلا ربط أو بلا اتصال
  /// يعرض رسالة خطأ ولا يُحذف شيء.
  Future<void> _cleanupOrphanedImages() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('تنظيف صور غير مستخدمة'),
        content: const Text(
          'سيتم حذف ملفات الصور في التخزين السحابي غير المرتبطة '
          'بأي منتج حالي (مثل صور منتجات حُذفت). صور المنتجات '
          'الحالية لا تُمسّ أبداً.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('تنظيف'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    // سحب أحدث كتالوج أولاً حتى تكون مقارنة التنظيف كاملة
    // (بلا اتصال يبقى الكتالوج المحلي كما هو، والتنظيف نفسه
    // يفشل بأمان بلا حذف إن تعذّر سرد الحاوية).
    try {
      await SyncService().pullAll();
    } catch (_) {
      // يمضي التنظيف بمحاولته؛ وفشله يعرض رسالته الخاصة.
    }
    final result = await ProductImageSync().cleanupOrphanedImages();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.isOk
              ? result.deletedCount == 0
                  ? 'لا توجد صور غير مستخدمة'
                  : 'تم حذف ${result.deletedCount} صورة غير مستخدمة'
              : result.error ?? 'تعذّر التنظيف',
        ),
      ),
    );
    _refresh();
  }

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

          /// يمسح باركود بالكاميرا ويملأ حقل الباركود بنتيجته؛
          /// الإلغاء يترك الحقل كما هو.
          Future<void> scanBarcode() async {
            final code = await Navigator.push<String>(
              context,
              MaterialPageRoute(
                builder: (_) => const BarcodeScannerScreen(),
              ),
            );
            if (code != null && code.trim().isNotEmpty) {
              setDialogState(() => barcodeController.text = code.trim());
            }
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
                // الحقول الضرورية أولاً: الاسم والسعر والباركود
                // (وبجانب الباركود زر مسح).
                TextField(
                  key: const Key('product-form-name'),
                  controller: nameController,
                  decoration: const InputDecoration(labelText: 'اسم المنتج'),
                ),
                TextField(
                  key: const Key('product-form-price'),
                  controller: priceController,
                  keyboardType: TextInputType.number,
                  decoration:
                      const InputDecoration(labelText: 'السعر (ريال يمني)'),
                ),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('product-form-barcode'),
                        controller: barcodeController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'الباركود (اختياري)',
                        ),
                      ),
                    ),
                    IconButton(
                      key: const Key('product-form-scan'),
                      icon: const Icon(Icons.qr_code_scanner),
                      tooltip: 'مسح باركود',
                      onPressed: scanBarcode,
                    ),
                  ],
                ),
                TextField(
                  key: const Key('product-form-stock'),
                  controller: stockController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'الكمية في المخزون',
                  ),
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
                // التفاصيل الثانوية مطوية افتراضياً: الوصف وسعر
                // الشراء وحد التنبيه — لا تعيق الإضافة السريعة.
                ExpansionTile(
                  key: const Key('product-form-extras'),
                  title: const Text(
                    'تفاصيل إضافية (اختياري)',
                    style: TextStyle(fontSize: AppTextSizes.bodyMedium),
                  ),
                  children: [
                    TextField(
                      controller: descriptionController,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'الوصف (اختياري)',
                      ),
                    ),
                    TextField(
                      controller: costPriceController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'سعر الشراء / التكلفة (اختياري)',
                      ),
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
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              key: const Key('product-form-save'),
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
                  barcode: normalizeBarcode(barcodeController.text),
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
          padding: const EdgeInsets.all(AppSpacing.md),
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
              Row(
                children: [
                  const Spacer(),
                  TextButton.icon(
                    onPressed: _cleanupOrphanedImages,
                    icon: const Icon(Icons.cleaning_services_outlined),
                    label: const Text('تنظيف صور غير مستخدمة'),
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
