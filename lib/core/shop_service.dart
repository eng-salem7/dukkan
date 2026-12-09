// خدمة الدكاكين (المرحلة 8 — دكاكين متعددة).
// صاحب دكان جديد ينشئ طلب دكان عبر دالة request_shop() في
// الخادم (رمز متسلسل وحالة pending)، وسالم (مدير المنصة) يرى
// الطلبات المعلّقة ويوافق عليها أو يرفضها بتحديث حالة الدكان.
// كل الاستدعاءات قابلة للحقن في الاختبارات؛ وبلا ربط تعيد
// قوائم فارغة ولا ترمي استثناءً (الوضع المحلي دكان واحد).

import 'package:supabase_flutter/supabase_flutter.dart';
import 'models.dart';
import 'supabase_config.dart';

/// جالب قائمة دكاكين قابل للحقن (للاختبارات).
typedef ShopListFetcher = Future<List<Map<String, dynamic>>> Function();

/// محدّث حالة دكان قابل للحقن (للاختبارات).
typedef ShopStatusUpdater = Future<void> Function(
  String shopId,
  ShopStatus status,
);

/// طالب دكان جديد قابل للحقن (للاختبارات): يعيد صف الدكان.
typedef ShopRequester = Future<Map<String, dynamic>> Function();

/// نتيجة طلب دكان: الدكان عند النجاح أو رسالة خطأ عربية.
class ShopRequestResult {
  const ShopRequestResult.ok(this.shop) : error = null;
  const ShopRequestResult.error(this.error) : shop = null;
  final Shop? shop;
  final String? error;
  bool get isOk => error == null;
}

class ShopService {
  ShopService({
    this.client,
    ShopListFetcher? listFetcher,
    ShopStatusUpdater? statusUpdater,
    ShopRequester? requester,
  })  : _listFetcherOverride = listFetcher,
        _statusUpdaterOverride = statusUpdater,
        _requesterOverride = requester;

  /// عميل Supabase محقون (للاختبارات)؛ الافتراضي من الإعداد.
  final SupabaseClient? client;

  final ShopListFetcher? _listFetcherOverride;
  final ShopStatusUpdater? _statusUpdaterOverride;
  final ShopRequester? _requesterOverride;

  SupabaseClient? get _supabase =>
      client ?? (SupabaseConfig.isConfigured ? Supabase.instance.client : null);

  /// ينشئ طلب دكان جديد للمالك المسجّل (دالة request_shop في
  /// الخادم: رمز متسلسل وحالة pending). إن كان له طلب معلّق
  /// أو دكان معتمد أصلاً تعيد الدالة معرّفه فيُعاد صفه نفسه.
  Future<ShopRequestResult> requestShop() async {
    final requester = _requesterOverride;
    if (requester != null) {
      try {
        return ShopRequestResult.ok(Shop.fromMap(await requester()));
      } catch (_) {
        return const ShopRequestResult.error(
          'تعذّر إرسال طلب الدكان — تحقق من الاتصال وحاول مجدداً',
        );
      }
    }
    final supabase = _supabase;
    if (supabase == null) {
      return const ShopRequestResult.error(
        'لم يُربط Supabase بعد — لا يمكن طلب دكان دون اتصال',
      );
    }
    try {
      final id = await supabase.rpc('request_shop') as String?;
      if (id == null || id.isEmpty) {
        return const ShopRequestResult.error(
          'تعذّر إرسال طلب الدكان — حاول مجدداً',
        );
      }
      final row = await supabase
          .from('shops')
          .select()
          .eq('id', id)
          .maybeSingle();
      if (row == null) {
        return ShopRequestResult.ok(
          Shop(id: id, code: '', status: ShopStatus.pending),
        );
      }
      return ShopRequestResult.ok(
        Shop.fromMap(Map<String, dynamic>.from(row as Map)),
      );
    } catch (_) {
      return const ShopRequestResult.error(
        'تعذّر إرسال طلب الدكان — تحقق من الاتصال وحاول مجدداً',
      );
    }
  }

  /// كل الدكاكين (للمدير فقط عبر سياسة shops_select_own)؛
  /// بلا ربط أو عند فشل الجلب تعيد قائمة فارغة دون رمي.
  Future<List<Shop>> listShops() async {
    final fetcher = _listFetcherOverride;
    try {
      final rows = fetcher != null
          ? await fetcher()
          : await _fetchShopsRemote();
      final shops = rows.map(Shop.fromMap).toList()
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      return shops;
    } catch (_) {
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> _fetchShopsRemote() async {
    final supabase = _supabase;
    if (supabase == null) return [];
    final rows = await supabase
        .from('shops')
        .select()
        .order('created_at');
    return rows
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
  }

  /// طلبات الدكاكين المعلّقة فقط (بانتظار موافقة سالم)،
  /// الأقدم أولاً.
  Future<List<Shop>> pendingShops() async {
    final shops = await listShops();
    return shops
        .where((s) => s.status == ShopStatus.pending)
        .toList();
  }

  /// موافقة المدير على دكان (أو رفضه): تحديث حالته فقط.
  /// يعيد الدكان بالحالة الجديدة، أو رسالة خطأ عند الفشل.
  Future<ShopRequestResult> setShopStatus(
    Shop shop,
    ShopStatus status,
  ) async {
    final updater = _statusUpdaterOverride;
    try {
      if (updater != null) {
        await updater(shop.id, status);
      } else {
        final supabase = _supabase;
        if (supabase == null) {
          return const ShopRequestResult.error(
            'لم يُربط Supabase بعد — لا يمكن تحديث حالة الدكان',
          );
        }
        await supabase
            .from('shops')
            .update({'status': status.value})
            .eq('id', shop.id);
      }
      return ShopRequestResult.ok(shop.copyWith(status: status));
    } catch (_) {
      return const ShopRequestResult.error(
        'تعذّر تحديث حالة الدكان — تحقق من الاتصال وحاول مجدداً',
      );
    }
  }
}
