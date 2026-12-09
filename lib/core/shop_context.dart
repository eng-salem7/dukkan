// سياق الدكان الحالي (المرحلة 8 — دكاكين متعددة).
// الزبون يدخل رمز دكانه أولاً (مثل DK-0001) فيُحفظ محلياً في
// صندوق الجلسة؛ وكل سحب كتالوج/طلبات وكل تسجيل زبون وكل فحص
// موافقة يمر بهذا الرمز. والمالك يعرف دكانه من my_shop_id()
// في الخادم بعد دخوله، فيُحفظ معرّفه محلياً لختم الصفوف عند
// المزامنة (انظر SyncService).
// الرمز وحده لا يثبت ملكية: الزبون بلا حساب Supabase Auth،
// فالدكان يُميَّز بالرمز، والحماية من الخلط بين الدكاكين
// في سياسات RLS ودوال الترحيل 0006، لا في هذا الملف.

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'local_store.dart';
import 'supabase_config.dart';

/// حالة رمز دكان كما تعيدها دالة check_shop_code في الخادم.
enum ShopCodeStatus { approved, pending, rejected, notFound, unknown }

/// فاحص رمز دكان قابل للحقن (للاختبارات ولشاشة الرمز).
typedef ShopCodeChecker = Future<ShopCodeStatus> Function(String code);

/// محلّل رمز إلى معرّف دكان قابل للحقن (للاختبارات).
typedef ShopIdResolver = Future<String?> Function(String code);

/// مفتاح رمز الدكان ومعرّفاته في صندوق الجلسة المحلية.
class ShopSessionKeys {
  static const String shopCode = 'shop_code';
  static const String shopId = 'shop_id';
  static const String ownerShopId = 'owner_shop_id';
}

/// صيغة رمز الدكان: DK- متبوعة بأربعة أرقام (DK-0001، ...).
final RegExp shopCodePattern = RegExp(r'^DK-\d{4}$');

/// يوحّد رمزاً مدخلاً (مسافات زائدة وحروف صغيرة) إلى صيغته
/// المخزّنة؛ فارغ إن كان الإدخال فارغاً.
String normalizeShopCode(String code) => code.trim().toUpperCase();

/// هل الرمز بصيغة دكان صالحة (DK-0001)؟
bool isValidShopCode(String code) =>
    shopCodePattern.hasMatch(normalizeShopCode(code));

class ShopContext {
  ShopContext._();

  static final ShopContext instance = ShopContext._();

  /// للاختبارات: فاحص رمز بديل بدل استدعاء الخادم.
  ShopCodeChecker? shopCodeCheckerOverride;

  /// للاختبارات: محلّل رمز بديل بدل استدعاء الخادم.
  ShopIdResolver? shopIdResolverOverride;

  /// يُشعِر بوابة المصادقة بتغيّر رمز الدكان المحفوظ (دخول
  /// رمز جديد أو مسحه) فتعيد بناء الشاشة الأولى.
  final ValueNotifier<String?> shopCodeNotifier = ValueNotifier(null);

  /// يُشعِر بأن المستخدم اختار «دخول المالك» من شاشة الرمز
  /// فتتخطى البوابة شاشة الرمز إلى شاشة الدخول مباشرة.
  final ValueNotifier<bool> ownerModeNotifier = ValueNotifier(false);

  var _loaded = false;
  String? _code;

