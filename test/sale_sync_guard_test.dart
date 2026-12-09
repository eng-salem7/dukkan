// اختبار حارس المزامنة للفاتورة المغلقة (المرحلة 9).
// ملف مستقل بلا اختبارات واجهة: فاختبار خادم HTTP محلي
// يحتاج عميل HTTP حقيقياً، وربط اختبارات الواجهة
// (TestWidgetsFlutterBinding) يحاكي كل طلبات HTTP برمز 400
// فلا يصل أي طلب إلى الخادم. لذلك يعيش هذا الاختبار وحده هنا.
// يتحقق عبر خادم محلي من أن فاتورة مغلقة لا يطابق إجماليها
// بنودها لا تُدفع إلى الخادم أبداً، وأنها تُدفع بعد تصحيحها.

import 'dart:io';

import 'package:dukkan/core/local_store.dart';
import 'package:dukkan/core/models.dart';
import 'package:dukkan/core/shop_context.dart';
import 'package:dukkan/core/sync_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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

  group('حارس المزامنة للفاتورة المغلقة', () {
    test('فاتورة مغلقة غير مطابقة لا تُدفع إلى الخادم', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final seenPaths = <String>[];
      server.listen((request) async {
        seenPaths.add(request.uri.path);
        request.response.statusCode = 201;
        request.response.headers.contentType = ContentType.json;
        request.response.write('[]');
        await request.response.close();
      });
      try {
        final client = SupabaseClient(
          'http://127.0.0.1:${server.port}',
          'test-key',
        );
        final service = SyncService(client: client);
        const saleId = 'sale-guard-1';
        final sale = Sale(
          id: saleId,
          type: SaleType.cash,
          totalYer: 1400,
          paidYer: 1400,
          isFinal: true,
        );
        await LocalStore.instance.sales.put(saleId, sale.toMap());
        await LocalStore.instance.saleItems.put(
          'item-guard-1',
          const SaleItem(
            id: 'item-guard-1',
            saleId: saleId,
            productId: 'p1',
            qty: 3,
            priceSnapshot: 500,
          ).toMap(),
        );
        await LocalStore.instance.enqueueSync(Boxes.sales, saleId, 'upsert');
        await service.syncAll();
        // الإجمالي 1400 ≠ مجموع البنود 1500: لا طلب إلى الخادم،
        // والعملية تبقى في الطابور.
        expect(seenPaths, isEmpty);
        expect(service.pendingCount, 1);

        // بعد تصحيح الإجمالي إلى 1500 تُدفع الفاتورة.
        final fixed = sale.copyWith(totalYer: 1500, paidYer: 1500);
        await LocalStore.instance.sales.put(saleId, fixed.toMap());
        await service.syncAll();
        expect(seenPaths, contains('/rest/v1/sales'));
        expect(service.pendingCount, 0);
      } finally {
        await server.close(force: true);
      }
    });
  });

}
