// شاشة دفتر الديون (الجزء ٤):
// رصيد كل زبون، تسديد جزئي أو كلي، وسجل حركات كل زبون بالتواريخ.

import 'package:material_ui/material_ui.dart';
import '../../core/customer_approval.dart';
import '../../core/customer_auth.dart';
import '../../core/receipt_data.dart';
import '../../core/theme.dart';
import '../pdf/receipt_pdf.dart';
import '../products/products_repository.dart';
import '../../core/formatting.dart';
import '../../core/local_store.dart';
import '../../core/models.dart';
import 'debts_repository.dart';

class DebtsScreen extends StatefulWidget {
  const DebtsScreen({super.key});

  @override
  State<DebtsScreen> createState() => _DebtsScreenState();
}

class _DebtsScreenState extends State<DebtsScreen> {
  final _customersRepo = CustomersRepository();
  final _debts = DebtsService();
  final _approval = CustomerApprovalService();

  /// طلبات انضمام معلّقة (محلي + سحابة) — تُجلب عند فتح الشاشة.
  var _pending = <Customer>[];
  var _loadingPending = false;

  @override
  void initState() {
    super.initState();
    _loadPending();
  }

  void _refresh() => setState(() {});

  /// يجلب طلبات الانضمام المعلّقة للمالك.
  Future<void> _loadPending() async {
    setState(() => _loadingPending = true);
    final requests = await _approval.pendingRequests();
    if (!mounted) return;
    setState(() {
      _pending = requests;
      _loadingPending = false;
    });
  }

