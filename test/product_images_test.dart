// اختبارات صور المنتجات والتفاصيل (المرحلة 4):
// نموذج المنتج مع صورة ووصف وسعر شراء، وحفظ الصورة محلياً
// باسم آمن مولّد من معرّف المنتج، وعرض الصورة في قائمة
// المنتجات ونقطة البيع، ومزامنة مسارات الصور كنص فقط.

import 'dart:convert';
import 'dart:io';

import 'package:dukkan/app.dart';
import 'package:dukkan/core/auth_service.dart';
import 'package:dukkan/core/local_auth_store.dart';
import 'package:dukkan/core/local_store.dart';
import 'package:dukkan/core/models.dart';
import 'package:dukkan/core/product_image_store.dart';
import 'package:dukkan/core/sync_service.dart';
import 'package:dukkan/features/products/products_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'test_helpers.dart';

/// صورة PNG حقيقية 1×1 (شفافة) لاختبار عرض الصورة.
const _png1x1Base64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

void main() {
  group('نموذج المنتج — صورة ووصف وسعر شراء', () {
    test('دورة كاملة: toMap ثم fromMap تحفظ الحقول الجديدة', () {
      const product = Product(
        id: 'p1',
        categoryId: 'c1',
        name: 'أرز بسمتي',
        priceYer: 1200,
        imagePath: '/docs/dukkan/product_images/product_p1.jpg',
        description: 'أرز بسمتي فاخر، كيس 5 كجم',
        costPrice: 900,
      );
      final restored = Product.fromMap(product.toMap());
      expect(restored.imagePath, product.imagePath);
      expect(restored.description, product.description);
      expect(restored.costPrice, 900);
      expect(restored.hasImage, isTrue);
    });

    test('صف قديم بلا حقول جديدة: قيم افتراضية بلا صورة', () {
      final restored = Product.fromMap({
        'id': 'p-old',
        'category_id': '',
        'name': 'شاي',
        'price_yer': 300,
      });
      expect(restored.imagePath, '');
      expect(restored.description, '');
      expect(restored.costPrice, isNull);
      expect(restored.hasImage, isFalse);
    });

    test('copyWith يحفظ الصورة والوصف وسعر الشراء', () {
      const product = Product(
        id: 'p1',
        categoryId: '',
        name: 'سكر',
        priceYer: 1000,
        imagePath: '/x/product_p1.png',
        description: 'سكر أبيض',
        costPrice: 700,
      );
      final updated = product.copyWith(priceYer: 1100);
      expect(updated.imagePath, '/x/product_p1.png');
      expect(updated.description, 'سكر أبيض');
      expect(updated.costPrice, 700);
      expect(updated.priceYer, 1100);
    });

    test('مزامنة مسارات الصور كنص فقط ضمن صف المنتج', () {
      const product = Product(
        id: 'p1',
        categoryId: '',
        name: 'سكر',
        priceYer: 1000,
        imagePath: '/docs/dukkan/product_images/product_p1.jpg',
        description: 'سكر أبيض',
        costPrice: 700,
      );
      final payload =
          sanitizeRowForSync('products', product.toMap(), null);
      expect(payload['image_path'],
          '/docs/dukkan/product_images/product_p1.jpg');
      expect(payload['description'], 'سكر أبيض');
      expect(payload['cost_price'], 700);
    });
  });

  group('حفظ الصورة محلياً باسم آمن', () {
    late Directory dir;
    late Directory docsDir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('dukkan_img_test_');
      docsDir = Directory('${dir.path}/docs')..createSync();
    });

    tearDown(() async {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    });

    /// ينشئ ملف مصدر وهمي (صورة) ويعيد XFile له.
    Future<XFile> makeSource(String name, List<int> bytes) async {
      final file = File('${dir.path}/$name');
      await file.writeAsBytes(bytes);
      return XFile(file.path);
    }

    test('اسم الملف الآمن: يطهّر معرّفاً فيه / و.. ويحفظ الامتداد',
        () {
      expect(
        productImageFilename('abc/../../etc', '/tmp/pic.PNG'),
        'product_abc_______etc.png',
      );
      expect(
        productImageFilename('prod-1_2', '/tmp/pic.bmp'),
        'product_prod-1_2.jpg',
      );
      expect(
        productImageFilename('', '/tmp/pic'),
        'product_unknown.jpg',
      );
    });

    test('الحفظ ينسخ الملف إلى dukkan/product_images باسم المنتج',
        () async {
      final store = ProductImageStore(documentsDirectory: docsDir);
      final source = await makeSource('camera.jpg', [1, 2, 3, 4]);
      final savedPath = await store.saveProductImage(
        productId: 'prod-7',
        source: source,
      );
      expect(
        savedPath,
        '${docsDir.path}/dukkan/product_images/product_prod-7.jpg',
      );
      final saved = File(savedPath);
      expect(await saved.exists(), isTrue);
      expect(await saved.readAsBytes(), [1, 2, 3, 4]);
    });

    test('حفظ ثانٍ للمنتج نفسه يستبدل صورته ولا يضيف ملفاً', () async {
      final store = ProductImageStore(documentsDirectory: docsDir);
      final first = await makeSource('a.jpg', [1, 1, 1]);
      final second = await makeSource('b.jpg', [2, 2, 2]);
      final path1 =
          await store.saveProductImage(productId: 'p9', source: first);
      final path2 =
          await store.saveProductImage(productId: 'p9', source: second);
      expect(path1, path2);
      expect(await File(path2).readAsBytes(), [2, 2, 2]);
      final imagesDir =
          Directory('${docsDir.path}/dukkan/product_images');
      expect(await imagesDir.list().length, 1);
    });

    test('حذف صورة منتج يزيل ملفها، وغياب الملف لا يرمي خطأ',
        () async {
      final store = ProductImageStore(documentsDirectory: docsDir);
      final source = await makeSource('x.png', [9, 9]);
      final savedPath = await store.saveProductImage(
        productId: 'p-del',
        source: source,
      );
      await store.deleteProductImage(savedPath);
      expect(await File(savedPath).exists(), isFalse);
      await store.deleteProductImage(savedPath);
      await store.deleteProductImage('');
    });
  });

  group('مستودع المنتجات — حفظ الحقول الجديدة في Hive', () {
    late Directory dir;
    late ProductsRepository repo;

    setUp(() async {
      dir = await initTestStore();
      repo = ProductsRepository();
    });

    tearDown(() async {
      await disposeTestStore(dir);
    });

    test('منتج مع صورة ووصف وسعر شراء يُسترجع كما هو', () async {
      final product = Product(
        id: LocalStore.instance.newId(),
        categoryId: '',
        name: 'أرز بسمتي',
        priceYer: 1200,
        imagePath: '/docs/dukkan/product_images/product_x.jpg',
        description: 'أرز بسمتي فاخر',
        costPrice: 900,
        stock: 20,
      );
      await repo.addProduct(product);
      final found = repo.findById(product.id)!;
      expect(found.imagePath, product.imagePath);
      expect(found.description, 'أرز بسمتي فاخر');
      expect(found.costPrice, 900);
      expect(found.hasImage, isTrue);
    });

    test('تعديل منتج يحدّث صورته ووصفه', () async {
      final product = Product(
        id: LocalStore.instance.newId(),
        categoryId: '',
        name: 'شاي',
        priceYer: 300,
        stock: 10,
      );
      await repo.addProduct(product);
      await repo.updateProduct(
        product.copyWith(
          imagePath: '/docs/img.jpg',
          description: 'شاي أحمر',
        ),
      );
      final found = repo.findById(product.id)!;
      expect(found.imagePath, '/docs/img.jpg');
      expect(found.description, 'شاي أحمر');
    });
  });

  group('عرض صورة المنتج في الواجهة', () {
    late Directory dir;

    setUp(() async {
      dir = await initTestStore();
      AuthService.instance.currentUser.value = null;
    });

    tearDown(() async {
      AuthService.instance.currentUser.value = null;
      await disposeTestStore(dir);
    });

    Future<void> signInAsOwner() async {
      await LocalAuthStore().createUser(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      final result = await AuthService.instance.signIn(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      expect(result.isOk, isTrue);
    }

    /// منتج بصورة ملف حقيقية + منتج بلا صورة.
    Future<void> seedProducts() async {
      final imageFile = File('${dir.path}/prod.png')
        ..writeAsBytesSync(base64Decode(_png1x1Base64));
      await ProductsRepository().addProduct(
        Product(
          id: 'p-img',
          categoryId: '',
          name: 'أرز بسمتي',
          priceYer: 1200,
          imagePath: imageFile.path,
          description: 'أرز بسمتي فاخر',
          costPrice: 900,
          stock: 20,
        ),
      );
      await ProductsRepository().addProduct(
        const Product(
          id: 'p-noimg',
          categoryId: '',
          name: 'ملح',
          priceYer: 100,
          stock: 10,
        ),
      );
    }

    testWidgets('قائمة المنتجات: صورة للمنتج المصوَّر وأيقونة لمن بلا صورة',
        (tester) async {
      await tester.runAsync(signInAsOwner);
      await tester.runAsync(seedProducts);
      await tester.pumpWidget(const DukkanApp());
      await tester.pumpAndSettle();
      await tester.tap(find.text('المنتجات').first);
      await tester.pumpAndSettle();
      expect(find.text('أرز بسمتي'), findsOneWidget);
      expect(find.text('ملح'), findsOneWidget);
      expect(find.textContaining('أرز بسمتي فاخر'), findsOneWidget);
      // صورة ملف واحدة للمنتج المصوَّر…
      expect(find.byType(Image), findsOneWidget);
      // …وأيقونة افتراضية واحدة للمنتج بلا صورة.
      expect(find.byIcon(Icons.inventory_2_outlined), findsOneWidget);
    });

    testWidgets('نقطة البيع: صورة للمنتج المصوَّر وأيقونة لمن بلا صورة',
        (tester) async {
      await tester.runAsync(signInAsOwner);
      await tester.runAsync(seedProducts);
      await tester.pumpWidget(const DukkanApp());
      await tester.pumpAndSettle();
      expect(find.text('أرز بسمتي'), findsOneWidget);
      expect(find.text('ملح'), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
      expect(find.byIcon(Icons.inventory_2_outlined), findsOneWidget);
    });
  });
}
