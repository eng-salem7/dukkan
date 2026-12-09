// التحقق المحلي من تطابق إجمالي الفاتورة مع مجموع بنودها
// (المرحلة 9 — تصليب). يقابله في قاعدة البيانات بعد تطبيق
// ترحيل 0007: عمود sales.is_final ومحفّز sales_final_total_check
// الذي يرفض إغلاق فاتورة لا يطابق إجماليها بنودها، ودالة
// validate_sale_total للتحقق اليدوي.
// القيد المعروف: بنود الفاتورة تُزامَن واحداً واحداً، فلا يمكن
// فرض المساواة عند كل كتابة منفردة — الفرض يتم عند اكتمال
// الفاتورة فقط (is_final = true)، والحالات الوسيطة أثناء
// المزامنة (فاتورة بلا كل بنودها بعد) تبقى غير مفروضة عمداً.

import 'models.dart';

/// هامش التسامح بين الإجمالي ومجموع البنود (قرش يمني واحد):
/// يغطي تقريب الكسور العشرية (كمية بثلاثة كسور × سعر بقرشين)
/// دون أن يمرّر فرقاً حقيقياً.
const double saleTotalToleranceYer = 0.01;

/// مجموع بنود فاتورة (كمية × سعر لحظة البيع لكل بند).
double saleItemsTotal(Iterable<SaleItem> items) =>
    items.fold(0.0, (sum, item) => sum + item.lineTotal);

/// هل إجمالي الفاتورة يطابق مجموع بنودها (ضمن التسامح)؟
/// فاتورة بلا بنود أبداً لا تطابق — فلا تُغلق فاتورة فارغة.
bool saleTotalMatches({
  required double totalYer,
  required Iterable<SaleItem> items,
}) {
  final list = items.toList();
  if (list.isEmpty) return false;
  return (totalYer - saleItemsTotal(list)).abs() <= saleTotalToleranceYer;
}

/// يتحقق من فاتورة كاملة (رأس + بنود) ويعيد رسالة خطأ عربية
/// عند عدم التطابق، أو null عند التطابق. يُستدعى قبل حفظ
/// الفاتورة في نقطة البيع، وقبل دفع فاتورة مغلقة في المزامنة.
String? validateSaleTotal(Sale sale, List<SaleItem> items) {
  if (items.isEmpty) {
    return 'الفاتورة بلا بنود — أضف منتجات أولاً';
  }
  if (!saleTotalMatches(totalYer: sale.totalYer, items: items)) {
    return 'إجمالي الفاتورة لا يطابق مجموع بنودها';
  }
  return null;
}
