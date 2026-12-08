import 'package:dukkan/core/cart.dart';
import 'package:dukkan/core/models.dart';
import 'package:flutter_test/flutter_test.dart';

Product _product({double stock = 10, double price = 500}) => Product(
      id: 'p1',
      categoryId: 'c1',
      name: 'سكر',
      priceYer: price,
      stock: stock,
    );

void main() {
  test('إضافة منتج وحساب الإجمالي', () {
    final cart = Cart();
    expect(cart.add(_product()).isOk, isTrue);
    expect(cart.total, 500);
    expect(cart.add(_product()).isOk, isTrue);
    expect(cart.total, 1000);
  });

  test('منع كمية أكبر من المخزون برسالة واضحة', () {
    final cart = Cart();
    final product = _product(stock: 2);
    expect(cart.add(product, qty: 2).isOk, isTrue);
    final result = cart.add(product);
    expect(result.isOk, isFalse);
    expect(result.error, contains('أكبر من المخزون'));
    expect(cart.lines.single.qty, 2);
  });

  test('تعديل الكمية وحذف السطر عند الصفر', () {
    final cart = Cart();
    cart.add(_product(stock: 5), qty: 3);
    expect(cart.setQty('p1', 5).isOk, isTrue);
    expect(cart.setQty('p1', 6).isOk, isFalse);
    expect(cart.setQty('p1', 0).isOk, isTrue);
    expect(cart.isEmpty, isTrue);
  });

  test('المنتج غير المفعّل لا يُضاف', () {
    final cart = Cart();
    final product = _product().copyWith(isActive: false);
    expect(cart.add(product).isOk, isFalse);
  });

  test('إلغاء السلة يفرغها', () {
    final cart = Cart();
    cart.add(_product());
    cart.clear();
    expect(cart.isEmpty, isTrue);
    expect(cart.total, 0);
  });
}
