// اختبارات التصليب الأخير — المرحلة 9 (ترحيل 0007).
// 1. قيد فريد (shop_id, phone): تكرار الجوال في دكانين
//    مختلفين مسموح، وفي الدكان نفسه مرفوض — تسجيلاً ذاتياً
//    ومن جهة المالك — مع رسالة عربية واضحة.
// 2. تنظيف صور Storage اليتيمة دون مساس بصور المنتجات.
// 3. رفض فاتورة إجماليها لا يطابق بنودها (محلياً وقبل المزامنة).
// كلها بلا شبكة عبر الحقن والمحاكاة؛ ودوال SQL نفسها
// تُتحقق صياغتها بـ pglast (انظر docs/phase-9-hardening.md).

import 'dart:io';

import 'package:dukkan/core/cart.dart';
import 'package:dukkan/core/customer_auth.dart';
import 'package:dukkan/core/local_store.dart';
import 'package:dukkan/core/models.dart';
import 'package:dukkan/core/product_image_sync.dart';
import 'package:dukkan/core/sale_validation.dart';
import 'package:dukkan/core/shop_context.dart';
import 'package:dukkan/core/sync_service.dart';
import 'package:dukkan/features/debts/debts_repository.dart';
import 'package:dukkan/features/pos/pos_service.dart';
import 'package:dukkan/features/products/products_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'test_helpers.dart';

const _testProjectUrl = 'https://testproj.supabase.co';
const _testAnonKey = 'anon-key-test';

SupabaseClient _fakeClient() =>
    SupabaseClient(_testProjectUrl, _testAnonKey);

