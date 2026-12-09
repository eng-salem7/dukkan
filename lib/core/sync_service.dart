// مزامنة أوفلاين أولاً مع Supabase.
// المبدأ: الكتابة المحلية في Hive هي مصدر الحقيقة الفوري.
// كل كتابة تُسجَّل في طابور مزامنة (sync_queue)؛ عند توفر الإعداد
// والاتصال تُدفَع الصفوف إلى Supabase وتُمسَح من الطابور.
// إن لم يُربط Supabase بعد: تبقى العمليات في الطابور ولا يتعطل التطبيق.

import 'package:supabase_flutter/supabase_flutter.dart';
import 'auth_service.dart';
import 'local_store.dart';
import 'product_image_sync.dart';
import 'supabase_config.dart';

enum SyncResult { synced, queuedOffline, notConfigured, failed }

/// يختم صفاً بمعرّف مالك الدكان قبل رفعه إلى Supabase،
/// إن كان المعرّف UUID صالحاً (معرّفات auth.users).
/// بلا مستخدم مسجّل أو بمعرّف محلي يُعاد الصف كما هو.
Map<String, dynamic> stampOwnerId(
  Map<String, dynamic> row,
  String? shopOwnerId,
) {
  if (shopOwnerId == null || !isUuid(shopOwnerId)) {
    return row;
  }
  return {...row, 'owner_id': shopOwnerId};
}

/// حقول لا تُزامَن إلى Supabase أبداً، ولو وُجدت في الصف المحلي.
/// تجزئة PIN وملحها للتحقق المحلي فقط؛ وصولهما إلى السحابة كان
/// يعرضهما لأي مالك يقرأ جدول customers (تدقيق #16).
const Set<String> neverSyncedFields = {'pin_hash', 'pin_salt'};

/// يجهّز صفاً للمزامنة: يحذف الحقول المحظورة من حمولة جدول
/// customers، ثم يختم الصف بمعرّف المالك الحالي. الصف المحلي
/// نفسه لا يُمسّ — الحذف من نسخة الحمولة فقط.
Map<String, dynamic> sanitizeRowForSync(
  String table,
  Map<String, dynamic> row,
  String? shopOwnerId,
) {
  var payload = Map<String, dynamic>.from(row);
  if (table == Boxes.customers) {
    payload.removeWhere((key, _) => neverSyncedFields.contains(key));
  }
  return stampOwnerId(payload, shopOwnerId);
}

/// هل النص UUID صالح؟
bool isUuid(String value) => RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
    ).hasMatch(value);

/// نتيجة سحب من Supabase: عدد الصفوف المسحوبة من كل جدول،
/// وهل كان الربط مهيأً أصلاً.
class PullResult {
  const PullResult({
    this.categories = 0,
    this.products = 0,
    this.orders = 0,
    this.orderItems = 0,
    this.configured = false,
  });

  final int categories;
  final int products;
  final int orders;
  final int orderItems;
  final bool configured;

  int get total => categories + products + orders + orderItems;
}

/// دالة جلب قابلة للحقن في الاختبارات: تعيد صفوف جدول من
/// Supabase؛ وقيم المرشّحات إما مساواة أو قائمة (تُترجم إلى in).
/// الافتراضي يستخدم عميل Supabase الفعلي.
typedef PullFetcher = Future<List<Map<String, dynamic>>> Function(
  String table,
  Map<String, dynamic> filters,
);

/// خدمة مزامنة بسيطة وقابلة للاختبار دون شبكة.
class SyncService {
  SyncService({
    LocalStore? store,
    this._client,
    String? Function()? shopOwnerIdProvider,
    this._imageSync,
    PullFetcher? pullFetcher,
  })  : _store = store ?? LocalStore.instance,
        _shopOwnerIdProviderOverride = shopOwnerIdProvider,
        _pullFetcherOverride = pullFetcher;

  final LocalStore _store;
  final SupabaseClient? _client;

  /// مزامنة صور المنتجات؛ الافتراضي مبني على المخزن نفسه
  /// وعميل Supabase نفسه (يُحقن في الاختبارات بمحاكاة).
  final ProductImageSync? _imageSync;

  ProductImageSync get _productImageSync =>
      _imageSync ?? ProductImageSync(store: _store, client: _client);

  /// يزوّد معرّف مالك الدكان لختم الصفوف؛ الافتراضي من المستخدم الحالي.
  final String? Function()? _shopOwnerIdProviderOverride;

  /// جلب السحب؛ الافتراضي من عميل Supabase الفعلي.
  final PullFetcher? _pullFetcherOverride;

