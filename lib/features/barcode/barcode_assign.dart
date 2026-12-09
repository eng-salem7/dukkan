// فحص باركود ممسوح قبل إسناده لمنتج في كتالوج الباركود:
// منع التكرار مع منتج آخر، وعرض اسم القاعدة العامة
// ليؤكده المالك قبل الحفظ. منطق بلا كاميرا ولا واجهة ليُختبَر وحده.

import 'barcode_lookup.dart';
import '../products/products_repository.dart';

/// نتيجة فحص باركود ممسوح قبل إسناده.
enum ScannedBarcodeOutcome {
  /// مسجَّل لمنتج آخر — لا يُسند.
  clash,

  /// جديد، والقاعدة العامة أعطت اسمه.
  onlineName,

  /// جديد، ولا اسم له في القاعدة العامة.
  unknown,

  /// جديد، وتعذّر الوصول إلى القاعدة العامة.
  offline,
}

/// نتيجة فحص باركود ممسوح قبل إسناده.
class ScannedBarcodeCheck {
  const ScannedBarcodeCheck({
    required this.outcome,
    this.clashProductName,
    this.onlineName,
  });

  final ScannedBarcodeOutcome outcome;

  /// اسم المنتج الآخر عند التكرار (عند clash فقط).
  final String? clashProductName;

  /// الاسم من القاعدة العامة (عند onlineName فقط).
  final String? onlineName;
}

/// يفحص باركوداً ممسوحاً قبل إسناده: قاعدة الدكان أولاً لمنع
/// التكرار، ثم القاعدة العامة لجلب الاسم فقط.
/// [exceptProductId] يتجاهل التكرار مع المنتج نفسه عند تعديل
/// باركوده (لا عند الإسناد لمنتج بلا باركود).
Future<ScannedBarcodeCheck> checkScannedBarcodeForAssign({
  required ProductsRepository repo,
  required BarcodeLookupService lookup,
  required String code,
  String? exceptProductId,
}) async {
  final normalized = normalizeBarcode(code);
  if (normalized.isEmpty) {
    return const ScannedBarcodeCheck(outcome: ScannedBarcodeOutcome.unknown);
  }
  final clash = repo.findByBarcode(normalized, activeOnly: false);
  if (clash != null && clash.id != exceptProductId) {
    return ScannedBarcodeCheck(
      outcome: ScannedBarcodeOutcome.clash,
      clashProductName: clash.name,
    );
  }
  final result = await lookup.lookup(normalized);
  switch (result.status) {
    case BarcodeLookupStatus.foundLocal:
      // لا يصل هنا إلا إن كان التكرار مع المنتج نفسه: الفحص
      // المبكر أعلاه ردّ أي تكرار مع منتج آخر، فالباقي هو
      // المنتج الجاري تعديل باركوده (exceptProductId) — وهذا
      // ليس تعارضاً، فيُعامل كباركود بلا اسم جديد.
      if (result.product?.id == exceptProductId) {
        return const ScannedBarcodeCheck(
          outcome: ScannedBarcodeOutcome.unknown,
        );
      }
      return ScannedBarcodeCheck(
        outcome: ScannedBarcodeOutcome.clash,
        clashProductName: result.product?.name,
      );
    case BarcodeLookupStatus.foundOnline:
      return ScannedBarcodeCheck(
        outcome: ScannedBarcodeOutcome.onlineName,
        onlineName: result.onlineName,
      );
    case BarcodeLookupStatus.unknown:
      return const ScannedBarcodeCheck(
        outcome: ScannedBarcodeOutcome.unknown,
      );
    case BarcodeLookupStatus.offline:
      return const ScannedBarcodeCheck(
        outcome: ScannedBarcodeOutcome.offline,
      );
  }
}
