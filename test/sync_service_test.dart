// اختبارات المزامنة: ختم owner_id واستثناء تجزئة PIN من الحمولة.
// الحمولة نفسها خالصة (sanitizeRowForSync) فتُختبر بلا شبكة؛
// ودفع الطابور نفسه لا يُختبر هنا لأنه يحتاج عميل Supabase حياً.

import 'package:dukkan/core/local_store.dart';
import 'package:dukkan/core/sync_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const ownerId = '11111111-2222-3333-4444-555555555555';

  group('stampOwnerId', () {
    test('يختم الصف بمعرّف المالك عند الربط', () {
      final stamped = stampOwnerId({'id': 'x', 'name': 'سكر'}, ownerId);
      expect(stamped['owner_id'], ownerId);
      expect(stamped['name'], 'سكر');
    });

    test('بلا مالك يُعاد الصف كما هو بلا owner_id', () {
      final row = {'id': 'x'};
      expect(stampOwnerId(row, null), row);
      expect(stampOwnerId(row, 'local-user').containsKey('owner_id'), isFalse);
    });

    test('يستبدل owner_id قديماً بمعرّف المالك الحالي', () {
      final stamped = stampOwnerId(
        {'id': 'x', 'owner_id': '99999999-8888-7777-6666-555555555555'},
        ownerId,
      );
      expect(stamped['owner_id'], ownerId);
    });
  });

  group('sanitizeRowForSync', () {
    test('يستثني pin_hash وpin_salt من حمولة الزبائن نهائياً', () {
      final payload = sanitizeRowForSync(Boxes.customers, {
        'id': 'c1',
        'name': 'أحمد',
        'phone': '777000111',
        'pin_hash': 'deadbeef',
        'pin_salt': 'salt123',
        'is_active': true,
      }, ownerId);
      expect(payload.containsKey('pin_hash'), isFalse);
      expect(payload.containsKey('pin_salt'), isFalse);
      expect(payload['name'], 'أحمد');
      expect(payload['phone'], '777000111');
      expect(payload['owner_id'], ownerId);
    });

    test('لا يمسّ الصف المحلي الأصلي عند الاستثناء', () {
      final row = {
        'id': 'c1',
        'pin_hash': 'deadbeef',
        'pin_salt': 'salt123',
      };
      sanitizeRowForSync(Boxes.customers, row, ownerId);
      expect(row['pin_hash'], 'deadbeef');
      expect(row['pin_salt'], 'salt123');
    });

    test('يبقي pin_hash خارج الحمولة حتى بلا مالك مسجّل', () {
      final payload = sanitizeRowForSync(Boxes.customers, {
        'id': 'c1',
        'pin_hash': 'deadbeef',
        'pin_salt': 'salt123',
      }, null);
      expect(payload.containsKey('pin_hash'), isFalse);
      expect(payload.containsKey('pin_salt'), isFalse);
    });

    test('الجداول الأخرى تُختم بالمالك بلا حذف حقول', () {
      final payload = sanitizeRowForSync(Boxes.products, {
        'id': 'p1',
        'name': 'سكر',
        'price_yer': 500,
      }, ownerId);
      expect(payload['owner_id'], ownerId);
      expect(payload['price_yer'], 500);
    });
  });
}
