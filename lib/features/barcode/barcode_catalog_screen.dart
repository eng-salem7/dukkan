// شاشة «كتالوج الباركود»: المنتجات المعروفة بباركوداتها،
// مع تعديل باركود منتج أو إزالته، وإسناد باركود
// لمنتج بلا باركود — كتابة يدوية أو مسح بالكاميرا
// يملأ الحقل تلقائياً. لا أسعار ولا أسماء تُخترع هنا —
// كل باركود إما مسجل من قبل أو يدخله المالك.

import 'package:material_ui/material_ui.dart';
import '../../core/formatting.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../products/products_repository.dart';
import 'barcode_assign.dart';
import 'barcode_lookup.dart';
import 'barcode_scanner_screen.dart';

class BarcodeCatalogScreen extends StatefulWidget {
  const BarcodeCatalogScreen({super.key, this.scanBarcode});

  /// يُحقن في الاختبارات لمحاكاة الماسح بلا كاميرا:
  /// يعيد الرقم الممسوح أو null عند الإلغاء.
  /// الافتراضي: فتح شاشة الماسح الحقيقية.
  final Future<String?> Function()? scanBarcode;

  @override
  State<BarcodeCatalogScreen> createState() => _BarcodeCatalogScreenState();
}

class _BarcodeCatalogScreenState extends State<BarcodeCatalogScreen> {
  final _repo = ProductsRepository();

  void _refresh() => setState(() {});

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  /// يفتح شاشة الماسح الحالية ويعيد الرقم الممسوح موحّداً،
  /// أو null عند الإلغاء أو قراءة فارغة.
  /// في الاختبارات يُستخدم الماسح المحقون بدل الكاميرا.
  Future<String?> _scanBarcode() async {
    final injected = widget.scanBarcode;
    final code = injected != null
        ? await injected()
        : await Navigator.push<String>(
            context,
            MaterialPageRoute(
              builder: (_) => const BarcodeScannerScreen(),
            ),
          );
    final normalized = code == null ? '' : normalizeBarcode(code);
    return normalized.isEmpty ? null : normalized;
  }

  /// حوار تعديل باركود منتج (أو إزالته بتركه فارغاً).
  Future<void> _editBarcode(Product product) async {
    final controller = TextEditingController(text: product.barcode);
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('باركود «${product.name}»'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: controller,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'الباركود (فارغ = إزالة الباركود)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                onPressed: () async {
                  final code = await _scanBarcode();
                  if (code != null) {
                    controller.text = code;
                  }
                },
                icon: const Icon(Icons.qr_code_scanner),
                label: const Text('مسح بالكاميرا'),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
    if (saved != true) {
      return;
    }
    final code = normalizeBarcode(controller.text);
    if (code.isNotEmpty) {
      final clash = _repo.findByBarcode(code, activeOnly: false);
      if (clash != null && clash.id != product.id) {
        _showMessage('هذا الباركود مسجَّل لمنتج آخر: «${clash.name}»');
        return;
      }
    }
    await _repo.updateProduct(product.copyWith(barcode: code));
    _refresh();
    _showMessage(
      code.isEmpty ? 'أُزيل الباركود' : 'حُفظ الباركود',
    );
  }

