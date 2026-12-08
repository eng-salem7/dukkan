// بيانات الإيصال وكشف الزبون لملف PDF — دوال خالصة بلا واجهات
// ولا تحميل خطوط، فتُختبر مباشرة: العناصر والمبالغ والمدفوع والمتبقي.
// التنسيق بأرقام مشرقية (formatting.dart) كما في باقي التطبيق.

import 'formatting.dart';
import 'models.dart';
import 'reports.dart';

/// سطر مشتريات واحد في الإيصال أو الكشف.
class ReceiptLine {
  const ReceiptLine({
    required this.productName,
    required this.qty,
    required this.unitPrice,
    required this.total,
    this.dateText = '',
  });

  final String productName;
  final double qty;
  final double unitPrice;
  final double total;

  /// تاريخ الفاتورة (في الكشف فقط؛ فارغ في الإيصال).
  final String dateText;

  String get qtyText => formatQty(qty, 'قطعة');
  String get unitPriceText => formatYer(unitPrice);
  String get totalText => formatYer(total);
}

/// بيانات إيصال فاتورة واحدة.
class ReceiptData {
  const ReceiptData({
    required this.shopName,
    required this.customerName,
    required this.dateText,
    required this.saleTypeLabel,
    required this.lines,
    required this.totalYer,
    required this.paidYer,
    required this.remainingYer,
  });

  final String shopName;
  final String customerName;
  final String dateText;
  final String saleTypeLabel;
  final List<ReceiptLine> lines;
  final double totalYer;
  final double paidYer;
  final double remainingYer;

  String get totalText => formatYer(totalYer);
  String get paidText => formatYer(paidYer);
  String get remainingText => formatYer(remainingYer);
}

/// يبني بيانات إيصال فاتورة واحدة من الفاتورة وأصنافها وأسماء المنتجات.
ReceiptData buildReceiptData({
  required String shopName,
  required Sale sale,
  required List<SaleItem> items,
  required Map<String, Product> productsById,
  String customerName = '',
}) {
  final lines = items.map((item) {
    final product = productsById[item.productId];
    return ReceiptLine(
      productName: product?.name ?? 'منتج',
      qty: item.qty,
      unitPrice: item.priceSnapshot,
      total: item.lineTotal,
    );
  }).toList();
  return ReceiptData(
    shopName: shopName,
    customerName: customerName,
    dateText:
        '${formatDate(sale.createdAt)} — ${formatTime(sale.createdAt)}',
    saleTypeLabel: sale.type.label,
    lines: lines,
    totalYer: sale.totalYer,
    paidYer: sale.paidYer,
    remainingYer: sale.remainingYer,
  );
}

/// دفعة واحدة في كشف الزبون.
class StatementPayment {
  const StatementPayment({
    required this.dateText,
    required this.amountYer,
  });

  final String dateText;
  final double amountYer;

  String get amountText => formatYer(amountYer);
}

/// بيانات كشف حساب زبون: مشترياته ودفعاته ورصيده.
class StatementData {
  const StatementData({
    required this.shopName,
    required this.customerName,
    required this.phone,
    required this.dateText,
    required this.lines,
    required this.payments,
    required this.totalPurchasesYer,
    required this.totalPaidYer,
    required this.balanceYer,
  });

  final String shopName;
  final String customerName;
  final String phone;
  final String dateText;
  final List<ReceiptLine> lines;
  final List<StatementPayment> payments;
  final double totalPurchasesYer;
  final double totalPaidYer;
  final double balanceYer;

  String get totalPurchasesText => formatYer(totalPurchasesYer);
  String get totalPaidText => formatYer(totalPaidYer);
  String get balanceText => formatYer(balanceYer);
}

/// يبني بيانات كشف زبون من فواتيره وأصنافها ودفتر ديونه.
StatementData buildStatementData({
  required String shopName,
  required Customer customer,
  required List<Sale> sales,
  required List<SaleItem> items,
  required Map<String, Product> productsById,
  required List<DebtEntry> ledger,
}) {
  final saleIds = sales.map((s) => s.id).toSet();
  final saleById = {for (final s in sales) s.id: s};
  final orderedItems = items
      .where((item) => saleIds.contains(item.saleId))
      .toList()
    ..sort((a, b) {
      final da = saleById[a.saleId]?.createdAt;
      final db = saleById[b.saleId]?.createdAt;
      if (da == null || db == null) return 0;
      return da.compareTo(db);
    });
  final lines = orderedItems.map((item) {
    final product = productsById[item.productId];
    final sale = saleById[item.saleId];
    return ReceiptLine(
      productName: product?.name ?? 'منتج',
      qty: item.qty,
      unitPrice: item.priceSnapshot,
      total: item.lineTotal,
      dateText: sale == null
          ? ''
          : formatDate(sale.createdAt),
    );
  }).toList();
  final payments = ledger
      .where((e) => e.kind == DebtKind.payment)
      .map((e) => StatementPayment(
            dateText:
                '${formatDate(e.createdAt)} — ${formatTime(e.createdAt)}',
            amountYer: e.amountYer,
          ))
      .toList();
  final totalPurchases =
      sales.fold<double>(0, (sum, s) => sum + s.totalYer);
  final totalPaid =
      payments.fold<double>(0, (sum, p) => sum + p.amountYer);
  return StatementData(
    shopName: shopName,
    customerName: customer.name,
    phone: customer.phone,
    dateText: formatDate(DateTime.now()),
    lines: lines,
    payments: payments,
    totalPurchasesYer: totalPurchases,
    totalPaidYer: totalPaid,
    balanceYer: customerBalance(customer.id, ledger),
  );
}