  /// معرّف مالك الدكان لختم الصفوف: حساب المالك المسجّل أولاً،
  /// ثم معرّف المالك المعرَف من الكتالوج المسحوب (لأجهزة الزبائن
  /// المجهولة التي لا تملك حساب مالك — انظر pullAll).
  String? _shopOwnerId() {
    final override = _shopOwnerIdProviderOverride;
    if (override != null) return override();
    return AuthService.instance.shopOwnerId ?? _catalogOwnerId();
  }

  /// هل المالك مسجّل دخوله على هذا الجهاز؟ (يقرر فرع السحب:
  /// المالك يسحب كل الطلبات، والزبون يسحب طلباته فقط.)
  /// معرّف المالك المعرَف من الكتالوج لا يكفي هنا — فهو موجود
  /// أيضاً على أجهزة الزبائن بعد سحب الكتالوج.
  bool _isOwnerSignedIn() {
    final override = _shopOwnerIdProviderOverride;
    if (override != null) return override() != null;
    return AuthService.instance.shopOwnerId != null;
  }

  /// معرّف مالك الدكان كما ظهر في صفوف المنتجات المسحوبة
  /// (عمود owner_id)؛ null إن لم يُسحب الكتالوج بعد أو بلا مالك.
  String? _catalogOwnerId() {
    final raw = _store.session.get('catalog_owner_id');
    final value = raw is String ? raw : null;
    return value != null && isUuid(value) ? value : null;
  }

  SupabaseClient? get _supabase =>
      _client ?? (SupabaseConfig.isConfigured ? Supabase.instance.client : null);

  /// هل المزامنة ممكنة الآن؟ (إعداد موجود + عميل متاح)
  bool get canSync => _supabase != null;

  /// عدد العمليات المعلّقة في الطابور.
  int get pendingCount => _store.syncQueue.length;

  /// يدفع كل العمليات المعلّقة إلى Supabase.
  /// يعيد عدد ما تمت مزامنته بنجاح.
  Future<int> syncAll() async {
    final client = _supabase;
    if (client == null) {
      return 0;
    }
    var synced = 0;
    final keys = _store.syncQueue.keys.toList();
    for (final key in keys) {
      final raw = _store.syncQueue.get(key);
      if (raw == null) {
        continue;
      }
      final entry = Map<String, dynamic>.from(raw as Map);
      final table = entry['table'] as String;
      final id = entry['id'] as String;
      final operation = entry['operation'] as String;
      try {
        if (operation == 'delete') {
          await client.from(table).delete().eq('id', id);
        } else {
          final row = _store.box(table).get(id);
          if (row == null) {
            await _store.syncQueue.delete(key);
            continue;
          }
          final stamped = sanitizeRowForSync(
            table,
            Map<String, dynamic>.from(row as Map),
            _shopOwnerId(),
          );
          await client.from(table).upsert(stamped);
        }
        await _store.syncQueue.delete(key);
        synced++;
      } catch (_) {
        // تبقى العملية في الطابور للمحاولة التالية.
        continue;
      }
    }
    // بعد دفع الصفوف: رفع أي صور منتجات معلّقة (بلا ربط
    // سابق أو بلا اتصال). فشل الرفع يبقي المهام معلّقة
    // للمحاولة التالية ولا يفشل المزامنة كلها.
    try {
      await _productImageSync.uploadPending();
    } catch (_) {
      // تُعاد المحاولة مع المزامنة التالية.
    }
    return synced;
  }

  /// يسجّل عملية في الطابور ويحاول دفعها فوراً إن أمكن.
  Future<SyncResult> recordAndTry(
    String table,
    String id,
    String operation,
  ) async {
    await _store.enqueueSync(table, id, operation);
    if (_supabase == null) {
      return SupabaseConfig.isConfigured
          ? SyncResult.queuedOffline
          : SyncResult.notConfigured;
    }
    final count = await syncAll();
    return count > 0 ? SyncResult.synced : SyncResult.queuedOffline;
  }

  // -- السحب (pull) --------------------------------------------------------
  // يجلب الكتالوج (الفئات والمنتجات) من Supabase إلى Hive المحلي،
  // فيرى الزبون منتجات الدكان على جهازه هو لا على جهاز المالك فقط.
  // بلا ربط أو بلا اتصال يعود 0 دون تعطّل ودون مسّ أي بيانات محلية.
  // لا يسحب جدول customers أبداً: تجزئة PIN وملحها محليان فقط،
  // ولا تُكتب فوق أي قيمة محلية بقيم فارغة من السحابة.
  // الدمج بالمعرّف (آخر نسخة من السحابة تفوز بالصف نفسه)؛ ولا
  // يُحذف أي صف محلي لا يوجد في السحابة (قد يكون تعديلاً لم
  // يُدفع بعد).

