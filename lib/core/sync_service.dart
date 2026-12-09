// مزامنة أوفلاين أولاً مع Supabase.
// المبدأ: الكتابة المحلية في Hive هي مصدر الحقيقة الفوري.
// كل كتابة تُسجَّل في طابور مزامنة (sync_queue)؛ عند توفر الإعداد
// والاتصال تُدفَع الصفوف إلى Supabase وتُمسَح من الطابور.
// إن لم يُربط Supabase بعد: تبقى العمليات في الطابور ولا يتعطل التطبيق.

import 'package:supabase_flutter/supabase_flutter.dart';
import 'auth_service.dart';
import 'local_store.dart';
import 'models.dart';
import 'product_image_sync.dart';
import 'sale_validation.dart';
import 'shop_context.dart';
import 'supabase_config.dart';

/// هل الخطأ تعارض قيد فريد في قاعدة البيانات (PostgREST 23505)؟
/// يُستخدم لتمييز رفض الخادم لإدخال مكرر (مثل تكرار جوال زبون
/// في دكانه بعد تطبيق ترحيل 0007) عن أخطاء الشبكة العابرة.
bool isUniqueViolation(Object error) {
  if (error is PostgrestException) return error.code == '23505';
  return false;
}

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
/// و[shopId] (المرحلة 8) يختم صفوف جداول الدكان بمعرّف دكانه
/// إن لم تحمل واحداً أصلاً؛ فسياسات المالك في ترحيل 0006
/// تقبل الكتابة داخل دكانه فقط (shop_id = my_shop_id()).
Map<String, dynamic> sanitizeRowForSync(
  String table,
  Map<String, dynamic> row,
  String? shopOwnerId, {
  String? shopId,
}) {
  var payload = Map<String, dynamic>.from(row);
  if (table == Boxes.customers) {
    payload.removeWhere((key, _) => neverSyncedFields.contains(key));
  }
  if (shopId != null &&
      shopId.isNotEmpty &&
      shopScopedTables.contains(table)) {
    final current = payload['shop_id'];
    if (current is! String || current.isEmpty) {
      payload['shop_id'] = shopId;
    }
  }
  return stampOwnerId(payload, shopOwnerId);
}

/// جداول الدكان التي تحمل عمود shop_id (ترحيل 0006).
/// بنود الفواتير وأصناف الطلبات ودفتر الديون تتبع جداولها
/// الأب فلا عمود لها ولا ختم مباشر هنا.
const Set<String> shopScopedTables = {
  Boxes.categories,
  Boxes.products,
  Boxes.customers,
  Boxes.orders,
  Boxes.sales,
};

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

/// جالب كتالوج دكان عبر دالة get_shop_catalog (المرحلة 8):
/// يعيد {'products': [...], 'categories': [...]} لدكان معتمد
/// صاحب الرمز، بلا cost_price. الافتراضي يستدعي RPC فعلياً.
typedef CatalogRpcFetcher = Future<Map<String, dynamic>> Function(
  String shopCode,
);

/// جالب طلبات زبون عبر دالتي get_my_orders و
/// get_my_order_items (المرحلة 8): طلبات جوال معيّن في دكان
/// معتمد صاحب الرمز فقط، مع أصنافها.
typedef MyOrdersRpcFetcher =
    Future<({List<Map<String, dynamic>> orders, List<Map<String, dynamic>> items})>
        Function(String phone, String shopCode);

/// خدمة مزامنة بسيطة وقابلة للاختبار دون شبكة.
class SyncService {
  SyncService({
    LocalStore? store,
    this._client,
    String? Function()? shopOwnerIdProvider,
    String? Function()? shopIdProvider,
    this._imageSync,
    PullFetcher? pullFetcher,
    CatalogRpcFetcher? catalogRpcFetcher,
    MyOrdersRpcFetcher? myOrdersRpcFetcher,
  })  : _store = store ?? LocalStore.instance,
        _shopOwnerIdProviderOverride = shopOwnerIdProvider,
        _shopIdProviderOverride = shopIdProvider,
        _pullFetcherOverride = pullFetcher,
        _catalogRpcFetcherOverride = catalogRpcFetcher,
        _myOrdersRpcFetcherOverride = myOrdersRpcFetcher;

  final LocalStore _store;
  final SupabaseClient? _client;

  /// مزامنة صور المنتجات؛ الافتراضي مبني على المخزن نفسه
  /// وعميل Supabase نفسه (يُحقن في الاختبارات بمحاكاة).
  final ProductImageSync? _imageSync;

  ProductImageSync get _productImageSync =>
      _imageSync ?? ProductImageSync(store: _store, client: _client);

  /// يزوّد معرّف مالك الدكان لختم الصفوف؛ الافتراضي من المستخدم الحالي.
  final String? Function()? _shopOwnerIdProviderOverride;

