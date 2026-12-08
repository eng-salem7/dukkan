import 'dart:io';
import 'package:dukkan/core/cart.dart';
import 'package:dukkan/core/local_store.dart';
import 'package:dukkan/core/models.dart';
import 'package:dukkan/features/debts/debts_repository.dart';
import 'package:dukkan/features/pos/pos_service.dart';
import 'package:dukkan/features/products/products_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'test_helpers.dart';

void main() {
  late Directory dir;
  late ProductsRepository productsRepo;
  late CustomersRepository customersRepo;
  late DebtsService debts;
  late PosService pos;

  setUp(() async {
    dir = await initTestStore();
    productsRepo = ProductsRepository();
    customersRepo = CustomersRepository();
    debts = DebtsService();
    pos = PosService();
  });

  tearDown(() async {
    await disposeTestStore(dir);
  });

  Future<Product> seedProduct({double stock = 10}) async {
    final product = Product(
      id: LocalStore.instance.newId(),
      categoryId: '',
      name: 'سكر',
      priceYer: 500,
      stock: stock,
    );
    await productsRepo.addProduct(product);
    return product;
  }

  Future<Customer> seedCustomer() async {
    final customer = Customer(
      id: LocalStore.instance.newId(),
      name: 'أحمد',
      phone: '777000000',
    );
    await customersRepo.addCustomer(customer);
    return customer;
  }

  test('بيع كاش يخصم المخزون ويحفظ الفاتورة وأصنافها', () async {
    final product = await seedProduct(stock: 10);
    final cart = Cart()..add(product, qty: 3);
    final result = await pos.checkout(cart: cart, type: SaleType.cash);
    expect(result.isOk, isTrue);
    expect(result.sale!.totalYer, 1500);
    expect(result.sale!.paidYer, 1500);
    expect(result.sale!.remainingYer, 0);
    expect(productsRepo.findById(product.id)?.stock, 7);
    expect(result.items.single.priceSnapshot, 500);
  });

  test('بيع آجل بلا زبون مرفوض، ومع زبون يسجّل ديناً', () async {
    final product = await seedProduct(stock: 10);
    final cart = Cart()..add(product, qty: 2);
    final noCustomer = await pos.checkout(cart: cart, type: SaleType.credit);
    expect(noCustomer.isOk, isFalse);
    expect(noCustomer.error, contains('زبون'));
    expect(productsRepo.findById(product.id)?.stock, 10);

    final customer = await seedCustomer();
    final cart2 = Cart()..add(product, qty: 2);
    final ok = await pos.checkout(
      cart: cart2,
      type: SaleType.credit,
      customerId: customer.id,
    );
    expect(ok.isOk, isTrue);
    expect(ok.sale!.remainingYer, 1000);
    expect(debts.balanceOf(customer.id), 1000);
    expect(productsRepo.findById(product.id)?.stock, 8);
  });

  test('بيع كمية أكبر من المخزون مرفوض ولا يخصم شيئاً', () async {
    final product = await seedProduct(stock: 2);
    final cart = Cart();
    // تجاوز التحقق المحلي عمداً بمحاكاة سلة فيها كمية أكبر من المخزون
    // عبر منتج بنسخة مخزون أعلى ثم خفض المخزون قبل إتمام البيع.
    final stale = product.copyWith(stock: 5);
    cart.add(stale, qty: 4);
    final result = await pos.checkout(cart: cart, type: SaleType.cash);
    expect(result.isOk, isFalse);
    expect(result.error, contains('أكبر من المخزون'));
    expect(productsRepo.findById(product.id)?.stock, 2);
  });

  test('سلة فارغة مرفوضة', () async {
    final result = await pos.checkout(cart: Cart(), type: SaleType.cash);
    expect(result.isOk, isFalse);
  });

  test('تسديد جزئي ثم كلي يصفّر الرصيد، وتسديد زائد مرفوض', () async {
    final customer = await seedCustomer();
    await debts.recordDebt(customerId: customer.id, amountYer: 1000);
    expect(debts.balanceOf(customer.id), 1000);

    final partial = await debts.recordPayment(
      customerId: customer.id,
      amountYer: 400,
    );
    expect(partial.isOk, isTrue);
    expect(debts.balanceOf(customer.id), 600);

    final over = await debts.recordPayment(
      customerId: customer.id,
      amountYer: 700,
    );
    expect(over.isOk, isFalse);
    expect(debts.balanceOf(customer.id), 600);

    final full = await debts.recordPayment(
      customerId: customer.id,
      amountYer: 600,
    );
    expect(full.isOk, isTrue);
    expect(debts.balanceOf(customer.id), 0);

    final ledger = debts.ledgerFor(customer.id);
    expect(ledger.length, 3);
    expect(ledger.first.kind, DebtKind.payment);
    expect(ledger.first.balanceAfter, 0);
  });
}