  /// موافقة المالك على طلب انضمام: يختم الزبون بمعرّف المالك
  /// فيظهر في قائمة الزبائن كالمعتاد.
  Future<void> _approve(Customer request) async {
    final result = await _approval.approveRequest(request);
    if (!mounted) return;
    if (!result.isOk) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.error!)),
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('تمت الموافقة على ${request.name}')),
    );
    await _loadPending();
    _refresh();
  }

  /// رفض طلب انضمام: يحذف الطلب نهائياً بعد تأكيد.
  Future<void> _reject(Customer request) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('رفض طلب الانضمام'),
        content: Text(
          'سيُحذف طلب ${request.name}'
          '${request.phone.isNotEmpty ? ' (${request.phone})' : ''} '
          'نهائياً.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('رفض وحذف'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final result = await _approval.rejectRequest(request);
    if (!mounted) return;
    if (!result.isOk) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.error!)),
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('تم رفض طلب ${request.name}')),
    );
    await _loadPending();
  }

  Future<void> _addCustomer() async {
    final controller = TextEditingController();
    final phoneController = TextEditingController();
    final pinController = TextEditingController();
    String? error;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('زبون جديد'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: controller,
                decoration: const InputDecoration(labelText: 'اسم الزبون'),
              ),
              TextField(
                controller: phoneController,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'رقم الجوال (يلزم لحساب الطلب)',
                ),
              ),
              TextField(
                controller: pinController,
                obscureText: true,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'كلمة مرور للطلب (اختياري)',
                  helperText:
                      '٦ أحرف على الأقل — بها يدخل الزبون ويطلب بالدين',
                ),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    error!,
                    style: const TextStyle(color: AppColors.danger),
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
              onPressed: () {
                final pin = pinController.text.trim();
                if (pin.isNotEmpty &&
                    (pin.length < 6 || phoneController.text.trim().isEmpty)) {
                  setDialogState(
                    () => error =
                        'لحساب الطلب يلزم رقم جوال وكلمة مرور من ٦ أحرف على الأقل',
                  );
                  return;
                }
                Navigator.pop(context, true);
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
    if (saved == true && controller.text.trim().isNotEmpty) {
      final pin = pinController.text.trim();
      final salt =
          pin.isEmpty ? '' : CustomerAuthService.newSalt();
      try {
        await _customersRepo.addCustomer(
          Customer(
            id: LocalStore.instance.newId(),
            name: controller.text.trim(),
            phone: phoneController.text.trim(),
            pinHash: pin.isEmpty
                ? ''
                : CustomerAuthService.hashPin(pin, salt),
            pinSalt: salt,
          ),
        );
      } on DuplicateCustomerPhoneException catch (e) {
        // جوال مكرر داخل الدكان نفسه (قيد ترحيل 0007):
        // رسالة عربية واضحة بدل خطأ تقني، بلا حفظ.
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message)),
        );
        return;
      }
      _refresh();
    }
  }

  Future<void> _openCustomer(Customer customer) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (context) => CustomerLedgerScreen(customer: customer),
      ),
    );
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final customers = _customersRepo.listCustomers();
    final balances = _debts.allBalances();
    final totalOutstanding = balances.values.fold<double>(
      0,
      (sum, value) => sum + value,
    );
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'إجمالي الديون المستحقة: ${formatYer(totalOutstanding)}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              FilledButton.icon(
                onPressed: _addCustomer,
                icon: const Icon(Icons.person_add),
                label: const Text('زبون جديد'),
              ),
            ],
          ),
        ),
        _buildJoinRequestsSection(),
        Expanded(
          child: customers.isEmpty
              ? const Center(child: Text('لا توجد زبائن بعد'))
              : ListView.builder(
                  itemCount: customers.length,
                  itemBuilder: (context, index) {
                    final customer = customers[index];
                    final balance = balances[customer.id] ?? 0;
                    return ListTile(
                      title: Text(customer.name),
                      subtitle: Text(
                        [
                          if (customer.phone.isNotEmpty) customer.phone,
                          if (customer.hasAccount) 'حساب طلب',
                          'اضغط لعرض سجل الحركات',
                        ].join(' • '),
                      ),
                      trailing: Text(
                        formatYer(balance),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: balance > 0
                              ? AppColors.danger
                              : AppColors.midGreen,
                        ),
                      ),
                      onTap: () => _openCustomer(customer),
                    );
                  },
                ),
        ),
      ],
    );
  }

  /// قسم «طلبات انضمام»: زبائن سجّلوا أنفسهم من جوالاتهم
  /// وينتظرون موافقة المالك (ترحيل 0005). يظهر دائماً أعلى
  /// القائمة بعدد الطلبات المعلّقة، مع زري موافقة ورفض لكل طلب.
  Widget _buildJoinRequestsSection() {
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      color: AppColors.surfaceWarm,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'طلبات انضمام (${_pending.length})',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                IconButton(
                  icon: _loadingPending
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh),
                  tooltip: 'تحديث طلبات الانضمام',
                  onPressed: _loadingPending ? null : _loadPending,
                ),
              ],
            ),
            if (_pending.isEmpty && !_loadingPending)
              const Text('لا توجد طلبات انضمام معلّقة')
            else
              ..._pending.map(
                (request) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(request.name),
                  subtitle: Text(
                    [
                      if (request.phone.isNotEmpty) request.phone,
                      'سجّل في ${formatDate(request.createdAt)}',
                    ].join(' • '),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        key: Key('approve-${request.id}'),
                        onPressed: () => _approve(request),
                        child: const Text('موافقة'),
                      ),
                      TextButton(
                        key: Key('reject-${request.id}'),
                        onPressed: () => _reject(request),
                        child: const Text(
                          'رفض',
                          style: TextStyle(color: AppColors.danger),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// سجل حركات زبون واحد + تسديد جزئي أو كلي.
class CustomerLedgerScreen extends StatefulWidget {
  const CustomerLedgerScreen({super.key, required this.customer});

  final Customer customer;

  @override
  State<CustomerLedgerScreen> createState() => _CustomerLedgerScreenState();
}

class _CustomerLedgerScreenState extends State<CustomerLedgerScreen> {
  final _debts = DebtsService();
  final _customerAuth = CustomerAuthService();

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  /// يدير المالك حساب طلب الزبون: تعيين/تغيير كلمة المرور،
  /// أو إزالتها (يعود زبون دفتر فقط)، أو تفعيل/تعطيل الحساب.
  Future<void> _managePin() async {
    final pinController = TextEditingController();
    var active = widget.customer.isActive;
    String? error;
    final action = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('حساب الطلب — ${widget.customer.name}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.customer.phone.isEmpty
                    ? 'بلا رقم جوال — أضف رقماً للزبون أولاً ليستطيع الدخول.'
                    : 'الدخول برقم الجوال: ${widget.customer.phone}',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: pinController,
                obscureText: true,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'كلمة مرور جديدة',
                  helperText: '٦ أحرف على الأقل — فارغة للإبقاء على الحالية',
                ),
              ),
              SwitchListTile(
                title: const Text('الحساب مفعّل'),
                value: active,
                onChanged: (value) =>
                    setDialogState(() => active = value),
              ),
              if (error != null)
                Text(
                  error!,
                  style: const TextStyle(color: AppColors.danger),
                ),
            ],
          ),
          actions: [
            if (widget.customer.hasAccount)
              TextButton(
                onPressed: () => Navigator.pop(context, 'clear'),
                child: const Text('إزالة كلمة المرور'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () {
                final pin = pinController.text.trim();
                if (pin.isNotEmpty &&
                    (pin.length < 6 ||
                        widget.customer.phone.isEmpty)) {
                  setDialogState(
                    () => error =
                        'يلزم رقم جوال وكلمة مرور من ٦ أحرف على الأقل',
                  );
                  return;
                }
                Navigator.pop(context, 'save');
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
    if (action == null) return;
    if (action == 'clear') {
      await _customerAuth.clearPin(widget.customer);
      setState(() {});
      _showMessage('أُزيلت كلمة المرور — عاد الزبون زبون دفتر فقط');
      return;
    }
    final pin = pinController.text.trim();
    var customer = widget.customer;
    if (pin.isNotEmpty) {
      customer = await _customerAuth.setPin(customer, pin);
    }
    if (active != widget.customer.isActive) {
      customer = await _customerAuth.setActive(customer, active);
    }
    setState(() {});
    _showMessage('تم حفظ حساب الطلب');
  }

  /// يبني كشف حساب الزبون PDF ويحفظه على الجهاز ويشاركه
  /// ليرسله المالك إلى الزبون ليتحقق من المشتريات والدفعات والمتبقي.
  Future<void> _exportPdf() async {
    final customer = widget.customer;
    final sales = LocalStore.instance
        .readAll(Boxes.sales)
        .map(Sale.fromMap)
        .where((s) => s.customerId == customer.id)
        .toList();
    final saleIds = sales.map((s) => s.id).toSet();
    final items = LocalStore.instance
        .readAll(Boxes.saleItems)
        .map(SaleItem.fromMap)
        .where((item) => saleIds.contains(item.saleId))
        .toList();
    final productsById = {
      for (final p in ProductsRepository().listProducts()) p.id: p,
    };
    final data = buildStatementData(
      shopName: kShopName,
      customer: customer,
      sales: sales,
      items: items,
      productsById: productsById,
      ledger: _debts.ledgerFor(customer.id),
    );
    try {
      final bytes = await buildStatementPdf(data);
      final filename = 'statement-${customer.id}.pdf';
      final file = await savePdf(bytes, filename);
      await sharePdf(bytes, filename);
      _showMessage('تم حفظ ملف PDF: ${file.path}');
    } catch (_) {
      _showMessage('تعذّر إنشاء ملف PDF');
    }
  }

  Future<void> _pay({required bool full}) async {
    final balance = _debts.balanceOf(widget.customer.id);
    if (balance <= 0) {
      _showMessage('لا يوجد دين مستحق على هذا الزبون');
      return;
    }
    if (full) {
      final result = await _debts.recordPayment(
        customerId: widget.customer.id,
        amountYer: balance,
      );
      if (!result.isOk) {
        _showMessage(result.error!);
        return;
      }
      setState(() {});
      _showMessage('تم تسديد كامل الدين');
      return;
    }
    final controller = TextEditingController();
    final amount = await showDialog<double>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('تسديد جزئي'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: 'المبلغ (الدين المستحق: ${formatYer(balance)})',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
              context,
              parseAmount(controller.text),
            ),
            child: const Text('تسديد'),
          ),
        ],
      ),
    );
    if (amount == null) {
      return;
    }
    final result = await _debts.recordPayment(
      customerId: widget.customer.id,
      amountYer: amount,
    );
    if (!result.isOk) {
      _showMessage(result.error!);
      return;
    }
    setState(() {});
    _showMessage('تم تسجيل التسديد');
  }

  @override
  Widget build(BuildContext context) {
    final entries = _debts.ledgerFor(widget.customer.id);
    final balance = _debts.balanceOf(widget.customer.id);
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: Text('دفتر ${widget.customer.name}'),
          actions: [
            IconButton(
              key: const Key('export-customer-pdf'),
              icon: const Icon(Icons.picture_as_pdf),
              tooltip: 'تصدير PDF',
              onPressed: _exportPdf,
            ),
            IconButton(
              key: const Key('customer-pin-button'),
              icon: const Icon(Icons.key),
              tooltip: 'حساب الطلب',
              onPressed: _managePin,
            ),
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'الرصيد المستحق: ${formatYer(balance)}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  FilledButton(
                    onPressed: balance <= 0 ? null : () => _pay(full: false),
                    child: const Text('تسديد جزئي'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonal(
                    onPressed: balance <= 0 ? null : () => _pay(full: true),
                    child: const Text('تسديد كلي'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: entries.isEmpty
                  ? const Center(child: Text('لا توجد حركات بعد'))
                  : ListView.builder(
                      itemCount: entries.length,
                      itemBuilder: (context, index) {
                        final entry = entries[index];
                        final isDebt = entry.kind == DebtKind.debt;
                        return ListTile(
                          leading: Icon(
                            isDebt ? Icons.arrow_upward : Icons.arrow_downward,
                            color: isDebt
                                ? AppColors.danger
                                : AppColors.midGreen,
                          ),
                          title: Text(
                            '${entry.kind.label} — ${formatYer(entry.amountYer)}',
                          ),
                          subtitle: Text(
                            '${formatDate(entry.createdAt)} ${formatTime(entry.createdAt)}',
                          ),
                          trailing: Text(
                            'الرصيد بعدها: ${formatYer(entry.balanceAfter)}',
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
