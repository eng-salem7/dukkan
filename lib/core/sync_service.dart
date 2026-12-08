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

/// خدمة مزامنة بسيطة وقابلة للاختبار دون شبكة.
class SyncService {
  SyncService({
    LocalStore? store,
    this._client,
    String? Function()? shopOwnerIdProvider,
    this._imageSync,
  })  : _store = store ?? LocalStore.instance,
        _shopOwnerIdProvider = shopOwnerIdProvider ??
            (() => AuthService.instance.shopOwnerId);

  final LocalStore _store;
  final SupabaseClient? _client;

  /// مزامنة صور المنتجات؛ الافتراضي مبني على المخزن نفسه
  /// وعميل Supabase نفسه (يُحقن في الاختبارات بمحاكاة).
  final ProductImageSync? _imageSync;

  ProductImageSync get _productImageSync =>
      _imageSync ?? ProductImageSync(store: _store, client: _client);

  /// يزوّد معرّف مالك الدكان لختم الصفوف؛ الافتراضي من المستخدم الحالي.
  final String? Function() _shopOwnerIdProvider;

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
            _shopOwnerIdProvider(),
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
}
