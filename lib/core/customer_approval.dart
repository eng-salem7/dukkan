// موافقة المالك على الزبائن المسجّلين ذاتياً (ترحيل 0005).
// الزبون يسجّل نفسه من جواله، والمالك يوافق عليه من جهازه؛
// بلا موافقة لا تصفح ولا طلب.
// التحقق من PIN يبقى محلياً على جهاز الزبون فقط ولا يصل
// السحابة أبداً — الموافقة بت مستقل عنه (is_approved).

import 'package:supabase_flutter/supabase_flutter.dart';
import 'auth_service.dart';
import 'local_store.dart';
import 'models.dart';
import 'shop_context.dart';
import 'supabase_config.dart';
import 'sync_service.dart';

/// دالة فحص موافقة قابلة للحقن: تعيد true إن وافق المالك
/// على رقم الجوال في دكان معيّن (تستدعي دالة
/// check_customer_approval بمعرّف الدكان — ترحيل 0006).
/// [shopId] معرّف الدكان، أو null بلا نطاق دكان.
typedef ApprovalChecker = Future<bool> Function(String phone, String? shopId);

/// جالب طلبات انضمام معلّقة قابل للحقن: صفوف زبائن بلا موافقة
/// من السحابة (المسجّلون من أجهزة الزبائن، owner_id فارغ).
typedef PendingRequestsFetcher = Future<List<Map<String, dynamic>>>
    Function();

/// نتيجة موافقة/رفض: الزبون عند النجاح أو رسالة خطأ عربية.
class ApprovalResult {
  const ApprovalResult.ok(this.customer) : error = null;
  const ApprovalResult.error(this.error) : customer = null;
  final Customer? customer;
  final String? error;
  bool get isOk => error == null;
}

class CustomerApprovalService {
  CustomerApprovalService({
    LocalStore? store,
    SyncService? sync,
    this._client,
    String? Function()? shopOwnerIdProvider,
    ApprovalChecker? approvalChecker,
    PendingRequestsFetcher? pendingFetcher,
  })  : _store = store ?? LocalStore.instance,
        _sync = sync ?? SyncService(store: store ?? LocalStore.instance),
        _shopOwnerIdProviderOverride = shopOwnerIdProvider,
        _approvalCheckerOverride = approvalChecker,
        _pendingFetcherOverride = pendingFetcher;

  final LocalStore _store;
  final SyncService _sync;
  final SupabaseClient? _client;
  final String? Function()? _shopOwnerIdProviderOverride;
  final ApprovalChecker? _approvalCheckerOverride;
  final PendingRequestsFetcher? _pendingFetcherOverride;

  SupabaseClient? get _supabase =>
      _client ??
      (SupabaseConfig.isConfigured ? Supabase.instance.client : null);

  /// معرّف مالك الدكان لختم الزبون الموافق عليه؛ الافتراضي من
  /// حساب المالك المسجّل على هذا الجهاز.
  String? _shopOwnerId() {
    final override = _shopOwnerIdProviderOverride;
    if (override != null) return override();
    return AuthService.instance.shopOwnerId;
  }

  /// يفحص موافقة المالك على زبون برقم جواله عبر دالة
  /// check_customer_approval في Supabase — داخل دكانه
  /// (ترحيل 0006: بمعرّف الدكان، فموافقة دكان لا تعبُر إلى
  /// دكان آخر).
  /// بلا ربط أو بلا اتصال أو عند فشل الفحص يعيد القيمة
  /// المحلية (isApproved) — فالوضع المحلي بلا موافقة من الخادم.
  /// عند نجاح الفحص تُحدَّث القيمة المحلية لتطابق الخادم
  /// (بلا مزامنة: القيمة المحلية لا تُدفع إلى السحابة).
  Future<bool> checkApproval(Customer customer) async {
    final approved = await _checkRemote(customer);
    if (approved == null) return customer.isApproved;
    if (approved != customer.isApproved) {
      final updated = customer.copyWith(isApproved: approved);
      await _store.customers.put(updated.id, updated.toMap());
    }
    return approved;
  }

  /// معرّف دكان الزبون لفحص الموافقة: من سجله، ثم من سياق
  /// الدكان (محلول من رمزه)، ثم حلّ الرمز عبر الخادم.
  Future<String?> _shopIdFor(Customer customer) async {
    if (customer.shopId.isNotEmpty) return customer.shopId;
    try {
      final context = ShopContext.instance;
      final saved = context.customerShopId;
      if (saved != null && saved.isNotEmpty) return saved;
      final code = context.shopCode;
      if (code == null || code.isEmpty) return null;
      return await context.resolveShopId(code);
    } catch (_) {
      return null;
    }
  }

  /// فحص الموافقة عن بُعد؛ null عند غياب الربط أو فشل الاستدعاء.
  Future<bool?> _checkRemote(Customer customer) async {
    final shopId = await _shopIdFor(customer);
    final checker = _approvalCheckerOverride;
    if (checker != null) {
      try {
        return await checker(customer.phone, shopId);
      } catch (_) {
        return null;
      }
    }
    final client = _supabase;
    if (client == null) return null;
    // المسار الجديد (ترحيل 0006): فحص داخل الدكان.
    if (shopId != null && shopId.isNotEmpty) {
      try {
        final result = await client.rpc(
          'check_customer_approval',
          params: {'phone': customer.phone, 'shop_id': shopId},
        );
        return result == true;
      } catch (_) {
        return null;
      }
    }
    // رجوع للمسار القديم (قبل تطبيق ترحيل 0006 حياً):
    // الدالة أحادية المعامل (phone فقط).
    try {
      final result = await client.rpc(
        'check_customer_approval',
        params: {'phone': customer.phone},
      );
      return result == true;
    } catch (_) {
      return null;
    }
  }