  void _ensureLoaded() {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = LocalStore.instance.session.get(ShopSessionKeys.shopCode);
      final saved = raw is String ? raw : null;
      _code = saved != null && isValidShopCode(saved)
          ? normalizeShopCode(saved)
          : null;
    } catch (_) {
      _code = null;
    }
    shopCodeNotifier.value = _code;
  }

  /// رمز دكان الزبون المحفوظ محلياً، أو null إن لم يُدخل بعد.
  String? get shopCode {
    _ensureLoaded();
    return _code;
  }

  /// معرّف دكان الزبون المحلول من الرمز (محفوظ محلياً)،
  /// أو null إن لم يُحلّ بعد.
  String? get customerShopId {
    try {
      final raw = LocalStore.instance.session.get(ShopSessionKeys.shopId);
      return raw is String && raw.isNotEmpty ? raw : null;
    } catch (_) {
      return null;
    }
  }

  /// معرّف دكان المالك المسجّل على هذا الجهاز (من my_shop_id()).
  String? get ownerShopId {
    try {
      final raw =
          LocalStore.instance.session.get(ShopSessionKeys.ownerShopId);
      return raw is String && raw.isNotEmpty ? raw : null;
    } catch (_) {
      return null;
    }
  }

  /// معرّف الدكان النشط على هذا الجهاز لختم الصفوف عند
  /// المزامنة: دكان المالك أولاً، ثم دكان الزبون.
  String? currentShopId() => ownerShopId ?? customerShopId;

  /// يحفظ رمز دكان الزبون محلياً ويُشعِر البوابة.
  Future<void> saveShopCode(String code) async {
    final clean = normalizeShopCode(code);
    _ensureLoaded();
    _code = clean;
    shopCodeNotifier.value = clean;
    await LocalStore.instance.session
        .put(ShopSessionKeys.shopCode, clean);
  }

  /// يمسح رمز الدكان المحفوظ (تغيير الدكان) ويُشعِر البوابة.
  /// لا يمسح معرّف الدكان المحلول هنا: يُمسح مع ذاكرة الدكان
  /// في clearShopCache عند تأكيد الرمز الجديد.
  Future<void> clearShopCode() async {
    _ensureLoaded();
    _code = null;
    shopCodeNotifier.value = null;
    ownerModeNotifier.value = false;
    await LocalStore.instance.session.delete(ShopSessionKeys.shopCode);
  }

  /// يحفظ معرّف دكان الزبون المحلول من رمزه.
  Future<void> saveCustomerShopId(String shopId) async {
    await LocalStore.instance.session
        .put(ShopSessionKeys.shopId, shopId);
  }

  /// يحفظ معرّف دكان المالك (بعد دخوله عبر my_shop_id()).
  Future<void> saveOwnerShopId(String shopId) async {
    await LocalStore.instance.session
        .put(ShopSessionKeys.ownerShopId, shopId);
  }

  /// يمسح معرّف دكان المالك (عند خروجه).
  Future<void> clearOwnerShopId() async {
    await LocalStore.instance.session
        .delete(ShopSessionKeys.ownerShopId);
  }

  /// يفحص حالة رمز دكان عبر الخادم (check_shop_code)؛
  /// وبلا ربط أو عند فشل الاستدعاء يعيد unknown (لا يرمي).
  Future<ShopCodeStatus> checkShopCode(String code) async {
    final clean = normalizeShopCode(code);
    if (!isValidShopCode(clean)) return ShopCodeStatus.unknown;
    final checker = shopCodeCheckerOverride;
    if (checker != null) {
      try {
        return await checker(clean);
      } catch (_) {
        return ShopCodeStatus.unknown;
      }
    }
    if (!SupabaseConfig.isConfigured) return ShopCodeStatus.unknown;
    try {
      final result = await Supabase.instance.client.rpc(
        'check_shop_code',
        params: {'shop_code': clean},
      );
      return switch (result as String?) {
        'approved' => ShopCodeStatus.approved,
        'pending' => ShopCodeStatus.pending,
        'rejected' => ShopCodeStatus.rejected,
        'not_found' => ShopCodeStatus.notFound,
        _ => ShopCodeStatus.unknown,
      };
    } catch (_) {
      return ShopCodeStatus.unknown;
    }
  }

  /// يحلّ رمز دكان إلى معرّفه عبر الخادم (resolve_shop_id)؛
  /// وبلا ربط أو عند فشل الاستدعاء (ومنها قبل تطبيق ترحيل
  /// 0006 حياً) يعيد null — فيعمل التطبيق بالمسار القديم
  /// بلا نطاق دكان حتى يُطبَّق الترحيل.
  Future<String?> resolveShopId(String code) async {
    final clean = normalizeShopCode(code);
    if (!isValidShopCode(clean)) return null;
    final resolver = shopIdResolverOverride;
    if (resolver != null) {
      try {
        return await resolver(clean);
      } catch (_) {
        return null;
      }
    }
    if (!SupabaseConfig.isConfigured) return null;
    try {
      final result = await Supabase.instance.client.rpc(
        'resolve_shop_id',
        params: {'shop_code': clean},
      );
      final id = result as String?;
      if (id != null && id.isNotEmpty) {
        await saveCustomerShopId(id);
        return id;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// يمسح ذاكرة الدكان المحلية (كتالوج وطلبات) عند التبديل
  /// إلى رمز دكان آخر، حتى لا يرى زبون دكان منتجات دكان
  /// سابق على الجهاز نفسه. يُستدعى قبل حفظ الرمز الجديد.
  Future<void> clearShopCache() async {
    final store = LocalStore.instance;
    await store.products.clear();
    await store.categories.clear();
    await store.orders.clear();
    await store.orderItems.clear();
    await store.session.delete(ShopSessionKeys.shopId);
    await store.session.delete('catalog_owner_id');
  }

  /// يعيد الحالة الأولية للاختبارات (لا يمسح صندوق الجلسة).
  void resetForTests() {
    _loaded = false;
    _code = null;
    shopCodeNotifier.value = null;
    ownerModeNotifier.value = false;
    shopCodeCheckerOverride = null;
    shopIdResolverOverride = null;
  }
}
