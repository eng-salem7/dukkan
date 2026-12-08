// اختبارات مزامنة صور المنتجات مع Supabase Storage (المرحلة 6):
// تمييز رابط الشبكة عن المسار المحلي، وبناء مسار التخزين
// والرابط العام، والرفع بمحاكاة بلا اتصال حي، وطابور الرفع
// المعلّق وتنفيذه عند عودة الاتصال، وعرض المصغّرة للرابط.

import 'dart:io';

import 'package:dukkan/core/local_store.dart';
import 'package:dukkan/core/models.dart';
import 'package:dukkan/core/product_image_sync.dart';
import 'package:dukkan/core/sync_service.dart';
import 'package:dukkan/features/products/product_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'test_helpers.dart';

const _testProjectUrl = 'https://testproj.supabase.co';
const _testAnonKey = 'anon-key-test';

SupabaseClient fakeClient() => SupabaseClient(_testProjectUrl, _testAnonKey);

void main() {
  group('تمييز رابط الشبكة عن المسار المحلي', () {
    test('روابط http/https بعيدة، والمسارات المحلية ليست كذلك', () {
      expect(
        isRemoteImagePath(
          'https://testproj.supabase.co/storage/v1/object/public/product-images/p1/product_p1.jpg',
        ),
        isTrue,
      );
      expect(isRemoteImagePath('http://example.com/img.png'), isTrue);
      expect(
        isRemoteImagePath('/docs/dukkan/product_images/product_p1.jpg'),
        isFalse,
      );
      expect(isRemoteImagePath('C:\\images\\p1.jpg'), isFalse);
      expect(isRemoteImagePath(''), isFalse);
      expect(isRemoteImagePath('ftp://example.com/img.png'), isFalse);
    });
  });

  group('مسار التخزين والرابط العام', () {
    test('مسار التخزين: معرّف المنتج كمجلد واسم ملف آمن منه', () {
      expect(
        productImageStoragePath('prod-1', '/tmp/pic.PNG'),
        'prod-1/product_prod-1.png',
      );
      expect(
        productImageStoragePath('prod-1', '/tmp/pic.bmp'),
        'prod-1/product_prod-1.jpg',
      );
      expect(
        productImageStoragePath('abc/../../etc', '/tmp/pic.jpg'),
        'abc_______etc/product_abc_______etc.jpg',
      );
      expect(
        productImageStoragePath('', '/tmp/pic'),
        'unknown/product_unknown.jpg',
      );
    });

    test('الرابط العام: صيغة Supabase مع الحاوية والمسار', () {
      expect(
        productImagePublicUrl(
          _testProjectUrl,
          'prod-1/product_prod-1.png',
        ),
        'https://testproj.supabase.co/storage/v1/object/public/product-images/prod-1/product_prod-1.png',
      );
      expect(
        productImagePublicUrl(
          '$_testProjectUrl///',
          'p1/product_p1.jpg',
        ),
        'https://testproj.supabase.co/storage/v1/object/public/product-images/p1/product_p1.jpg',
      );
    });

    test('getPublicUrl من العميل يطابق الدالة الخالصة', () {
      final client = fakeClient();
      final url = client.storage
          .from(productImagesBucket)
          .getPublicUrl('prod-1/product_prod-1.png');
      expect(
        url,
        productImagePublicUrl(
          _testProjectUrl,
          'prod-1/product_prod-1.png',
        ),
      );
    });
  });

  group('رفع صورة منتج بمحاكاة', () {
    late Directory dir;
    late File localImage;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('dukkan_img_sync_');
      localImage = File('${dir.path}/camera.jpg')
        ..writeAsBytesSync([1, 2, 3, 4]);
    });

    tearDown(() async {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    });

    test('الرفع الناجح يعيد الرابط العام ويستدعي الحاوية والمسار', () async {
      final calls = <({String bucket, String path, File file})>[];
      final sync = ProductImageSync(
        client: fakeClient(),
        uploadFn: ({
          required String bucket,
          required String path,
          required File file,
        }) async {
          calls.add((bucket: bucket, path: path, file: file));
        },
      );
      final url = await sync.uploadProductImage(
        productId: 'prod-7',
        localPath: localImage.path,
      );
      expect(
        url,
        'https://testproj.supabase.co/storage/v1/object/public/product-images/prod-7/product_prod-7.jpg',
      );
      expect(calls, hasLength(1));
      expect(calls.first.bucket, productImagesBucket);
      expect(calls.first.path, 'prod-7/product_prod-7.jpg');
      expect(calls.first.file.path, localImage.path);
    });

    test('فشل الرفع يعيد null بدل رمي خطأ', () async {
      final sync = ProductImageSync(
        client: fakeClient(),
        uploadFn: ({
          required String bucket,
          required String path,
          required File file,
        }) async {
          throw Exception('شبكة مقطوعة');
        },
      );
      final url = await sync.uploadProductImage(
        productId: 'prod-7',
        localPath: localImage.path,
      );
      expect(url, isNull);
    });

    test('ملف مفقود: لا رفع ولا خطأ', () async {
      var called = false;
      final sync = ProductImageSync(
        client: fakeClient(),
        uploadFn: ({
          required String bucket,
          required String path,
          required File file,
        }) async {
          called = true;
        },
      );
      final url = await sync.uploadProductImage(
        productId: 'prod-7',
        localPath: '${dir.path}/missing.jpg',
      );
      expect(url, isNull);
      expect(called, isFalse);
    });

    test('بلا ربط Supabase: لا رفع ولا خطأ', () async {
      var called = false;
      final sync = ProductImageSync(
        uploadFn: ({
          required String bucket,
          required String path,
          required File file,
        }) async {
          called = true;
        },
      );
      expect(sync.canUpload, isFalse);
      final url = await sync.uploadProductImage(
        productId: 'prod-7',
        localPath: localImage.path,
      );
      expect(url, isNull);
      expect(called, isFalse);
    });

    test('resolveImagePath: نجاح يعيد الرابط، وفشل يعيد المسار المحلي ويسجّل مهمة',
        () async {
      late Directory storeDir;
      storeDir = await initTestStore();
      try {
        final ok = ProductImageSync(
          client: fakeClient(),
          uploadFn: ({
            required String bucket,
            required String path,
            required File file,
          }) async {},
        );
        final url = await ok.resolveImagePath(
          productId: 'p-ok',
          localPath: localImage.path,
        );
        expect(url, contains('/storage/v1/object/public/product-images/'));
        expect(ok.pendingUploads, isEmpty);

        final failing = ProductImageSync(
          client: fakeClient(),
          uploadFn: ({
            required String bucket,
            required String path,
            required File file,
          }) async {
            throw Exception('بلا اتصال');
          },
        );
        final kept = await failing.resolveImagePath(
          productId: 'p-fail',
          localPath: localImage.path,
        );
        expect(kept, localImage.path);
        expect(failing.pendingUploads, hasLength(1));
        expect(failing.pendingUploads.first['product_id'], 'p-fail');
        expect(failing.pendingUploads.first['local_path'], localImage.path);
      } finally {
        await disposeTestStore(storeDir);
      }
    });
  });

  group('طابور الرفع المعلّق', () {
    late Directory dir;
    late File localImage;
    late Directory storeDir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('dukkan_img_queue_');
      localImage = File('${dir.path}/camera.jpg')
        ..writeAsBytesSync([1, 2, 3, 4]);
      storeDir = await initTestStore();
    });

    tearDown(() async {
      await disposeTestStore(storeDir);
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    });

    Future<void> seedProduct(String id, {String? imagePath}) async {
      await LocalStore.instance.products.put(
        id,
        Product(
          id: id,
          categoryId: '',
          name: 'سكر',
          priceYer: 500,
          imagePath: imagePath ?? localImage.path,
          stock: 10,
        ).toMap(),
      );
    }

    test('تسجيل مهمة: تُحفظ وتُستبدل عند إعادة التسجيل للمنتج نفسه',
        () async {
      final sync = ProductImageSync();
      await sync.enqueuePendingUpload(
        productId: 'p1',
        localPath: localImage.path,
      );
      expect(sync.pendingUploads, hasLength(1));
      await sync.enqueuePendingUpload(
        productId: 'p1',
        localPath: localImage.path,
      );
      expect(sync.pendingUploads, hasLength(1));
      await sync.enqueuePendingUpload(
        productId: 'p2',
        localPath: localImage.path,
      );
      expect(sync.pendingUploads, hasLength(2));
    });

    test('بلا ملف محلي: لا تُسجَّل مهمة', () async {
      final sync = ProductImageSync();
      await sync.enqueuePendingUpload(
        productId: 'p1',
        localPath: '${dir.path}/missing.jpg',
      );
      await sync.enqueuePendingUpload(productId: 'p2', localPath: '');
      expect(sync.pendingUploads, isEmpty);
    });

    test('تنفيذ المعلّق: يحدّث صورة المنتج برابطها ويسجّل مزامنة الصف',
        () async {
      await seedProduct('p1');
      final sync = ProductImageSync(
        client: fakeClient(),
        uploadFn: ({
          required String bucket,
          required String path,
          required File file,
        }) async {},
      );
      await sync.enqueuePendingUpload(
        productId: 'p1',
        localPath: localImage.path,
      );
      final done = await sync.uploadPending();
      expect(done, 1);
      expect(sync.pendingUploads, isEmpty);
      final product = Product.fromMap(
        Map<String, dynamic>.from(
          LocalStore.instance.products.get('p1') as Map,
        ),
      );
      expect(
        product.imagePath,
        'https://testproj.supabase.co/storage/v1/object/public/product-images/p1/product_p1.jpg',
      );
      final queued = LocalStore.instance.syncQueue.values
          .map((v) => Map<String, dynamic>.from(v as Map))
          .toList();
      expect(
        queued.any(
          (e) =>
              e['table'] == Boxes.products &&
              e['id'] == 'p1' &&
              e['operation'] == 'upsert',
        ),
        isTrue,
      );
    });

    test('فشل تنفيذ المعلّق: تبقى المهمة والمنتج بلا تغيير', () async {
      await seedProduct('p1');
      final sync = ProductImageSync(
        client: fakeClient(),
        uploadFn: ({
          required String bucket,
          required String path,
          required File file,
        }) async {
          throw Exception('بلا اتصال');
        },
      );
      await sync.enqueuePendingUpload(
        productId: 'p1',
        localPath: localImage.path,
      );
      final done = await sync.uploadPending();
      expect(done, 0);
      expect(sync.pendingUploads, hasLength(1));
      final product = Product.fromMap(
        Map<String, dynamic>.from(
          LocalStore.instance.products.get('p1') as Map,
        ),
      );
      expect(product.imagePath, localImage.path);
    });

    test('بلا عميل: لا تنفيذ وتبقى المهام معلّقة', () async {
      await seedProduct('p1');
      final sync = ProductImageSync();
      await sync.enqueuePendingUpload(
        productId: 'p1',
        localPath: localImage.path,
      );
      expect(await sync.uploadPending(), 0);
      expect(sync.pendingUploads, hasLength(1));
    });

    test('منتج محذوف: تُسقَط مهمته', () async {
      await seedProduct('p1');
      final sync = ProductImageSync(
        client: fakeClient(),
        uploadFn: ({
          required String bucket,
          required String path,
          required File file,
        }) async {},
      );
      await sync.enqueuePendingUpload(
        productId: 'p1',
        localPath: localImage.path,
      );
      await LocalStore.instance.products.delete('p1');
      expect(await sync.uploadPending(), 0);
      expect(sync.pendingUploads, isEmpty);
    });

    test('صورة تغيّرت بعد تسجيل المهمة: تُسقَط المهمة بلا رفع', () async {
      await seedProduct('p1', imagePath: '');
      var called = false;
      final sync = ProductImageSync(
        client: fakeClient(),
        uploadFn: ({
          required String bucket,
          required String path,
          required File file,
        }) async {
          called = true;
        },
      );
      await sync.enqueuePendingUpload(
        productId: 'p1',
        localPath: localImage.path,
      );
      expect(await sync.uploadPending(), 0);
      expect(called, isFalse);
      expect(sync.pendingUploads, isEmpty);
    });

    test('SyncService.syncAll ينفّذ الرفوع المعلّقة عند توفر العميل',
        () async {
      await seedProduct('p1');
      final imageSync = ProductImageSync(
        client: fakeClient(),
        uploadFn: ({
          required String bucket,
          required String path,
          required File file,
        }) async {},
      );
      await imageSync.enqueuePendingUpload(
        productId: 'p1',
        localPath: localImage.path,
      );
      final service = SyncService(
        client: fakeClient(),
        imageSync: imageSync,
      );
      // لا صفوف معلّقة في طابور الصفوف؛ لكن الرفع المعلّق يُنفَّذ.
      await service.syncAll();
      expect(imageSync.pendingUploads, isEmpty);
      final product = Product.fromMap(
        Map<String, dynamic>.from(
          LocalStore.instance.products.get('p1') as Map,
        ),
      );
      expect(product.imagePath, contains('/storage/v1/object/public/'));
    });
  });

  group('مصغّرة الصورة مع رابط الشبكة', () {
    testWidgets('رابط بعيد يتعذّر تحميله: تظهر الأيقونة الافتراضية',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ProductImageThumbnail(
              imagePath:
                  'https://testproj.supabase.co/storage/v1/object/public/product-images/p1/product_p1.jpg',
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byIcon(Icons.inventory_2_outlined), findsOneWidget);
    });

    testWidgets('مسار فارغ: الأيقونة الافتراضية', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ProductImageThumbnail(imagePath: ''),
          ),
        ),
      );
      await tester.pump();
      expect(find.byIcon(Icons.inventory_2_outlined), findsOneWidget);
    });
  });
}