  /// طلبات الانضمام المعلّقة للمالك: زبائن مسجّلون ذاتياً
  /// بلا موافقة، الأقدم أولاً.
  /// تجمع مصدرين: المحلي (مسجّلون على هذا الجهاز بلا ربط)
  /// ومن السحابة (مسجّلون من أجهزة الزبائن، owner_id فارغ).
  /// صفوف السحابة لا تُدمج في صندوق الزبائن المحلي أبداً —
  /// تجزئة PIN محلية فقط، ولا تُكتب فوق أي قيمة محلية بقيم
  /// فارغة من السحابة. يُعاد حساب القائمة عند كل استدعاء.
  Future<List<Customer>> pendingRequests() async {
    final byId = <String, Customer>{};
    for (final customer in _store
        .readAll(Boxes.customers)
        .map(Customer.fromMap)
        .where((c) => !c.isApproved)) {
      byId[customer.id] = customer;
    }
    for (final customer in await _fetchPendingRemote()) {
      if (customer.isApproved) continue;
      // المحلي أولاً عند تعارض المعرّف (قد يكون أحدث).
      byId.putIfAbsent(customer.id, () => customer);
    }
    final requests = byId.values.toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return requests;
  }

  /// يجلب طلبات الانضمام من السحابة (المالك المصدّق فقط يراها
  /// عبر سياسة owner_all_customers المقصورة على دكانه).
  /// بلا ربط أو بلا اتصال يعيد قائمة فارغة دون رمي استثناء.
  Future<List<Customer>> _fetchPendingRemote() async {
    final fetcher = _pendingFetcherOverride;
    if (fetcher != null) {
      final rows = await fetcher();
      return rows.map(Customer.fromMap).toList();
    }
    final client = _supabase;
    if (client == null) return [];
    try {
      var query = client
          .from('customers')
          .select()
          .isFilter('owner_id', null)
          .eq('is_approved', false);
      // حصر بدكان المالك عند معرفته (RLS يقصره أصلاً).
      String? shopId;
      try {
        shopId = ShopContext.instance.ownerShopId;
      } catch (_) {
        shopId = null;
      }
      if (shopId != null && shopId.isNotEmpty) {
        query = query.eq('shop_id', shopId);
      }
      final rows = await query;
      return rows
          .map((row) => Customer.fromMap(Map<String, dynamic>.from(row)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// موافقة المالك على طلب انضمام: تختم الزبون بمعرّف المالك
  /// وتفعّله فيظهر في قائمة زبائن المالك كالمعتاد — داخل
  /// دكانه فقط (تُختم الموافقة أيضاً بمعرّف دكانه عند معرفته).
  /// متصلاً: تحديث مباشر في Supabase (فشلُه يظهر فوراً برسالة
  /// واضحة) ثم دمج الصف محلياً.
  /// بلا ربط: موافقة محلية فقط تُدفع إلى السحابة عند توفر
  /// الاتصال عبر طابور المزامنة (يختمها SyncService بمعرّف المالك).
  Future<ApprovalResult> approveRequest(Customer request) async {
    if (request.isApproved) return ApprovalResult.ok(request);
    final approved = request.copyWith(isApproved: true);
    final client = _supabase;
    if (client == null) {
      await _store.customers.put(approved.id, approved.toMap());
      await _sync.recordAndTry(Boxes.customers, approved.id, 'upsert');
      return ApprovalResult.ok(approved);
    }
    final ownerId = _shopOwnerId();
    if (ownerId == null || ownerId.isEmpty) {
      return const ApprovalResult.error(
        'سجّل دخول المالك أولاً لتأكيد الموافقة',
      );
    }
    try {
      final payload = <String, dynamic>{
        'is_approved': true,
        'owner_id': ownerId,
      };
      String? shopId;
      try {
        shopId = ShopContext.instance.ownerShopId;
      } catch (_) {
        shopId = null;
      }
      if (shopId != null && shopId.isNotEmpty) {
        payload['shop_id'] = shopId;
      }
      await client
          .from('customers')
          .update(payload)
          .eq('id', request.id);
    } catch (_) {
      return const ApprovalResult.error(
        'تعذّرت الموافقة — تحقق من الاتصال وحاول مجدداً',
      );
    }
    await _store.customers.put(approved.id, approved.toMap());
    return ApprovalResult.ok(approved);
  }

  /// رفض طلب انضمام: يحذف الطلب من السحابة ومن المحلي.
  /// متصلاً: حذف مباشر في Supabase (فشلُه يظهر فوراً).
  /// بلا ربط: حذف محلي فقط وحذف معلّق في طابور المزامنة.
  Future<ApprovalResult> rejectRequest(Customer request) async {
    final client = _supabase;
    if (client != null) {
      try {
        await client.from('customers').delete().eq('id', request.id);
      } catch (_) {
        return const ApprovalResult.error(
          'تعذّر حذف الطلب — تحقق من الاتصال وحاول مجدداً',
        );
      }
    } else {
      await _sync.recordAndTry(Boxes.customers, request.id, 'delete');
    }
    await _store.customers.delete(request.id);
    return ApprovalResult.ok(request);
  }
}
