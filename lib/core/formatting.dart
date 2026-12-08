// تنسيق الأرقام والمبالغ والتواريخ — أرقام مشرقية (٠١٢٣٤٥٦٧٨٩) في كل الواجهات.
const _easternDigits = <String>['٠', '١', '٢', '٣', '٤', '٥', '٦', '٧', '٨', '٩'];

/// يحوّل الأرقام اللاتينية في نص إلى أرقام مشرقية.
String toEasternDigits(String input) {
  final buffer = StringBuffer();
  for (final rune in input.runes) {
    final ch = String.fromCharCode(rune);
    final digit = int.tryParse(ch);
    buffer.write(digit == null ? ch : _easternDigits[digit]);
  }
  return buffer.toString();
}

/// يحوّل الأرقام المشرقية في نص إلى لاتينية (للإدخال والتحليل).
String toLatinDigits(String input) {
  var out = input;
  for (var i = 0; i < _easternDigits.length; i++) {
    out = out.replaceAll(_easternDigits[i], i.toString());
  }
  return out;
}

/// تنسيق مبلغ بالريال اليمني، مثال: ١٬٢٥٠ ر.ي.
/// يقبل أرقاماً عشرية ويعرضها بلا كسور عندما تكون صحيحة.
String formatYer(num amount) {
  final isInt = amount == amount.truncate();
  final raw = isInt
      ? amount.truncate().toString()
      : amount.toStringAsFixed(2);
  final parts = raw.split('.');
  final intPart = parts[0];
  final grouped = StringBuffer();
  for (var i = 0; i < intPart.length; i++) {
    if (i > 0 && (intPart.length - i) % 3 == 0) {
      grouped.write('٬');
    }
    grouped.write(intPart[i]);
  }
  final text = parts.length > 1 ? '${grouped.toString()}.${parts[1]}' : grouped.toString();
  return '${toEasternDigits(text)} ر.ي.';
}

/// تنسيق عدد صحيح بأرقام مشرقية.
String formatCount(int value) => toEasternDigits(value.toString());

/// تنسيق كمية (قد تكون عشرية مثل ١٫٥ كجم).
String formatQty(num qty, String unit) {
  final raw = qty == qty.truncate()
      ? qty.truncate().toString()
      : qty.toStringAsFixed(2).replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
  return '${toEasternDigits(raw)} $unit';
}

/// تنسيق تاريخ بصيغة يوم/شهر/سنة بأرقام مشرقية.
String formatDate(DateTime date) =>
    toEasternDigits('${date.day}/${date.month}/${date.year}');

/// تنسيق وقت بصيغة ساعة:دقيقة بأرقام مشرقية.
String formatTime(DateTime date) =>
    toEasternDigits(
      '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}',
    );

/// تحليل نص رقمي قد يحتوي أرقاماً مشرقية إلى double، أو null إن لم يكن رقماً.
double? parseAmount(String input) {
  final latin = toLatinDigits(input.trim()).replaceAll(RegExp(r'[٬,\s]'), '');
  return double.tryParse(latin);
}
