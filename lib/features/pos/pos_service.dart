// نقطة البيع: إتمام البيع — التحقق من المخزون، خصمه فوراً،
// إنشاء الفاتورة وأصنافها، وتسجيل الدين عند البيع الآجل.

import '../../core/cart.dart';
import '../../core/local_store.dart';
import '../../core/models.dart';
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
    final sale = Sale(
      id: _store.newId(),
      customerId: customerId,
      type: type,
      totalYer: total,
      paidYer: paid,
    );
    await _store.sales.put(sale.id, sale.toMap());
    await _sync.recordAndTry(Boxes.sales, sale.id, 'upsert');

    final items = <SaleItem>[];
    for (final line in cart.lines) {
      final item = SaleItem(
        id: _store.newId(),
        saleId: sale.id,
        productId: line.product.id,
        qty: line.qty,
        priceSnapshot: line.product.priceYer,
      );
      items.add(item);
      await _store.saleItems.put(item.id, item.toMap());
      await _sync.recordAndTry(Boxes.saleItems, item.id, 'upsert');

      // خصم المخزون فور إتمام البيع.
      final raw = _store.products.get(line.product.id);
      final current = Product.fromMap(Map<String, dynamic>.from(raw as Map));
      final updated = current.copyWith(stock: current.stock - line.qty);
      await _store.products.put(updated.id, updated.toMap());
      await _sync.recordAndTry(Boxes.products, updated.id, 'upsert');
    }

    // البيع الآجل: سجّل الدين بالمتبقي.
    final remaining = total - paid;
    if (type == SaleType.credit && remaining > 0 && customerId != null) {
      await _debts.recordDebt(
        customerId: customerId,
        amountYer: remaining,
        saleId: sale.id,
      );
    }
    return CheckoutResult.ok(sale, items);
  }
}
