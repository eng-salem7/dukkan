import 'package:dukkan/core/models.dart';
import 'package:dukkan/core/reports.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final today = DateTime(2026, 12, 8, 10);
  final yesterday = DateTime(2026, 12, 7, 10);

  Sale makeSale(String id, SaleType type, double total, DateTime at) => Sale(
        id: id,
        type: type,
        totalYer: total,
        paidYer: type == SaleType.cash ? total : 0,
        createdAt: at,
      );

  test('تقرير اليوم: عدد الفواتير والإجمالي والكاش مقابل الآجل', () {
    final report = buildDailyReport(
      date: today,
      sales: [
        makeSale('s1', SaleType.cash, 1500, today),
        makeSale('s2', SaleType.credit, 2000, today),
        makeSale('s3', SaleType.cash, 9999, yesterday),
      ],
      items: const [],
      products: const [],
      ledger: const [],
    );
    expect(report.invoiceCount, 2);
    expect(report.totalYer, 3500);
    expect(report.cashTotalYer, 1500);
    expect(report.creditTotalYer, 2000);
  });

  test('الأكثر مبيعاً مرتبة بالكمية وتستثني مبيعات الأمس', () {
    final sugar = Product(
      id: 'p1',
      categoryId: '',
      name: 'سكر',
      priceYer: 500,
      stock: 0,
    );
    final rice = Product(
      id: 'p2',
      categoryId: '',
      name: 'أرز',
      priceYer: 1200,
      stock: 0,
    );
    final report = buildDailyReport(
      date: today,
      sales: [makeSale('s1', SaleType.cash, 100, today)],
      items: [
        SaleItem(id: 'i1', saleId: 's1', productId: 'p1', qty: 3, priceSnapshot: 500),
        SaleItem(id: 'i2', saleId: 's1', productId: 'p2', qty: 7, priceSnapshot: 1200),
        SaleItem(id: 'i3', saleId: 's3', productId: 'p1', qty: 99, priceSnapshot: 500),
      ],
      products: [sugar, rice],
      ledger: const [],
    );
    expect(report.topSellers.length, 2);
    expect(report.topSellers.first.name, 'أرز');
    expect(report.topSellers.first.qty, 7);
  });

  test('إجمالي الديون المستحقة من آخر رصيد لكل زبون', () {
    final report = buildDailyReport(
      date: today,
      sales: const [],
      items: const [],
      products: const [],
      ledger: [
        DebtEntry(
          id: 'd1',
          customerId: 'c1',
          kind: DebtKind.debt,
          amountYer: 1000,
          balanceAfter: 1000,
          createdAt: today,
        ),
        DebtEntry(
          id: 'd2',
          customerId: 'c1',
          kind: DebtKind.payment,
          amountYer: 400,
          balanceAfter: 600,
          createdAt: today.add(const Duration(hours: 1)),
        ),
        DebtEntry(
          id: 'd3',
          customerId: 'c2',
          kind: DebtKind.debt,
          amountYer: 2500,
          balanceAfter: 2500,
          createdAt: today,
        ),
      ],
    );
    expect(report.totalOutstandingYer, 3100);
  });

  test('رصيد زبون = ديونه ناقص تسديداته', () {
    final ledger = [
      DebtEntry(
        id: 'd1',
        customerId: 'c1',
        kind: DebtKind.debt,
        amountYer: 1000,
        balanceAfter: 1000,
      ),
      DebtEntry(
        id: 'd2',
        customerId: 'c1',
        kind: DebtKind.payment,
        amountYer: 300,
        balanceAfter: 700,
      ),
      DebtEntry(
        id: 'd3',
        customerId: 'c2',
        kind: DebtKind.debt,
        amountYer: 500,
        balanceAfter: 500,
      ),
    ];
    expect(customerBalance('c1', ledger), 700);
    expect(customerBalance('c2', ledger), 500);
    expect(customerBalance('c3', ledger), 0);
  });
}