  /// الجلب الفعلي من Supabase (أو المحاكاة المحقونة في الاختبارات).
  Future<List<Map<String, dynamic>>> _fetch(
    String table,
    Map<String, dynamic> filters,
  ) async {
    final fetcher = _pullFetcherOverride;
    if (fetcher != null) return fetcher(table, filters);
    final client = _supabase;
    if (client == null) return [];
    var query = client.from(table).select();
    for (final entry in filters.entries) {
      final value = entry.value;
      if (value is List) {
        query = query.inFilter(entry.key, value);
      } else {
        query = query.eq(entry.key, value);
      }
    }
    final rows = await query;
    return rows.map((row) => Map<String, dynamic>.from(row)).toList();
  }

  /// يدمج صفوفاً مسحوبة في صندوق Hive بمعرّفها؛ يتخطى الصفوف بلا
  /// معرّف. يعيد عدد الصفوف المدمجة.
  int _mergeRows(String boxName, List<Map<String, dynamic>> rows) {
    final box = _store.box(boxName);
    var merged = 0;
    for (final row in rows) {
      final id = row['id'];
      if (id is! String || id.isEmpty) continue;
      box.put(id, Map<String, dynamic>.from(row));
      merged++;
    }
    return merged;
  }

  /// يستخرج معرّف مالك الدكان من صفوف منتجات مسحوبة (عمود owner_id).
  String? _catalogOwnerIdFrom(List<Map<String, dynamic>> rows) {
    for (final row in rows) {
      final ownerId = row['owner_id'];
      if (ownerId is String && isUuid(ownerId)) return ownerId;
    }
    return null;
  }

  /// يسحب الكتالوج من Supabase إلى Hive المحلي.
  /// [customerPhone] رقم جوال الزبون الحالي لسحب طلباته فقط
  /// (جهاز الزبون)؛ وجهاز المالك يسحب كل الطلبات وأصنافها.
  /// كل جدول يُسحب مستقلاً: فشل جدول لا يمنع سحب غيره ولا يرمي
  /// استثناءً أبداً — يعمل التطبيق أوفلاين بما لديه محلياً.
  Future<PullResult> pullAll({String? customerPhone}) async {
    if (_supabase == null && _pullFetcherOverride == null) {
      return const PullResult();
    }
    var categories = 0;
    var products = 0;
    var orders = 0;
    var items = 0;
    try {
      categories = _mergeRows(
        Boxes.categories,
        await _fetch(Boxes.categories, const {}),
      );
    } catch (_) {
      // يبقى الكتالوج المحلي كما هو.
    }
    try {
      final rows = await _fetch(Boxes.products, const {});
      products = _mergeRows(Boxes.products, rows);
      final ownerId = _catalogOwnerIdFrom(rows);
      if (ownerId != null) {
        await _store.session.put('catalog_owner_id', ownerId);
      }
    } catch (_) {
      // يبقى الكتالوج المحلي كما هو.
    }
    final phone = customerPhone?.trim() ?? '';
    if (_isOwnerSignedIn()) {
      // جهاز المالك (مسجّل): كل الطلبات وأصنافها.
      try {
        final rows = await _fetch(Boxes.orders, const {});
        orders = _mergeRows(Boxes.orders, rows);
        items = await _pullOrderItems(
          rows.map((row) => row['id']).whereType<String>().toList(),
        );
      } catch (_) {
        // تبقى الطلبات المحلية كما هي.
      }
    } else if (phone.isNotEmpty) {
      // جهاز الزبون: طلباته هو فقط (بفلترة رقم الجوال).
      try {
        final rows =
            await _fetch(Boxes.orders, {'customer_phone': phone});
        orders = _mergeRows(Boxes.orders, rows);
        items = await _pullOrderItems(
          rows.map((row) => row['id']).whereType<String>().toList(),
        );
      } catch (_) {
        // تبقى الطلبات المحلية كما هي.
      }
    }
    return PullResult(
      categories: categories,
      products: products,
      orders: orders,
      orderItems: items,
      configured: true,
    );
  }

  /// يسحب أصناف طلبات معيّنة بمعرّفاتها؛ 0 بلا طلبات.
  Future<int> _pullOrderItems(List<String> orderIds) async {
    if (orderIds.isEmpty) return 0;
    try {
      final rows =
          await _fetch(Boxes.orderItems, {'order_id': orderIds});
      return _mergeRows(Boxes.orderItems, rows);
    } catch (_) {
      return 0;
    }
  }
}
