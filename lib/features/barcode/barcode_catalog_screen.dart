// شاشة «كتالوج الباركود»: المنتجات المعروفة بباركوداتها،
// مع تعديل باركود منتج أو إزالته، وإسناد باركود يدوياً
// لمنتج بلا باركود. لا أسعار ولا أسماء تُخترع هنا —
// كل باركود إما مسجل من قبل أو يدخله المالك.

import 'package:material_ui/material_ui.dart';
import '../../core/formatting.dart';
import '../../core/models.dart';
import '../products/products_repository.dart';

class BarcodeCatalogScreen extends StatefulWidget {
  const BarcodeCatalogScreen({super.key});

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

  /// حوار تعديل باركود منتج (أو إزالته بتركه فارغاً).
  Future<void> _editBarcode(Product product) async {
    final controller = TextEditingController(text: product.barcode);
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('باركود «${product.name}»'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'الباركود (فارغ = إزالة الباركود)',
            border: OutlineInputBorder(),
          ),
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
    final code = controller.text.trim();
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

  /// حوار إسناد باركود يدوياً لمنتج بلا باركود.
  Future<void> _assignBarcode() async {
    final candidates = _repo.listWithoutBarcode();
    if (candidates.isEmpty) {
      _showMessage('كل المنتجات لها باركودات');
      return;
    }
    var productId = candidates.first.id;
    final barcodeController = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('إضافة باركود يدوياً لمنتج'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: productId,
                decoration: const InputDecoration(labelText: 'المنتج'),
                items: candidates
                    .map((p) => DropdownMenuItem(value: p.id, child: Text(p.name)))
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
      ),
    );
    if (saved != true) {
      return;
    }
    final code = barcodeController.text.trim();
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
