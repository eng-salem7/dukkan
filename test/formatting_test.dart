import 'package:dukkan/core/formatting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('تحويل الأرقام إلى مشرقية', () {
    expect(toEasternDigits('0123456789'), '٠١٢٣٤٥٦٧٨٩');
    expect(toEasternDigits('السعر 250'), 'السعر ٢٥٠');
  });

  test('تحويل الأرقام المشرقية إلى لاتينية للتحليل', () {
    expect(toLatinDigits('٢٥٠'), '250');
    expect(parseAmount('١٬٢٥٠'), 1250);
    expect(parseAmount('250'), 250);
    expect(parseAmount('ليس رقماً'), isNull);
  });

  test('تنسيق المبالغ بالريال اليمني', () {
    expect(formatYer(1250), '١٬٢٥٠ ر.ي.');
    expect(formatYer(0), '٠ ر.ي.');
    expect(formatYer(500), '٥٠٠ ر.ي.');
  });

  test('تنسيق العدد والكمية والتاريخ', () {
    expect(formatCount(7), '٧');
    expect(formatQty(2, 'كجم'), '٢ كجم');
    expect(formatQty(1.5, 'كجم'), '١.٥ كجم');
    expect(formatDate(DateTime(2026, 12, 8)), '٨/١٢/٢٠٢٦');
  });
}
