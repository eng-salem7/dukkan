// اختبارات مسح الباركود — بلا كاميرا وبلا اتصال حي:
// قاعدة الدكان أولاً، ثم محاكاة استجابة Open Food Facts،
// ثم حالة انقطاع الإنترنت، مع إضافة السلة وزيادة الكمية.

import 'dart:io';
import 'package:dukkan/core/cart.dart';
import 'package:dukkan/core/local_store.dart';
import 'package:dukkan/core/models.dart';
import 'package:dukkan/features/barcode/barcode_lookup.dart';
import 'package:dukkan/features/products/products_repository.dart';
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

/// محاكاة انقطاع الإنترنت وقت المسح.
Future<Map<String, dynamic>?> fakeOffOffline(String barcode) async {
  throw const BarcodeOfflineException();
}

void main() {
  late Directory dir;
  late ProductsRepository repo;

  setUp(() async {
    dir = await initTestStore();
    repo = ProductsRepository();
  });

  tearDown(() async {
    await disposeTestStore(dir);
  });

  Product sampleProduct({String barcode = '6223001234567'}) => Product(
        id: LocalStore.instance.newId(),
        categoryId: '',
        name: 'أرز بسمتي',
        priceYer: 1200,
        barcode: barcode,
        stock: 20,
      );

  test('العثور على منتج بالباركود من قاعدة الدكان وإضافته إلى السلة', () async {
    final product = sampleProduct();
    await repo.addProduct(product);
    final service = BarcodeLookupService(
      productsRepository: repo,
      fetcher: fakeOffNotFound,
    );
    final result = await service.lookup('6223001234567');
    expect(result.isFoundLocal, isTrue);
    expect(result.product?.name, 'أرز بسمتي');
    expect(result.product?.priceYer, 1200);

    final cart = Cart();
    expect(cart.add(result.product!).isOk, isTrue);
    expect(cart.lines.single.qty, 1);
    expect(cart.total, 1200);
  });

  test('مسح منتج موجود في السلة مجدداً يزيد كميته', () async {
    final product = sampleProduct();
    await repo.addProduct(product);
    final service = BarcodeLookupService(
      productsRepository: repo,
      fetcher: fakeOffNotFound,
    );
    final cart = Cart();
    final first = await service.lookup('6223001234567');
    expect(cart.add(first.product!).isOk, isTrue);
    final second = await service.lookup('6223001234567');
    expect(cart.add(second.product!).isOk, isTrue);
    expect(cart.lines.single.qty, 2);
    expect(cart.total, 2400);
  });

  test('المطابقة مع حقل الباركود فقط: باركود جزئي لا يطابق', () async {
    await repo.addProduct(sampleProduct());
    // الباركود الكامل 6223001234567 — أول 7 أرقام منه ليست باركوداً مسجلاً.
    final service = BarcodeLookupService(
      productsRepository: repo,
      fetcher: fakeOffNotFound,
    );
    final result = await service.lookup('6223001');
    expect(result.isFoundLocal, isFalse);
    expect(result.isUnknown, isTrue);
  });

  test('الباركود غير المعروف: رسالة + إضافة يدوية ثم تعرّف تلقائي', () async {
    final service = BarcodeLookupService(
      productsRepository: repo,
      fetcher: fakeOffNotFound,
    );
    final unknown = await service.lookup('8999999999999');
    expect(unknown.isUnknown, isTrue);
    expect(unknown.barcode, '8999999999999');

    // خيار الإضافة اليدوية: المالك يدخل الاسم والسعر مع الباركود.
    final manual = Product(
      id: LocalStore.instance.newId(),
      categoryId: '',
      name: 'عصير مانجو',
      priceYer: 500,
      barcode: '8999999999999',
      stock: 10,
    );
    await repo.addProduct(manual);

    // من بعدها يتعرف عليه تلقائياً في كل مسح.
    final again = await service.lookup('8999999999999');
    expect(again.isFoundLocal, isTrue);
    expect(again.product?.name, 'عصير مانجو');
    expect(again.product?.priceYer, 500);
  });

  test('جلب الاسم من القاعدة العامة بمحاكاة الاستجابة (بلا اتصال حي)',
      () async {
    final service = BarcodeLookupService(
      productsRepository: repo,
      fetcher: fakeOffFound,
    );
    final result = await service.lookup('3017620422003');
    expect(result.isFoundOnline, isTrue);
    // الاسم العربي مقدَّم على الاسم اللاتيني.
    expect(result.onlineName, 'بسكويت بالشوكولاتة');
    // لا سعر من القاعدة العامة أبداً — يؤكده المالك عند الحفظ.
    expect(result.product, isNull);
  });

  test('تحليل استجابة Open Food Facts: اسم عربي ثم عام ثم لا اسم', () {
    expect(
      parseOpenFoodFactsName({
        'status': 1,
        'product': {
          'product_name_ar': 'حليب كامل الدسم',
          'product_name': 'Whole Milk',
        },
      }),
      'حليب كامل الدسم',
    );
    expect(
      parseOpenFoodFactsName({
        'status': 1,
        'product': {'product_name': 'Whole Milk'},
      }),
      'Whole Milk',
    );
    expect(parseOpenFoodFactsName({'status': 0, 'product': null}), isNull);
    expect(parseOpenFoodFactsName({'status': 1, 'product': {}}), isNull);
  });

  test('انقطاع الإنترنت: رسالة واضحة والإدخال اليدوي يبقى متاحاً', () async {
    final service = BarcodeLookupService(
      productsRepository: repo,
      fetcher: fakeOffOffline,
    );
    final result = await service.lookup('3017620422003');
    expect(result.isOffline, isTrue);
    expect(result.barcode, '3017620422003');

    // الإدخال اليدوي يعمل بلا اتصال، ومن بعده يُعرف محلياً.
    await repo.addProduct(
      Product(
        id: LocalStore.instance.newId(),
        categoryId: '',
        name: 'بسكويت',
        priceYer: 400,
        barcode: '3017620422003',
        stock: 5,
      ),
    );
    final local = await service.lookup('3017620422003');
    expect(local.isFoundLocal, isTrue);
  });

  test('الدكان أولاً: منتج مسجل لا يصل إلى القاعدة العامة', () async {
    var fetcherCalled = false;
    Future<Map<String, dynamic>?> countingFetcher(String barcode) async {
      fetcherCalled = true;
      return fakeOffFound(barcode);
    }

    await repo.addProduct(sampleProduct());
    final service = BarcodeLookupService(
      productsRepository: repo,
      fetcher: countingFetcher,
    );
    final result = await service.lookup('6223001234567');
    expect(result.isFoundLocal, isTrue);
    expect(fetcherCalled, isFalse);
  });

  test('تطبيع الباركود: فراغات داخلية وأرقام مشرقية تُزال/تُحوَّل', () {
    expect(normalizeBarcode(' 6223 001234567 '), '6223001234567');
    expect(normalizeBarcode('٦٢٢٣٠٠١٢٣٤٥٦٧'), '6223001234567');
    expect(normalizeBarcode('٦٢٢٣ ٠٠١٢٣٤٥٦٧'), '6223001234567');
    expect(normalizeBarcode('   '), isEmpty);
  });

  test('باركود محفوظ بفراغات أو بأرقام مشرقية يُعثَر عليه بالكود اللاتيني',
      () async {
    await repo.addProduct(sampleProduct(barcode: '6223 001234567'));
    await repo.addProduct(
      Product(
        id: 'prod-2',
        categoryId: '',
        name: 'سكر',
        priceYer: 800,
        barcode: '٦٢٢٣٠٠٧٦٥٤٣٢١',
        stock: 10,
      ),
    );
    final service = BarcodeLookupService(
      productsRepository: repo,
      fetcher: fakeOffNotFound,
    );
    final spaced = await service.lookup('6223001234567');
    expect(spaced.isFoundLocal, isTrue);
    expect(spaced.product?.name, 'أرز بسمتي');
    final eastern = await service.lookup('6223007654321');
    expect(eastern.isFoundLocal, isTrue);
    expect(eastern.product?.name, 'سكر');
    // والبحث المباشر في المستودع يطبّق التطبيع على الطرفين.
    expect(repo.findByBarcode('6223 001234567')?.name, 'أرز بسمتي');
    expect(repo.findByBarcode('٦٢٢٣٠٠١٢٣٤٥٦٧')?.name, 'أرز بسمتي');
  });

  test('كتالوج الباركود: مع باركود وبلا باركود', () async {
    await repo.addProduct(sampleProduct());
    await repo.addProduct(
      Product(
        id: LocalStore.instance.newId(),
        categoryId: '',
        name: 'سكر',
        priceYer: 800,
        stock: 5,
      ),
    );
    expect(repo.listWithBarcode().map((p) => p.name), ['أرز بسمتي']);
    expect(repo.listWithoutBarcode().map((p) => p.name), ['سكر']);
    expect(repo.findByBarcode('6223001234567')?.name, 'أرز بسمتي');
    expect(repo.findByBarcode(''), isNull);
    expect(repo.findByBarcode('0000000000000'), isNull);
  });

  test('منتج معطّل بباركود لا يُباع بالمسح', () async {
    await repo.addProduct(
      sampleProduct().copyWith(isActive: false),
    );
    expect(repo.findByBarcode('6223001234567'), isNull);
    expect(
      repo.findByBarcode('6223001234567', activeOnly: false)?.name,
      'أرز بسمتي',
    );
  });

  test('المسح يحترم المخزون: لا كمية فوق المتاح', () async {
    final product = Product(
      id: LocalStore.instance.newId(),
      categoryId: '',
      name: 'شاي',
      priceYer: 300,
      barcode: '1111111111111',
      stock: 1,
    );
    await repo.addProduct(product);
    final service = BarcodeLookupService(
      productsRepository: repo,
      fetcher: fakeOffNotFound,
    );
    final cart = Cart();
    final found = await service.lookup('1111111111111');
    expect(cart.add(found.product!).isOk, isTrue);
    final again = await service.lookup('1111111111111');
    expect(cart.add(again.product!).isOk, isFalse);
    expect(cart.lines.single.qty, 1);
  });
}
