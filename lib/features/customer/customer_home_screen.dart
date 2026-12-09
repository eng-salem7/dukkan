// شاشة حساب الزبون — مكتبة Flutter الأصلية فقط.
// يراها الزبون بعد دخوله برقم جواله وكلمة المرور (أو تسجيله الذاتي):
// دينه الحالي، وتصفح المنتجات بصورها والطلب (توصيل كاش عند
// الاستلام، أو استلام من الدكان، أو بالدين)، وطلباته وحالاتها،
// ومشترياته، وسجل ديونه.
// الطلب يُنشأ بحالة «قيد الانتظار»؛ ويخصم المخزون ويسجّل الدين
// عند تأكيد المالك لا عند إنشاء الطلب (انظر OrdersService).
// تُغلَّف بـ FlutterMaterialScope عند عرضها (انظر AuthGate).

import 'package:flutter/material.dart';
import '../../core/cart.dart';
import '../../core/customer_approval.dart';
import '../../core/customer_auth.dart';
import '../../core/formatting.dart';
import '../../core/local_store.dart';
import '../../core/models.dart';
import '../../core/shop_context.dart';
import '../../core/sync_service.dart';
import '../../core/theme.dart';
import '../barcode/barcode_lookup.dart';
import '../barcode/barcode_scanner_screen.dart';
import '../debts/debts_repository.dart';
import '../orders/orders_service.dart';
import '../products/product_image.dart';
import '../products/products_repository.dart';
import 'price_check.dart';
import 'price_check_result_dialog.dart';

class CustomerHomeScreen extends StatefulWidget {
  const CustomerHomeScreen({super.key, this.scanBarcode, this.priceCheckFetcher});

  /// يُحقن في الاختبارات لمحاكاة الماسح بلا كاميرا:
  /// يعيد الرقم الممسوح أو null عند الإلغاء.
  /// الافتراضي: فتح شاشة الماسح الحقيقية.
  final Future<String?> Function()? scanBarcode;

  /// جالب القاعدة العامة لفحص السعر (يُحقن في الاختبارات)؛
  /// الافتراضي: الجلب الحقيقي من Open Food Facts.
  final OpenFoodFactsFetcher? priceCheckFetcher;

  @override
  State<CustomerHomeScreen> createState() => _CustomerHomeScreenState();
}

class _CustomerHomeScreenState extends State<CustomerHomeScreen> {
  final _customerAuth = CustomerAuthService.instance;
  final _approval = CustomerApprovalService();
  final _debts = DebtsService();
  final _ordersService = OrdersService();
  final _productsRepo = ProductsRepository();
  final _cart = Cart();
  final _searchController = TextEditingController();
  final _addressController = TextEditingController();
  var _query = '';
  String? _selectedCategoryId;
  var _method = OrderMethod.delivery;
  String? _message;
  var _syncing = false;

  /// حالة موافقة المالك على هذا الزبون (ترحيل 0005):
  /// null قبل أول فحص. تبدأ من القيمة المحلية ليعرض المحتوى
  /// فوراً للموافق عليه، ويُعاد الفحص عبر الخادم عند كل فتح.
  bool? _approved;
  var _checkingApproval = false;

  @override
  void initState() {
    super.initState();
    _approved = _customerAuth.customer?.isApproved;
    _pullCatalog();
    _checkApproval();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _addressController.dispose();
    super.dispose();
  }

  /// يعيد فحص موافقة المالك عبر الخادم عند كل فتح للشاشة؛
  /// بلا ربط أو بلا اتصال يبقى الحكم المحلي. عند تغيّر الحالة
  /// يُحدَّث الزبون الحالي (إشعار وجلسة) لتعكسها الشاشة.
  Future<void> _checkApproval() async {
    final customer = _customerAuth.customer;
    if (customer == null) return;
    setState(() => _checkingApproval = true);
    final approved = await _approval.checkApproval(customer);
    await _customerAuth.refreshCurrentCustomer();
    if (!mounted) return;
    setState(() {
      _checkingApproval = false;
      _approved = approved;
    });
  }

