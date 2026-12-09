// اختبارات خدمة طلبات الزبائن — المرحلة 7.
// إنشاء الطلب بكل طريقة، انتقالات الحالة، خصم/إرجاع المخزون،
// والبيع الآجل عند تأكيد طلب الدين.

import 'dart:io';

import 'package:dukkan/core/cart.dart';
import 'package:dukkan/core/local_store.dart';
import 'package:dukkan/core/models.dart';
import 'package:dukkan/features/debts/debts_repository.dart';
import 'package:dukkan/features/orders/orders_service.dart';
import 'package:dukkan/features/products/products_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

void main() {
  late Directory dir;
  late OrdersService orders;
  late Customer customer;
  late Product sugar;
  late Product rice;

  Future<void> seedCatalog() async {
    final repo = ProductsRepository();
    sugar = Product(
      id: LocalStore.instance.newId(),
      categoryId: '',
      name: 'سكر',
      priceYer: 1000,
      stock: 5,
    );
    rice = Product(
      id: LocalStore.instance.newId(),
      categoryId: '',
      name: 'رز',
      priceYer: 2000,
      stock: 2,
    );
    await repo.addProduct(sugar);
    await repo.addProduct(rice);
    customer = Customer(
      id: LocalStore.instance.newId(),
      name: 'أحمد',
      phone: '777000111',
    );
    await CustomersRepository().addCustomer(customer);
  }

  Cart cartWithSugar({double qty = 1}) {
    final cart = Cart();
    final added = cart.add(sugar, qty: qty);
    expect(added.isOk, isTrue);
    return cart;
  }

  setUp(() async {
    dir = await initTestStore();
    orders = OrdersService();
    await seedCatalog();
  });

  tearDown(() async {
    await disposeTestStore(dir);
  });

  group('createOrder', () {
    test('طلب التوصيل يُنشأ قيد الانتظار مع عنوانه وأصنافه', () async {
      final result = await orders.createOrder(
        customer: customer,
        cart: cartWithSugar(qty: 2),
        method: OrderMethod.delivery,
        address: 'شارع حدة',
      );
      expect(result.isOk, isTrue);
      final order = result.order!;
      expect(order.status, OrderStatus.pending);
      expect(order.method, OrderMethod.delivery);
      expect(order.address, 'شارع حدة');
      expect(order.totalYer, 2000);
      expect(order.customerPhone, '777000111');
      expect(result.items.single.qty, 2);
      expect(result.items.single.priceSnapshot, 1000);
      // المخزون لا يُخصم عند الإنشاء.
      expect(
        ProductsRepository().findById(sugar.id)!.stock,
        5,
      );
      // الطلب وأصنافه في الطابور للدفع إلى Supabase.
      expect(LocalStore.instance.syncQueue.length, greaterThanOrEqualTo(2));
    });

    test('طلب الاستلام بلا عنوان مقبول', () async {
      final result = await orders.createOrder(
        customer: customer,
        cart: cartWithSugar(),
        method: OrderMethod.pickup,
      );
      expect(result.isOk, isTrue);
      expect(result.order!.method, OrderMethod.pickup);
      expect(result.order!.address, isEmpty);
    });

    test('طلب التوصيل بلا عنوان مرفوض', () async {
      final result = await orders.createOrder(
        customer: customer,
        cart: cartWithSugar(),
        method: OrderMethod.delivery,
        address: '   ',
      );
      expect(result.isOk, isFalse);
      expect(result.error, contains('عنوان'));
      expect(LocalStore.instance.orders.isEmpty, isTrue);
    });

    test('السلة الفارغة مرفوضة', () async {
      final result = await orders.createOrder(
        customer: customer,
        cart: Cart(),
        method: OrderMethod.pickup,
      );
      expect(result.isOk, isFalse);
    });

    test('الكمية فوق المخزون مرفوضة عند الإنشاء', () async {
      final cart = Cart();
      // السلة نفسها ترفض فوق المخزون، فيُبنى الطلب من منتج
      // ناقص المخزون بعد الإضافة (عدّل المخزون بعدها).
      final added = cart.add(rice, qty: 2);
      expect(added.isOk, isTrue);
      final repo = ProductsRepository();
      await repo.updateProduct(rice.copyWith(stock: 1));
      final result = await orders.createOrder(
        customer: customer,
        cart: cart,
        method: OrderMethod.pickup,
      );
      expect(result.isOk, isFalse);
      expect(result.error, contains('المخزون'));
    });

    test('طلب الدين يُنشأ قيد الانتظار ولا يسجّل ديناً قبل التأكيد',
        () async {
      final result = await orders.createOrder(
        customer: customer,
        cart: cartWithSugar(),
        method: OrderMethod.credit,
      );
      expect(result.isOk, isTrue);
      expect(result.order!.status, OrderStatus.pending);
      expect(DebtsService().balanceOf(customer.id), 0);
    });
  });

  group('setStatus — انتقالات الحالة والمخزون', () {
    late CustomerOrder deliveryOrder;

    setUp(() async {
      final result = await orders.createOrder(
        customer: customer,
        cart: cartWithSugar(qty: 2),
        method: OrderMethod.delivery,
        address: 'شارع حدة',
      );
      deliveryOrder = result.order!;
    });

    test('التأكيد يخصم المخزون', () async {
      final result = await orders.setStatus(
        deliveryOrder,
        OrderStatus.confirmed,
      );
      expect(result.isOk, isTrue);
      expect(result.order!.status, OrderStatus.confirmed);
      expect(ProductsRepository().findById(sugar.id)!.stock, 3);
    });

    test('الإلغاء بعد التأكيد يرجع المخزون', () async {
      final confirmed = await orders.setStatus(
        deliveryOrder,
        OrderStatus.confirmed,
      );
      expect(confirmed.isOk, isTrue);
      expect(ProductsRepository().findById(sugar.id)!.stock, 3);
      final cancelled = await orders.setStatus(
        confirmed.order!,
        OrderStatus.cancelled,
      );
      expect(cancelled.isOk, isTrue);
      expect(ProductsRepository().findById(sugar.id)!.stock, 5);
    });

    test('الإلغاء من قيد الانتظار لا يمسّ المخزون', () async {
      final result = await orders.setStatus(
        deliveryOrder,
        OrderStatus.cancelled,
      );
      expect(result.isOk, isTrue);
      expect(ProductsRepository().findById(sugar.id)!.stock, 5);
    });

    test('التأكيد مرتين مرفوض، والانتقالات غير المسموحة مرفوضة',
        () async {
      final confirmed = await orders.setStatus(
        deliveryOrder,
        OrderStatus.confirmed,
      );
      expect(confirmed.isOk, isTrue);
      final again = await orders.setStatus(
        confirmed.order!,
        OrderStatus.confirmed,
      );
      expect(again.isOk, isFalse);
      final backward = await orders.setStatus(
        confirmed.order!,
        OrderStatus.pending,
      );
      expect(backward.isOk, isFalse);
    });

    test('جاهز ثم تم التوصيل انتقالات صحيحة', () async {
      var current = deliveryOrder;
      for (final next in [
        OrderStatus.confirmed,
        OrderStatus.ready,
        OrderStatus.delivered,
      ]) {
        final result = await orders.setStatus(current, next);
        expect(result.isOk, isTrue, reason: 'إلى $next');
        current = result.order!;
      }
      expect(current.status, OrderStatus.delivered);
      // الحالة النهائية لا تنتقل بعدها.
      final after = await orders.setStatus(
        current,
        OrderStatus.cancelled,
      );
      expect(after.isOk, isFalse);
    });

    test('التأكيد يفشل إن نقص المخزون بعده', () async {
      final repo = ProductsRepository();
      await repo.updateProduct(sugar.copyWith(stock: 1));
      final result = await orders.setStatus(
        deliveryOrder,
        OrderStatus.confirmed,
      );
      expect(result.isOk, isFalse);
      expect(result.error, contains('المخزون'));
      expect(ProductsRepository().findById(sugar.id)!.stock, 1);
    });
  });

  group('setStatus — طلب الدين', () {
    test('تأكيد طلب الدين يسجّل فاتورة آجلة وديناً ويخصم المخزون',
        () async {
      final created = await orders.createOrder(
        customer: customer,
        cart: cartWithSugar(qty: 2),
        method: OrderMethod.credit,
      );
      expect(created.isOk, isTrue);
      final confirmed = await orders.setStatus(
        created.order!,
        OrderStatus.confirmed,
      );
      expect(confirmed.isOk, isTrue);
      expect(ProductsRepository().findById(sugar.id)!.stock, 3);
      expect(DebtsService().balanceOf(customer.id), 2000);
      final sales = LocalStore.instance
          .readAll(Boxes.sales)
          .map(Sale.fromMap)
          .where((s) => s.customerId == customer.id)
          .toList();
      expect(sales.single.type, SaleType.credit);
      expect(sales.single.totalYer, 2000);
    });

    test('تأكيد طلب دين لزبون غير مسجّل محلياً ينشئ سجل دفتر له',
        () async {
      final stranger = Customer(
        id: LocalStore.instance.newId(),
        name: 'غريب',
        phone: '733000999',
      );
      final created = await orders.createOrder(
        customer: stranger,
        cart: cartWithSugar(),
        method: OrderMethod.credit,
      );
      expect(created.isOk, isTrue);
      final confirmed = await orders.setStatus(
        created.order!,
        OrderStatus.confirmed,
      );
      expect(confirmed.isOk, isTrue);
      final found = CustomersRepository()
          .listCustomers()
          .where((c) => c.phone == '733000999')
          .toList();
      expect(found.single.name, 'غريب');
      expect(DebtsService().balanceOf(found.single.id), 1000);
    });
  });

  group('myOrders', () {
    test('تعيد طلبات رقم الجوال فقط، الأحدث أولاً', () async {
      await orders.createOrder(
        customer: customer,
        cart: cartWithSugar(),
        method: OrderMethod.pickup,
      );
      final other = Customer(
        id: LocalStore.instance.newId(),
        name: 'محمد',
        phone: '711000222',
      );
      await orders.createOrder(
        customer: other,
        cart: cartWithSugar(),
        method: OrderMethod.pickup,
      );
      final mine = orders.myOrders('777000111');
      expect(mine.length, 1);
      expect(mine.single.customerName, 'أحمد');
      expect(orders.myOrders('711000222').single.customerName, 'محمد');
      expect(orders.listOrders().length, 2);
    });
  });
}
