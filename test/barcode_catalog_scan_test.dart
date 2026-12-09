// اختبارات مسح الباركود في كتالوج الباركود — بلا كاميرا وبلا اتصال حي:
// فحص الباركود الممسوح قبل إسناده (منع التكرار، واسم القاعدة
// العامة)، ووجود زر «مسح بالكاميرا» في حواري الإسناد والتعديل،
// وبقاء الإدخال اليدوي يعمل.

import 'dart:io';
import 'package:dukkan/core/models.dart';
import 'package:dukkan/features/barcode/barcode_assign.dart';
import 'package:dukkan/features/barcode/barcode_lookup.dart';
import 'package:dukkan/features/barcode/barcode_catalog_screen.dart';
import 'package:dukkan/features/products/products_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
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
  late Directory dir;
  late ProductsRepository repo;

  setUp(() async {
    dir = await initTestStore();
    repo = ProductsRepository();
  });

  tearDown(() async {
    await disposeTestStore(dir);
  });

  Product sampleProduct({
    String id = 'prod-1',
    String barcode = '6223001234567',
    String name = 'أرز بسمتي',
  }) =>
      Product(
        id: id,
        categoryId: '',
        name: name,
        priceYer: 1200,
        barcode: barcode,
        stock: 20,
      );

  group('فحص الباركود الممسوح قبل إسناده', () {
    test('باركود مسجَّل لمنتج آخر يُرفض مع اسم المنتج', () async {
      final product = sampleProduct();
      await repo.addProduct(product);
      final check = await checkScannedBarcodeForAssign(
        repo: repo,
        lookup: BarcodeLookupService(
          productsRepository: repo,
          fetcher: fakeOffNotFound,
        ),
        code: '6223001234567',
      );
      expect(check.outcome, ScannedBarcodeOutcome.clash);
      expect(check.clashProductName, 'أرز بسمتي');
    });

    test('التكرار مع المنتج نفسه يُتجاهل عند تعديل باركوده', () async {
      final product = sampleProduct();
      await repo.addProduct(product);
      final check = await checkScannedBarcodeForAssign(
        repo: repo,
        lookup: BarcodeLookupService(
          productsRepository: repo,
          fetcher: fakeOffNotFound,
        ),
        code: '6223001234567',
        exceptProductId: product.id,
      );
      expect(check.outcome, ScannedBarcodeOutcome.unknown);
    });

    test('باركود جديد معروف في القاعدة العامة يعرض اسمه', () async {
      final check = await checkScannedBarcodeForAssign(
        repo: repo,
        lookup: BarcodeLookupService(
          productsRepository: repo,
          fetcher: fakeOffFound,
        ),
        code: '6224001112223',
      );
      expect(check.outcome, ScannedBarcodeOutcome.onlineName);
      expect(check.onlineName, 'بسكويت بالشوكولاتة');
    });

    test('باركود جديد غير معروف في القاعدة العامة', () async {
      final check = await checkScannedBarcodeForAssign(
        repo: repo,
        lookup: BarcodeLookupService(
          productsRepository: repo,
          fetcher: fakeOffNotFound,
        ),
        code: '6224001112223',
      );
      expect(check.outcome, ScannedBarcodeOutcome.unknown);
    });

    test('تعذّر الوصول إلى القاعدة العامة يُبلَّغ كانقطاع', () async {
      final check = await checkScannedBarcodeForAssign(
        repo: repo,
        lookup: BarcodeLookupService(
          productsRepository: repo,
          fetcher: fakeOffOffline,
        ),
        code: '6224001112223',
      );
      expect(check.outcome, ScannedBarcodeOutcome.offline);
    });

    test('باركود فارغ لا يُفحص', () async {
      final check = await checkScannedBarcodeForAssign(
        repo: repo,
        lookup: BarcodeLookupService(
          productsRepository: repo,
          fetcher: fakeOffFound,
        ),
        code: '   ',
      );
      expect(check.outcome, ScannedBarcodeOutcome.unknown);
    });
  });

  group('حوارات كتالوج الباركود', () {
    /// ينفّذ عملية Hive حقيقية (إدخال/إخراج ملفات) داخل runAsync،
    /// لأن هذه العمليات لا تكتمل أبداً داخل منطقة FakeAsync
    /// الخاصة بـ testWidgets — فيثبت pumpAndSettle أو يتجمد await.
    Future<void> runReal(
      WidgetTester tester,
      Future<void> Function() action,
    ) async {
      await tester.runAsync(action);
    }

    Future<void> pumpCatalog(
      WidgetTester tester, {
      Future<String?> Function()? scanBarcode,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BarcodeCatalogScreen(scanBarcode: scanBarcode),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> seedProducts() async {
      await repo.addProduct(sampleProduct());
      await repo.addProduct(
        sampleProduct(id: 'prod-2', barcode: '', name: 'سكر'),
      );
    }

    Future<void> openAssignDialog(WidgetTester tester) async {
      await tester.tap(find.text('إضافة باركود لمنتج'));
      await tester.pumpAndSettle();
      expect(find.text('إضافة باركود لمنتج'), findsWidgets);
    }

    testWidgets('حوار الإسناد فيه زر مسح بالكاميرا مع بقاء الإدخال اليدوي',
        (tester) async {
      await runReal(tester, seedProducts);
      await pumpCatalog(tester);
      await openAssignDialog(tester);
      expect(find.text('مسح بالكاميرا'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
    });

    testWidgets('إسناد باركود مسجَّل لمنتج آخر يُرفض بتنبيه واضح',
        (tester) async {
      await runReal(tester, seedProducts);
      await pumpCatalog(tester);
      await openAssignDialog(tester);
      await tester.enterText(
        find.byType(TextField),
        '6223001234567',
      );
      await tester.tap(find.text('حفظ'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('هذا الباركود مسجَّل لمنتج آخر'),
        findsOneWidget,
      );
      expect(repo.findByBarcode('6223001234567')?.name, 'أرز بسمتي');
      expect(repo.findById('prod-2')?.barcode, isEmpty);
    });

    testWidgets('مسح باركود جديد يملأ الحقل تلقائياً دون كتابة',
        (tester) async {
      await runReal(tester, seedProducts);
      await pumpCatalog(
        tester,
        scanBarcode: () async => '6224001112223',
      );
      await openAssignDialog(tester);
      await tester.tap(find.text('مسح بالكاميرا'));
      await tester.pump();
      await tester.pump();
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller?.text, '6224001112223');
    });

    testWidgets('مسح باركود مسجَّل يعرض تنبيه التكرار داخل الحوار',
        (tester) async {
      await runReal(tester, seedProducts);
      await pumpCatalog(
        tester,
        scanBarcode: () async => '6223001234567',
      );
      await openAssignDialog(tester);
      await tester.tap(find.text('مسح بالكاميرا'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('هذا الباركود مسجَّل لمنتج آخر'),
        findsOneWidget,
      );
      expect(find.textContaining('أرز بسمتي'), findsWidgets);
    });

    testWidgets('حوار التعديل فيه زر مسح بالكاميرا', (tester) async {
      await runReal(tester, seedProducts);
      await pumpCatalog(tester);
      await tester.tap(find.byTooltip('تعديل الباركود'));
      await tester.pumpAndSettle();
      expect(find.text('مسح بالكاميرا'), findsOneWidget);
    });
  });
}
