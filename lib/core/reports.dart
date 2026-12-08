// تقارير المبيعات اليومية: تجميع خالص من قوائم محلية (قابل للاختبار دون واجهة).

import 'models.dart';

class TopSeller {
  const TopSeller({required this.productId, required this.name, required this.qty});
  final String productId;
  final String name;
  final double qty;
}

class DailyReport {
  const DailyReport({
    required this.date,
    required this.invoiceCount,
    required this.totalYer,
    required this.cashTotalYer,
    required this.creditTotalYer,
    required this.topSellers,
    required this.totalOutstandingYer,
  });

  final DateTime date;
  final int invoiceCount;
  final double totalYer;
  final double cashTotalYer;
  final double creditTotalYer;
  final List<TopSeller> topSellers;
  final double totalOutstandingYer;
}

bool _isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// يبني تقرير يوم واحد من المبيعات وأصنافها ودفتر الديون.
DailyReport buildDailyReport({
  required DateTime date,
  required List<Sale> sales,
  required List<SaleItem> items,
  required List<Product> products,
  required List<DebtEntry> ledger,
}) {
  final daySales = sales.where((s) => _isSameDay(s.createdAt, date)).toList();
  final daySaleIds = daySales.map((s) => s.id).toSet();

  var cash = 0.0;
  var credit = 0.0;
  for (final sale in daySales) {
    if (sale.type == SaleType.cash) {
      cash += sale.totalYer;
    } else {
      credit += sale.totalYer;
    }
  }

  final qtyByProduct = <String, double>{};
  for (final item in items) {
    if (daySaleIds.contains(item.saleId)) {
      qtyByProduct[item.productId] =
          (qtyByProduct[item.productId] ?? 0) + item.qty;
    }
  }
  final names = {for (final p in products) p.id: p.name};
  final topSellers = qtyByProduct.entries
      .map(
        (e) => TopSeller(
          productId: e.key,
          name: names[e.key] ?? 'منتج محذوف',
          qty: e.value,
        ),
      )
      .toList()
    ..sort((a, b) => b.qty.compareTo(a.qty));

  // أرصدة الديون الإجمالية المستحقة: آخر رصيد مسجّل لكل زبون.
  final latestByCustomer = <String, DebtEntry>{};
  for (final entry in ledger) {
    final current = latestByCustomer[entry.customerId];
    if (current == null || entry.createdAt.isAfter(current.createdAt)) {
      latestByCustomer[entry.customerId] = entry;
    }
  }
  final outstanding = latestByCustomer.values.fold<double>(
    0,
    (sum, entry) => sum + entry.balanceAfter,
  );

  return DailyReport(
    date: date,
    invoiceCount: daySales.length,
    totalYer: cash + credit,
    cashTotalYer: cash,
    creditTotalYer: credit,
    topSellers: topSellers.take(5).toList(),
    totalOutstandingYer: outstanding,
  );
}

/// رصيد زبون واحد = مجموع ديونه ناقص تسديداته.
double customerBalance(String customerId, List<DebtEntry> ledger) {
  var balance = 0.0;
  for (final entry in ledger) {
    if (entry.customerId != customerId) {
      continue;
    }
    balance += entry.kind == DebtKind.debt ? entry.amountYer : -entry.amountYer;
  }
  return balance;
}
