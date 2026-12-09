// اختبارات رمز QR للدكان: استخراج الرمز من نص ممسوح، وزر
// المسح في شاشة رمز الدكان (بماسح محقون بلا كاميرا)، وحوار
// رمز QR في شاشة طلبات الدكاكين.

import 'dart:io';

import 'package:dukkan/core/models.dart';
import 'package:dukkan/core/shop_context.dart';
import 'package:dukkan/core/shop_service.dart';
import 'package:dukkan/features/admin/shop_requests_screen.dart';
import 'package:dukkan/features/auth/auth_gate.dart';
import 'package:dukkan/features/auth/shop_code_barcode.dart';
import 'package:dukkan/features/auth/shop_code_screen.dart';
import 'package:dukkan/features/auth/shop_qr_code.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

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

  Future<void> runReal(
    WidgetTester tester,
    Future<void> Function() action, {
    bool Function()? waitFor,
  }) async {
    await tester.runAsync(() async {
      await action();
      if (waitFor != null) {
        final deadline = DateTime.now().add(const Duration(seconds: 10));
        while (!waitFor() && DateTime.now().isBefore(deadline)) {
          await Future.delayed(const Duration(milliseconds: 20));
        }
        await Future.delayed(const Duration(milliseconds: 300));
      }
    });
  }

  group('extractShopCodeFromScan — استخراج رمز الدكان من نص ممسوح', () {
    test('الرمز نفسه بصيغ مختلفة', () {
      expect(extractShopCodeFromScan('DK-0001'), 'DK-0001');
      expect(extractShopCodeFromScan('dk-0002'), 'DK-0002');
      expect(extractShopCodeFromScan('DK0003'), 'DK-0003');
      expect(extractShopCodeFromScan('DK 0004'), 'DK-0004');
      expect(extractShopCodeFromScan('  DK-0005  '), 'DK-0005');
    });

    test('رمز مسبوق ببادئة أو داخل رابط', () {
      expect(extractShopCodeFromScan('dukkan:DK-0006'), 'DK-0006');
      expect(
        extractShopCodeFromScan('https://dukkan.example/s/DK-0007'),
        'DK-0007',
      );
      expect(extractShopCodeFromScan('دكان DK-0008'), 'DK-0008');
    });

    test('قيم مرفوضة تعيد null', () {
      // باركود منتج رقمي EAN — ليس رمز دكان.
      expect(extractShopCodeFromScan('6223001234567'), isNull);
      // رمز ناقص الأرقام.
      expect(extractShopCodeFromScan('DK-001'), isNull);
      // رمز بخمسة أرقام.
      expect(extractShopCodeFromScan('DK-00012'), isNull);
      // بلا أحرف DK.
      expect(extractShopCodeFromScan('0001'), isNull);
      expect(extractShopCodeFromScan('DK-ABCD'), isNull);
      expect(extractShopCodeFromScan(''), isNull);
      expect(extractShopCodeFromScan('   '), isNull);
    });
  });

  group('واجهة — مسح رمز QR في شاشة رمز الدكان', () {
    Widget screen({
      ShopCodeChecker? checker,
      Future<String?> Function()? scanQrCode,
    }) {
      return MaterialApp(
        home: FlutterMaterialScope(
          child: ShopCodeScreen(
            checker: checker ?? (_) async => ShopCodeStatus.approved,
            scanQrCode: scanQrCode,
          ),
        ),
      );
    }

    testWidgets('زر المسح موجود', (tester) async {
      await tester.pumpWidget(screen());
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('shop-code-scan-qr')), findsOneWidget);
      expect(find.text('مسح رمز QR للدكان'), findsOneWidget);
    });

    testWidgets('مسح رمز صالح يملأ الحقل ويرسله تلقائياً', (tester) async {
      await tester.pumpWidget(
        screen(scanQrCode: () async => 'DK-0001'),
      );
      await tester.pumpAndSettle();
      await runReal(
        tester,
        () async =>
            tester.tap(find.byKey(const Key('shop-code-scan-qr'))),
        waitFor: () => ShopContext.instance.shopCode != null,
      );
      await tester.pumpAndSettle();
      expect(ShopContext.instance.shopCode, 'DK-0001');
      expect(find.text('DK-0001'), findsOneWidget);
    });

    testWidgets('مسح رمز صالح بصيغة DK0001 يوحّد الرمز ويرسله',
        (tester) async {
      await tester.pumpWidget(
        screen(scanQrCode: () async => 'DK0002'),
      );
      await tester.pumpAndSettle();
      await runReal(
        tester,
        () async =>
            tester.tap(find.byKey(const Key('shop-code-scan-qr'))),
        waitFor: () => ShopContext.instance.shopCode != null,
      );
      await tester.pumpAndSettle();
      expect(ShopContext.instance.shopCode, 'DK-0002');
    });

    testWidgets('مسح باركود منتج يظهر خطأ ولا يُحفظ', (tester) async {
      await tester.pumpWidget(
        screen(scanQrCode: () async => '6223001234567'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('shop-code-scan-qr')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('هذا ليس رمز QR لدكان'),
        findsOneWidget,
      );
      expect(ShopContext.instance.shopCode, isNull);
    });

    testWidgets('إلغاء المسح لا يغيّر شيئاً', (tester) async {
      await tester.pumpWidget(
        screen(scanQrCode: () async => null),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('shop-code-scan-qr')));
      await tester.pumpAndSettle();
      expect(ShopContext.instance.shopCode, isNull);
      expect(find.textContaining('هذا ليس رمز QR لدكان'), findsNothing);
    });
  });

  group('واجهة — رمز QR في شاشة طلبات الدكاكين', () {
    testWidgets('زر QR يفتح حواراً فيه رمز QR للدكان', (tester) async {
      final shops = <String, Shop>{
        'sh-2': Shop(id: 'sh-2', code: 'DK-0002'),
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
      expect(find.text('دكان DK-0002'), findsOneWidget);
      await tester.tap(find.byKey(const Key('shop-qr-sh-2')));
      await tester.pumpAndSettle();
      expect(find.byType(ShopQrCode), findsOneWidget);
      expect(find.text('رمز QR — دكان DK-0002'), findsOneWidget);
    });
  });
}
