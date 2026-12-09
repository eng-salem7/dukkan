// مستودع المنتجات والتصنيفات — عمليات CRUD والبحث وتنبيه نقص المخزون.
// يقرأ ويكتب في Hive محلياً، ويسجّل كل كتابة في طابور المزامنة.

import '../../core/formatting.dart';
import '../../core/local_store.dart';
import '../../core/models.dart';
import '../../core/sync_service.dart';

/// مرآة لـ normalizeBarcode (barcode_lookup.dart): إزالة كل
/// الفراغات وتحويل الأرقام المشرقية إلى لاتينية. تُحفَظ هنا
/// لتجنّب دورة استيراد مع barcode_lookup.dart.
String _normalizeBarcode(String raw) =>
    toLatinDigits(raw).replaceAll(RegExp(r'\s+'), '');

class ProductsRepository {
  ProductsRepository({LocalStore? store, SyncService? sync})
      : _store = store ?? LocalStore.instance,
        _sync = sync ?? SyncService(store: store ?? LocalStore.instance);

  final LocalStore _store;
  final SyncService _sync;

  // -- التصنيفات ------------------------------------------------------------
  List<Category> listCategories() {
    final items = _store
        .readAll(Boxes.categories)
        .map(Category.fromMap)
        .toList()
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    return items;
  }

  Future<Category> addCategory(String name) async {
    final category = Category(id: _store.newId(), name: name.trim());
    await _store.categories.put(category.id, category.toMap());
    await _sync.recordAndTry(Boxes.categories, category.id, 'upsert');
    return category;
  }

  // -- المنتجات -------------------------------------------------------------
  List<Product> listProducts({bool activeOnly = false}) {
    final items = _store
        .readAll(Boxes.products)
        .map(Product.fromMap)
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return activeOnly ? items.where((p) => p.isActive).toList() : items;
  }

  Product? findById(String id) {
    final raw = _store.products.get(id);
    if (raw == null) {
      return null;
    }
    return Product.fromMap(Map<String, dynamic>.from(raw as Map));
  }

  /// بحث بالباركود بمطابقة تامة مع حقل `barcode` فقط
  /// (بلا مطابقة جزئية — باركود مختلف ولو بحرف واحد منتج آخر).
  /// الفعّالة فقط افتراضياً: منتج معطّل لا يُباع في نقطة البيع.
  /// يُطبَّق تطبيع الباركود على الطرفين (الكود المطلوب والباركود
  /// المحفوظ): فباركود محفوظ بفراغات أو بأرقام مشرقية كان
  /// لا يُطابَق أبداً لأن التطبيع كان يُطبَّق على الكود
  /// المطلوب فقط. التطبيع هنا مرآة لـ normalizeBarcode في
  /// barcode_lookup.dart (نفس القاعدة حرفياً) بدل استيراده،
  /// لأن ذلك الملف يستورد هذا المستودع — فالاستيراد المباشر
  /// يصنع دورة استيراد.
  Product? findByBarcode(String barcode, {bool activeOnly = true}) {
    final code = _normalizeBarcode(barcode);
    if (code.isEmpty) {
      return null;
    }
    for (final product in listProducts(activeOnly: activeOnly)) {
      if (_normalizeBarcode(product.barcode) == code) {
        return product;
      }
    }
    return null;
  }

  /// كل المنتجات المعروفة بباركود (لكتالوج الباركود).
  List<Product> listWithBarcode() =>
      listProducts().where((p) => p.barcode.trim().isNotEmpty).toList();

  /// كل المنتجات بلا باركود (لإسناد باركود يدوياً من الكتالوج).
  List<Product> listWithoutBarcode() =>
      listProducts().where((p) => p.barcode.trim().isEmpty).toList();

  /// بحث بالاسم أو الباركود (مطابقة جزئية، بلا حساسية لحالة الأحرف).
  List<Product> search(String query, {bool activeOnly = true}) {
    final q = query.trim().toLowerCase();
    final all = listProducts(activeOnly: activeOnly);
    if (q.isEmpty) {
      return all;
    }
    return all
        .where(
          (p) =>
              p.name.toLowerCase().contains(q) ||
              p.barcode.toLowerCase().contains(q),
        )
        .toList();
  }

  /// المنتجات التي بلغ مخزونها حد النقص أو دونه.
  List<Product> lowStockProducts() =>
      listProducts().where((p) => p.isLowStock).toList();

  Future<Product> addProduct(Product product) async {
    await _store.products.put(product.id, product.toMap());
    await _sync.recordAndTry(Boxes.products, product.id, 'upsert');
    return product;
  }

  Future<Product> updateProduct(Product product) async {
    await _store.products.put(product.id, product.toMap());
    await _sync.recordAndTry(Boxes.products, product.id, 'upsert');
    return product;
  }

  Future<void> deleteProduct(String id) async {
    await _store.products.delete(id);
    await _sync.recordAndTry(Boxes.products, id, 'delete');
  }
}
