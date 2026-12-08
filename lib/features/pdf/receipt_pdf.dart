// إنشاء ملف PDF للإيصال وكشف الزبون — خط أميري، RTL، أرقام مشرقية،
// ألوان السمة (أخضر عميق + ذهبي هادئ + كريمي) كما في التطبيق.
// الحفظ على الجهاز ثم المشاركة عبر تطبيقات المشاركة (واتساب وغيرها).

import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../../core/receipt_data.dart';
import '../../core/theme.dart';

/// اسم الدكان في الإيصالات والكشوف.
const String kShopName = 'دكان';

PdfColor _pdfColor(Color color) =>
    PdfColor(color.r, color.g, color.b);

class _Fonts {
  const _Fonts(this.regular, this.bold);
  final pw.Font regular;
  final pw.Font bold;
}

Future<_Fonts> _loadFonts() async {
  final regular = pw.Font.ttf(
    await rootBundle.load('assets/fonts/Amiri-Regular.ttf'),
  );
  final bold = pw.Font.ttf(
    await rootBundle.load('assets/fonts/Amiri-Bold.ttf'),
  );
  return _Fonts(regular, bold);
}

pw.Widget _header(_Fonts fonts, String title, String subtitle) {
  return pw.Container(
    width: double.infinity,
    padding: const pw.EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    color: _pdfColor(AppColors.deepGreenDark),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          kShopName,
          style: pw.TextStyle(
            font: fonts.bold,
            fontSize: 22,
            color: PdfColors.white,
          ),
        ),
        pw.SizedBox(height: 2),
        pw.Text(
          title,
          style: pw.TextStyle(
            font: fonts.regular,
            fontSize: 13,
            color: _pdfColor(AppColors.goldSoft),
          ),
        ),
        pw.Text(
          subtitle,
          style: pw.TextStyle(
            font: fonts.regular,
            fontSize: 11,
            color: PdfColors.white,
          ),
        ),
      ],
    ),
  );
}

pw.Widget _goldRule() {
  return pw.Container(
    height: 2,
    color: _pdfColor(AppColors.gold),
  );
}

pw.Widget _sectionTitle(_Fonts fonts, String title) {
  return pw.Padding(
    padding: const pw.EdgeInsets.only(top: 14, bottom: 6),
    child: pw.Text(
      title,
      style: pw.TextStyle(font: fonts.bold, fontSize: 14),
    ),
  );
}

pw.TableRow _tableHeader(_Fonts fonts, List<String> cells) {
  return pw.TableRow(
    decoration: pw.BoxDecoration(
      color: _pdfColor(AppColors.deepGreen),
    ),
    children: cells
        .map(
          (cell) => pw.Padding(
            padding: const pw.EdgeInsets.symmetric(
              horizontal: 6,
              vertical: 5,
            ),
            child: pw.Text(
              cell,
              style: pw.TextStyle(
                font: fonts.bold,
                fontSize: 11,
                color: PdfColors.white,
              ),
            ),
          ),
        )
        .toList(),
  );
}

pw.TableRow _tableRow(
  _Fonts fonts,
  List<String> cells, {
  bool shaded = false,
}) {
  return pw.TableRow(
    decoration: pw.BoxDecoration(
      color: shaded
          ? _pdfColor(AppColors.cream)
          : PdfColors.white,
    ),
    children: cells
        .map(
          (cell) => pw.Padding(
            padding: const pw.EdgeInsets.symmetric(
              horizontal: 6,
              vertical: 5,
            ),
            child: pw.Text(
              cell,
              style: pw.TextStyle(font: fonts.regular, fontSize: 11),
            ),
          ),
        )
        .toList(),
  );
}

pw.Widget _totalsBlock(_Fonts fonts, List<(String, String, bool)> rows) {
  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
    children: [
      pw.SizedBox(height: 10),
      for (final (label, value, bold) in rows)
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 2),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                label,
                style: pw.TextStyle(
                  font: bold ? fonts.bold : fonts.regular,
                  fontSize: 12,
                ),
              ),
              pw.Text(
                value,
                style: pw.TextStyle(
                  font: bold ? fonts.bold : fonts.regular,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
    ],
  );
}

pw.Widget _footer(_Fonts fonts) {
  return pw.Padding(
    padding: const pw.EdgeInsets.only(top: 18),
    child: pw.Column(
      children: [
        _goldRule(),
        pw.SizedBox(height: 6),
        pw.Text(
          'شكراً لتعاملكم مع دكان',
          style: pw.TextStyle(font: fonts.regular, fontSize: 11),
        ),
      ],
    ),
  );
}

