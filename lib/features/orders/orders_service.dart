// خدمة طلبات الزبائن عن بُعد (المرحلة 7).
// الطلب يُنشأ بحالة «قيد الانتظار» لكل الطرق (توصيل/استلام/دين)؛
// والمالك يؤكده من شاشة الطلبات:
//  * توصيل/استلام: يُخصم المخزون عند التأكيد.
//  * دين: يُتمّ البيع الآجل على جهاز المالك عند التأكيد (فاتورة
//    آجلة + دين في دفتر الديون + خصم مخزون) بالمسار الحالي نفسه
//    (PosService.checkout) — فالدين يُسجَّل في دفتر المالك لا
//    على جهاز الزبون فقط.
// عند الإلغاء بعد التأكيد يُرجع المخزون المخصوم.

import '../../core/cart.dart';
import '../../core/local_store.dart';
import '../../core/models.dart';
import '../../core/sync_service.dart';
import '../debts/debts_repository.dart';
import '../pos/pos_service.dart';
import '../products/products_repository.dart';

class OrderResult {
  const OrderResult.ok(this.order, this.items) : error = null;
  const OrderResult.error(this.error)
      : order = null,
        items = const [];
  final CustomerOrder? order;
  final List<OrderItem> items;
  final String? error;
  bool get isOk => error == null;
}

class OrderStatusResult {
  const OrderStatusResult.ok(this.order) : error = null;
  const OrderStatusResult.error(this.error) : order = null;
  final CustomerOrder? order;
  final String? error;
  bool get isOk => error == null;
}

class OrdersService {
  OrdersService({
    LocalStore? store,
    SyncService? sync,
    PosService? pos,
    ProductsRepository? products,
  })  : _store = store ?? LocalStore.instance,
        _sync = sync ?? SyncService(store: store ?? LocalStore.instance),
        _pos = pos ??
            PosService(
              store: store ?? LocalStore.instance,
              sync: sync ?? SyncService(store: store ?? LocalStore.instance),
            ),
        _products = products ??
            ProductsRepository(
              store: store ?? LocalStore.instance,
              sync: sync ?? SyncService(store: store ?? LocalStore.instance),
            );

  final LocalStore _store;
  final SyncService _sync;
  final PosService _pos;
  final ProductsRepository _products;

  /// كل الطلبات المحلية (للمالك)، الأحدث أولاً.
  List<CustomerOrder> listOrders() {
    final orders = _store
        .readAll(Boxes.orders)
        .map(CustomerOrder.fromMap)
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return orders;
  }

  /// طلبات زبون برقم جواله (لـ «طلباتي»)، الأحدث أولاً.
  List<CustomerOrder> myOrders(String phone) {
    final clean = phone.trim();
    return listOrders()
        .where((o) => o.customerPhone.trim() == clean)
        .toList();
  }

  /// أصناف طلب من الصندوق المحلي.
  List<OrderItem> itemsOf(String orderId) => _store
      .readAll(Boxes.orderItems)
      .map(OrderItem.fromMap)
      .where((i) => i.orderId == orderId)
      .toList();

  /// ينشئ طلباً بحالة «قيد الانتظار» من السلة.
  /// التوصيل يحتاج عنواناً؛ والمخزون يُتحقق محلياً قبل الحفظ
  /// (بلا خصم هنا — الخصم عند تأكيد المالك).
  /// لا طلب قبل موافقة المالك على انضمام الزبون (ترحيل 0005)؛
  /// وقاعدة البيانات ترفض الطلب أيضاً من زبون غير موافق عليه
  /// حتى لو تجاوز أحدهم واجهة التطبيق.
  Future<OrderResult> createOrder({
    required Customer customer,
    required Cart cart,
    required OrderMethod method,
    String address = '',
  }) async {
    if (!customer.isApproved) {
      return const OrderResult.error(
        'بانتظار موافقة صاحب الدكان على حسابك — لا يمكنك الطلب بعد',
      );
    }
    if (cart.isEmpty) {
      return const OrderResult.error('السلة فارغة — أضف منتجات أولاً');
    }
    if (method == OrderMethod.delivery && address.trim().isEmpty) {
      return const OrderResult.error('التوصيل يحتاج عنواناً — أدخل عنوانك');
    }
    for (final line in cart.lines) {
      final current = _products.findById(line.product.id);
      if (current == null) {
        return OrderResult.error('المنتج «${line.product.name}» غير موجود');
      }
      if (line.qty > current.stock) {
        return OrderResult.error(
          'الكمية المطلوبة من «${current.name}» أكبر من المخزون المتاح',
        );
      }
    }
    final order = CustomerOrder(
      id: _store.newId(),
      customerId: customer.id,
      customerName: customer.name,
      customerPhone: customer.phone,
      method: method,
      address: address.trim(),
      status: OrderStatus.pending,
      totalYer: cart.total,
      // (المرحلة 8) الطلب في دكان الزبون فقط؛ وقاعدة البيانات
      // ترفضه أيضاً إن لم يكن الزبون موافقاً عليه في ذلك الدكان.
      shopId: customer.shopId,
    );
    await _store.orders.put(order.id, order.toMap());
    await _sync.recordAndTry(Boxes.orders, order.id, 'upsert');
    final items = <OrderItem>[];
    for (final line in cart.lines) {
      final item = OrderItem(
        id: _store.newId(),
        orderId: order.id,
        productId: line.product.id,
        qty: line.qty,
        priceSnapshot: line.product.priceYer,
      );
      items.add(item);
      await _store.orderItems.put(item.id, item.toMap());
      await _sync.recordAndTry(Boxes.orderItems, item.id, 'upsert');
    }
    return OrderResult.ok(order, items);
  }