  /// حوار إسناد باركود لمنتج بلا باركود: كتابة يدوية أو مسح
  /// بالكاميرا يملأ الحقل تلقائياً، مع فحص الباركود الممسوح
  /// (منع التكرار، وعرض اسم القاعدة العامة ليؤكده المالك).
  Future<void> _assignBarcode() async {
    final candidates = _repo.listWithoutBarcode();
    if (candidates.isEmpty) {
      _showMessage('كل المنتجات لها باركودات');
      return;
    }
    var productId = candidates.first.id;
    final barcodeController = TextEditingController();
    // نتيجة فحص آخر باركود ممسوح — تظهر داخل الحوار.
    String? scanNote;
    var scanIsClash = false;
    var scanChecking = false;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          /// تحديث حالة الحوار بأمان: قد يُغلَق الحوار أثناء
          /// البحث في القاعدة العامة فيُتجاهل التحديث حينها.
          void safeSetDialogState(void Function() fn) {
            try {
              setDialogState(fn);
            } catch (_) {
              // أُغلق الحوار أثناء البحث — لا شيء يُحدَّث.
            }
          }

          /// يمسح باركوداً بالكاميرا، يملأ به الحقل، ثم يفحصه:
          /// تكرار مع منتج آخر، أو اسم من القاعدة العامة.
          Future<void> scanAndCheck() async {
            final code = await _scanBarcode();
            if (code == null || !mounted) {
              return;
            }
            barcodeController.text = code;
            safeSetDialogState(() {
              scanChecking = true;
              scanIsClash = false;
              scanNote = 'جارٍ البحث عن الباركود…';
            });
            final check = await checkScannedBarcodeForAssign(
              repo: _repo,
              lookup: BarcodeLookupService(productsRepository: _repo),
              code: code,
            );
            if (!mounted) {
              return;
            }
            safeSetDialogState(() {
              scanChecking = false;
              switch (check.outcome) {
                case ScannedBarcodeOutcome.clash:
                  scanIsClash = true;
                  scanNote =
                      'هذا الباركود مسجَّل لمنتج آخر: «${check.clashProductName}»';
                case ScannedBarcodeOutcome.onlineName:
                  scanIsClash = false;
                  scanNote =
                      'الاسم من القاعدة العامة: «${check.onlineName}» — أكّده قبل الحفظ';
                case ScannedBarcodeOutcome.unknown:
                  scanIsClash = false;
                  scanNote =
                      'الباركود غير معروف في القاعدة العامة — سيُحفظ كما هو';
                case ScannedBarcodeOutcome.offline:
                  scanIsClash = false;
                  scanNote =
                      'تعذّر البحث في القاعدة العامة (لا اتصال) — سيُحفظ الباركود كما هو';
              }
            });
          }

          return AlertDialog(
            title: const Text('إضافة باركود لمنتج'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: productId,
                  decoration: const InputDecoration(labelText: 'المنتج'),
                  items: candidates
                      .map((p) =>
                          DropdownMenuItem(value: p.id, child: Text(p.name)))
                      .toList(),
                  onChanged: (value) => setDialogState(
                    () => productId = value ?? candidates.first.id,
                  ),
                ),
                TextField(
                  controller: barcodeController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'الباركود'),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: OutlinedButton.icon(
                    onPressed: scanChecking ? null : scanAndCheck,
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('مسح بالكاميرا'),
                  ),
                ),
                if (scanNote != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    scanNote!,
                    style: TextStyle(
                      color: scanIsClash ? AppColors.danger : null,
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('حفظ'),
              ),
            ],
          );
        },
      ),
    );
    if (saved != true) {
      return;
    }
    final code = normalizeBarcode(barcodeController.text);
    if (code.isEmpty) {
      _showMessage('أدخل الباركود أولاً');
      return;
    }
    final clash = _repo.findByBarcode(code, activeOnly: false);
    if (clash != null) {
      _showMessage('هذا الباركود مسجَّل لمنتج آخر: «${clash.name}»');
      return;
    }
    final product = _repo.findById(productId);
    if (product == null) {
      return;
    }
    await _repo.updateProduct(product.copyWith(barcode: code));
    _refresh();
    _showMessage('حُفظ الباركود لـ «${product.name}»');
  }

  @override
  Widget build(BuildContext context) {
    final withBarcode = _repo.listWithBarcode();
    final categories = {for (final c in _repo.listCategories()) c.id: c.name};
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'المنتجات المعروفة بباركوداتها '
                  '(${formatCount(withBarcode.length)})',
                ),
              ),
              FilledButton.icon(
                onPressed: _assignBarcode,
                icon: const Icon(Icons.qr_code),
                label: const Text('إضافة باركود لمنتج'),
              ),
            ],
          ),
        ),
        Expanded(
          child: withBarcode.isEmpty
              ? const Center(
                  child: Text(
                    'لا توجد منتجات بباركودات بعد —\n'
                    'سجّل باركوداً من شاشة المنتجات أو من المسح',
                    textAlign: TextAlign.center,
                  ),
                )
              : ListView.builder(
                  itemCount: withBarcode.length,
                  itemBuilder: (context, index) {
                    final product = withBarcode[index];
                    return ListTile(
                      leading: const Icon(Icons.qr_code_2),
                      title: Text(product.name),
                      subtitle: Text(
                        'الباركود: ${product.barcode}\n'
                        '${formatYer(product.priceYer)}'
                        '${categories[product.categoryId] != null ? ' • ${categories[product.categoryId]}' : ''}',
                      ),
                      isThreeLine: true,
                      trailing: IconButton(
                        icon: const Icon(Icons.edit),
                        tooltip: 'تعديل الباركود',
                        onPressed: () => _editBarcode(product),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