/// يبني ملف PDF لإيصال فاتورة واحدة.
Future<Uint8List> buildReceiptPdf(ReceiptData data) async {
  final fonts = await _loadFonts();
  final doc = pw.Document();
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(28),
      textDirection: pw.TextDirection.rtl,
      theme: pw.ThemeData.withFont(
        base: fonts.regular,
        bold: fonts.bold,
      ),
      build: (context) => [
        _header(fonts, 'إيصال بيع — ${data.saleTypeLabel}', data.dateText),
        _goldRule(),
        if (data.customerName.isNotEmpty)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 12),
            child: pw.Text(
              'الزبون: ${data.customerName}',
              style: pw.TextStyle(font: fonts.bold, fontSize: 13),
            ),
          ),
        _sectionTitle(fonts, 'المشتريات'),
        pw.Table(
          border: pw.TableBorder.all(
            color: _pdfColor(AppColors.line),
          ),
          columnWidths: const {
            0: pw.FlexColumnWidth(3),
            1: pw.FlexColumnWidth(1.2),
            2: pw.FlexColumnWidth(1.6),
            3: pw.FlexColumnWidth(1.6),
          },
          children: [
            _tableHeader(fonts, ['المنتج', 'الكمية', 'السعر', 'الإجمالي']),
            for (var i = 0; i < data.lines.length; i++)
              _tableRow(
                fonts,
                [
                  data.lines[i].productName,
                  data.lines[i].qtyText,
                  data.lines[i].unitPriceText,
                  data.lines[i].totalText,
                ],
                shaded: i.isOdd,
              ),
          ],
        ),
        _totalsBlock(fonts, [
          ('الإجمالي', data.totalText, true),
          ('المدفوع', data.paidText, false),
          ('المتبقي عليه', data.remainingText, true),
        ]),
        _footer(fonts),
      ],
    ),
  );
  return doc.save();
}

/// يبني ملف PDF لكشف حساب زبون: مشترياته ودفعاته ورصيده.
Future<Uint8List> buildStatementPdf(StatementData data) async {
  final fonts = await _loadFonts();
  final doc = pw.Document();
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(28),
      textDirection: pw.TextDirection.rtl,
      theme: pw.ThemeData.withFont(
        base: fonts.regular,
        bold: fonts.bold,
      ),
      build: (context) => [
        _header(
          fonts,
          'كشف حساب زبون — ${data.customerName}',
          data.phone.isEmpty ? data.dateText : '${data.phone} • ${data.dateText}',
        ),
        _goldRule(),
        _sectionTitle(fonts, 'المشتريات'),
        if (data.lines.isEmpty)
          pw.Text(
            'لا توجد مشتريات مسجلة بعد',
            style: pw.TextStyle(font: fonts.regular, fontSize: 11),
          )
        else
          pw.Table(
            border: pw.TableBorder.all(
              color: _pdfColor(AppColors.line),
            ),
            columnWidths: const {
              0: pw.FlexColumnWidth(1.4),
              1: pw.FlexColumnWidth(3),
              2: pw.FlexColumnWidth(1.2),
              3: pw.FlexColumnWidth(1.6),
            },
            children: [
              _tableHeader(
                fonts,
                ['التاريخ', 'المنتج', 'الكمية', 'الإجمالي'],
              ),
              for (var i = 0; i < data.lines.length; i++)
                _tableRow(
                  fonts,
                  [
                    data.lines[i].dateText,
                    data.lines[i].productName,
                    data.lines[i].qtyText,
                    data.lines[i].totalText,
                  ],
                  shaded: i.isOdd,
                ),
            ],
          ),
        _sectionTitle(fonts, 'الدفعات'),
        if (data.payments.isEmpty)
          pw.Text(
            'لا توجد دفعات مسجلة بعد',
            style: pw.TextStyle(font: fonts.regular, fontSize: 11),
          )
        else
          pw.Table(
            border: pw.TableBorder.all(
              color: _pdfColor(AppColors.line),
            ),
            columnWidths: const {
              0: pw.FlexColumnWidth(2),
              1: pw.FlexColumnWidth(2),
            },
            children: [
              _tableHeader(fonts, ['التاريخ', 'المبلغ']),
              for (var i = 0; i < data.payments.length; i++)
                _tableRow(
                  fonts,
                  [
                    data.payments[i].dateText,
                    data.payments[i].amountText,
                  ],
                  shaded: i.isOdd,
                ),
            ],
          ),
        _totalsBlock(fonts, [
          ('إجمالي المشتريات', data.totalPurchasesText, false),
          ('إجمالي المدفوعات', data.totalPaidText, false),
          ('المتبقي عليه', data.balanceText, true),
        ]),
        _footer(fonts),
      ],
    ),
  );
  return doc.save();
}

/// يحفظ ملف PDF على الجهاز في مجلد مستندات التطبيق
/// (dukkan/receipts) ويعيد الملف المحفوظ.
Future<File> savePdf(
  Uint8List bytes,
  String filename, {
  Directory? directory,
}) async {
  final dir = directory ??
      Directory(
        '${(await getApplicationDocumentsDirectory()).path}/dukkan/receipts',
      );
  await dir.create(recursive: true);
  final file = File('${dir.path}/$filename');
  await file.writeAsBytes(bytes);
  return file;
}

/// يشارك ملف PDF عبر تطبيقات المشاركة في الجهاز (واتساب وغيرها).
Future<void> sharePdf(Uint8List bytes, String filename) async {
  await Printing.sharePdf(bytes: bytes, filename: filename);
}
