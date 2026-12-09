// فحص السعر للزبون — منطق بلا كاميرا ولا واجهة ليُختبَر وحده.
// الزبون يمسح باركود منتج فيُبحث عنه في كتالوج دكانه الحالي
// فقط (بالرمز المحفوظ) — لا في دكاكين أخرى أبداً.
// الترتيب: كتالوج الدكان المحلي أولاً (وهو أصلاً كتالوج دكان
// واحد مسحوب عبر get_shop_catalog)، ثم القاعدة العامة
// Open Food Facts لجلب الاسم فقط عند غيابه.
// السعر دائماً من دكان الزبون نفسه — لا سعر من القاعدة
// العامة أبداً، ولا من دكان آخر.
// إضافة المنتج من نتيجة الفحص إلى سلة الزبون تحترم المخزون
// عبر Cart.add (لا إضافة فوق المتاح).

import '../barcode/barcode_lookup.dart';
import '../../core/cart.dart';
import '../../core/models.dart';
import '../../core/shop_context.dart';
import '../products/products_repository.dart';

/// خدمة فحص السعر: بحث مقصور على دكان الزبون الحالي،
/// وإضافة إلى سلته بحد المخزون.
class PriceCheckService {
  PriceCheckService({
    required this.productsRepository,
    OpenFoodFactsFetcher? fetcher,
    String? Function()? shopIdProvider,
  })  : _fetcher = fetcher ?? fetchFromOpenFoodFacts,
        _shopIdProvider = shopIdProvider ?? _defaultShopId;

  final ProductsRepository productsRepository;
  final OpenFoodFactsFetcher _fetcher;
  final String? Function() _shopIdProvider;

  /// معرّف دكان الزبون الحالي افتراضياً: المحلول من رمزه
  /// المحفوظ؛ null بلا رمز محلول (المسار القديم أحادي الدكان).
  static String? _defaultShopId() {
    try {
      return ShopContext.instance.customerShopId;
    } catch (_) {
      return null;
    }
  }

  /// يفحص باركوداً في كتالوج دكان الزبون الحالي فقط.
  /// يعيد foundLocal مع المنتج (وسعره ومخزونه) إن كان في
  /// دكانه، وإلا foundOnline بالاسم من القاعدة العامة فقط،
  /// أو unknown، أو offline عند انقطاع الاتصال.
  Future<BarcodeLookupResult> check(String rawBarcode) async {
    final barcode = normalizeBarcode(rawBarcode);
    if (barcode.isEmpty) {
      return const BarcodeLookupResult.unknown('');
    }
    // البحث في الكتالوج المحلي بلا قيد تفعيل: المنتج المعطّل
    // أو النافد يُعرض «غير متوفر» بدل اعتباره خارج الدكان.
    final local =
        productsRepository.findByBarcode(barcode, activeOnly: false);
    if (local != null && _belongsToCurrentShop(local)) {
      return BarcodeLookupResult.foundLocal(local);
    }
    // ليس في دكان الزبون (من دكان آخر، أو غير مسجّل فيه):
    // الاسم من القاعدة العامة فقط — بلا سعر أبداً.
    // لا يُستدعى BarcodeLookupService.lookup هنا عمداً:
    // بحثه المحلي كان سيعيد منتج دكان آخر من الصندوق
    // المحلي لو وُجد فيه (مثلاً من سحب قديم بلا نطاق).
    try {
      final json = await _fetcher(barcode);
      final name = json == null ? null : parseOpenFoodFactsName(json);
      if (name == null) {
        return BarcodeLookupResult.unknown(barcode);
      }
      return BarcodeLookupResult.foundOnline(barcode: barcode, name: name);
    } on BarcodeOfflineException {
      return BarcodeLookupResult.offline(barcode);
    }
  }

  /// هل هذا المنتج من دكان الزبون الحالي؟
  /// بلا معرّف دكان محلول (المسار القديم) يُقبل أي منتج محلي؛
  /// وصف بلا shop_id يسبق ترحيل 0006 (عصر الدكان الواحد)
  /// فيُعامل كمنتج من الدكان الحالي.
  bool _belongsToCurrentShop(Product product) {
    final current = _shopIdProvider();
    if (current == null || current.isEmpty) return true;
    if (product.shopId.isEmpty) return true;
    return product.shopId == current;
  }

  /// هل المنتج متاح للطلب؟ مفعّل ومخزونه أكبر من صفر.
  static bool isAvailable(Product product) =>
      product.isActive && product.stock > 0;

  /// يضيف منتجاً من نتيجة الفحص إلى سلة الزبون؛
  /// Cart.add يرفض الكمية فوق المخزون المتاح برسالة واضحة.
  CartResult addToOrder(Cart cart, Product product) => cart.add(product);
}
