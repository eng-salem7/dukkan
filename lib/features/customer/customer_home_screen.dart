// شاشة حساب الزبون — مكتبة Flutter الأصلية فقط.
// يراها الزبون بعد دخوله برقم جواله وكلمة المرور:
// دينه الحالي، وطلب جديد بالدين، ومشترياته، وسجل ديونه.
// الطلب بالدين فاتورة آجلة تُسجَّل ديناً على الزبون نفسه في دفتر الديون.
// تُغلَّف بـ FlutterMaterialScope عند عرضها (انظر AuthGate).

import 'package:flutter/material.dart';
import '../../core/cart.dart';
import '../../core/customer_auth.dart';
import '../../core/formatting.dart';
import '../../core/local_store.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../debts/debts_repository.dart';
import '../pos/pos_service.dart';
import '../products/products_repository.dart';

class CustomerHomeScreen extends StatefulWidget {
  const CustomerHomeScreen({super.key});

  @override
  State<CustomerHomeScreen> createState() => _CustomerHomeScreenState();
}

class _CustomerHomeScreenState extends State<CustomerHomeScreen> {
  final _customerAuth = CustomerAuthService.instance;
  final _debts = DebtsService();
  final _posService = PosService();
  final _productsRepo = ProductsRepository();
  final _cart = Cart();
  final _searchController = TextEditingController();
  var _query = '';
  String? _message;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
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

  /// تأكيد الطلب بالدين: فاتورة آجلة بكامل المبلغ على الزبون.
  Future<void> _confirmOrder() async {
    final customer = _customerAuth.customer;
    if (customer == null) return;
    final result = await _posService.checkout(
      cart: _cart,
      type: SaleType.credit,
      customerId: customer.id,
    );
    if (!result.isOk) {
      setState(() => _message = result.error);
      return;
    }
    _cart.clear();
    setState(() => _message = 'تم إرسال طلبك — أُضيف المبلغ إلى دينك');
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
    final balance = _debts.balanceOf(customer.id);
    final products = _productsRepo.search(_query);
    final sales = _mySales;
    final entries = _debts.ledgerFor(customer.id);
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
              'اطلب بالدين',
              style: TextStyle(
                fontSize: AppTextSizes.titleMedium,
                fontWeight: FontWeight.w600,
              ),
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
            const SizedBox(height: AppSpacing.sm),
            if (products.isEmpty)
              const Text('لا توجد منتجات مطابقة')
            else
              ...products.map((product) {
                final inCart = _cart.lineFor(product.id);
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(product.name),
                  subtitle: Text(
                    '${formatYer(product.priceYer)} • متوفر: '
                    '${formatQty(product.stock, product.unit)}',
                  ),
                  trailing: inCart == null
                      ? IconButton(
                          key: Key('order-add-${product.id}'),
                          icon: const Icon(Icons.add_shopping_cart),
                          tooltip: 'أضف إلى الطلب',
                          onPressed: () {
                            final result = _cart.add(product);
                            if (!result.isOk) {
                              setState(() => _message = result.error);
                              return;
                            }
                            setState(() {});
                          },
                        )
                      : Text(
                          'في الطلب: ${formatQty(inCart.qty, product.unit)}',
                        ),
                );
              }),
            if (!_cart.isEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Card(
                color: AppColors.surfaceWarm,
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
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
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'الإجمالي: ${formatYer(_cart.total)}',
                              style: const TextStyle(
                                fontSize: AppTextSizes.titleSmall,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          FilledButton(
                            key: const Key('confirm-order'),
                            onPressed: _confirmOrder,
                            child: const Text('تأكيد الطلب بالدين'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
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
}
