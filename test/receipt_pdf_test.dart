// اختبارات بيانات الإيصال والكشف وملف PDF المُنشأ
// (العناصر والمبالغ والمدفوع والمتبقي).

import 'dart:io';
import 'package:dukkan/core/models.dart';
import 'package:dukkan/core/receipt_data.dart';
import 'package:dukkan/features/pdf/receipt_pdf.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // تحميل الخطوط عبر rootBundle يحتاج ربط Flutter مهيأً.
  TestWidgetsFlutterBinding.ensureInitialized();

  const sugar = Product(
    id: 'p1',
    categoryId: '',
    name: 'سكر',
    priceYer: 1000,
    stock: 50,
  );
  const rice = Product(
    id: 'p2',
    categoryId: '',
    name: 'أرز',
    priceYer: 2500,
    stock: 20,
    unit: 'كجم',
  );
  const productsById = {'p1': sugar, 'p2': rice};

  Sale sale({
    required SaleType type,
    required double total,
    required double paid,
    String id = 's1',
  }) =>
      Sale(
        id: id,
        type: type,
        totalYer: total,
        paidYer: paid,
        createdAt: DateTime(2026, 12, 8, 14, 30),
      );

  group('buildReceiptData', () {
    test('فاتورة آجلة: العناصر والمبالغ والمتبقي', () {
      final data = buildReceiptData(
        shopName: 'دكان',
        sale: sale(type: SaleType.credit, total: 4500, paid: 1500),
        items: const [
          SaleItem(
            id: 'i1',
            saleId: 's1',
            productId: 'p1',
            qty: 2,
            priceSnapshot: 1000,
          ),
          SaleItem(
            id: 'i2',
            saleId: 's1',
            productId: 'p2',
            qty: 1,
            priceSnapshot: 2500,
          ),
        ],
        productsById: productsById,
        customerName: 'أحمد',
      );
      expect(data.lines.length, 2);
      expect(data.lines[0].productName, 'سكر');
      expect(data.lines[0].total, 2000);
      expect(data.lines[0].totalText, contains('٢٬٠٠٠'));
      expect(data.lines[1].productName, 'أرز');
      expect(data.lines[1].total, 2500);
      expect(data.totalYer, 4500);
      expect(data.paidYer, 1500);
      expect(data.remainingYer, 3000);
      expect(data.remainingText, contains('٣٬٠٠٠'));
      expect(data.customerName, 'أحمد');
      expect(data.saleTypeLabel, 'آجل');
      expect(data.dateText, contains('٨/١٢/٢٠٢٦'));
    });

    test('فاتورة كاش: المتبقي صفر', () {
      final data = buildReceiptData(
        shopName: 'دكان',
        sale: sale(type: SaleType.cash, total: 2000, paid: 2000),
        items: const [
          SaleItem(
            id: 'i1',
            saleId: 's1',
            productId: 'p1',
            qty: 2,
            priceSnapshot: 1000,
          ),
        ],
        productsById: productsById,
      );
      expect(data.remainingYer, 0);
      expect(data.remainingText, contains('٠'));
      expect(data.saleTypeLabel, 'كاش');
    });

    test('منتج محذوف يظهر باسم عام دون تعطيل', () {
      final data = buildReceiptData(
        shopName: 'دكان',
        sale: sale(type: SaleType.cash, total: 500, paid: 500),
        items: const [
          SaleItem(
            id: 'i1',
            saleId: 's1',
            productId: 'missing',
            qty: 1,
            priceSnapshot: 500,
          ),
        ],
        productsById: productsById,
      );
      expect(data.lines[0].productName, 'منتج');
      expect(data.lines[0].total, 500);
    });
  });

  group('buildStatementData', () {
    test('الكشف: مشتريات ودفعات ورصيد', () {
      final customer =
          Customer(id: 'c1', name: 'أحمد', phone: '777000111');
      final sales = [
        Sale(
          id: 's1',
          customerId: 'c1',
          type: SaleType.credit,
          totalYer: 4500,
          paidYer: 0,
          createdAt: DateTime(2026, 12, 7, 10),
        ),
        Sale(
          id: 's2',
          customerId: 'c1',
          type: SaleType.credit,
          totalYer: 1000,
          paidYer: 0,
          createdAt: DateTime(2026, 12, 8, 11),
        ),
      ];
      const items = [
        SaleItem(
          id: 'i1',
          saleId: 's1',
          productId: 'p1',
          qty: 2,
          priceSnapshot: 1000,
        ),
        SaleItem(
          id: 'i2',
          saleId: 's1',
          productId: 'p2',
          qty: 1,
          priceSnapshot: 2500,
        ),
        SaleItem(
          id: 'i3',
          saleId: 's2',
          productId: 'p1',
          qty: 1,
          priceSnapshot: 1000,
        ),
      ];
      final ledger = [
        DebtEntry(
          id: 'd1',
          customerId: 'c1',
          saleId: 's1',
          kind: DebtKind.debt,
          amountYer: 4500,
          balanceAfter: 4500,
          createdAt: DateTime(2026, 12, 7, 10),
        ),
        DebtEntry(
          id: 'd2',
          customerId: 'c1',
          saleId: 's2',
          kind: DebtKind.debt,
          amountYer: 1000,
          balanceAfter: 5500,
          createdAt: DateTime(2026, 12, 8, 11),
        ),
        DebtEntry(
          id: 'd3',
          customerId: 'c1',
          kind: DebtKind.payment,
          amountYer: 2000,
          balanceAfter: 3500,
          createdAt: DateTime(2026, 12, 8, 15),
        ),
      ];
      final data = buildStatementData(
        shopName: 'دكان',
        customer: customer,
        sales: sales,
        items: items,
        productsById: productsById,
        ledger: ledger,
      );
      expect(data.lines.length, 3);
      expect(data.lines[0].productName, 'سكر');
      expect(data.lines[0].dateText, contains('٧/١٢/٢٠٢٦'));
      expect(data.totalPurchasesYer, 5500);
      expect(data.totalPaidYer, 2000);
      expect(data.balanceYer, 3500);
      expect(data.balanceText, contains('٣٬٥٠٠'));
      expect(data.payments.length, 1);
      expect(data.payments[0].amountYer, 2000);
      expect(data.customerName, 'أحمد');
      expect(data.phone, '777000111');
    });
  });

  group('ملف PDF المُنشأ', () {
    test('إيصال PDF صالح: ترويسة PDF وحجم معقول', () async {
      final data = buildReceiptData(
        shopName: 'دكان',
        sale: sale(type: SaleType.credit, total: 4500, paid: 1500),
        items: const [
          SaleItem(
            id: 'i1',
            saleId: 's1',
            productId: 'p1',
            qty: 2,
            priceSnapshot: 1000,
          ),
        ],
        productsById: productsById,
        customerName: 'أحمد',
      );
      final bytes = await buildReceiptPdf(data);
      expect(bytes.length, greaterThan(1000));
      expect(String.fromCharCodes(bytes.sublist(0, 5)), '%PDF-');
    });

    test('كشف PDF صالح', () async {
      final data = buildStatementData(
        shopName: 'دكان',
        customer: Customer(id: 'c1', name: 'أحمد', phone: '777000111'),
        sales: [
          sale(
            id: 's1',
            type: SaleType.credit,
            total: 4500,
            paid: 0,
          ),
        ],
        items: const [
          SaleItem(
            id: 'i1',
            saleId: 's1',
            productId: 'p1',
            qty: 2,
            priceSnapshot: 1000,
          ),
        ],
        productsById: productsById,
        ledger: [
          DebtEntry(
            id: 'd1',
            customerId: 'c1',
            saleId: 's1',
            kind: DebtKind.debt,
            amountYer: 4500,
            balanceAfter: 4500,
            createdAt: DateTime(2026, 12, 8, 14, 30),
          ),
        ],
      );
      final bytes = await buildStatementPdf(data);
      expect(bytes.length, greaterThan(1000));
      expect(String.fromCharCodes(bytes.sublist(0, 5)), '%PDF-');
    });

    test('حفظ الملف في مجلد يكتبه', () async {
      final data = buildReceiptData(
        shopName: 'دكان',
        sale: sale(type: SaleType.cash, total: 2000, paid: 2000),
        items: const [
          SaleItem(
            id: 'i1',
            saleId: 's1',
            productId: 'p1',
            qty: 2,
            priceSnapshot: 1000,
          ),
        ],
        productsById: productsById,
      );
      final bytes = await buildReceiptPdf(data);
      final dir = await Directory.systemTemp.createTemp('dukkan_pdf_');
      try {
        final file =
            await savePdf(bytes, 'receipt-test.pdf', directory: dir);
        expect(await file.exists(), isTrue);
        expect(await file.length(), bytes.length);
      } finally {
        await dir.delete(recursive: true);
      }
    });

    test('معاينة: يكتب ملفي PDF في /tmp/dukkan-pdf-preview', () async {
      final receipt = buildReceiptData(
        shopName: 'دكان',
        sale: sale(type: SaleType.credit, total: 4500, paid: 1500),
        items: const [
          SaleItem(
            id: 'i1',
            saleId: 's1',
            productId: 'p1',
            qty: 2,
            priceSnapshot: 1000,
          ),
          SaleItem(
            id: 'i2',
            saleId: 's1',
            productId: 'p2',
            qty: 1,
            priceSnapshot: 2500,
          ),
        ],
        productsById: productsById,
        customerName: 'أحمد',
      );
      final statement = buildStatementData(
        shopName: 'دكان',
        customer: Customer(id: 'c1', name: 'أحمد', phone: '777000111'),
        sales: [
          sale(id: 's1', type: SaleType.credit, total: 4500, paid: 0),
        ],
        items: const [
          SaleItem(
            id: 'i1',
            saleId: 's1',
            productId: 'p1',
            qty: 2,
            priceSnapshot: 1000,
          ),
        ],
        productsById: productsById,
        ledger: [
          DebtEntry(
            id: 'd1',
            customerId: 'c1',
            saleId: 's1',
            kind: DebtKind.debt,
            amountYer: 4500,
            balanceAfter: 4500,
            createdAt: DateTime(2026, 12, 8, 14, 30),
          ),
        ],
      );
      final dir = Directory('/tmp/dukkan-pdf-preview');
      await dir.create(recursive: true);
      await savePdf(
        await buildReceiptPdf(receipt),
        'receipt.pdf',
        directory: dir,
      );
      await savePdf(
        await buildStatementPdf(statement),
        'statement.pdf',
        directory: dir,
      );
    });
  });
}
