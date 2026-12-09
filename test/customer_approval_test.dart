// اختبارات موافقة المالك على الزبائن المسجّلين ذاتياً — ترحيل 0005.
// الفحص عبر دالة check_customer_approval (محقونة في الاختبارات)،
// وقائمة طلبات الانضمام، والموافقة والرفض، ومنع الطلب قبل الموافقة.

import 'dart:io';

import 'package:dukkan/core/cart.dart';
import 'package:dukkan/core/customer_approval.dart';
import 'package:dukkan/core/customer_auth.dart';
import 'package:dukkan/core/local_store.dart';
import 'package:dukkan/core/models.dart';
import 'package:dukkan/core/sync_service.dart';
import 'package:dukkan/features/debts/debts_repository.dart';
import 'package:dukkan/features/orders/orders_service.dart';
import 'package:dukkan/features/products/products_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await initTestStore();
  });

  tearDown(() async {
    CustomerAuthService.instance.currentCustomer.value = null;
    await disposeTestStore(dir);
  });

  Customer storedCustomer(String id) => Customer.fromMap(
        Map<String, dynamic>.from(
          LocalStore.instance.customers.get(id) as Map,
        ),
      );

  Customer pendingCustomer({String phone = '777000111'}) => Customer(
        id: LocalStore.instance.newId(),
        name: 'أحمد',
        phone: phone,
        pinHash: 'x',
        pinSalt: 'y',
        isApproved: false,
      );

  Future<Customer> savePending({String phone = '777000111'}) async {
    final customer = pendingCustomer(phone: phone);
    await LocalStore.instance.customers.put(customer.id, customer.toMap());
    return customer;
  }

  group('Customer.isApproved', () {
    test('الصفوف القديمة بلا المفتاح تُقرأ موافقاً عليها', () {
      final legacy = Customer.fromMap({
        'id': 'c-legacy',
        'name': 'قديم',
        'phone': '777000999',
      });
      expect(legacy.isApproved, isTrue);
      expect(legacy.createdAt, isNotNull);
    });

    test('toMap/fromMap يحفظان الموافقة وتاريخ التسجيل', () {
      final customer = Customer(
        id: 'c1',
        name: 'أحمد',
        phone: '777000111',
        isApproved: false,
        createdAt: DateTime(2026, 1, 2, 3, 4, 5),
      );
      final roundTrip = Customer.fromMap(customer.toMap());
      expect(roundTrip.isApproved, isFalse);
      expect(roundTrip.createdAt, DateTime(2026, 1, 2, 3, 4, 5));
    });

    test('التسجيل الذاتي ينشئ زبوناً غير موافق عليه', () async {
      final result = await CustomerAuthService().registerSelf(
        name: 'أحمد',
        phone: '777000111',
        pin: '123456',
      );
      expect(result.isOk, isTrue);
      expect(result.customer!.isApproved, isFalse);
      expect(result.customer!.hasAccount, isTrue);
    });
  });

  group('checkApproval', () {
    test('الموافقة من الخادم تحدّث القيمة المحلية إلى موافق', () async {
      final customer = await savePending();
      final service = CustomerApprovalService(
        approvalChecker: (_, _) async => true,
      );
      expect(await service.checkApproval(customer), isTrue);
      expect(storedCustomer(customer.id).isApproved, isTrue);
    });

    test('عدم الموافقة من الخادم يبقي القيمة المحلية غير موافق', () async {
      final customer = await savePending();
      final service = CustomerApprovalService(
        approvalChecker: (_, _) async => false,
      );
      expect(await service.checkApproval(customer), isFalse);
      expect(storedCustomer(customer.id).isApproved, isFalse);
    });

    test('فشل الفحص يعود إلى القيمة المحلية', () async {
      final pending = await savePending();
      final failing = CustomerApprovalService(
        approvalChecker: (_, _) async => throw Exception('بلا اتصال'),
      );
      expect(await failing.checkApproval(pending), isFalse);
      // والموافق عليه محلياً يبقى موافقاً عند فشل الفحص.
      final approved = Customer(
        id: LocalStore.instance.newId(),
        name: 'موافق',
        phone: '777000222',
      );
      await LocalStore.instance.customers.put(
        approved.id,
        approved.toMap(),
      );
      expect(await failing.checkApproval(approved), isTrue);
    });

    test('بلا ربط يعيد القيمة المحلية دون استدعاء الخادم', () async {
      final customer = await savePending();
      expect(
        await CustomerApprovalService().checkApproval(customer),
        isFalse,
      );
    });

    test('refreshCurrentCustomer يحدّث الزبون الحالي بعد الموافقة',
        () async {
      final customer = await savePending();
      CustomerAuthService.instance.currentCustomer.value = customer;
      final service = CustomerApprovalService(
        approvalChecker: (_, _) async => true,
      );
      await service.checkApproval(customer);
      await CustomerAuthService.instance.refreshCurrentCustomer();
      expect(
        CustomerAuthService.instance.customer?.isApproved,
        isTrue,
      );
    });
  });

  group('pendingRequests', () {
    test('تجمع المحلي والسحابة بلا تكرار ومرتبة بالأقدم', () async {
      final local = await savePending(phone: '777000111');
      final remoteRows = <Map<String, dynamic>>[
        {
          'id': LocalStore.instance.newId(),
          'name': 'محمد',
          'phone': '777000222',
          'is_approved': false,
          'created_at': DateTime(2026, 1, 1).toIso8601String(),
        },
        // نسخة من المحلي نفسه (نفس المعرّف) — لا تكرر.
        local.toMap(),
        // موافق عليه أصلاً — يُستبعد من الطلبات.
        {
          'id': LocalStore.instance.newId(),
          'name': 'موافق',
          'phone': '777000333',
          'is_approved': true,
          'created_at': DateTime(2026, 1, 2).toIso8601String(),
        },
      ];
      final service = CustomerApprovalService(
        pendingFetcher: () async => remoteRows,
      );
      final requests = await service.pendingRequests();
      expect(
        requests.map((c) => c.phone),
        ['777000222', '777000111'],
      );
    });

    test('بلا ربط تعيد المحلي فقط', () async {
      await savePending(phone: '777000111');
      final requests =
          await CustomerApprovalService().pendingRequests();
      expect(requests.map((c) => c.phone), ['777000111']);
    });
  });

  group('approveRequest / rejectRequest بلا ربط', () {
    test('الموافقة تفعّل الزبون محلياً وتسجّل مزامنة بلا PIN', () async {
      final customer = await savePending();
      final result =
          await CustomerApprovalService().approveRequest(customer);
      expect(result.isOk, isTrue);
      expect(result.customer!.isApproved, isTrue);
      expect(storedCustomer(customer.id).isApproved, isTrue);
      expect(LocalStore.instance.syncQueue.isNotEmpty, isTrue);
      final payload = sanitizeRowForSync(
        Boxes.customers,
        storedCustomer(customer.id).toMap(),
        null,
      );
      expect(payload['is_approved'], isTrue);
      expect(payload.containsKey('pin_hash'), isFalse);
      expect(payload.containsKey('pin_salt'), isFalse);
    });

    test('الموافقة على موافق عليه أصلاً تعيد نجاحاً بلا تغيير', () async {
      final customer = Customer(
        id: LocalStore.instance.newId(),
        name: 'موافق',
        phone: '777000222',
      );
      await LocalStore.instance.customers.put(
        customer.id,
        customer.toMap(),
      );
      final result =
          await CustomerApprovalService().approveRequest(customer);
      expect(result.isOk, isTrue);
      expect(LocalStore.instance.syncQueue.isEmpty, isTrue);
    });

    test('الرفض يحذف الطلب محلياً ويسجّل حذفاً معلقاً', () async {
      final customer = await savePending();
      final result =
          await CustomerApprovalService().rejectRequest(customer);
      expect(result.isOk, isTrue);
      expect(LocalStore.instance.customers.get(customer.id), isNull);
      expect(LocalStore.instance.syncQueue.isNotEmpty, isTrue);
    });
  });

  group('منع الطلب قبل الموافقة', () {
    late Product sugar;

    setUp(() async {
      sugar = Product(
        id: LocalStore.instance.newId(),
        categoryId: '',
        name: 'سكر',
        priceYer: 1000,
        stock: 5,
      );
      await ProductsRepository().addProduct(sugar);
    });

    Cart cartWithSugar() {
      final cart = Cart();
      final added = cart.add(sugar);
      expect(added.isOk, isTrue);
      return cart;
    }

    test('إنشاء الطلب مرفوض قبل موافقة المالك', () async {
      final customer = await savePending();
      final result = await OrdersService().createOrder(
        customer: customer,
        cart: cartWithSugar(),
        method: OrderMethod.pickup,
      );
      expect(result.isOk, isFalse);
      expect(result.error, contains('موافقة'));
      expect(LocalStore.instance.orders.isEmpty, isTrue);
    });

    test('إنشاء الطلب مسموح بعد الموافقة', () async {
      final customer = Customer(
        id: LocalStore.instance.newId(),
        name: 'أحمد',
        phone: '777000111',
      );
      await CustomersRepository().addCustomer(customer);
      final result = await OrdersService().createOrder(
        customer: customer,
        cart: cartWithSugar(),
        method: OrderMethod.pickup,
      );
      expect(result.isOk, isTrue);
      expect(result.order!.status, OrderStatus.pending);
    });
  });
}
