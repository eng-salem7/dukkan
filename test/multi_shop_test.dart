// اختبارات الدكاكين المتعددة — المرحلة 8 (ترحيل 0006).
// رمز الدكان وسحب كتالوج دكان واحد فقط، وعزل دكان عن آخر
// (منتجات/طلبات)، وتسجيل مالك جديد وطلب دكان وموافقة سالم،
// ورفض طلب في دكان آخر. كلها بلا شبكة عبر حقن الجالبات
// والفاحصات؛ ودوال SQL نفسها تُتحقق صياغتها بـ pglast
// (انظر docs/phase-8-multi-shop.md).

import 'dart:io';

import 'package:dukkan/app.dart';
import 'package:dukkan/core/auth_service.dart';
import 'package:dukkan/core/customer_approval.dart';
import 'package:dukkan/core/customer_auth.dart';
import 'package:dukkan/core/local_auth_store.dart';
import 'package:dukkan/core/local_store.dart';
import 'package:dukkan/core/models.dart';
import 'package:dukkan/core/shop_context.dart';
import 'package:dukkan/core/shop_service.dart';
import 'package:dukkan/core/sync_service.dart';
import 'package:dukkan/core/users.dart';
import 'package:dukkan/features/admin/shop_requests_screen.dart';
import 'package:dukkan/features/auth/auth_gate.dart';
import 'package:dukkan/features/auth/shop_code_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await initTestStore();
    ShopContext.instance.resetForTests();
    AuthService.instance.currentUser.value = null;
    CustomerAuthService.instance.currentCustomer.value = null;
  });

  tearDown(() async {
    ShopContext.instance.resetForTests();
    AuthService.instance.currentUser.value = null;
    CustomerAuthService.instance.currentCustomer.value = null;
    final auth = AuthService.instance;
    auth.modeOverride = null;
    auth.onlineCheckOverride = null;
    auth.supabaseSignInOverride = null;
    auth.supabaseSignUpOverride = null;
    auth.fetchProfileOverride = null;
    auth.myShopIdFetcherOverride = null;
    auth.clockOverride = null;
    await disposeTestStore(dir);
  });

  const shopA = 'aaaaaaaa-1111-4111-8111-111111111111';
  const shopB = 'bbbbbbbb-2222-4222-8222-222222222222';

  Map<String, dynamic> productRow({
    required String id,
    required String shopId,
    required String name,
    double price = 500,
  }) =>
      {
        'id': id,
        'category_id': 'cat-1',
        'name': name,
        'price_yer': price,
        'barcode': '',
        'unit': 'قطعة',
        'stock': 10,
        'low_stock_threshold': 2,
        'is_active': true,
        'image_path': '',
        'description': '',
        // بلا cost_price عمداً: دالة get_shop_catalog في الخادم
        // تستثنيه، فلا يصل سعر الشراء إلى أجهزة الزبائن أبداً.
        'shop_id': shopId,
      };

  group('ShopContext — رمز الدكان', () {
    test('يوحّد الرمز ويتحقق من صيغته', () {
      expect(normalizeShopCode(' dk-0002 '), 'DK-0002');
      expect(isValidShopCode('DK-0001'), isTrue);
      expect(isValidShopCode('dk-0001'), isTrue);
      expect(isValidShopCode('DK-1'), isFalse);
      expect(isValidShopCode('DK-00012'), isFalse);
      expect(isValidShopCode('ABC-0001'), isFalse);
      expect(isValidShopCode(''), isFalse);
    });

    test('يحفظ الرمز محلياً ويعيد قراءته ويمسحه', () async {
      expect(ShopContext.instance.shopCode, isNull);
      await ShopContext.instance.saveShopCode('dk-0002');
      expect(ShopContext.instance.shopCode, 'DK-0002');
      expect(ShopContext.instance.shopCodeNotifier.value, 'DK-0002');
      await ShopContext.instance.clearShopCode();
      expect(ShopContext.instance.shopCode, isNull);
    });

    test('مسح ذاكرة الدكان يزيل كتالوجه وطلباته عند تبديل الرمز',
        () async {
      await LocalStore.instance.products.put('p1', {
        'id': 'p1',
        'category_id': '',
        'name': 'سكر',
        'price_yer': 500,
        'stock': 5,
      });
      await LocalStore.instance.orders.put('o1', {
        'id': 'o1',
        'customer_name': 'أحمد',
        'customer_phone': '777000111',
        'method': 'pickup',
        'status': 'pending',
        'total_yer': 500,
        'created_at': DateTime(2026, 1, 1).toIso8601String(),
      });
      await ShopContext.instance.saveShopCode('DK-0001');
      await ShopContext.instance.clearShopCache();
      expect(LocalStore.instance.products.isEmpty, isTrue);
      expect(LocalStore.instance.orders.isEmpty, isTrue);
    });
  });

  group('النماذج — shop_id وShop', () {
    test('toMap/fromMap يحفظان shop_id للمنتج والزبون والطلب والفاتورة',
        () {
      final product = Product(
        id: 'p1',
        categoryId: 'c1',
        name: 'سكر',
        priceYer: 500,
        shopId: shopA,
      );
      expect(Product.fromMap(product.toMap()).shopId, shopA);
      final customer = Customer(
        id: 'cu1',
        name: 'أحمد',
        phone: '777000111',
        shopId: shopA,
      );
      expect(Customer.fromMap(customer.toMap()).shopId, shopA);
      final order = CustomerOrder(
        id: 'o1',
        customerName: 'أحمد',
        customerPhone: '777000111',
        method: OrderMethod.pickup,
        totalYer: 500,
        shopId: shopA,
      );
      expect(CustomerOrder.fromMap(order.toMap()).shopId, shopA);
      final sale = Sale(
        id: 's1',
        type: SaleType.cash,
        totalYer: 500,
        paidYer: 500,
        shopId: shopA,
      );
      expect(Sale.fromMap(sale.toMap()).shopId, shopA);
      final category = Category(id: 'c1', name: 'بقالة', shopId: shopA);
      expect(Category.fromMap(category.toMap()).shopId, shopA);
    });

    test('الصفوف القديمة بلا shop_id تُقرأ بمعرّف فارغ', () {
      final product = Product.fromMap({
        'id': 'p1',
        'category_id': '',
        'name': 'سكر',
        'price_yer': 500,
      });
      expect(product.shopId, '');
    });

    test('Shop: الحالات وعناوينها وتحويل الخريطة', () {
      expect(ShopStatusX.fromValue('approved'), ShopStatus.approved);
      expect(ShopStatusX.fromValue('rejected'), ShopStatus.rejected);
      expect(ShopStatusX.fromValue('pending'), ShopStatus.pending);
      expect(ShopStatusX.fromValue('غريب'), ShopStatus.pending);
      expect(ShopStatus.approved.label, 'معتمد');
      expect(ShopStatus.pending.label, 'بانتظار الموافقة');
      final shop = Shop(
        id: 'sh1',
        code: 'DK-0002',
        ownerId: 'owner-1',
        status: ShopStatus.pending,
        createdAt: DateTime(2026, 1, 2, 3, 4, 5),
      );
      final roundTrip = Shop.fromMap(shop.toMap());
      expect(roundTrip.code, 'DK-0002');
      expect(roundTrip.status, ShopStatus.pending);
      expect(roundTrip.createdAt, DateTime(2026, 1, 2, 3, 4, 5));
      expect(shop.copyWith(status: ShopStatus.approved).status,
          ShopStatus.approved);
    });

    test('AppUser: isAdmin في الخريطة وافتراضياً false', () {
      final user = AppUser.fromMap({
        'id': 'u1',
        'email': 'owner@dukkan.ye',
        'is_admin': true,
      });
      expect(user.isAdmin, isTrue);
      expect(AppUser.fromMap(user.toMap()).isAdmin, isTrue);
      expect(
        AppUser(id: 'u2', email: 'a@b.c').isAdmin,
        isFalse,
      );
    });
  });

  group('sanitizeRowForSync — ختم shop_id', () {
    test('يختم صفوف جداول الدكان ولا يكتب فوق معرّف موجود', () {
      final stamped = sanitizeRowForSync(
        Boxes.products,
        {'id': 'p1', 'name': 'سكر'},
        null,
        shopId: shopA,
      );
      expect(stamped['shop_id'], shopA);
      final kept = sanitizeRowForSync(
        Boxes.products,
        {'id': 'p1', 'name': 'سكر', 'shop_id': shopB},
        null,
        shopId: shopA,
      );
      expect(kept['shop_id'], shopB);
    });

    test('لا يختم بنود الفواتير ولا أصناف الطلبات (تتبع آباءها)',
        () {
      expect(
        sanitizeRowForSync(
          Boxes.saleItems,
          {'id': 'si1', 'sale_id': 's1'},
          null,
          shopId: shopA,
        ).containsKey('shop_id'),
        isFalse,
      );
      expect(
        sanitizeRowForSync(
          Boxes.orderItems,
          {'id': 'oi1', 'order_id': 'o1'},
          null,
          shopId: shopA,
        ).containsKey('shop_id'),
        isFalse,
      );
    });

    test('يختم الزبون بدكانه ويبقي PIN محلياً فقط', () {
      final payload = sanitizeRowForSync(
        Boxes.customers,
        {
          'id': 'c1',
          'name': 'أحمد',
          'phone': '777000111',
          'pin_hash': 'x',
          'pin_salt': 'y',
        },
        null,
        shopId: shopA,
      );
      expect(payload['shop_id'], shopA);
      expect(payload.containsKey('pin_hash'), isFalse);
      expect(payload.containsKey('pin_salt'), isFalse);
    });
  });

  group('pullAll بالرمز — كتالوج دكان واحد فقط', () {
    SyncService serviceWithCatalog(
      Future<Map<String, dynamic>> Function(String) catalogFetcher, {
      MyOrdersRpcFetcher? ordersFetcher,
    }) =>
        SyncService(
          catalogRpcFetcher: catalogFetcher,
          myOrdersRpcFetcher: ordersFetcher,
        );

    test('يسحب منتجات دكان واحد بلا cost_price', () async {
      var seenCode = '';
      final service = serviceWithCatalog((code) async {
        seenCode = code;
        return {
          'products': [
            productRow(id: 'p-a', shopId: shopA, name: 'سكر دكان أ'),
          ],
          'categories': [
            {'id': 'cat-1', 'name': 'بقالة', 'sort_order': 0},
          ],
        };
      });
      final result = await service.pullAll(shopCode: 'DK-0001');
      expect(seenCode, 'DK-0001');
      expect(result.configured, isTrue);
      expect(result.products, 1);
      expect(result.categories, 1);
      final products = LocalStore.instance
          .readAll(Boxes.products)
          .map(Product.fromMap)
          .toList();
      expect(products.single.name, 'سكر دكان أ');
      // سعر الشراء لا يصل أجهزة الزبائن أبداً.
      expect(products.single.costPrice, isNull);
    });

    test('عزل دكان عن آخر: سحب رمز ب يعيد منتجات ب فقط', () async {
      final catalogs = {
        'DK-0001': {
          'products': [
            productRow(id: 'p-a', shopId: shopA, name: 'سكر دكان أ'),
          ],
          'categories': <Map<String, dynamic>>[],
        },
        'DK-0002': {
          'products': [
            productRow(id: 'p-b', shopId: shopB, name: 'سكر دكان ب'),
          ],
          'categories': <Map<String, dynamic>>[],
        },
      };
      final service = serviceWithCatalog(
        (code) async => catalogs[code]!,
      );
      await service.pullAll(shopCode: 'DK-0001');
      expect(
        LocalStore.instance
            .readAll(Boxes.products)
            .map(Product.fromMap)
            .map((p) => p.name),
        ['سكر دكان أ'],
      );
      // تبديل الرمز يمسح ذاكرة الدكان السابق أولاً (كما في
      // شاشة الرمز)، ثم يسحب دكان ب وحده.
      await ShopContext.instance.clearShopCache();
      await service.pullAll(shopCode: 'DK-0002');
      final names = LocalStore.instance
          .readAll(Boxes.products)
          .map(Product.fromMap)
          .map((p) => p.name)
          .toList();
      expect(names, ['سكر دكان ب']);
    });

    test('طلباتي: جوال في دكان واحد فقط عبر RPC', () async {
      final service = serviceWithCatalog(
        (_) async => {
          'products': <Map<String, dynamic>>[],
          'categories': <Map<String, dynamic>>[],
        },
        ordersFetcher: (phone, code) async {
          // محاكاة الخادم: دكان ب بلا طلبات لهذا الجوال أصلاً.
          if (code == 'DK-0002') {
            return (orders: <Map<String, dynamic>>[], items: <Map<String, dynamic>>[]);
          }
          return (
            orders: [
              {
                'id': 'o-a',
                'customer_name': 'أحمد',
                'customer_phone': phone,
                'method': 'pickup',
                'status': 'pending',
                'total_yer': 500,
                'shop_id': shopA,
                'created_at': DateTime(2026, 1, 1).toIso8601String(),
              },
            ],
            items: [
              {
                'id': 'oi-a',
                'order_id': 'o-a',
                'product_id': 'p-a',
                'qty': 1,
                'price_snapshot': 500,
              },
            ],
          );
        },
      );
      final result = await service.pullAll(
        customerPhone: '777000111',
        shopCode: 'DK-0001',
      );
      expect(result.orders, 1);
      expect(result.orderItems, 1);
      expect(
        LocalStore.instance
            .readAll(Boxes.orders)
            .map(CustomerOrder.fromMap)
            .single
            .shopId,
        shopA,
      );
      // الدكان الآخر: لا طلبات لهذا الجوال فيه.
      await LocalStore.instance.orders.clear();
      await LocalStore.instance.orderItems.clear();
      final other = await service.pullAll(
        customerPhone: '777000111',
        shopCode: 'DK-0002',
      );
      expect(other.orders, 0);
      expect(LocalStore.instance.orders.isEmpty, isTrue);
    });

    test('فشل RPC يعود للمسار القديم بدل رمي استثناء', () async {
      await LocalStore.instance.products.put('local-1', {
        'id': 'local-1',
        'category_id': '',
        'name': 'ملح محلي',
        'price_yer': 100,
        'stock': 5,
      });
      final service = SyncService(
        pullFetcher: (table, _) async => [],
        catalogRpcFetcher: (_) async =>
            throw Exception('الدالة غير موجودة بعد'),
      );
      final result = await service.pullAll(shopCode: 'DK-0001');
      expect(result.configured, isTrue);
      // البيانات المحلية بقيت كما هي.
      expect(LocalStore.instance.products.length, 1);
    });
  });

  group('تسجيل الزبون والموافقة داخل الدكان', () {
    test('الجوال نفسه في دكان آخر زبون مختلف مسموح', () async {
      final first = await CustomerAuthService().registerSelf(
        name: 'أحمد',
        phone: '777000111',
        pin: '123456',
        shopId: shopA,
      );
      expect(first.isOk, isTrue);
      expect(first.customer!.shopId, shopA);
      final second = await CustomerAuthService().registerSelf(
        name: 'أحمد',
        phone: '777000111',
        pin: '123456',
        shopId: shopB,
      );
      expect(second.isOk, isTrue);
      expect(second.customer!.shopId, shopB);
    });

    test('تكرار الجوال في الدكان نفسه مرفوض', () async {
      final first = await CustomerAuthService().registerSelf(
        name: 'أحمد',
        phone: '777000111',
        pin: '123456',
        shopId: shopA,
      );
      expect(first.isOk, isTrue);
      final again = await CustomerAuthService().registerSelf(
        name: 'أحمد',
        phone: '777000111',
        pin: '123456',
        shopId: shopA,
      );
      expect(again.isOk, isFalse);
      expect(again.error, contains('هذا الجوال مسجّل في دكانك أصلاً'));
    });

    test('الموافقة في دكان لا تعبُر إلى دكان آخر', () async {
      // محاكاة الخادم: الجوال موافق عليه في دكان أ فقط.
      final service = CustomerApprovalService(
        approvalChecker: (phone, shopId) async =>
            phone == '777000111' && shopId == shopA,
      );
      final inA = Customer(
        id: LocalStore.instance.newId(),
        name: 'أحمد',
        phone: '777000111',
        isApproved: false,
        shopId: shopA,
      );
      final inB = Customer(
        id: LocalStore.instance.newId(),
        name: 'أحمد',
        phone: '777000111',
        isApproved: false,
        shopId: shopB,
      );
      expect(await service.checkApproval(inA), isTrue);
      expect(await service.checkApproval(inB), isFalse);
    });

    test('رفض طلب في دكان آخر لا يمسّ طلب دكاني', () async {
      final shops = <String, Shop>{
        'sh-a': Shop(
          id: 'sh-a',
          code: 'DK-0001',
          ownerId: 'owner-a',
          status: ShopStatus.pending,
        ),
        'sh-b': Shop(
          id: 'sh-b',
          code: 'DK-0002',
          ownerId: 'owner-b',
          status: ShopStatus.pending,
        ),
      };
      final service = ShopService(
        listFetcher: () async =>
            shops.values.map((s) => s.toMap()).toList(),
        statusUpdater: (id, status) async {
          shops[id] = shops[id]!.copyWith(status: status);
        },
      );
      final rejected = await service.setShopStatus(
        shops['sh-b']!,
        ShopStatus.rejected,
      );
      expect(rejected.isOk, isTrue);
      expect(rejected.shop!.status, ShopStatus.rejected);
      expect(shops['sh-a']!.status, ShopStatus.pending);
      expect(shops['sh-b']!.status, ShopStatus.rejected);
    });
  });

  group('ShopService — طلب دكان وموافقة سالم', () {
    test('طلب دكان جديد pending برمز متسلسل', () async {
      final service = ShopService(
        requester: () async => {
          'id': 'sh-new',
          'code': 'DK-0002',
          'name': 'دكان',
          'owner_id': 'owner-new',
          'status': 'pending',
          'created_at': DateTime(2026, 1, 2).toIso8601String(),
        },
      );
      final result = await service.requestShop();
      expect(result.isOk, isTrue);
      expect(result.shop!.code, 'DK-0002');
      expect(result.shop!.status, ShopStatus.pending);
    });

    test('pendingShops تعيد المعلّقة فقط مرتبة بالأقدم', () async {
      final rows = [
        {
          'id': 'sh-2',
          'code': 'DK-0003',
          'name': 'دكان',
          'owner_id': 'owner-2',
          'status': 'pending',
          'created_at': DateTime(2026, 1, 3).toIso8601String(),
        },
        {
          'id': 'sh-1',
          'code': 'DK-0002',
          'name': 'دكان',
          'owner_id': 'owner-1',
          'status': 'pending',
          'created_at': DateTime(2026, 1, 2).toIso8601String(),
        },
        {
          'id': 'sh-0',
          'code': 'DK-0001',
          'name': 'دكان',
          'owner_id': 'owner-0',
          'status': 'approved',
          'created_at': DateTime(2026, 1, 1).toIso8601String(),
        },
      ];
      final service = ShopService(listFetcher: () async => rows);
      final pending = await service.pendingShops();
      expect(pending.map((s) => s.code), ['DK-0002', 'DK-0003']);
    });

    test('موافقة سالم على دكان تعتمده', () async {
      var updated = '';
      final service = ShopService(
        statusUpdater: (id, status) async {
          updated = '$id:${status.value}';
        },
      );
      final shop = Shop(id: 'sh-2', code: 'DK-0002');
      final result = await service.setShopStatus(
        shop,
        ShopStatus.approved,
      );
      expect(result.isOk, isTrue);
      expect(result.shop!.status, ShopStatus.approved);
      expect(updated, 'sh-2:approved');
    });

    test('بلا ربط تعيد قوائم فارغة ولا ترمي', () async {
      final service = ShopService();
      expect(await service.listShops(), isEmpty);
      expect(await service.pendingShops(), isEmpty);
      final result = await service.requestShop();
      expect(result.isOk, isFalse);
    });
  });

  group('AuthService — تسجيل مالك جديد ودخول الدكان المعتمد', () {
    void useSupabaseMode() {
      final auth = AuthService.instance;
      auth.modeOverride = AuthMode.supabase;
      auth.onlineCheckOverride = () async => true;
    }

    test('تسجيل مالك جديد ينشئ حسابه بلا دخول فوري', () async {
      final auth = AuthService.instance;
      useSupabaseMode();
      auth.supabaseSignUpOverride =
          (email, password) async => 'new-uid-1';
      auth.fetchProfileOverride = (id) async => AppUser(
            id: 'new-uid-1',
            email: 'new@dukkan.ye',
          );
      final result = await auth.signUpOwner(
        email: 'new@dukkan.ye',
        password: 'owner123',
      );
      expect(result.isOk, isTrue);
      expect(result.user?.id, 'new-uid-1');
      // لا دخول فوري: طلب الدكان أولاً، والدخول بعد اعتماد سالم.
      expect(auth.isSignedIn, isFalse);
    });

    test('تسجيل مالك بكلمة مرور قصيرة مرفوض', () async {
      final auth = AuthService.instance;
      useSupabaseMode();
      final result = await auth.signUpOwner(
        email: 'new@dukkan.ye',
        password: '123',
      );
      expect(result.isOk, isFalse);
      expect(result.error, contains('٦ أحرف'));
    });

    test('دخول مالك بلا دكان معتمد مرفوض بانتظار موافقة سالم',
        () async {
      final auth = AuthService.instance;
      useSupabaseMode();
      auth.supabaseSignInOverride =
          (email, password) async => 'auth-uid-1';
      auth.fetchProfileOverride = (id) async => AppUser(
            id: 'auth-uid-1',
            email: 'owner@dukkan.ye',
          );
      // فحص my_shop_id مكتمل بلا دكان: بانتظار الموافقة.
      auth.myShopIdFetcherOverride = () async => null;
      final result = await auth.signIn(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      expect(result.isOk, isFalse);
      expect(result.error, contains('بانتظار موافقة سالم'));
      expect(auth.isSignedIn, isFalse);
    });

    test('دخول مالك بدكان معتمد ينجح ويحفظ معرّف دكانه', () async {
      final auth = AuthService.instance;
      useSupabaseMode();
      auth.supabaseSignInOverride =
          (email, password) async => 'auth-uid-1';
      auth.fetchProfileOverride = (id) async => AppUser(
            id: 'auth-uid-1',
            email: 'owner@dukkan.ye',
          );
      auth.myShopIdFetcherOverride = () async => shopA;
      final result = await auth.signIn(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      expect(result.isOk, isTrue);
      expect(ShopContext.instance.ownerShopId, shopA);
    });

    test('مدير المنصة يدخل حتى بلا دكان معتمد', () async {
      final auth = AuthService.instance;
      useSupabaseMode();
      auth.supabaseSignInOverride =
          (email, password) async => 'auth-uid-1';
      auth.fetchProfileOverride = (id) async => AppUser(
            id: 'auth-uid-1',
            email: 'salem@dukkan.ye',
            isAdmin: true,
          );
      auth.myShopIdFetcherOverride = () async => null;
      final result = await auth.signIn(
        email: 'salem@dukkan.ye',
        password: 'owner123',
      );
      expect(result.isOk, isTrue);
    });
  });

  group('واجهة — شاشة الرمز وشاشة طلبات الدكاكين', () {
    Future<void> runReal(
      WidgetTester tester,
      Future<void> Function() action, {
      bool Function()? waitFor,
    }) async {
      await tester.runAsync(() async {
        await action();
        if (waitFor != null) {
          final deadline =
              DateTime.now().add(const Duration(seconds: 10));
          while (!waitFor() && DateTime.now().isBefore(deadline)) {
            await Future.delayed(const Duration(milliseconds: 20));
          }
          await Future.delayed(const Duration(milliseconds: 300));
        }
      });
    }

    testWidgets('رمز بصيغة خاطئة يظهر خطأ ولا يُحفظ', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: FlutterMaterialScope(
            child: ShopCodeScreen(
              checker: (_) async => ShopCodeStatus.approved,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'ABC');
      await tester.tap(find.byKey(const Key('shop-code-submit')));
      await tester.pumpAndSettle();
      expect(find.textContaining('DK-0001'), findsWidgets);
      expect(ShopContext.instance.shopCode, isNull);
    });

    testWidgets('رمز معتمد يُحفظ محلياً', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: FlutterMaterialScope(
            child: ShopCodeScreen(
              checker: (_) async => ShopCodeStatus.approved,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'dk-0002');
      await runReal(
        tester,
        () async =>
            tester.tap(find.byKey(const Key('shop-code-submit'))),
        waitFor: () => ShopContext.instance.shopCode != null,
      );
      await tester.pumpAndSettle();
      expect(ShopContext.instance.shopCode, 'DK-0002');
    });

    testWidgets('رمز بانتظار الموافقة يظهر رسالة انتظار', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: FlutterMaterialScope(
            child: ShopCodeScreen(
              checker: (_) async => ShopCodeStatus.pending,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'DK-0002');
      await tester.tap(find.byKey(const Key('shop-code-submit')));
      await tester.pumpAndSettle();
      expect(find.textContaining('بانتظار موافقة سالم'), findsOneWidget);
      expect(ShopContext.instance.shopCode, isNull);
    });

    testWidgets('شاشة طلبات الدكاكين: موافقة تزيل الطلب من القائمة',
        (tester) async {
      final shops = <String, Shop>{
        'sh-2': Shop(id: 'sh-2', code: 'DK-0002'),
        'sh-3': Shop(id: 'sh-3', code: 'DK-0003'),
      };
      final service = ShopService(
        listFetcher: () async =>
            shops.values.map((s) => s.toMap()).toList(),
        statusUpdater: (id, status) async {
          shops[id] = shops[id]!.copyWith(status: status);
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ShopRequestsScreen(service: service),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('طلبات انضمام (2)'), findsOneWidget);
      expect(find.text('دكان DK-0002'), findsOneWidget);
      await tester.tap(find.byKey(const Key('approve-shop-sh-2')));
      await tester.pumpAndSettle();
      expect(find.text('طلبات انضمام (1)'), findsOneWidget);
      expect(find.text('دكان DK-0002'), findsNothing);
      expect(find.text('دكان DK-0003'), findsOneWidget);
      expect(
        find.textContaining('تمت الموافقة على دكان DK-0002'),
        findsOneWidget,
      );
      expect(shops['sh-2']!.status, ShopStatus.approved);
      expect(shops['sh-3']!.status, ShopStatus.pending);
    });

    testWidgets('المالك العادي لا يرى تبويب الدكاكين', (tester) async {
      await tester.runAsync(() async {
        await LocalAuthStore().createUser(
          email: 'owner@dukkan.ye',
          password: 'owner123',
        );
        final signedIn = await AuthService.instance.signIn(
          email: 'owner@dukkan.ye',
          password: 'owner123',
        );
        expect(signedIn.isOk, isTrue);
      });
      await tester.pumpWidget(const DukkanApp());
      await tester.pumpAndSettle();
      expect(find.text('دكان — نقطة البيع'), findsOneWidget);
      expect(find.text('الدكاكين'), findsNothing);
    });

    testWidgets('المدير يرى تبويب الدكاكين ويفتح طلباته',
        (tester) async {
      await tester.runAsync(() async {
        await LocalAuthStore().createUser(
          email: 'owner@dukkan.ye',
          password: 'owner123',
        );
        final signedIn = await AuthService.instance.signIn(
          email: 'owner@dukkan.ye',
          password: 'owner123',
        );
        expect(signedIn.isOk, isTrue);
        // ترقية الجلسة الحالية إلى مدير (سالم) قبل بناء التطبيق.
        AuthService.instance.currentUser.value = AuthService
            .instance.currentUser.value!
            .copyWith(isAdmin: true);
      });
      await tester.pumpWidget(const DukkanApp());
      await tester.pumpAndSettle();
      expect(find.text('الدكاكين'), findsWidgets);
      await tester.tap(find.text('الدكاكين').first);
      await tester.pumpAndSettle();
      expect(find.text('دكان — الدكاكين'), findsOneWidget);
      expect(find.text('طلبات انضمام (0)'), findsOneWidget);
    });
  });
}