  /// يزوّد معرّف الدكان لختم الصفوف؛ الافتراضي من سياق الدكان
  /// (دكان المالك المسجّل، ثم دكان الزبون من رمزه).
  final String? Function()? _shopIdProviderOverride;

  /// جلب السحب؛ الافتراضي من عميل Supabase الفعلي.
  final PullFetcher? _pullFetcherOverride;

  /// جلب كتالوج RPC؛ الافتراضي يستدعي get_shop_catalog.
  final CatalogRpcFetcher? _catalogRpcFetcherOverride;

  /// جلب طلبات الزبون RPC؛ الافتراضي يستدعي get_my_orders
  /// وget_my_order_items.
  final MyOrdersRpcFetcher? _myOrdersRpcFetcherOverride;

  /// معرّف مالك الدكان لختم الصفوف: حساب المالك المسجّل أولاً،
  /// ثم معرّف المالك المعرَف من الكتالوج المسحوب (لأجهزة الزبائن
  /// المجهولة التي لا تملك حساب مالك — انظر pullAll).
  String? _shopOwnerId() {
    final override = _shopOwnerIdProviderOverride;
    if (override != null) return override();
    return AuthService.instance.shopOwnerId ?? _catalogOwnerId();
  }

  /// معرّف الدكان الحالي لختم الصفوف (المرحلة 8).
  String? _shopId() {
    final override = _shopIdProviderOverride;
    if (override != null) return override();
    try {
      return ShopContext.instance.currentShopId();
    } catch (_) {
      return null;
    }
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

  /// هل فاتورة مغلقة يطابق إجماليها مجموع بنودها المحلية؟
  /// (المرحلة 9 — تصليب) حارس ما قبل المزامنة: فاتورة مغلقة
  /// بلا بنود محلية أو بإجمالي مخالف لا تُدفع إلى الخادم.
  bool _finalSaleMatchesLocalItems(
    String saleId,
    Map<String, dynamic> saleRow,
  ) {
    try {
      final sale = Sale.fromMap(saleRow);
      final items = _store
          .readAll(Boxes.saleItems)
          .map(SaleItem.fromMap)
          .where((item) => item.saleId == saleId)
          .toList();
      return validateSaleTotal(sale, items) == null;
    } catch (_) {
      // صف تالف لا يُدفع إلى الخادم — يبقى في الطابور.
      return false;
    }
  }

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
          // (المرحلة 9 — تصليب) فاتورة مغلقة لا يُطابق إجماليها
          // بنودها المحلية لا تُدفع إلى الخادم أصلاً: تبقى في
          // الطابور حتى تُصحَّح بنودها محلياً، فلا يرفضها محفّز
          // الخادم عند كل محاولة. والفاتورة غير المغلقة تُدفع
          // كما هي (حال وسيطة أثناء المزامنة).
          if (table == Boxes.sales) {
            final map = Map<String, dynamic>.from(row as Map);
            if (map['is_final'] == true &&
                !_finalSaleMatchesLocalItems(id, map)) {
              continue;
            }
          }
          final stamped = sanitizeRowForSync(
            table,
            Map<String, dynamic>.from(row as Map),
            _shopOwnerId(),
            shopId: _shopId(),
          );
          await client.from(table).upsert(stamped);
        }
        await _store.syncQueue.delete(key);
        synced++;
      } catch (e) {
        // تعارض قيد فريد (مثل تكرار جوال زبون في دكانه بعد
        // تطبيق ترحيل 0007): إعادة المحاولة لن تنجح أبداً،
        // فتُسقَط العملية من الطابور حتى لا تُعاد إلى الأبد.
        // والصف المحلي نفسه يبقى محلياً فقط (لا يُحذف)،
        // فيراه المالك على جهازه دون أن يصل إلى السحابة.
        if (operation != 'delete' &&
            table == Boxes.customers &&
            isUniqueViolation(e)) {
          await _store.syncQueue.delete(key);
        }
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
  /// [shopCode] رمز دكان الزبون (المرحلة 8): معه يُسحب
  /// الكتالوج عبر دالة get_shop_catalog (بلا cost_price)
  /// والطلبات عبر get_my_orders/get_my_order_items — فلا يرى
  /// زبون دكان منتجات دكان آخر ولا طلباته. وبلا رمز يعمل
  /// المسار القديم (جداول مباشرة) كما قبل.
  /// عند فشل استدعاء RPC (ومنها قبل تطبيق ترحيل 0006 حياً)
  /// يعود السحب إلى المسار القديم بدل رمي استثناء.
  /// كل جدول يُسحب مستقلاً: فشل جدول لا يمنع سحب غيره ولا يرمي
  /// استثناءً أبداً — يعمل التطبيق أوفلاين بما لديه محلياً.
  Future<PullResult> pullAll({String? customerPhone, String? shopCode}) async {
    if (_supabase == null &&
        _pullFetcherOverride == null &&
        _catalogRpcFetcherOverride == null &&
        _myOrdersRpcFetcherOverride == null) {
      return const PullResult();
    }
    final code = shopCode ?? _savedShopCode();
    var categories = 0;
    var products = 0;
    var orders = 0;
    var items = 0;
    if (code != null && code.isNotEmpty) {
      // مسار الرمز (المرحلة 8): كتالوج RPC لدكان واحد فقط.
      try {
        final catalog = await _fetchCatalogRpc(code);
        categories = _mergeRows(
          Boxes.categories,
          _rowsOf(catalog['categories']),
        );
        products = _mergeRows(
          Boxes.products,
          _rowsOf(catalog['products']),
        );
      } catch (_) {
        // رجوع للمسار القديم (قبل تطبيق ترحيل 0006 حياً).
        final legacy = await _pullCatalogLegacy();
        categories = legacy.$1;
        products = legacy.$2;
      }
    } else {
      final legacy = await _pullCatalogLegacy();
      categories = legacy.$1;
      products = legacy.$2;
    }
    final phone = customerPhone?.trim() ?? '';
    if (_isOwnerSignedIn()) {
      // جهاز المالك (مسجّل): كل الطلبات وأصنافها — وRLS في
      // الخادم تقصره على دكانه (shop_id = my_shop_id()).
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
      if (code != null && code.isNotEmpty) {
        // جهاز الزبون مع رمز: طلباته في دكانه فقط عبر RPC.
        try {
          final mine = await _fetchMyOrdersRpc(phone, code);
          orders = _mergeRows(Boxes.orders, mine.orders);
          items = _mergeRows(Boxes.orderItems, mine.items);
        } catch (_) {
          // رجوع للمسار القديم (فلترة رقم الجوال).
          final pulled = await _pullCustomerOrdersLegacy(phone);
          orders = pulled.$1;
          items = pulled.$2;
        }
      } else {
        final pulled = await _pullCustomerOrdersLegacy(phone);
        orders = pulled.$1;
        items = pulled.$2;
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

  /// رمز الدكان المحفوظ محلياً (سياق الدكان)؛ null بلا رمز
  /// أو إن تعذّرت قراءة الجلسة.
  String? _savedShopCode() {
    try {
      return ShopContext.instance.shopCode;
    } catch (_) {
      return null;
    }
  }

  /// يسحب الكتالوج بالمسار القديم (جداول مباشرة)؛ يعيد
  /// (فئات، منتجات). يُستخدم بلا رمز، أو رجوعاً عند فشل RPC.
  Future<(int, int)> _pullCatalogLegacy() async {
    var categories = 0;
    var products = 0;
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
    return (categories, products);
  }

  /// يسحب طلبات زبون بالمسار القديم (فلترة رقم الجوال)؛
  /// يعيد (طلبات، أصناف).
  Future<(int, int)> _pullCustomerOrdersLegacy(String phone) async {
    try {
      final rows = await _fetch(Boxes.orders, {'customer_phone': phone});
      final orders = _mergeRows(Boxes.orders, rows);
      final items = await _pullOrderItems(
        rows.map((row) => row['id']).whereType<String>().toList(),
      );
      return (orders, items);
    } catch (_) {
      return (0, 0);
    }
  }

  /// يحوّل قيمة JSON (قائمة صفوف أو غيرها) إلى قائمة صفوف.
  List<Map<String, dynamic>> _rowsOf(Object? value) {
    if (value is! List) return [];
    return value
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  /// يستدعي دالة get_shop_catalog (أو الجالب المحقون).
  Future<Map<String, dynamic>> _fetchCatalogRpc(String shopCode) async {
    final fetcher = _catalogRpcFetcherOverride;
    if (fetcher != null) return fetcher(shopCode);
    final client = _supabase;
    if (client == null) throw StateError('Supabase غير مهيأ');
    final result = await client.rpc(
      'get_shop_catalog',
      params: {'shop_code': shopCode},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  /// يستدعي دالتي get_my_orders وget_my_order_items
  /// (أو الجالب المحقون).
  Future<({List<Map<String, dynamic>> orders, List<Map<String, dynamic>> items})>
      _fetchMyOrdersRpc(String phone, String shopCode) async {
    final fetcher = _myOrdersRpcFetcherOverride;
    if (fetcher != null) return fetcher(phone, shopCode);
    final client = _supabase;
    if (client == null) throw StateError('Supabase غير مهيأ');
    final orderRows = await client.rpc(
      'get_my_orders',
      params: {'phone': phone, 'shop_code': shopCode},
    );
    final itemRows = await client.rpc(
      'get_my_order_items',
      params: {'phone': phone, 'shop_code': shopCode},
    );
    return (
      orders: _rowsOf(orderRows),
      items: _rowsOf(itemRows),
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