  /// يسحب الكتالوج (وطلبات الزبون) عند فتح الشاشة — فجوال الزبون
  /// الجديد فارغ محلياً حتى يسحب منتجات الدكان من Supabase.
  /// بلا ربط أو بلا اتصال يبقى ما لديه محلياً دون تعطّل.
  /// (المرحلة 8) السحب برمز دكانه: كتالوج دكانه فقط بلا
  /// cost_price، وطلباته في دكانه فقط.
  Future<void> _pullCatalog() async {
    final customer = _customerAuth.customer;
    if (customer == null) return;
    setState(() => _syncing = true);
    try {
      await SyncService().pullAll(
        customerPhone: customer.phone,
        shopCode: ShopContext.instance.shopCode,
      );
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  /// تحديث الشاشة: سحب الكتالوج وإعادة فحص الموافقة.
  Future<void> _refresh() async {
    await _pullCatalog();
    await _checkApproval();
  }

  List<Sale> get _mySales {
    final customer = _customerAuth.customer;
    if (customer == null) return [];
    final sales = LocalStore.instance
        .readAll(Boxes.sales)
        .map(Sale.fromMap)
        .where((s) => s.customerId == customer.id)
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return sales;
  }

  List<CustomerOrder> get _myOrders {
    final customer = _customerAuth.customer;
    if (customer == null) return [];
    return _ordersService.myOrders(customer.phone);
  }

  /// تأكيد الطلب بالطريقة المختارة: توصيل أو استلام أو دين.
  /// يُنشأ الطلب بحالة «قيد الانتظار»؛ والتوصيل يحتاج عنواناً.
  Future<void> _confirmOrder() async {
    final customer = _customerAuth.customer;
    if (customer == null) return;
    final result = await _ordersService.createOrder(
      customer: customer,
      cart: _cart,
      method: _method,
      address: _addressController.text,
    );
    if (!result.isOk) {
      setState(() => _message = result.error);
      return;
    }
    _cart.clear();
    _addressController.clear();
    setState(() => _message = 'تم إرسال طلبك — حالته: قيد الانتظار');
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

  /// فحص السعر: الكاميرا تُسبق برسالة واضحة تشرح سبب طلب
  /// الإذن، ثم يُبحث عن الباركود في كتالوج دكان الزبون الحالي
  /// فقط (بالرمز المحفوظ) — لا في دكاكين أخرى — وتُعرض النتيجة:
  /// الاسم والسعر والتوفر، مع إضافة إلى السلة بحد المخزون.
  /// الزبون هنا موافق عليه أصلاً (هذه الشاشة لا تظهر إلا له)،
  /// فزر الإضافة متاح مع التوفر.
  Future<void> _priceCheck() async {
    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('فحص السعر'),
        content: const Text(
          'سيطلب التطبيق إذن الكاميرا لمسح باركود المنتج فقط، '
          'لعرض سعره وتوفره في دكانك.',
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
    final code = await _scanBarcode();
    if (code == null || !mounted) {
      return;
    }
    final service = PriceCheckService(
      productsRepository: _productsRepo,
      fetcher: widget.priceCheckFetcher,
    );
    final result = await service.check(code);
    if (!mounted) {
      return;
    }
    final outcome = await showPriceCheckResultDialog(
      context: context,
      result: result,
      cart: _cart,
    );
    if (!mounted) {
      return;
    }
    if (outcome.added) {
      setState(
        () => _message = 'أُضيف إلى سلتك: ${result.product!.name}',
      );
    } else if (outcome.error != null) {
      setState(() => _message = outcome.error);
    }
  }

  Future<void> _signOut() async {
    await _customerAuth.signOut();
  }

  @override
  Widget build(BuildContext context) {
    final customer = _customerAuth.customer;
    if (customer == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    // بلا موافقة المالك: شاشة انتظار فقط، بلا تصفح ولا طلب.
    final approved = _approved ?? customer.isApproved;
    if (!approved) {
      return _waitingScreen(customer);
    }
    final balance = _debts.balanceOf(customer.id);
    final categories = _productsRepo.listCategories();
    final allProducts = _productsRepo.search(_query);
    final products = allProducts.where((p) {
      if (_selectedCategoryId != null &&
          p.categoryId != _selectedCategoryId) {
        return false;
      }
      return true;
    }).toList();
    final sales = _mySales;
    final orders = _myOrders;
    final entries = _debts.ledgerFor(customer.id);
    return Scaffold(
      appBar: AppBar(
        title: Text('حساب ${customer.name}'),
        actions: [
          IconButton(
            icon: _syncing
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.cream,
                    ),
                  )
                : const Icon(Icons.refresh),
            tooltip: 'تحديث المنتجات والطلبات',
            onPressed: _syncing ? null : _refresh,
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'تسجيل الخروج',
            onPressed: _signOut,
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              color: AppColors.surface,
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'دينك الحالي',
                        style: TextStyle(fontSize: AppTextSizes.titleSmall),
                      ),
                    ),
                    Text(
                      formatYer(balance),
                      style: const TextStyle(
                        fontSize: AppTextSizes.titleMedium,
                        fontWeight: FontWeight.bold,
                        color: AppColors.gold,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_message != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                _message!,
                style: const TextStyle(color: AppColors.midGreen),
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            const Text(
              'تصفح المنتجات',
              style: TextStyle(
                fontSize: AppTextSizes.titleMedium,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            FilledButton.icon(
              key: const Key('price-check-button'),
              onPressed: _priceCheck,
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('فحص السعر'),
            ),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              controller: _searchController,
              decoration: const InputDecoration(
                labelText: 'بحث عن منتج',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
            if (categories.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _categoryChip(null, 'الكل'),
                    ...categories.map(
                      (c) => _categoryChip(c.id, c.name),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            if (products.isEmpty)
              const Text('لا توجد منتجات مطابقة')
            else
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate:
                    const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: AppSpacing.sm,
                  crossAxisSpacing: AppSpacing.sm,
                  childAspectRatio: 0.72,
                ),
                itemCount: products.length,
                itemBuilder: (context, index) =>
                    _productCard(products[index]),
              ),
            if (!_cart.isEmpty) ...[
              const SizedBox(height: AppSpacing.lg),
              Card(
                color: AppColors.surfaceWarm,
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'سلتك',
                        style: TextStyle(
                          fontSize: AppTextSizes.titleSmall,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      ..._cart.lines.map((line) {
                        return Row(
                          children: [
                            Expanded(child: Text(line.product.name)),
                            IconButton(
                              key: Key('cart-dec-${line.product.id}'),
                              icon: const Icon(Icons.remove),
                              onPressed: () {
                                _cart.setQty(
                                  line.product.id,
                                  line.qty - 1,
                                );
                                setState(() {});
                              },
                            ),
                            Text(
                              formatQty(line.qty, line.product.unit),
                            ),
                            IconButton(
                              key: Key('cart-inc-${line.product.id}'),
                              icon: const Icon(Icons.add),
                              onPressed: () {
                                final result = _cart.add(line.product);
                                if (!result.isOk) {
                                  setState(() => _message = result.error);
                                  return;
                                }
                                setState(() {});
                              },
                            ),
                            Text(formatYer(line.lineTotal)),
                          ],
                        );
                      }),
                      const SizedBox(height: AppSpacing.sm),
                      Text(
                        'الإجمالي: ${formatYer(_cart.total)}',
                        style: const TextStyle(
                          fontSize: AppTextSizes.titleSmall,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      const Text(
                        'طريقة الاستلام',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      RadioGroup<OrderMethod>(
                        groupValue: _method,
                        onChanged: (value) =>
                            setState(() => _method = value!),
                        child: Column(
                          children: [
                            RadioListTile<OrderMethod>(
                              title: Text(OrderMethod.delivery.label),
                              value: OrderMethod.delivery,
                              contentPadding: EdgeInsets.zero,
                            ),
                            RadioListTile<OrderMethod>(
                              title: Text(OrderMethod.pickup.label),
                              value: OrderMethod.pickup,
                              contentPadding: EdgeInsets.zero,
                            ),
                            RadioListTile<OrderMethod>(
                              title: Text(OrderMethod.credit.label),
                              value: OrderMethod.credit,
                              contentPadding: EdgeInsets.zero,
                            ),
                          ],
                        ),
                      ),
                      if (_method == OrderMethod.delivery) ...[
                        const SizedBox(height: AppSpacing.sm),
                        TextField(
                          controller: _addressController,
                          decoration: const InputDecoration(
                            labelText: 'عنوان التوصيل',
                            prefixIcon: Icon(Icons.location_on),
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ],
                      const SizedBox(height: AppSpacing.sm),
                      FilledButton(
                        key: const Key('confirm-order'),
                        onPressed: _confirmOrder,
                        child: const Text('تأكيد الطلب'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            const Text(
              'طلباتي',
              style: TextStyle(
                fontSize: AppTextSizes.titleMedium,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            if (orders.isEmpty)
              const Text('لا توجد طلبات بعد')
            else
              ...orders.map((order) {
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    'طلب ${formatDate(order.createdAt)} — '
                    '${formatYer(order.totalYer)}',
                  ),
                  subtitle: Text(
                    '${order.method.label}'
                    '${order.method == OrderMethod.delivery && order.address.isNotEmpty ? ' • ${order.address}' : ''}',
                  ),
                  trailing: Text(
                    order.status.label,
                    style: TextStyle(
                      color: order.status == OrderStatus.cancelled
                          ? AppColors.danger
                          : order.status == OrderStatus.delivered
                              ? AppColors.midGreen
                              : AppColors.gold,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                );
              }),
            const SizedBox(height: AppSpacing.lg),
            const Text(
              'مشترياتي',
              style: TextStyle(
                fontSize: AppTextSizes.titleMedium,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            if (sales.isEmpty)
              const Text('لا توجد مشتريات بعد')
            else
              ...sales.map((sale) {
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    'فاتورة ${formatDate(sale.createdAt)} — '
                    '${formatYer(sale.totalYer)}',
                  ),
                  subtitle: Text(
                    'المتبقي: ${formatYer(sale.remainingYer)}',
                  ),
                );
              }),
            const SizedBox(height: AppSpacing.lg),
            const Text(
              'سجل الديون',
              style: TextStyle(
                fontSize: AppTextSizes.titleMedium,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            if (entries.isEmpty)
              const Text('لا توجد حركات بعد')
            else
              ...entries.map((entry) {
                final isDebt = entry.kind == DebtKind.debt;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    isDebt ? Icons.arrow_upward : Icons.arrow_downward,
                    color: isDebt ? AppColors.danger : AppColors.midGreen,
                  ),
                  title: Text(
                    '${entry.kind.label} — ${formatYer(entry.amountYer)}',
                  ),
                  subtitle: Text(
                    '${formatDate(entry.createdAt)} '
                    '${formatTime(entry.createdAt)}',
                  ),
                  trailing: Text(
                    'الرصيد بعدها: ${formatYer(entry.balanceAfter)}',
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }

  /// شاشة انتظار الموافقة: يراها الزبون المسجّل ذاتياً قبل أن
  /// يوافق عليه المالك؛ بلا تصفح ولا طلب ولا دين ولا مشتريات.
  Widget _waitingScreen(Customer customer) {
    return Scaffold(
      appBar: AppBar(
        title: Text('حساب ${customer.name}'),
        actions: [
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'تسجيل الخروج',
            onPressed: _signOut,
          ),
        ],
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.hourglass_top,
                size: 56,
                color: AppColors.gold,
              ),
              const SizedBox(height: AppSpacing.lg),
              const Text(
                'بانتظار موافقة صاحب الدكان',
                style: TextStyle(
                  fontSize: AppTextSizes.titleMedium,
                  fontWeight: FontWeight.w600,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                'سجّلت باسم ${customer.name} ورقم ${customer.phone} — '
                'سيظهر لك التصفح والطلب بعد أن يوافق صاحب الدكان '
                'على انضمامك.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: AppSpacing.lg),
              if (_checkingApproval)
                const CircularProgressIndicator()
              else
                FilledButton.icon(
                  key: const Key('recheck-approval'),
                  onPressed: _checkApproval,
                  icon: const Icon(Icons.refresh),
                  label: const Text('تحقق من الموافقة'),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _categoryChip(String? categoryId, String label) {
    final selected = _selectedCategoryId == categoryId;
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: AppSpacing.sm),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) =>
            setState(() => _selectedCategoryId = categoryId),
      ),
    );
  }

  Widget _productCard(Product product) {
    final inCart = _cart.lineFor(product.id);
    final outOfStock = product.stock <= 0 || !product.isActive;
    return Card(
      color: AppColors.surface,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: ProductImageThumbnail(
                imagePath: product.imagePath,
                size: 72,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              product.name,
              style: const TextStyle(fontWeight: FontWeight.w600),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              formatYer(product.priceYer),
              style: const TextStyle(color: AppColors.gold),
            ),
            Text(
              outOfStock
                  ? 'غير متوفر'
                  : 'متوفر: ${formatQty(product.stock, product.unit)}',
              style: TextStyle(
                fontSize: AppTextSizes.bodySmall,
                color: outOfStock ? AppColors.danger : AppColors.muted,
              ),
            ),
            const Spacer(),
            if (outOfStock)
              const Text(
                'غير متوفر',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.danger),
              )
            else if (inCart == null)
              FilledButton.tonal(
                key: Key('order-add-${product.id}'),
                onPressed: () {
                  final result = _cart.add(product);
                  if (!result.isOk) {
                    setState(() => _message = result.error);
                    return;
                  }
                  setState(() {});
                },
                child: const Text('أضف إلى السلة'),
              )
            else
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    key: Key('order-dec-${product.id}'),
                    icon: const Icon(Icons.remove),
                    onPressed: () {
                      _cart.setQty(product.id, inCart.qty - 1);
                      setState(() {});
                    },
                  ),
                  Text(formatQty(inCart.qty, product.unit)),
                  IconButton(
                    key: Key('order-inc-${product.id}'),
                    icon: const Icon(Icons.add),
                    onPressed: () {
                      final result = _cart.add(product);
                      if (!result.isOk) {
                        setState(() => _message = result.error);
                        return;
                      }
                      setState(() {});
                    },
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