  /// ينقل طلباً إلى حالة جديدة مسموحة (انظر OrderStatus.allowedNext).
  /// عند التأكيد: توصيل/استلام يخصم المخزون، والدين يُتمّ البيع
  /// الآجل (فاتورة + دين + خصم مخزون). وعند الإلغاء بعد التأكيد
  /// يُرجع المخزون المخصوم.
  Future<OrderStatusResult> setStatus(
    CustomerOrder order,
    OrderStatus next,
  ) async {
    if (!order.status.allowedNext.contains(next)) {
      return OrderStatusResult.error(
        'لا يمكن نقل الطلب من «${order.status.label}» '
        'إلى «${next.label}»',
      );
    }
    if (next == OrderStatus.confirmed) {
      final error = await _fulfill(order);
      if (error != null) return OrderStatusResult.error(error);
    } else if (next == OrderStatus.cancelled &&
        (order.status == OrderStatus.confirmed ||
            order.status == OrderStatus.ready)) {
      await _restoreStock(order);
    }
    final updated = order.copyWith(status: next);
    await _store.orders.put(updated.id, updated.toMap());
    await _sync.recordAndTry(Boxes.orders, updated.id, 'upsert');
    return OrderStatusResult.ok(updated);
  }

  /// تنفيذ التأكيد: الدين عبر البيع الآجل، وغيره بخصم المخزون.
  /// يعيد رسالة خطأ أو null عند النجاح.
  Future<String?> _fulfill(CustomerOrder order) async {
    if (order.method == OrderMethod.credit) {
      return _fulfillCreditOrder(order);
    }
    return _deductStock(order);
  }

  /// يتمّ البيع الآجل على جهاز المالك: فاتورة آجلة + دين في الدفتر
  /// + خصم مخزون، بالمسار الحالي (PosService.checkout).
  /// الزبون بسجله المحلي على جهاز المالك (بالبحث برقم الجوال)؛
  /// وإن لم يوجد أُنشئ سجل دفتر بلا حساب دخول.
  Future<String?> _fulfillCreditOrder(CustomerOrder order) async {
    var customer = _findCustomerByPhone(order.customerPhone);
    if (customer == null) {
      customer = Customer(
        id: _store.newId(),
        name: order.customerName,
        phone: order.customerPhone,
      );
      await _store.customers.put(customer.id, customer.toMap());
      await _sync.recordAndTry(Boxes.customers, customer.id, 'upsert');
    }
    final cart = Cart();
    for (final item in itemsOf(order.id)) {
      final product = _products.findById(item.productId);
      if (product == null) {
        return 'المنتج غير موجود';
      }
      final added = cart.add(product, qty: item.qty);
      if (!added.isOk) return added.error;
    }
    final checkout = await _pos.checkout(
      cart: cart,
      type: SaleType.credit,
      customerId: customer.id,
    );
    if (!checkout.isOk) return checkout.error;
    return null;
  }

  /// يخصم مخزون أصناف الطلب (بعد التحقق من كفايته أولاً).
  /// يعيد رسالة خطأ أو null عند النجاح.
  Future<String?> _deductStock(CustomerOrder order) async {
    final updates = <Product>[];
    for (final item in itemsOf(order.id)) {
      final current = _products.findById(item.productId);
      if (current == null) return 'المنتج غير موجود';
      if (item.qty > current.stock) {
        return 'الكمية المطلوبة من «${current.name}» '
            'أكبر من المخزون المتاح';
      }
      updates.add(current.copyWith(stock: current.stock - item.qty));
    }
    for (final updated in updates) {
      await _store.products.put(updated.id, updated.toMap());
      await _sync.recordAndTry(Boxes.products, updated.id, 'upsert');
    }
    return null;
  }

  /// يرجع مخزون أصناف طلب أُلغي بعد تأكيده.
  Future<void> _restoreStock(CustomerOrder order) async {
    for (final item in itemsOf(order.id)) {
      final current = _products.findById(item.productId);
      if (current == null) continue;
      final updated =
          current.copyWith(stock: current.stock + item.qty);
      await _store.products.put(updated.id, updated.toMap());
      await _sync.recordAndTry(Boxes.products, updated.id, 'upsert');
    }
  }

  Customer? _findCustomerByPhone(String phone) {
    final clean = phone.trim();
    if (clean.isEmpty) return null;
    for (final customer in CustomersRepository(store: _store, sync: _sync)
        .listCustomers()) {
      if (customer.phone.trim() == clean) return customer;
    }
    return null;
  }
}