void main() {
  late Directory dir;

  setUp(() async {
    dir = await initTestStore();
    ShopContext.instance.resetForTests();
  });

  tearDown(() async {
    ShopContext.instance.resetForTests();
    await disposeTestStore(dir);
  });

  const shopA = 'aaaaaaaa-1111-4111-8111-111111111111';
  const shopB = 'bbbbbbbb-2222-4222-8222-222222222222';
  const duplicateMessage = 'هذا الجوال مسجّل في دكانك أصلاً';

  group('قيد فريد (shop_id, phone) — التسجيل الذاتي', () {
    test('الجوال نفسه في دكانين مختلفين مسموح', () async {
      final first = await CustomerAuthService().registerSelf(
        name: 'أحمد',
        phone: '777000111',
        pin: '123456',
        shopId: shopA,
      );
      expect(first.isOk, isTrue);
      final second = await CustomerAuthService().registerSelf(
        name: 'أحمد',
        phone: '777000111',
        pin: '123456',
        shopId: shopB,
      );
      expect(second.isOk, isTrue);
      expect(LocalStore.instance.customers.length, 2);
    });

    test('تكرار الجوال في الدكان نفسه مرفوض برسالة عربية واضحة',
        () async {
      await CustomerAuthService().registerSelf(
        name: 'أحمد',
        phone: '777000111',
        pin: '123456',
        shopId: shopA,
      );
      final again = await CustomerAuthService().registerSelf(
        name: 'محمد',
        phone: '777000111',
        pin: '654321',
        shopId: shopA,
      );
      expect(again.isOk, isFalse);
      expect(again.error, contains(duplicateMessage));
      expect(LocalStore.instance.customers.length, 1);
    });
  });

  group('قيد فريد (shop_id, phone) — إضافة المالك', () {
    late CustomersRepository repo;

    setUp(() {
      repo = CustomersRepository();
    });

    Customer customer({required String phone, String shopId = shopA}) =>
        Customer(
          id: LocalStore.instance.newId(),
          name: 'أحمد',
          phone: phone,
          shopId: shopId,
        );

    test('تكرار الجوال في الدكان نفسه يرمي خطأ عربياً واضحاً',
        () async {
      await repo.addCustomer(customer(phone: '777000111'));
      expect(
        () => repo.addCustomer(customer(phone: '777000111')),
        throwsA(
          isA<DuplicateCustomerPhoneException>().having(
            (e) => e.message,
            'message',
            duplicateMessage,
          ),
        ),
      );
      expect(LocalStore.instance.customers.length, 1);
    });

    test('الجوال نفسه في دكان آخر مسموح من المالك', () async {
      await repo.addCustomer(customer(phone: '777000111', shopId: shopA));
      final other = await repo.addCustomer(
        customer(phone: '777000111', shopId: shopB),
      );
      expect(other.shopId, shopB);
      expect(LocalStore.instance.customers.length, 2);
    });

    test('جوال فارغ لا يمنع إضافة زبائن دفتر بلا جوال', () async {
      await repo.addCustomer(customer(phone: ''));
      await repo.addCustomer(customer(phone: '   '));
      expect(LocalStore.instance.customers.length, 2);
    });

    test('تعديل زبون إلى جوال زبون آخر في دكانه مرفوض', () async {
      final first = await repo.addCustomer(customer(phone: '777000111'));
      final second = await repo.addCustomer(customer(phone: '777000222'));
      expect(
        () => repo.updateCustomer(
          second.copyWith(phone: '777000111'),
        ),
        throwsA(isA<DuplicateCustomerPhoneException>()),
      );
      expect(repo.findById(first.id)!.phone, '777000111');
      expect(repo.findById(second.id)!.phone, '777000222');
    });

    test('تعديل زبون مع بقاء جواله هو مسموح', () async {
      final saved = await repo.addCustomer(customer(phone: '777000111'));
      final updated = await repo.updateCustomer(
        saved.copyWith(name: 'أحمد الجديد'),
      );
      expect(updated.name, 'أحمد الجديد');
      expect(updated.phone, '777000111');
    });
  });

  group('تمييز خطأ القيد الفريد في المزامنة', () {
    test('PostgrestException برمز 23505 تعارض قيد فريد', () {
      expect(
        isUniqueViolation(
          const PostgrestException(message: 'duplicate key', code: '23505'),
        ),
        isTrue,
      );
      expect(
        isUniqueViolation(
          const PostgrestException(message: 'other', code: '42501'),
        ),
        isFalse,
      );
      expect(isUniqueViolation(Exception('شبكة مقطوعة')), isFalse);
    });
  });

  group('تنظيف صور Storage اليتيمة', () {
    const usedUrl =
        'https://testproj.supabase.co/storage/v1/object/public/product-images/p1/product_p1.jpg';
    const usedUrl2 =
        'https://testproj.supabase.co/storage/v1/object/public/product-images/p3/product_p3.jpg';

    Future<void> seedProducts() async {
      await LocalStore.instance.products.put(
        'p1',
        Product(
          id: 'p1',
          categoryId: '',
          name: 'سكر',
          priceYer: 500,
          imagePath: usedUrl,
          stock: 10,
        ).toMap(),
      );
      await LocalStore.instance.products.put(
        'p2',
        Product(
          id: 'p2',
          categoryId: '',
          name: 'أرز',
          priceYer: 800,
          // صورة محلية لم تُرفع بعد: ملفها البعيد (إن وُجد)
          // غير مرتبط بمنتج فيعدّ يتيماً.
          imagePath: '/docs/dukkan/product_images/product_p2.jpg',
          stock: 5,
        ).toMap(),
      );
      await LocalStore.instance.products.put(
        'p3',
        Product(
          id: 'p3',
          categoryId: '',
          name: 'شاي',
          priceYer: 300,
          imagePath: usedUrl2,
          stock: 5,
        ).toMap(),
      );
    }

    /// محاكاة سرد: جذر فيه مجلدات منتجات وملف غريب،
    /// وكل مجلد فيه ملف صورة واحد.
    Future<List<StorageEntry>> fakeList({
      required String bucket,
      required String path,
    }) async {
      expect(bucket, productImagesBucket);
      return switch (path) {
        '' => const [
            StorageEntry(name: 'p1', isFolder: true),
            StorageEntry(name: 'p2', isFolder: true),
            StorageEntry(name: 'pX', isFolder: true),
            StorageEntry(name: 'stray.txt', isFolder: false),
          ],
        'p1' => const [
            StorageEntry(name: 'product_p1.jpg', isFolder: false),
          ],
        'p2' => const [
            StorageEntry(name: 'product_p2.jpg', isFolder: false),
          ],
        'pX' => const [
            StorageEntry(name: 'product_pX.jpg', isFolder: false),
          ],
        _ => const [],
      };
    }

    test('يحذف اليتيمة فقط ويترك صور المنتجات وكل مسار غريب',
        () async {
      await seedProducts();
      final deleted = <List<String>>[];
      final sync = ProductImageSync(client: _fakeClient());
      final result = await sync.cleanupOrphanedImages(
        listFn: fakeList,
        deleteFn: ({required String bucket, required List<String> paths}) async {
          expect(bucket, productImagesBucket);
          deleted.add(paths);
          return paths;
        },
      );
      expect(result.isOk, isTrue);
      expect(result.scanned, 4);
      // p2/product_p2.jpg يتيم (صورة p2 محلية لا بعيدة)،
      // وpX/product_pX.jpg يتيم (بلا منتج)؛ أما p1 وp3
      // فمستخدمتان، وstray.txt بصيغة غير صيغة منتج فلا يُمسّ.
      expect(deleted, hasLength(1));
      expect(
        deleted.first,
        unorderedEquals(['p2/product_p2.jpg', 'pX/product_pX.jpg']),
      );
      expect(result.deletedCount, 2);
      // صور المنتجات الحالية كما هي تماماً.
      final p1 = Product.fromMap(
        Map<String, dynamic>.from(
          LocalStore.instance.products.get('p1') as Map,
        ),
      );
      expect(p1.imagePath, usedUrl);
      final p3 = Product.fromMap(
        Map<String, dynamic>.from(
          LocalStore.instance.products.get('p3') as Map,
        ),
      );
      expect(p3.imagePath, usedUrl2);
    });

    test('بلا ملفات يتيمة: لا استدعاء حذف أبداً', () async {
      await LocalStore.instance.products.put(
        'p1',
        Product(
          id: 'p1',
          categoryId: '',
          name: 'سكر',
          priceYer: 500,
          imagePath: usedUrl,
          stock: 10,
        ).toMap(),
      );
      var deleteCalled = false;
      final sync = ProductImageSync(client: _fakeClient());
      final result = await sync.cleanupOrphanedImages(
        listFn: ({required String bucket, required String path}) async {
          if (path.isEmpty) {
            return const [
              StorageEntry(name: 'p1', isFolder: true),
            ];
          }
          return const [
            StorageEntry(name: 'product_p1.jpg', isFolder: false),
          ];
        },
        deleteFn: ({required String bucket, required List<String> paths}) async {
          deleteCalled = true;
          return paths;
        },
      );
      expect(result.isOk, isTrue);
      expect(result.deletedCount, 0);
      expect(deleteCalled, isFalse);
    });

    test('فشل السرد: لا حذف دون مقارنة كاملة', () async {
      await seedProducts();
      var deleteCalled = false;
      final sync = ProductImageSync(client: _fakeClient());
      final result = await sync.cleanupOrphanedImages(
        listFn: ({required String bucket, required String path}) async {
          throw Exception('بلا اتصال');
        },
        deleteFn: ({required String bucket, required List<String> paths}) async {
          deleteCalled = true;
          return paths;
        },
      );
      expect(result.isOk, isFalse);
      expect(result.error, isNotNull);
      expect(deleteCalled, isFalse);
      expect(result.deletedCount, 0);
    });

    test('بلا ربط Supabase: خطأ واضح ولا حذف', () async {
      await seedProducts();
      var deleteCalled = false;
      final sync = ProductImageSync();
      final result = await sync.cleanupOrphanedImages(
        listFn: fakeList,
        deleteFn: ({required String bucket, required List<String> paths}) async {
          deleteCalled = true;
          return paths;
        },
      );
      expect(result.isOk, isFalse);
      expect(result.error, contains('Supabase غير مهيأ'));
      expect(deleteCalled, isFalse);
    });

    test('فشل الحذف: خطأ واضح ولا حذف مؤكد', () async {
      await seedProducts();
      final sync = ProductImageSync(client: _fakeClient());
      final result = await sync.cleanupOrphanedImages(
        listFn: fakeList,
        deleteFn: ({required String bucket, required List<String> paths}) async {
          throw Exception('رفض الخادم الحذف');
        },
      );
      expect(result.isOk, isFalse);
      expect(result.error, isNotNull);
      expect(result.deletedCount, 0);
    });

    test('استخراج مسار التخزين من الرابط العام', () {
      expect(storagePathFromImageUrl(usedUrl), 'p1/product_p1.jpg');
      expect(
        storagePathFromImageUrl(
          'https://other.supabase.co/storage/v1/object/public/product-images/abc/product_abc.png',
        ),
        'abc/product_abc.png',
      );
      expect(
        storagePathFromImageUrl('/docs/dukkan/product_images/x.jpg'),
        isNull,
      );
      expect(storagePathFromImageUrl(''), isNull);
    });

    test('صيغة مسار صورة منتج: مجلدان وملف product_ فقط', () {
      expect(isProductImageStoragePath('p1/product_p1.jpg'), isTrue);
      expect(isProductImageStoragePath('stray.txt'), isFalse);
      expect(isProductImageStoragePath('p1/other.jpg'), isFalse);
      expect(isProductImageStoragePath('a/b/c.jpg'), isFalse);
      expect(isProductImageStoragePath(''), isFalse);
    });
  });

  group('تطابق إجمالي الفاتورة مع مجموع بنودها', () {
    Sale sale(double total) => Sale(
          id: 'sale-1',
          type: SaleType.cash,
          totalYer: total,
          paidYer: total,
        );

    List<SaleItem> items(List<(double, double)> lines) => [
          for (var i = 0; i < lines.length; i++)
            SaleItem(
              id: 'item-$i',
              saleId: 'sale-1',
              productId: 'p$i',
              qty: lines[i].$1,
              priceSnapshot: lines[i].$2,
            ),
        ];

    test('إجمالي مطابق لمجموع البنود مقبول', () {
      expect(validateSaleTotal(sale(1500), items([(2, 500), (1, 500)])), isNull);
      expect(saleTotalMatches(totalYer: 1500, items: items([(2, 500), (1, 500)])), isTrue);
    });

    test('إجمالي لا يطابق بنوده مرفوض برسالة عربية واضحة', () {
      expect(
        validateSaleTotal(sale(1400), items([(2, 500), (1, 500)])),
        'إجمالي الفاتورة لا يطابق مجموع بنودها',
      );
      expect(
        saleTotalMatches(totalYer: 1400, items: items([(2, 500), (1, 500)])),
        isFalse,
      );
    });

    test('فاتورة بلا بنود مرفوضة', () {
      expect(validateSaleTotal(sale(0), []), isNotNull);
      expect(validateSaleTotal(sale(100), []), isNotNull);
      expect(saleTotalMatches(totalYer: 0, items: []), isFalse);
    });

    test('فرق تقريب بقرش واحد ضمن التسامح، وأكثر منه مرفوض', () {
      // كمية بثلاثة كسور × سعر: 1.5 × 66.67 = 100.005
      expect(
        saleTotalMatches(totalYer: 100, items: items([(1.5, 66.67)])),
        isTrue,
      );
      expect(
        saleTotalMatches(totalYer: 100.02, items: items([(1.5, 66.67)])),
        isFalse,
      );
    });

    test('Sale يحفظ علامة الإغلاق is_final ويعيدها افتراضياً false', () {
      final open = sale(500);
      expect(open.isFinal, isFalse);
      final closed = Sale.fromMap(open.copyWith(isFinal: true).toMap());
      expect(closed.isFinal, isTrue);
      expect(closed.totalYer, 500);
      final legacy = Sale.fromMap({
        'id': 'old-1',
        'type': 'cash',
        'total_yer': 200,
        'paid_yer': 200,
        'created_at': DateTime.now().toIso8601String(),
      });
      expect(legacy.isFinal, isFalse);
    });

    test('checkout: فاتورة مغلقة وإجماليها يطابق بنودها', () async {
      final product = Product(
        id: LocalStore.instance.newId(),
        categoryId: '',
        name: 'سكر',
        priceYer: 500,
        stock: 10,
      );
      await LocalStore.instance.products.put(product.id, product.toMap());
      final cart = Cart()..add(product, qty: 3);
      final result = await PosService().checkout(
        cart: cart,
        type: SaleType.cash,
      );
      expect(result.isOk, isTrue);
      expect(result.sale!.isFinal, isTrue);
      expect(result.sale!.totalYer, 1500);
      expect(result.items, hasLength(1));
      expect(
        validateSaleTotal(result.sale!, result.items),
        isNull,
      );
      final stored = Sale.fromMap(
        Map<String, dynamic>.from(
          LocalStore.instance.sales.get(result.sale!.id) as Map,
        ),
      );
      expect(stored.isFinal, isTrue);
      expect(stored.totalYer, 1500);
    });
  });

  group('زر تنظيف الصور في شاشة المنتجات', () {
    testWidgets('الزر ظاهر في شاشة المنتجات', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: ProductsScreen()),
        ),
      );
      await tester.pump();
      expect(find.text('تنظيف صور غير مستخدمة'), findsOneWidget);
    });
  });
}
