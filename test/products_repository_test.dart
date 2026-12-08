import 'dart:io';
import 'package:dukkan/core/local_store.dart';
import 'package:dukkan/core/models.dart';
import 'package:dukkan/features/products/products_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'test_helpers.dart';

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

  test('إضافة منتج ثم البحث بالاسم والباركود', () async {
    final product = Product(
      id: LocalStore.instance.newId(),
      categoryId: '',
      name: 'أرز بسمتي',
      priceYer: 1200,
      barcode: '6223001234567',
      stock: 20,
      lowStockThreshold: 5,
    );
    await repo.addProduct(product);
    expect(repo.search('أرز').length, 1);
    expect(repo.search('6223001234567').length, 1);
    expect(repo.search('سكر'), isEmpty);
    expect(repo.findById(product.id)?.name, 'أرز بسمتي');
  });

  test('تعديل السعر وحذف المنتج', () async {
    final product = Product(
      id: LocalStore.instance.newId(),
      categoryId: '',
      name: 'شاي',
      priceYer: 300,
      stock: 10,
    );
    await repo.addProduct(product);
    await repo.updateProduct(product.copyWith(priceYer: 350));
    expect(repo.findById(product.id)?.priceYer, 350);
    await repo.deleteProduct(product.id);
    expect(repo.findById(product.id), isNull);
  });

  test('تنبيه نقص المخزون: المخزون عند الحد أو دونه', () async {
    final low = Product(
      id: LocalStore.instance.newId(),
      categoryId: '',
      name: 'ملح',
      priceYer: 100,
      stock: 3,
      lowStockThreshold: 5,
    );
    final ok = Product(
      id: LocalStore.instance.newId(),
      categoryId: '',
      name: 'زيت',
      priceYer: 2000,
      stock: 10,
      lowStockThreshold: 5,
    );
    await repo.addProduct(low);
    await repo.addProduct(ok);
    final lowStock = repo.lowStockProducts();
    expect(lowStock.length, 1);
    expect(lowStock.single.name, 'ملح');
    expect(low.isLowStock, isTrue);
    expect(ok.isLowStock, isFalse);
  });

  test('إضافة تصنيف وإدراجه', () async {
    final category = await repo.addCategory('مواد غذائية');
    expect(category.name, 'مواد غذائية');
    expect(repo.listCategories().length, 1);
  });
}
