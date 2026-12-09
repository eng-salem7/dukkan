// مستودع الزبائن وخدمة دفتر الديون.
// الرصيد = مجموع الديون ناقص التسديدات؛ كل تسديد يُسجَّل حركة في debt_ledger.

import '../../core/audit_log.dart';
import '../../core/local_store.dart';
import '../../core/models.dart';
import '../../core/reports.dart';
import '../../core/sync_service.dart';

/// خطأ تكرار جوال زبون داخل الدكان نفسه (المرحلة 9):
/// يطابق رسالة القيد الفريد (shop_id, phone) في ترحيل 0007،
/// وتُعرض رسالته العربية كما هي في الواجهة.
class DuplicateCustomerPhoneException implements Exception {
  const DuplicateCustomerPhoneException([
    this.message = 'هذا الجوال مسجّل في دكانك أصلاً',
  ]);
  final String message;
  @override
  String toString() => message;
}

class CustomersRepository {
  CustomersRepository({LocalStore? store, SyncService? sync})
      : _store = store ?? LocalStore.instance,
        _sync = sync ?? SyncService(store: store ?? LocalStore.instance);

  final LocalStore _store;
  final SyncService _sync;

  List<Customer> listCustomers() {
    final items = _store
        .readAll(Boxes.customers)
        .map(Customer.fromMap)
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    return items;
  }

  Customer? findById(String id) {
    final raw = _store.customers.get(id);
    if (raw == null) {
      return null;
    }
    return Customer.fromMap(Map<String, dynamic>.from(raw as Map));
  }

  /// يبحث عن زبون برقم جواله داخل دكان معيّن؛ والجوال نفسه
  /// في دكان آخر زبون مختلف فلا يُطابَق. والصفوف بلا دكان
  /// (قديمة قبل نطاق الدكان) تُطابَق كما قبل. والجوال الفارغ
  /// لا يُطابَق أبداً (زبون دفتر بلا جوال).
  Customer? findByPhone(String phone, {String? shopId}) {
    final clean = phone.trim();
    if (clean.isEmpty) return null;
    for (final customer in listCustomers()) {
      if (customer.phone.trim() != clean) continue;
      if (shopId != null &&
          shopId.isNotEmpty &&
          customer.shopId.isNotEmpty &&
          customer.shopId != shopId) {
        continue;
      }
      return customer;
    }
    return null;
  }

  /// يتحقق من عدم تكرار الجوال داخل دكان الزبون (نفس نطاق
  /// القيد الفريد في ترحيل 0007)؛ ويرمي
  /// [DuplicateCustomerPhoneException] برسالة عربية واضحة
  /// عند التكرار. [excludeId] يستثني الزبون نفسه عند التعديل.
  void _assertPhoneNotDuplicate(Customer customer, {String? excludeId}) {
    final existing = findByPhone(customer.phone, shopId: customer.shopId);
    if (existing != null && existing.id != excludeId) {
      throw const DuplicateCustomerPhoneException();
    }
  }

  Future<Customer> addCustomer(Customer customer) async {
    _assertPhoneNotDuplicate(customer);
    await _store.customers.put(customer.id, customer.toMap());
    await _sync.recordAndTry(Boxes.customers, customer.id, 'upsert');
    return customer;
  }

  Future<Customer> updateCustomer(Customer customer) async {
    _assertPhoneNotDuplicate(customer, excludeId: customer.id);
    await _store.customers.put(customer.id, customer.toMap());
    await _sync.recordAndTry(Boxes.customers, customer.id, 'upsert');
    return customer;
  }
}

class DebtsService {
  DebtsService({LocalStore? store, SyncService? sync})
      : _store = store ?? LocalStore.instance,
        _sync = sync ?? SyncService(store: store ?? LocalStore.instance);

  final LocalStore _store;
  final SyncService _sync;

  List<DebtEntry> ledgerFor(String customerId) {
    final entries = _store
        .readAll(Boxes.debtLedger)
        .map(DebtEntry.fromMap)
        .where((e) => e.customerId == customerId)
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return entries;
  }

  List<DebtEntry> allLedger() {
    final entries = _store
        .readAll(Boxes.debtLedger)
        .map(DebtEntry.fromMap)
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return entries;
  }

  /// رصيد زبون واحد من دفتره.
  double balanceOf(String customerId) =>
      customerBalance(customerId, allLedger());

  /// أرصدة كل الزبائن الذين لديهم حركات (بمن فيهم من سدّد كل شيء: رصيد صفر).
  Map<String, double> allBalances() {
    final balances = <String, double>{};
    for (final entry in allLedger()) {
      balances[entry.customerId] = balanceOf(entry.customerId);
    }
    return balances;
  }

  /// يسجّل ديناً جديداً (من بيع آجل) ويعيد الحركة المسجّلة.
  Future<DebtEntry> recordDebt({
    required String customerId,
    required double amountYer,
    String? saleId,
  }) async {
    final balanceAfter = balanceOf(customerId) + amountYer;
    final entry = DebtEntry(
      id: _store.newId(),
      customerId: customerId,
      saleId: saleId,
      kind: DebtKind.debt,
      amountYer: amountYer,
      balanceAfter: balanceAfter,
    );
    await _store.debtLedger.put(entry.id, entry.toMap());
    await _sync.recordAndTry(Boxes.debtLedger, entry.id, 'upsert');
    return entry;
  }

  /// نتيجة تسديد: خطأ واضح إن تجاوز المبلغ الرصيد أو كان صفراً أو أقل.
  Future<PaymentResult> recordPayment({
    required String customerId,
    required double amountYer,
  }) async {
    if (amountYer <= 0) {
      return const PaymentResult.error('أدخل مبلغاً أكبر من صفر');
    }
    final current = balanceOf(customerId);
    if (amountYer > current) {
      return PaymentResult.error(
        'المبلغ أكبر من الدين المستحق (${current.toStringAsFixed(0)} ر.ي.)',
      );
    }
    final entry = DebtEntry(
      id: _store.newId(),
      customerId: customerId,
      kind: DebtKind.payment,
      amountYer: amountYer,
      balanceAfter: current - amountYer,
    );
    await _store.debtLedger.put(entry.id, entry.toMap());
    await _sync.recordAndTry(Boxes.debtLedger, entry.id, 'upsert');
    await AuditLog.instance.logPayment(
      customerId: customerId,
      amountYer: amountYer,
    );
    return PaymentResult.ok(entry);
  }
}

class PaymentResult {
  const PaymentResult.ok(this.entry) : error = null;
  const PaymentResult.error(this.error) : entry = null;
  final DebtEntry? entry;
  final String? error;
  bool get isOk => error == null;
}
