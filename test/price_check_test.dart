// اختبارات فحص السعر للزبون — بلا كاميرا وبلا اتصال حي:
// البحث مقصور على كتالوج دكان الزبون الحالي (بالرمز المحفوظ)،
// وباركود دكان آخر لا يظهر، والاسم من القاعدة العامة بلا سعر،
// والإضافة من الفحص تحترم حد المخزون وتظهر في السلة.

import 'dart:io';

import 'package:dukkan/core/cart.dart';
import 'package:dukkan/core/customer_auth.dart';
import 'package:dukkan/core/models.dart';
import 'package:dukkan/core/shop_context.dart';
import 'package:dukkan/features/auth/auth_gate.dart';
import 'package:dukkan/features/barcode/barcode_lookup.dart';
import 'package:dukkan/features/customer/customer_home_screen.dart';
import 'package:dukkan/features/customer/price_check.dart';
import 'package:dukkan/features/products/products_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

/// محاكاة استجابة Open Food Facts لباركود معروف فيها.
Future<Map<String, dynamic>?> fakeOffFound(String barcode) async => {
      'code': barcode,
      'status': 1,
      'product': {
        'product_name': 'Chocolate Biscuits',
        'product_name_ar': 'بسكويت بالشوكولاتة',
        'generic_name': 'Biscuits',
      },
    };

/// محاكاة استجابة Open Food Facts لباركود غير موجود فيها.
Future<Map<String, dynamic>?> fakeOffNotFound(String barcode) async => {
      'code': barcode,
      'status': 0,
      'product': null,
    };

/// محاكاة انقطاع الإنترنت وقت البحث.
Future<Map<String, dynamic>?> fakeOffOffline(String barcode) async {
  throw const BarcodeOfflineException();
}

