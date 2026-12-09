// نقطة البيع: إتمام البيع — التحقق من المخزون، خصمه فوراً،
// إنشاء الفاتورة وأصنافها، وتسجيل الدين عند البيع الآجل.

import '../../core/cart.dart';
import '../../core/local_store.dart';
import '../../core/models.dart';
import '../../core/sale_validation.dart';
import '../../core/sync_service.dart';
import '../debts/debts_repository.dart';

class CheckoutResult {
  const CheckoutResult.ok(this.sale, this.items) : error = null;
  const CheckoutResult.error(this.error)
      : sale = null,
        items = const [];
  final Sale? sale;
  final List<SaleItem> items;
  final String? error;
  bool get isOk => error == null;
}

class PosService {
  PosService({LocalStore? store, SyncService? sync})
      : _store = store ?? LocalStore.instance,
        _sync = sync ?? SyncService(store: store ?? LocalStore.instance),
        _debts = DebtsService(
          store: store ?? LocalStore.instance,
          sync: sync ?? SyncService(store: store ?? LocalStore.instance),
        );

  final LocalStore _store;
  final SyncService _sync;
  final DebtsService _debts;

  /// يُتمّ البيع: يخصم المخزون ويحفظ الفاتورة وأصنافها،
  /// ويسجّل ديناً إن كان البيع آجلاً. يعيد الفاتورة لعرض الإيصال.
  /// (المرحلة 9 — تصليب) قبل أي حفظ يُتحقق محلياً من تطابق
  /// إجمالي الفاتورة مع مجموع بنودها؛ وبعد كتابة كل البنود
  /// تُغلق الفاتورة (is_final = true) وتُزامَن مغلقة، فيرفض
  /// الخادم (ترحيل 0007) إغلاقها إن لم يتطابق إجماليها مع
  /// بنودها. والبنود تُزامَن واحداً واحداً فالحالات الوسيطة
  /// أثناء المزامنة تبقى غير مفروضة عمداً (انظر
  /// docs/phase-9-hardening.md).
  Future<CheckoutResult> checkout({
    required Cart cart,
    required SaleType type,
    String? customerId,
    double paidYer = 0,
  }) async {
    if (cart.isEmpty) {
      return const CheckoutResult.error('السلة فارغة — أضف منتجات أولاً');
    }
    if (type == SaleType.credit && (customerId == null || customerId.isEmpty)) {
      return const CheckoutResult.error(
        'البيع الآجل يحتاج زبوناً — اختر زبوناً أولاً',
      );
    }
    // التحقق من المخزون قبل أي خصم.
    for (final line in cart.lines) {
      final raw = _store.products.get(line.product.id);
      if (raw == null) {
        return CheckoutResult.error('المنتج «${line.product.name}» غير موجود');
      }
      final current =
          Product.fromMap(Map<String, dynamic>.from(raw as Map));
      if (line.qty > current.stock) {
        return CheckoutResult.error(
          'الكمية المطلوبة من «${current.name}» أكبر من المخزون المتاح',
        );
      }
    }

    final total = cart.total;
    final paid = type == SaleType.cash ? total : paidYer;
    final saleId = _store.newId();
    final items = <SaleItem>[
      for (final line in cart.lines)
        SaleItem(
          id: _store.newId(),
          saleId: saleId,
          productId: line.product.id,
          qty: line.qty,
          priceSnapshot: line.product.priceYer,
        ),
    ];
    // فحص التطابق قبل أي حفظ: إجمالي الفاتورة = مجموع بنودها.
    final sale = Sale(
      id: saleId,
      customerId: customerId,
      type: type,
      totalYer: total,
      paidYer: paid,
    );
    final totalError = validateSaleTotal(sale, items);
    if (totalError != null) {
      return CheckoutResult.error(totalError);
    }
    await _store.sales.put(sale.id, sale.toMap());
    await _sync.recordAndTry(Boxes.sales, sale.id, 'upsert');

    for (final item in items) {
      await _store.saleItems.put(item.id, item.toMap());
      await _sync.recordAndTry(Boxes.saleItems, item.id, 'upsert');

      // خصم المخزون فور إتمام البيع.
      final raw = _store.products.get(item.productId);
      final current = Product.fromMap(Map<String, dynamic>.from(raw as Map));
      final updated = current.copyWith(stock: current.stock - item.qty);
      await _store.products.put(updated.id, updated.toMap());
      await _sync.recordAndTry(Boxes.products, updated.id, 'upsert');
    }

    // إغلاق الفاتورة بعد كتابة كل بنودها: تُزامَن مغلقة
    // فيرفضها الخادم إن لم يتطابق إجماليها مع بنودها، وتبقى
    // العملية في الطابور لتُعاد محاولتها بعد وصول البنود.
    final finalized = sale.copyWith(isFinal: true);
    await _store.sales.put(finalized.id, finalized.toMap());
    await _sync.recordAndTry(Boxes.sales, finalized.id, 'upsert');

    // البيع الآجل: سجّل الدين بالمتبقي.
    final remaining = total - paid;
    if (type == SaleType.credit && remaining > 0 && customerId != null) {
      await _debts.recordDebt(
        customerId: customerId,
        amountYer: remaining,
        saleId: sale.id,
      );
    }
    return CheckoutResult.ok(finalized, items);
  }
}
