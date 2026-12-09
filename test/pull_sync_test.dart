// اختبارات السحب (pull) والترحيل إلى معرّفات UUID — المرحلة 7.
// السحب يُختبر بلا شبكة عبر حقن دالة جلب محاكاة؛ ودفع الطابور
// نفسه لا يُختبر هنا لأنه يحتاج عميل Supabase حياً.

import 'dart:io';

import 'package:dukkan/core/local_store.dart';
import 'package:dukkan/core/models.dart';
import 'package:dukkan/core/sync_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

void main() {
  const ownerId = '11111111-2222-3333-4444-555555555555';
  const uuidPattern =
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$';

  group('newId — معرّفات UUID v4', () {
    test('يولّد معرّفاً بصيغة UUID v4 صالحة', () {
      final id = LocalStore.instance.newId();
      expect(RegExp(uuidPattern).hasMatch(id), isTrue, reason: id);
    });

    test('معرّفان متتاليان مختلفان', () {
      final a = LocalStore.instance.newId();
      final b = LocalStore.instance.newId();
      expect(a, isNot(b));
    });
  });

  group('pullAll', () {
    late Directory dir;

    setUp(() async {
      dir = await initTestStore();
    });

    tearDown(() async {
      await disposeTestStore(dir);
    });

    SyncService serviceWithFetcher(
      Future<List<Map<String, dynamic>>> Function(
        String,
        Map<String, dynamic>,
      ) fetcher, {
      String? Function()? shopOwnerIdProvider,
    }) =>
        SyncService(
          pullFetcher: fetcher,
          shopOwnerIdProvider: shopOwnerIdProvider,
        );

    test('يسحب الفئات والمنتجات إلى Hive', () async {
      final service = serviceWithFetcher((table, _) async {
        if (table == Boxes.categories) {
          return [
            {'id': 'cat-1', 'name': 'بقالة', 'sort_order': 0},
          ];
        }
        if (table == Boxes.products) {
          return [
            {
              'id': 'prod-1',
              'category_id': 'cat-1',
              'name': 'سكر',
              'price_yer': 500,
              'barcode': '',
              'unit': 'قطعة',
              'stock': 10,
              'low_stock_threshold': 2,
              'is_active': true,
              'image_path': 'https://example.com/sugar.png',
              'description': '',
              'cost_price': 400,
            },
          ];
        }
        return [];
      });
      final result = await service.pullAll();
      expect(result.configured, isTrue);
      expect(result.categories, 1);
      expect(result.products, 1);
      expect(result.total, 2);
      final categories = LocalStore.instance
          .readAll(Boxes.categories)
          .map(Category.fromMap)
          .toList();
      expect(categories.single.name, 'بقالة');
      final products = LocalStore.instance
          .readAll(Boxes.products)
          .map(Product.fromMap)
          .toList();
      expect(products.single.name, 'سكر');
      expect(products.single.imagePath, 'https://example.com/sugar.png');
    });

    test('بلا ربط وبلا جالب يعيد غير مهيأ وصفراً دون مسّ البيانات', () async {
      await LocalStore.instance.products.put('local-1', {
        'id': 'local-1',
        'category_id': '',
        'name': 'ملح محلي',
        'price_yer': 100,
        'stock': 5,
      });
      final service = SyncService();
      final result = await service.pullAll();
      expect(result.configured, isFalse);
      expect(result.total, 0);
      expect(LocalStore.instance.products.length, 1);
    });

    test('فشل الجلب لا يرمي ولا يمسّ البيانات المحلية', () async {
      await LocalStore.instance.products.put('local-1', {
        'id': 'local-1',
        'category_id': '',
        'name': 'ملح محلي',
        'price_yer': 100,
        'stock': 5,
      });
      final service = serviceWithFetcher(
        (_, _) async => throw Exception('بلا شبكة'),
      );
      final result = await service.pullAll();
      expect(result.total, 0);
      expect(
        Product.fromMap(
          Map<String, dynamic>.from(
            LocalStore.instance.products.get('local-1') as Map,
          ),
        ).name,
        'ملح محلي',
      );
    });

    test('لا يسحب جدول الزبائن أبداً ولا يمسّ PIN المحلي', () async {
      await LocalStore.instance.customers.put('cust-1', {
        'id': 'cust-1',
        'name': 'أحمد',
        'phone': '777000111',
        'pin_hash': 'pbkdf2\$100000\$abc\$def',
        'pin_salt': 'abc',
        'is_active': true,
      });
      final calledTables = <String>[];
      final service = serviceWithFetcher((table, _) async {
        calledTables.add(table);
        if (table == Boxes.products) {
          return [
            {
              'id': 'prod-1',
              'category_id': '',
              'name': 'سكر',
              'price_yer': 500,
              'stock': 3,
            },
          ];
        }
        return [];
      });
      await service.pullAll();
      expect(calledTables, isNot(contains(Boxes.customers)));
      final customer = Customer.fromMap(
        Map<String, dynamic>.from(
          LocalStore.instance.customers.get('cust-1') as Map,
        ),
      );
      expect(customer.pinHash, 'pbkdf2\$100000\$abc\$def');
      expect(customer.pinSalt, 'abc');
    });

    test('يحفظ معرّف مالك الدكان من الكتالوج المسحوب', () async {
      final service = serviceWithFetcher((table, _) async {
        if (table == Boxes.products) {
          return [
            {
              'id': 'prod-1',
              'category_id': '',
              'name': 'سكر',
              'price_yer': 500,
              'stock': 3,
              'owner_id': ownerId,
            },
          ];
        }
        return [];
      });
      await service.pullAll();
      expect(
        LocalStore.instance.session.get('catalog_owner_id'),
        ownerId,
      );
    });

    test('يتخطى الصفوف بلا معرّف ويكتب فوق الصف نفسه بمعرّفه', () async {
      await LocalStore.instance.products.put('prod-1', {
        'id': 'prod-1',
        'category_id': '',
        'name': 'سكر قديم',
        'price_yer': 400,
        'stock': 1,
      });
      final service = serviceWithFetcher((table, _) async {
        if (table == Boxes.products) {
          return [
            {'name': 'بلا معرّف', 'price_yer': 1},
            {
              'id': 'prod-1',
              'category_id': '',
              'name': 'سكر جديد',
              'price_yer': 500,
              'stock': 9,
            },
          ];
        }
        return [];
      });
      final result = await service.pullAll();
      expect(result.products, 1);
      final product = Product.fromMap(
        Map<String, dynamic>.from(
          LocalStore.instance.products.get('prod-1') as Map,
        ),
      );
      expect(product.name, 'سكر جديد');
      expect(product.priceYer, 500);
    });

    test('جهاز المالك يسحب كل الطلبات وأصنافها', () async {
      final called = <String, Map<String, dynamic>>{};
      final service = serviceWithFetcher(
        (table, filters) async {
          called[table] = filters;
          if (table == Boxes.orders) {
            return [
              {
                'id': 'ord-1',
                'customer_name': 'أحمد',
                'customer_phone': '777000111',
                'method': 'delivery',
                'address': 'شارع حدة',
                'status': 'pending',
                'total_yer': 1500,
                'created_at': '2026-12-09T10:00:00.000',
              },
            ];
          }
          if (table == Boxes.orderItems) {
            return [
              {
                'id': 'item-1',
                'order_id': 'ord-1',
                'product_id': 'prod-1',
                'qty': 2,
                'price_snapshot': 750,
              },
            ];
          }
          return [];
        },
        shopOwnerIdProvider: () => ownerId,
      );
      final result = await service.pullAll();
      expect(result.orders, 1);
      expect(result.orderItems, 1);
      expect(called[Boxes.orders], isEmpty);
      expect(
        (called[Boxes.orderItems]!['order_id'] as List).single,
        'ord-1',
      );
      final order = CustomerOrder.fromMap(
        Map<String, dynamic>.from(
          LocalStore.instance.orders.get('ord-1') as Map,
        ),
      );
      expect(order.customerName, 'أحمد');
      expect(order.method, OrderMethod.delivery);
      expect(order.status, OrderStatus.pending);
    });

    test('جهاز الزبون يسحب طلباته فقط بفلترة رقم جواله', () async {
      final called = <String, Map<String, dynamic>>{};
      final service = serviceWithFetcher((table, filters) async {
        called[table] = filters;
        if (table == Boxes.orders) {
          return [
            {
              'id': 'ord-9',
              'customer_name': 'أحمد',
              'customer_phone': '777000111',
              'method': 'pickup',
              'address': '',
              'status': 'confirmed',
              'total_yer': 800,
              'created_at': '2026-12-09T11:00:00.000',
            },
          ];
        }
        return [];
      });
      final result = await service.pullAll(customerPhone: '777000111');
      expect(result.orders, 1);
      expect(called[Boxes.orders], {'customer_phone': '777000111'});
      expect(
        LocalStore.instance.orders.containsKey('ord-9'),
        isTrue,
      );
    });

    test('بلا مالك وبلا جوال زبون لا يسحب أي طلب', () async {
      final calledTables = <String>[];
      final service = serviceWithFetcher((table, _) async {
        calledTables.add(table);
        return [];
      });
      final result = await service.pullAll();
      expect(result.orders, 0);
      expect(calledTables, isNot(contains(Boxes.orders)));
    });
  });

  group('CustomerOrder — نماذج الطلبات', () {
    test('انتقالات الحالة المسموحة', () {
      expect(
        OrderStatus.pending.allowedNext,
        [OrderStatus.confirmed, OrderStatus.cancelled],
      );
      expect(
        OrderStatus.confirmed.allowedNext,
        [OrderStatus.ready, OrderStatus.cancelled],
      );
      expect(
        OrderStatus.ready.allowedNext,
        [OrderStatus.delivered, OrderStatus.cancelled],
      );
      expect(OrderStatus.delivered.allowedNext, isEmpty);
      expect(OrderStatus.cancelled.allowedNext, isEmpty);
      expect(OrderStatus.delivered.isTerminal, isTrue);
      expect(OrderStatus.pending.isTerminal, isFalse);
    });

    test('تحويل من/إلى خريطة يحفظ كل الحقول', () {
      final order = CustomerOrder(
        id: 'ord-1',
        customerId: 'cust-1',
        customerName: 'أحمد',
        customerPhone: '777000111',
        method: OrderMethod.delivery,
        address: 'شارع حدة',
        status: OrderStatus.pending,
        totalYer: 1500,
      );
      final restored = CustomerOrder.fromMap(order.toMap());
      expect(restored.id, 'ord-1');
      expect(restored.customerId, 'cust-1');
      expect(restored.method, OrderMethod.delivery);
      expect(restored.address, 'شارع حدة');
      expect(restored.status, OrderStatus.pending);
      expect(restored.totalYer, 1500);
      expect(OrderMethodX.fromValue('pickup'), OrderMethod.pickup);
      expect(OrderMethod.delivery.label, contains('كاش'));
    });
  });
}