void main() {
  const shopA = 'aaaaaaaa-1111-4111-8111-111111111111';
  const shopB = 'bbbbbbbb-2222-4222-8222-222222222222';
  const ownBarcode = '6223001234567';
  const otherBarcode = '6223007654321';
  const unknownBarcode = '6224001112223';

  late Directory dir;
  late ProductsRepository repo;

  Product sampleProduct({
    String id = 'prod-1',
    String barcode = ownBarcode,
    String name = 'أرز بسمتي',
    double price = 1200,
    double stock = 5,
    String shopId = shopA,
    bool isActive = true,
  }) =>
      Product(
        id: id,
        categoryId: '',
        name: name,
        priceYer: price,
        barcode: barcode,
        stock: stock,
        shopId: shopId,
        isActive: isActive,
      );

  setUp(() async {
    dir = await initTestStore();
    ShopContext.instance.resetForTests();
    CustomerAuthService.instance.currentCustomer.value = null;
    repo = ProductsRepository();
    // دكان الزبون الحالي: الرمز DK-0001 محلول إلى shopA.
    await ShopContext.instance.saveShopCode('DK-0001');
    await ShopContext.instance.saveCustomerShopId(shopA);
  });

  tearDown(() async {
    ShopContext.instance.resetForTests();
    CustomerAuthService.instance.currentCustomer.value = null;
    await disposeTestStore(dir);
  });

  group('PriceCheckService — البحث مقصور على دكان الزبون', () {
    PriceCheckService service({
      OpenFoodFactsFetcher? fetcher,
    }) =>
        PriceCheckService(
          productsRepository: repo,
          fetcher: fetcher ?? fakeOffNotFound,
        );

    test('باركود موجود في دكان الزبون يعرض سعره وتوفره', () async {
      await repo.addProduct(sampleProduct());
      final result = await service().check(ownBarcode);
      expect(result.isFoundLocal, isTrue);
      expect(result.product!.name, 'أرز بسمتي');
      expect(result.product!.priceYer, 1200);
      expect(result.product!.stock, 5);
      expect(PriceCheckService.isAvailable(result.product!), isTrue);
    });

    test('باركود محفوظ بفراغات/أرقام مشرقية يُعثَر عليه بالمسح اللاتيني',
        () async {
      await repo.addProduct(sampleProduct(barcode: '6223 001234567'));
      final result = await service().check('6223001234567');
      expect(result.isFoundLocal, isTrue);
      expect(result.product!.name, 'أرز بسمتي');
      expect(result.product!.priceYer, 1200);
    });

    test('مسح بفراغات/أرقام مشرقية يجد منتجاً محفوظاً بباركود نظيف',
        () async {
      await repo.addProduct(sampleProduct());
      final result = await service().check(' ٦٢٢٣ ٠٠١٢٣٤٥٦٧ ');
      expect(result.isFoundLocal, isTrue);
      expect(result.product!.name, 'أرز بسمتي');
    });

    test('باركود من دكان آخر لا يظهر (ولا سعره)', () async {
      await repo.addProduct(
        sampleProduct(
          id: 'prod-b',
          barcode: otherBarcode,
          name: 'سكر دكان ب',
          price: 999,
          shopId: shopB,
        ),
      );
      final result = await service().check(otherBarcode);
      expect(result.isFoundLocal, isFalse);
      expect(result.isUnknown, isTrue);
      expect(result.product, isNull);
    });

    test('باركود غير موجود في دكانه ولا في القاعدة العامة', () async {
      final result = await service().check(unknownBarcode);
      expect(result.isUnknown, isTrue);
      expect(result.product, isNull);
      expect(result.onlineName, isNull);
    });

    test('باركود غير موجود في دكانه يعرض اسمه من القاعدة العامة بلا سعر',
        () async {
      final result =
          await service(fetcher: fakeOffFound).check(unknownBarcode);
      expect(result.isFoundOnline, isTrue);
      expect(result.onlineName, 'بسكويت بالشوكولاتة');
      expect(result.product, isNull);
    });

    test('باركود غير موجود وانقطاع الاتصال يُبلَّغ كانقطاع', () async {
      final result =
          await service(fetcher: fakeOffOffline).check(unknownBarcode);
      expect(result.isOffline, isTrue);
    });

    test('منتج نافد في دكانه يظهر غير متوفر بسعره', () async {
      await repo.addProduct(sampleProduct(stock: 0));
      final result = await service().check(ownBarcode);
      expect(result.isFoundLocal, isTrue);
      expect(result.product!.priceYer, 1200);
      expect(PriceCheckService.isAvailable(result.product!), isFalse);
    });

    test('صف قديم بلا shop_id يُعامل كمنتج من الدكان الحالي', () async {
      await repo.addProduct(sampleProduct(shopId: ''));
      final result = await service().check(ownBarcode);
      expect(result.isFoundLocal, isTrue);
    });

    test('باركود فارغ لا يُفحص', () async {
      final result = await service().check('   ');
      expect(result.isUnknown, isTrue);
    });
  });

  group('PriceCheckService — الإضافة من الفحص بحد المخزون', () {
    test('إضافة منتج متوفر تنجح وتظهر في السلة', () async {
      await repo.addProduct(sampleProduct());
      final cart = Cart();
      final result = await PriceCheckService(
        productsRepository: repo,
        fetcher: fakeOffNotFound,
      ).check(ownBarcode);
      final added = PriceCheckService(
        productsRepository: repo,
      ).addToOrder(cart, result.product!);
      expect(added.isOk, isTrue);
      expect(cart.lines.single.product.name, 'أرز بسمتي');
      expect(cart.total, 1200);
    });

    test('لا إضافة فوق المخزون المتاح', () async {
      await repo.addProduct(sampleProduct(stock: 1));
      final cart = Cart();
      final service = PriceCheckService(productsRepository: repo);
      final result = await service.check(ownBarcode);
      expect(service.addToOrder(cart, result.product!).isOk, isTrue);
      final second = service.addToOrder(cart, result.product!);
      expect(second.isOk, isFalse);
      expect(second.error, contains('أكبر من المخزون'));
      expect(cart.lines.single.qty, 1);
    });

    test('منتج نافد لا يُضاف من الفحص', () async {
      await repo.addProduct(sampleProduct(stock: 0));
      final cart = Cart();
      final service = PriceCheckService(productsRepository: repo);
      final result = await service.check(ownBarcode);
      final added = service.addToOrder(cart, result.product!);
      expect(added.isOk, isFalse);
      expect(cart.isEmpty, isTrue);
    });
  });

  group('واجهة — زر فحص السعر في شاشة الزبون', () {
    /// ينفّذ عملية Hive حقيقية داخل runAsync، لأن هذه
    /// العمليات لا تكتمل أبداً داخل منطقة FakeAsync الخاصة
    /// بـ testWidgets — فيثبت pumpAndSettle أو يتجمد await.
    Future<void> runReal(
      WidgetTester tester,
      Future<void> Function() action,
    ) async {
      await tester.runAsync(action);
    }

    Future<void> pumpCustomerHome(
      WidgetTester tester, {
      Future<String?> Function()? scanBarcode,
      OpenFoodFactsFetcher? fetcher,
    }) async {
      CustomerAuthService.instance.currentCustomer.value = Customer(
        id: 'cu-1',
        name: 'أحمد',
        phone: '777000111',
        isApproved: true,
        shopId: shopA,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: FlutterMaterialScope(
            child: CustomerHomeScreen(
              scanBarcode: scanBarcode,
              priceCheckFetcher: fetcher ?? fakeOffNotFound,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    /// يضغط زر فحص السعر ويوافق على حوار إذن الكاميرا،
    /// فيظهر حوار النتيجة.
    Future<void> runPriceCheck(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('price-check-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('متابعة'));
      await tester.pumpAndSettle();
    }

    /// يبحث داخل حوار نتيجة الفحص فقط (لا في شبكة المنتجات
    /// خلفه، فالسعر والاسم يظهران فيها أيضاً).
    Finder inResultDialog(Finder finder) => find.descendant(
          of: find.byType(AlertDialog),
          matching: finder,
        );

    testWidgets('زر «فحص السعر» ظاهر في شاشة الزبون', (tester) async {
      await pumpCustomerHome(tester);
      expect(find.byKey(const Key('price-check-button')), findsOneWidget);
      expect(find.text('فحص السعر'), findsOneWidget);
    });

    testWidgets('فحص باركود موجود يعرض السعر والتوفر ويضيفه إلى السلة',
        (tester) async {
      await runReal(
        tester,
        () async => repo.addProduct(sampleProduct()),
      );
      await pumpCustomerHome(
        tester,
        scanBarcode: () async => ownBarcode,
      );
      await runPriceCheck(tester);
      expect(inResultDialog(find.text('أرز بسمتي')), findsOneWidget);
      expect(
        inResultDialog(find.textContaining('١٬٢٠٠')),
        findsOneWidget,
      );
      expect(
        inResultDialog(find.textContaining('متوفر')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('price-check-add')), findsOneWidget);
      await tester.tap(find.byKey(const Key('price-check-add')));
      await tester.pumpAndSettle();
      expect(find.text('سلتك'), findsOneWidget);
      expect(find.textContaining('أُضيف إلى سلتك'), findsOneWidget);
    });

    testWidgets('مسح بفراغات وأرقام مشرقية يجد المنتج ويعرض سعره',
        (tester) async {
      await runReal(
        tester,
        () async => repo.addProduct(
          sampleProduct(barcode: '6223 001234567'),
        ),
      );
      await pumpCustomerHome(
        tester,
        // ماسح محقون يعيد الكود بفراغات وأرقام مشرقية
        // كما قد يصل من ماسح حقيقي أو إدخال يدوي.
        scanBarcode: () async => ' ٦٢٢٣ ٠٠١٢٣٤٥٦٧ ',
      );
      await runPriceCheck(tester);
      expect(inResultDialog(find.text('أرز بسمتي')), findsOneWidget);
      expect(
        inResultDialog(find.textContaining('١٬٢٠٠')),
        findsOneWidget,
      );
      expect(
        inResultDialog(find.textContaining('متوفر')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('price-check-add')), findsOneWidget);
    });

    testWidgets('فحص باركود من دكان آخر: غير متوفر في دكانك بلا سعر ولا اسم',
        (tester) async {
      await runReal(
        tester,
        () async => repo.addProduct(
          sampleProduct(
            id: 'prod-b',
            barcode: otherBarcode,
            name: 'سكر دكان ب',
            price: 999,
            shopId: shopB,
          ),
        ),
      );
      await pumpCustomerHome(
        tester,
        scanBarcode: () async => otherBarcode,
      );
      await runPriceCheck(tester);
      expect(
        inResultDialog(find.text('هذا المنتج غير متوفر في دكانك')),
        findsOneWidget,
      );
      expect(inResultDialog(find.text('سكر دكان ب')), findsNothing);
      expect(inResultDialog(find.textContaining('٩٩٩')), findsNothing);
      expect(find.byKey(const Key('price-check-add')), findsNothing);
    });

    testWidgets('فحص باركود غير موجود يعرض رسالة عدم التوفر',
        (tester) async {
      await pumpCustomerHome(
        tester,
        scanBarcode: () async => unknownBarcode,
      );
      await runPriceCheck(tester);
      expect(
        find.text('هذا المنتج غير متوفر في دكانك'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('price-check-add')), findsNothing);
    });

    testWidgets('باركود غير موجود يعرض اسمه من القاعدة العامة بلا سعر',
        (tester) async {
      await pumpCustomerHome(
        tester,
        scanBarcode: () async => unknownBarcode,
        fetcher: fakeOffFound,
      );
      await runPriceCheck(tester);
      expect(
        find.text('هذا المنتج غير متوفر في دكانك'),
        findsOneWidget,
      );
      expect(find.textContaining('بسكويت بالشوكولاتة'), findsOneWidget);
      expect(find.byKey(const Key('price-check-add')), findsNothing);
    });

    testWidgets('الإضافة من الفحص لا تتجاوز المخزون', (tester) async {
      await runReal(
        tester,
        () async => repo.addProduct(sampleProduct(stock: 1)),
      );
      await pumpCustomerHome(
        tester,
        scanBarcode: () async => ownBarcode,
      );
      await runPriceCheck(tester);
      await tester.tap(find.byKey(const Key('price-check-add')));
      await tester.pumpAndSettle();
      expect(find.text('سلتك'), findsOneWidget);
      // فحص ثانٍ ومحاولة إضافة ثانية فوق المخزون الواحد.
      await runPriceCheck(tester);
      await tester.tap(find.byKey(const Key('price-check-add')));
      await tester.pumpAndSettle();
      expect(find.textContaining('أكبر من المخزون'), findsOneWidget);
      // الكمية في السلة بقيت ١: الإجمالي ١٬٢٠٠ لا ٢٬٤٠٠.
      expect(find.textContaining('الإجمالي: ١٬٢٠٠'), findsOneWidget);
    });

    testWidgets('زر «تركه» يغلق النتيجة بلا إضافة إلى السلة',
        (tester) async {
      await runReal(
        tester,
        () async => repo.addProduct(sampleProduct()),
      );
      await pumpCustomerHome(
        tester,
        scanBarcode: () async => ownBarcode,
      );
      await runPriceCheck(tester);
      await tester.tap(find.byKey(const Key('price-check-leave')));
      await tester.pumpAndSettle();
      expect(find.text('سلتك'), findsNothing);
    });
  });
}
