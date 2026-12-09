// حوار نتيجة فحص السعر للزبون.
// يعرض: اسم المنتج، وسعره بالريال اليمني، وحالة توفره
// (متوفر مع الكمية / غير متوفر)، وزر «أضف إلى الطلب» إن كان
// متوفراً وزر «تركه» دائماً.
// إن لم يكن الباركود في دكان الزبون: رسالة واضحة «هذا المنتج
// غير متوفر في دكانك» مع الاسم من القاعدة العامة إن وُجد —
// بلا سعر أبداً. يعيد هل أُضيف المنتج ورسالة خطأ إن فشلت
// الإضافة (لتعرضها الشاشة — انظر التعليق على
// PriceCheckDialogOutcome أدناه).

import 'package:flutter/material.dart';
import '../../core/cart.dart';
import '../../core/formatting.dart';
import '../../core/theme.dart';
import '../barcode/barcode_lookup.dart';
import 'price_check.dart';

/// نتيجة حوار فحص السعر: هل أُضيف المنتج إلى السلة،
/// ورسالة خطأ إن فشلت الإضافة (مثل تجاوز المخزون).
/// تُعاد الرسالة إلى الشاشة لتُعرض فيها: الحوار نفسه لا
/// يستطيع إظهار SnackBar، لأنه يُفتح على الـ Navigator الأعلى
/// فوق ScaffoldMessenger الخاص بشاشة الزبون فيغلّفها
/// FlutterMaterialScope، فلا Scaffold مسجّلاً لديه.
typedef PriceCheckDialogOutcome = ({bool added, String? error});

/// يعرض نتيجة فحص سعر؛ يعيد هل أُضيف المنتج ورسالة الخطأ.
Future<PriceCheckDialogOutcome> showPriceCheckResultDialog({
  required BuildContext context,
  required BarcodeLookupResult result,
  required Cart cart,
}) async {
  switch (result.status) {
    case BarcodeLookupStatus.foundLocal:
      final product = result.product!;
      final available = PriceCheckService.isAvailable(product);
      final outcome = await showDialog<PriceCheckDialogOutcome>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(product.name),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Text('السعر: '),
                  Text(
                    formatYer(product.priceYer),
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppColors.gold,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                available
                    ? 'متوفر: ${formatQty(product.stock, product.unit)}'
                    : 'غير متوفر',
                style: TextStyle(
                  color: available ? AppColors.midGreen : AppColors.danger,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              key: const Key('price-check-leave'),
              onPressed: () =>
                  Navigator.pop(context, (added: false, error: null)),
              child: const Text('تركه'),
            ),
            if (available)
              FilledButton(
                key: const Key('price-check-add'),
                onPressed: () {
                  final addResult = cart.add(product);
                  Navigator.pop(
                    context,
                    (
                      added: addResult.isOk,
                      error: addResult.error,
                    ),
                  );
                },
                child: const Text('أضف إلى الطلب'),
              ),
          ],
        ),
      );
      return outcome ?? (added: false, error: null);
    case BarcodeLookupStatus.foundOnline:
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('هذا المنتج غير متوفر في دكانك'),
          content: Text(
            'اسمه في القاعدة العامة: ${result.onlineName}\n'
            'وهو غير مسجّل في دكانك، فلا سعر له هنا — '
            'السعر يُحدده دكانك فقط.',
          ),
          actions: [
            FilledButton(
              key: const Key('price-check-leave'),
              onPressed: () => Navigator.pop(context),
              child: const Text('تركه'),
            ),
          ],
        ),
      );
      return (added: false, error: null);
    case BarcodeLookupStatus.unknown:
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('هذا المنتج غير متوفر في دكانك'),
          content: const Text(
            'لم نعثر على هذا الباركود في دكانك ولا في القاعدة العامة.',
          ),
          actions: [
            FilledButton(
              key: const Key('price-check-leave'),
              onPressed: () => Navigator.pop(context),
              child: const Text('تركه'),
            ),
          ],
        ),
      );
      return (added: false, error: null);
    case BarcodeLookupStatus.offline:
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('تعذّر الوصول إلى الإنترنت'),
          content: const Text(
            'هذا الباركود غير مسجّل في دكانك، ولم نستطع التحقق '
            'من القاعدة العامة لانقطاع الاتصال. تحقق من الاتصال '
            'وأعد الفحص.',
          ),
          actions: [
            FilledButton(
              key: const Key('price-check-leave'),
              onPressed: () => Navigator.pop(context),
              child: const Text('تركه'),
            ),
          ],
        ),
      );
      return (added: false, error: null);
  }
}