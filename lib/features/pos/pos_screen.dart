// شاشة نقطة البيع (الجزء ٣):
// بيع داخل الدكان للزبون الحاضر (الكاشير) — لا طلبات واردة هنا:
// الطلبات الواردة من جوالات الزبائن في تبويب «الطلبات».
// سلة (بحث أو باركود، تعديل كمية، إلغاء)، دفع كاش بزر واحد
// يُصدر الإيصال فوراً، أو بيع آجل (يلزم زبون) في قسم قابل للطي،
// خصم المخزون فور إتمام البيع، وإيصال بعد البيع.
// منع بيع كمية أكبر من المخزون برسالة واضحة.

import 'package:material_ui/material_ui.dart';
import '../../core/theme.dart';
import '../../core/cart.dart';
import '../../core/formatting.dart';
import '../../core/local_store.dart';
import '../../core/models.dart';
import '../../core/receipt_data.dart';
import '../debts/debts_repository.dart';
import '../pdf/receipt_pdf.dart';
import '../products/product_image.dart';
import '../products/products_repository.dart';
import 'pos_service.dart';
import '../barcode/barcode_lookup.dart';
import '../barcode/barcode_scanner_screen.dart';

class PosScreen extends StatefulWidget {
  const PosScreen({super.key});

  @override
  State<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends State<PosScreen> {
  final _productsRepo = ProductsRepository();
  final _customersRepo = CustomersRepository();
  final _posService = PosService();
  final _cart = Cart();
  final _searchController = TextEditingController();
  final _customerNameController = TextEditingController();
  var _query = '';
  String? _selectedCustomerId;
  // قسم البيع الآجل مطوي افتراضياً: البيع الكاش هو الشائع،
  // وحقول الزبون لا تظهر إلا لمن يبيع آجلاً فعلاً.
  var _showCredit = false;

  @override
  void dispose() {
    _searchController.dispose();
    _customerNameController.dispose();
    super.dispose();
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  void _addToCart(Product product) {
    final result = _cart.add(product);
    if (!result.isOk) {
      _showMessage(result.error!);
      return;
    }
    setState(() {});
  }

  /// مسح باركود: الكاميرا تُسبق برسالة واضحة تشرح سبب طلب الإذن،
  /// ثم البحث بالترتيب: الدكان أولاً، ثم القاعدة العامة،
  /// ثم رسالة واضحة مع خيار الإدخال اليدوي عند عدم المعرفة أو انقطاع النت.
  Future<void> _scanBarcode() async {
    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('مسح باركود'),
        content: const Text(
          'سيطلب التطبيق إذن الكاميرا لمسح باركود المنتج فقط، '
          'لإضافته إلى السلة بسعره المسجّل في الدكان.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('متابعة'),
          ),
        ],
      ),
    );
    if (proceed != true || !mounted) {
      return;
    }
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const BarcodeScannerScreen()),
    );
    if (code == null || code.trim().isEmpty || !mounted) {
      return;
    }
    final lookup = BarcodeLookupService(productsRepository: _productsRepo);
    final result = await lookup.lookup(code);
    if (!mounted) {
      return;
    }
    switch (result.status) {
      case BarcodeLookupStatus.foundLocal:
        final product = result.product!;
        final category = _productsRepo
            .listCategories()
            .where((c) => c.id == product.categoryId)
            .firstOrNull;
        _addToCart(product);
        _showMessage(
          'أُضيف إلى السلة: ${product.name}'
          '${category != null ? ' • ${category.name}' : ''} • '
          '${formatYer(product.priceYer)}',
        );
      case BarcodeLookupStatus.foundOnline:
        // الاسم من القاعدة العامة فقط؛ السعر يؤكده المالك
        // مرة واحدة هنا ثم يُحفظ مع الباركود فيتعرف عليه
        // تلقائياً في كل مسح لاحق.
        await _showNewProductFromScanDialog(
          barcode: result.barcode,
          name: result.onlineName!,
          fromPublicDatabase: true,
        );
      case BarcodeLookupStatus.unknown:
        await _showUnknownBarcodeDialog(result.barcode);
      case BarcodeLookupStatus.offline:
        await _showOfflineBarcodeDialog(result.barcode);
    }
  }

  /// منتج جديد وُجد اسمه في القاعدة العامة: المالك يؤكد السعر
  /// (والتصنيف والمخزون) مرة واحدة، فيُحفظ بالباركود ويُضاف إلى السلة.
  /// وإن كان الباركود غير معروف أصلاً يُستدعى الحوار نفسه باسم فارغ.
  Future<void> _showNewProductFromScanDialog({
    required String barcode,
    required String name,
    required bool fromPublicDatabase,
  }) async {
    final categories = _productsRepo.listCategories();
    final nameController = TextEditingController(text: name);
    final priceController = TextEditingController();
    final stockController = TextEditingController(text: '1');
    var categoryId = categories.isEmpty ? '' : categories.first.id;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(
            fromPublicDatabase
                ? 'منتج جديد من قاعدة عامة'
                : 'إضافة منتج يدوياً',
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  fromPublicDatabase
                      ? 'الباركود: $barcode\n'
                          'الاسم من قاعدة Open Food Facts العامة — '
                          'أكّد الاسم والسعر، فالسعر دائماً من الدكان.'
                      : 'الباركود: $barcode\n'
                          'أدخل اسم المنتج وسعره ليُحفظ ويُتعرف عليه '
                          'تلقائياً في المسحات التالية.',
                ),
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(labelText: 'اسم المنتج'),
                ),
                TextField(
                  controller: priceController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'السعر (ريال يمني)',
                  ),
                ),
                if (categories.isNotEmpty)
                  DropdownButtonFormField<String>(
                    initialValue: categoryId,
                    decoration:
                        const InputDecoration(labelText: 'التصنيف'),
                    items: categories
                        .map((c) =>
                            DropdownMenuItem(value: c.id, child: Text(c.name)))
                        .toList(),
                    onChanged: (value) => setDialogState(
                      () => categoryId = value ?? categories.first.id,
                    ),
                  ),
                TextField(
                  controller: stockController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'الكمية في المخزون',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('حفظ وإضافة إلى السلة'),
            ),
          ],
        ),
      ),
    );
    if (saved != true) {
      return;
    }
    final productName = nameController.text.trim();
    final price = parseAmount(priceController.text);
    final stock = parseAmount(stockController.text) ?? 0;
    if (productName.isEmpty || price == null || price < 0) {
      if (mounted) {
        _showMessage('أدخل اسماً وسعراً صحيحاً');
      }
      return;
    }
    final product = Product(
      id: LocalStore.instance.newId(),
      categoryId: categoryId,
      name: productName,
      priceYer: price,
      barcode: normalizeBarcode(barcode),
      stock: stock,
    );
    await _productsRepo.addProduct(product);
    if (!mounted) {
      return;
    }
    _addToCart(product);
    _showMessage('حُفظ «${product.name}» وأُضيف إلى السلة');
  }

  /// باركود غير معروف لا في الدكان ولا في القاعدة العامة.
  Future<void> _showUnknownBarcodeDialog(String barcode) async {
    final addManually = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('الباركود غير مسجَّل'),
        content: Text(
          'الباركود $barcode غير معروف — لا في الدكان '
          'ولا في القاعدة العامة. يمكنك إضافة المنتج يدوياً '
          'وتسجيل باركوده إن أردت.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('إضافة المنتج يدوياً'),
          ),
        ],
      ),
    );
    if (addManually == true && mounted) {
      await _showNewProductFromScanDialog(
        barcode: barcode,
        name: '',
        fromPublicDatabase: false,
      );
    }
  }

  /// انقطاع الإنترنت وقت المسح: لا بحث في القاعدة العامة،
  /// لكن الإدخال اليدوي يبقى متاحاً.
  Future<void> _showOfflineBarcodeDialog(String barcode) async {
    final addManually = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('لا يوجد اتصال بالإنترنت'),
        content: Text(
          'الباركود $barcode غير مسجَّل في الدكان، وتعذّر البحث '
          'في القاعدة العامة بلا اتصال. يمكنك إضافة المنتج يدوياً '
          'وتسجيل باركوده.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('إدخال يدوي'),
          ),
        ],
      ),
    );
    if (addManually == true && mounted) {
      await _showNewProductFromScanDialog(
        barcode: barcode,
        name: '',
        fromPublicDatabase: false,
      );
    }
  }

  /// يبني إيصال الفاتورة PDF ويحفظه على الجهاز ويشاركه
  /// (واتساب وغيرها) ليرسله المالك إلى الزبون.
  Future<void> _shareReceiptPdf(
    Sale sale,
    List<SaleItem> items,
    Customer? customer,
  ) async {
    final productsById = {
      for (final p in _productsRepo.listProducts()) p.id: p,
    };
    final data = buildReceiptData(
      shopName: kShopName,
      sale: sale,
      items: items,
      productsById: productsById,
      customerName: customer?.name ?? '',
    );
    try {
      final bytes = await buildReceiptPdf(data);
      final filename = 'receipt-${sale.id}.pdf';
      final file = await savePdf(bytes, filename);
      await sharePdf(bytes, filename);
      if (mounted) _showMessage('تم حفظ ملف PDF: ${file.path}');
    } catch (_) {
      if (mounted) _showMessage('تعذّر إنشاء ملف PDF');
    }
  }

  Future<void> _checkout(SaleType type) async {
    final result = await _posService.checkout(
      cart: _cart,
      type: type,
      customerId: _selectedCustomerId,
    );
    if (!result.isOk) {
      _showMessage(result.error!);
      return;
    }
    final sale = result.sale!;
    final items = result.items;
    final customer = _selectedCustomerId == null
        ? null
        : _customersRepo.findById(_selectedCustomerId!);
    _cart.clear();
    _selectedCustomerId = null;
    setState(() {});
    if (!mounted) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('إيصال البيع'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('نوع البيع: ${sale.type.label}'),
              if (customer != null) Text('الزبون: ${customer.name}'),
              Text(
                'التاريخ: ${formatDate(sale.createdAt)} — ${formatTime(sale.createdAt)}',
              ),
              const Divider(),
              ...items.map((item) {
                final product = _productsRepo.findById(item.productId);
                return Text(
                  '${product?.name ?? 'منتج'} × ${formatQty(item.qty, product?.unit ?? 'قطعة')} = ${formatYer(item.lineTotal)}',
                );
              }),
              const Divider(),
              Text('الإجمالي: ${formatYer(sale.totalYer)}'),
              Text('المدفوع: ${formatYer(sale.paidYer)}'),
              Text('المتبقي: ${formatYer(sale.remainingYer)}'),
            ],
          ),
        ),
        actions: [
          FilledButton.tonalIcon(
            key: const Key('receipt-share-pdf'),
            onPressed: () {
              Navigator.pop(context);
              _shareReceiptPdf(sale, items, customer);
            },
            icon: const Icon(Icons.picture_as_pdf),
            label: const Text('مشاركة PDF'),
          ),
          FilledButton(
            key: const Key('receipt-done'),
            onPressed: () => Navigator.pop(context),
            child: const Text('تم'),
          ),
        ],
      ),
    );
  }

  Future<void> _addCustomer() async {
    final name = _customerNameController.text.trim();
    if (name.isEmpty) {
      _showMessage('أدخل اسم الزبون أولاً');
      return;
    }
    final created = Customer(id: _newCustomerId(), name: name);
    await _customersRepo.addCustomer(created);
    _customerNameController.clear();
    setState(() => _selectedCustomerId = created.id);
  }

  String _newCustomerId() =>
      '${DateTime.now().microsecondsSinceEpoch}_cust';

  @override
  Widget build(BuildContext context) {
    final products = _productsRepo.search(_query);
    final customers = _customersRepo.listCustomers();
    // الشاشة قابلة للتمرير كاملة بدل عمود بملء الارتفاع: فاللوحة
    // السفلية (زبون + إجمالي + أزرار) تكبر بوجود زبائن (قائمة
    // منسدلة)، فيفيض العمود على الشاشات القصيرة بـ ~٤٠ بكسل.
    // قائمة السلة بارتفاع ثابت هنا، والتمرير الكلي يمتص الزيادة.
    return SingleChildScrollView(
      child: Column(
        children: [
          // ترويسة احترافية: بطاقة بتدرج أخضر عميق وعنوان أبيض.
          Container(
            margin: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.sm,
            ),
            padding: const EdgeInsets.all(AppSpacing.lg),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [AppColors.deepGreen, AppColors.midGreen],
                begin: Alignment.topRight,
                end: Alignment.bottomLeft,
              ),
              borderRadius: BorderRadius.circular(16),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x220B3D2E),
                  blurRadius: 12,
                  offset: Offset(0, 4),
                ),
              ],
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.point_of_sale,
                      color: AppColors.cream,
                      size: 22,
                    ),
                    SizedBox(width: AppSpacing.sm),
                    Text(
                      'بيع داخل الدكان — للزبون الحاضر',
                      style: TextStyle(
                        fontSize: AppTextSizes.titleSmall,
                        fontWeight: FontWeight.w700,
                        color: AppColors.cream,
                      ),
                    ),
                  ],
                ),
                SizedBox(height: AppSpacing.xs),
                Text(
                  'بع للزبون الواقف أمامك هنا كاش أو آجل. أما الطلبات '
                  'الواردة من جوالات الزبائن فتجدها في تبويب «الطلبات».',
                  style: TextStyle(
                    fontSize: AppTextSizes.bodySmall,
                    color: Color(0xD9FAF7F0),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    decoration: InputDecoration(
                      labelText: 'بحث عن منتج بالاسم أو الباركود',
                      prefixIcon: const Icon(Icons.search),
                      filled: true,
                      fillColor: AppColors.surface,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                        vertical: AppSpacing.sm,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: AppColors.line),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(color: AppColors.line),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(
                          color: AppColors.deepGreen,
                          width: 1.5,
                        ),
                      ),
                    ),
                    onChanged: (value) => setState(() => _query = value),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                SizedBox(
                  height: 52,
                  child: FilledButton.icon(
                    onPressed: _scanBarcode,
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('مسح باركود'),
                    style: FilledButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        SizedBox(
          height: 268,
          child: products.isEmpty
              ? const Center(child: Text('لا توجد منتجات مطابقة'))
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                  ),
                  itemCount: products.length,
                  itemBuilder: (context, index) {
                    final product = products[index];
                    final inCart = _cart.lineFor(product.id);
                    final outOfStock = product.stock <= 0;
                    return Card(
                      margin: const EdgeInsets.symmetric(
                        vertical: AppSpacing.xs,
                      ),
                      elevation: 1,
                      color: AppColors.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: const BorderSide(color: AppColors.line),
                      ),
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.sm,
                          vertical: AppSpacing.xs,
                        ),
                        leading: ProductImageThumbnail(
                          imagePath: product.imagePath,
                          size: 56,
                        ),
                        title: Text(
                          product.name,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: AppTextSizes.titleSmall,
                            color: AppColors.ink,
                          ),
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              formatYer(product.priceYer),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: AppTextSizes.bodyMedium,
                                color: AppColors.deepGreen,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: outOfStock
                                    ? AppColors.dangerSoft
                                    : AppColors.sageSoft,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                outOfStock
                                    ? 'نافد'
                                    : 'متوفر: ${formatQty(product.stock, product.unit)}',
                                style: TextStyle(
                                  fontSize: AppTextSizes.labelSmall,
                                  color: outOfStock
                                      ? AppColors.danger
                                      : AppColors.midGreen,
                                ),
                              ),
                            ),
                          ],
                        ),
                        trailing: inCart == null
                            ? FilledButton.tonalIcon(
                                onPressed: () => _addToCart(product),
                                icon: const Icon(Icons.add, size: 18),
                                label: const Text('أضف'),
                                style: FilledButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                              )
                            : Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.goldSoft,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  'في السلة: ${formatQty(inCart.qty, product.unit)}',
                                  style: const TextStyle(
                                    fontSize: AppTextSizes.labelSmall,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.deepGreen,
                                  ),
                                ),
                              ),
                        onTap: () => _addToCart(product),
                      ),
                    );
                  },
                ),
        ),
        const Divider(),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.sm,
            AppSpacing.md,
            AppSpacing.xs,
          ),
          child: Row(
            children: [
              const Icon(
                Icons.shopping_cart_outlined,
                color: AppColors.deepGreen,
              ),
              const SizedBox(width: AppSpacing.sm),
              const Text(
                'السلة',
                style: TextStyle(
                  fontSize: AppTextSizes.titleMedium,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
              if (_cart.lines.isNotEmpty) ...[
                const SizedBox(width: AppSpacing.sm),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.deepGreen,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    formatCount(_cart.lines.length),
                    style: const TextStyle(
                      fontSize: AppTextSizes.labelSmall,
                      fontWeight: FontWeight.w700,
                      color: AppColors.cream,
                    ),
                  ),
                ),
              ],
              const Spacer(),
              TextButton.icon(
                key: const Key('pos-clear-cart'),
                onPressed: _cart.isEmpty
                    ? null
                    : () => setState(_cart.clear),
                icon: const Icon(Icons.delete_sweep),
                label: const Text('إلغاء السلة'),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 220,
          child: _cart.isEmpty
              ? const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.shopping_cart_outlined,
                        size: 48,
                        color: AppColors.muted,
                      ),
                      SizedBox(height: AppSpacing.sm),
                      Text(
                        'السلة فارغة — أضف منتجات من الأعلى',
                        style: TextStyle(color: AppColors.muted),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                  ),
                  itemCount: _cart.lines.length,
                  itemBuilder: (context, index) {
                    final line = _cart.lines[index];
                    return Card(
                      margin: const EdgeInsets.symmetric(
                        vertical: AppSpacing.xs,
                      ),
                      elevation: 1,
                      color: AppColors.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: const BorderSide(color: AppColors.line),
                      ),
                      child: ListTile(
                        title: Text(
                          line.product.name,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          formatYer(line.lineTotal),
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: AppColors.deepGreen,
                          ),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.remove),
                              onPressed: () {
                                final result = _cart.setQty(
                                  line.product.id,
                                  line.qty - 1,
                                );
                                if (!result.isOk) {
                                  _showMessage(result.error!);
                                }
                                setState(() {});
                              },
                            ),
                            Text(formatQty(line.qty, line.product.unit)),
                            IconButton(
                              icon: const Icon(Icons.add),
                              onPressed: () {
                                final result = _cart.add(line.product);
                                if (!result.isOk) {
                                  _showMessage(result.error!);
                                }
                                setState(() {});
                              },
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete),
                              onPressed: () => setState(
                                () => _cart.remove(line.product.id),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
        Container(
          margin: const EdgeInsets.all(AppSpacing.md),
          padding: const EdgeInsets.all(AppSpacing.lg),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.line),
            boxShadow: const [
              BoxShadow(
                color: Color(0x140B3D2E),
                blurRadius: 12,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Text(
                    'الإجمالي: ${formatYer(_cart.total)}',
                    style: const TextStyle(
                      fontSize: AppTextSizes.titleMedium,
                      fontWeight: FontWeight.w700,
                      color: AppColors.deepGreen,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              // زر دفع واحد بارز للبيع الكاش — يخصم المخزون
              // ويفتح الإيصال فوراً؛ بلا حقول زبون في الطريق.
              SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton.icon(
                  key: const Key('pos-pay-cash'),
                  onPressed:
                      _cart.isEmpty ? null : () => _checkout(SaleType.cash),
                  icon: const Icon(Icons.payments),
                  label: const Text('دفع كاش وإصدار الإيصال'),
                  style: FilledButton.styleFrom(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
              // البيع الآجل استثناء لا قاعدة: مطوي، ويُفتح فقط
              // عند الحاجة، وحقول الزبون بداخله لا خارجة.
              // (زر عادي لا ExpansionTile: فـ ExpansionTile
              // يبني ListTile يتعارض مع خلفية هذه الحاوية
              // الملوّنة في وضع الفحص.)
              TextButton.icon(
                key: const Key('pos-credit-section'),
                onPressed: () =>
                    setState(() => _showCredit = !_showCredit),
                icon: Icon(
                  _showCredit ? Icons.expand_less : Icons.expand_more,
                ),
                label: const Text(
                  'بيع آجل (دين) — يحتاج زبوناً',
                  style: TextStyle(fontSize: AppTextSizes.bodyMedium),
                ),
              ),
              if (_showCredit) ...[
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _customerNameController,
                        decoration: const InputDecoration(
                          labelText: 'اسم زبون جديد',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    FilledButton.tonal(
                      onPressed: _addCustomer,
                      child: const Text('إضافة زبون'),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                if (customers.isNotEmpty)
                  DropdownButtonFormField<String>(
                    initialValue: customers.any(
                            (c) => c.id == _selectedCustomerId)
                        ? _selectedCustomerId
                        : null,
                    decoration: const InputDecoration(
                      labelText: 'الزبون (إلزامي للبيع الآجل)',
                      border: OutlineInputBorder(),
                    ),
                    items: customers
                        .map((c) => DropdownMenuItem(
                            value: c.id, child: Text(c.name)))
                        .toList(),
                    onChanged: (value) =>
                        setState(() => _selectedCustomerId = value),
                  ),
                const SizedBox(height: AppSpacing.sm),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: FilledButton.tonal(
                    key: const Key('pos-pay-credit'),
                    onPressed: _cart.isEmpty
                        ? null
                        : () => _checkout(SaleType.credit),
                    style: FilledButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: const Text('تأكيد البيع الآجل'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    ),
    );
  }
}
