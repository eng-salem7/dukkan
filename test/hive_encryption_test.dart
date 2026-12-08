// اختبارات تشفير Hive: مفتاح التشفير في التخزين الآمن،
// وفتح الصناديق مشفّرة، وترحيل صناديق قديمة بلا تشفير.

import 'dart:io';
import 'dart:typed_data';
import 'package:dukkan/core/hive_encryption.dart';
import 'package:dukkan/core/local_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  group('HiveEncryptionKeyProvider', () {
    test('يعيد المفتاح نفسه عند الاستدعاء الثاني ولا يولّد جديداً',
        () async {
      final stored = <String, String>{};
      final provider = HiveEncryptionKeyProvider(
        read: (key) async => stored[key],
        write: (key, value) async {
          stored[key] = value;
        },
      );
      final first = await provider.getOrCreateKey();
      expect(first.length, 32);
      final second = await provider.getOrCreateKey();
      expect(second, first);
      expect(stored.length, 1);
    });

    test('peekKey يعيد null بلا مفتاح، والمفتاح بعد حفظه', () async {
      final stored = <String, String>{};
      final provider = HiveEncryptionKeyProvider(
        read: (key) async => stored[key],
        write: (key, value) async {
          stored[key] = value;
        },
      );
      expect(await provider.peekKey(), isNull);
      final key = HiveEncryptionKeyProvider.generateKey();
      expect(key.length, 32);
      await provider.storeKey(key);
      expect(await provider.peekKey(), key);
    });

    test('قيمة محفوظة تالفة تُستبدل بمفتاح جديد صالح', () async {
      final stored = <String, String>{'dukkan_hive_key': 'ليست-base64'};
      final provider = HiveEncryptionKeyProvider(
        read: (key) async => stored[key],
        write: (key, value) async {
          stored[key] = value;
        },
      );
      final key = await provider.getOrCreateKey();
      expect(key.length, 32);
      expect(stored['dukkan_hive_key'], isNot('ليست-base64'));
    });

    test('قيمة محفوظة قصيرة (ليست 32 بايت) تُستبدل بمفتاح جديد',
        () async {
      final stored = <String, String>{'dukkan_hive_key': 'aGVsbG8='};
      final provider = HiveEncryptionKeyProvider(
        read: (key) async => stored[key],
        write: (key, value) async {
          stored[key] = value;
        },
      );
      final key = await provider.getOrCreateKey();
      expect(key.length, 32);
    });
  });

  group('LocalStore.openEncrypted', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('dukkan_enc_test_');
      Hive.init(dir.path);
    });

    tearDown(() async {
      await LocalStore.instance.close();
      await Hive.deleteFromDisk();
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    });

    test('صناديق بلا تشفير تُرحَّل إلى مشفّرة مع بقاء البيانات',
        () async {
      final key = HiveEncryptionKeyProvider.generateKey();
      await LocalStore.instance.open();
      await LocalStore.instance.products
          .put('p1', {'id': 'p1', 'name': 'سكر'});
      await LocalStore.instance.close();
      // الترحيل من صناديق بلا تشفير إلى مشفّرة.
      await LocalStore.instance.migratePlaintextToEncrypted(key);
      expect(
        (LocalStore.instance.products.get('p1') as Map)['name'],
        'سكر',
      );
      await LocalStore.instance.close();
      // الفتح بالمفتاح الصحيح يقرأ البيانات.
      await LocalStore.instance.openEncrypted(key);
      expect(
        (LocalStore.instance.products.get('p1') as Map)['name'],
        'سكر',
      );
    });

    test('فتح جديد مشفّر من البداية يعمل', () async {
      final key =
          Uint8List.fromList(List<int>.generate(32, (i) => i * 2 % 256));
      await LocalStore.instance.openEncrypted(key);
      await LocalStore.instance.customers.put(
        'c1',
        {'id': 'c1', 'name': 'أحمد'},
      );
      await LocalStore.instance.close();
      await LocalStore.instance.openEncrypted(key);
      expect(
        (LocalStore.instance.customers.get('c1') as Map)['name'],
        'أحمد',
      );
    });
  });
}
