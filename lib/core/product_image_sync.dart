// مزامنة صور المنتجات مع Supabase Storage (الحاوية product-images).
// المبدأ: صورة المنتج تُحفظ محلياً أولاً دائماً (انظر
// ProductImageStore). وإن كان التطبيق مربوطاً بـ Supabase،
// تُرفع الصورة إلى الحاوية بمسار <معرّف-المنتج>/<اسم-ملف-آمن>
// ويُخزَّن رابطها العام في حقل image_path بدل المسار المحلي،
// فيراها أي جهاز. وإن تعذّر الرفع (بلا ربط أو بلا اتصال)
// يبقى المسار المحلي وتُسجَّل مهمة رفع معلّقة تُنفَّذ عند
// عودة الاتصال (انظر uploadPending). لا تُمسّ أي سياسة RLS
// هنا، ولا يُعدَّل أي ترحيل: عمود image_path نصي ويقبل الرابط.

import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'local_store.dart';
import 'models.dart';
import 'product_image_store.dart';
import 'supabase_config.dart';

/// اسم حاوية صور المنتجات في Supabase Storage (عامة).
const String productImagesBucket = 'product-images';

/// هل المسار رابط شبكة (صورة مرفوعة إلى Storage) لا ملفاً محلياً؟
bool isRemoteImagePath(String path) =>
    path.startsWith('http://') || path.startsWith('https://');

/// مسار ملف صورة منتج داخل الحاوية: <معرّف-المنتج>/<اسم-ملف-آمن>.
/// اسم الملف مولّد من معرّف المنتج كالحفظ المحلي، فيستبدل
/// رفعٌ ثانٍ للمنتج نفسه صورته القديمة في الحاوية.
String productImageStoragePath(String productId, String localPath) {
  final safeId = productId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  final filename = productImageFilename(productId, localPath);
  return '${safeId.isEmpty ? 'unknown' : safeId}/$filename';
}

/// الرابط العام لملف في حاوية صور المنتجات.
/// الصيغة نفسها التي يبنيها Supabase (getPublicUrl).
String productImagePublicUrl(String supabaseUrl, String storagePath) {
  final base = supabaseUrl.replaceAll(RegExp(r'/+$'), '');
  return '$base/storage/v1/object/public/$productImagesBucket/$storagePath';
}

/// دالة رفع ملف إلى Storage — تُحقن في الاختبارات بمحاكاة
/// بدل الاتصال الحي.
typedef StorageUploadFn = Future<void> Function({
  required String bucket,
  required String path,
  required File file,
});

/// يرفع صور المنتجات إلى Storage ويتتبّع الرفوع المعلّقة.
class ProductImageSync {
  ProductImageSync({
    this._client,
    this._uploadFn,
    LocalStore? store,
  }) : _store = store ?? LocalStore.instance;

  final SupabaseClient? _client;
  final StorageUploadFn? _uploadFn;
  final LocalStore _store;

  SupabaseClient? get _supabase =>
      _client ??
      (SupabaseConfig.isConfigured ? Supabase.instance.client : null);

  /// هل الرفع ممكن الآن؟ (عميل Supabase متاح)
  bool get canUpload => _supabase != null;

  /// كل مهام الرفع المعلّقة: {product_id, local_path}.
  List<Map<String, dynamic>> get pendingUploads =>
      _store.imageUploadQueue.values
          .map((value) => Map<String, dynamic>.from(value as Map))
          .toList();

  /// يرفع صورة منتج محلية إلى الحاوية ويعيد رابطها العام،
  /// أو null إن تعذّر الرفع لأي سبب (بلا ربط، بلا اتصال،
  /// ملف مفقود، خطأ خادم). لا يرمي خطأً أبداً — فشل الرفع
  /// يعني بقاء المسار المحلي وتسجيل مهمة معلّقة.
  Future<String?> uploadProductImage({
    required String productId,
    required String localPath,
  }) async {
    final client = _supabase;
    if (client == null) {
      return null;
    }
    final file = File(localPath);
    if (!await file.exists()) {
      return null;
    }
    final path = productImageStoragePath(productId, localPath);
    try {
      if (_uploadFn != null) {
        await _uploadFn(bucket: productImagesBucket, path: path, file: file);
      } else {
        await client.storage.from(productImagesBucket).upload(
              path,
              file,
              fileOptions: const FileOptions(upsert: true),
            );
      }
      return client.storage.from(productImagesBucket).getPublicUrl(path);
    } catch (_) {
      return null;
    }
  }

  /// يحسم مسار صورة منتج عند الحفظ: يرفعها الآن ويعيد رابطها،
  /// وإن تعذّر الرفع يسجّل مهمة معلّقة ويعيد المسار المحلي.
  Future<String> resolveImagePath({
    required String productId,
    required String localPath,
  }) async {
    final url = await uploadProductImage(
      productId: productId,
      localPath: localPath,
    );
    if (url != null) {
      return url;
    }
    await enqueuePendingUpload(productId: productId, localPath: localPath);
    return localPath;
  }

  /// يسجّل مهمة رفع معلّقة لمنتج؛ إعادة التسجيل للمنتج نفسه
  /// تستبدل المهمة القديمة. بلا ملف محلي لا تُسجَّل مهمة.
  Future<void> enqueuePendingUpload({
    required String productId,
    required String localPath,
  }) async {
    if (localPath.isEmpty || !await File(localPath).exists()) {
      return;
    }
    await _store.imageUploadQueue.put(productId, {
      'product_id': productId,
      'local_path': localPath,
    });
  }

  /// ينفّذ كل مهام الرفع المعلّقة: يرفع الصورة، ويحدّث صف
  /// المنتج المحلي برابطها العام، ويسجّل المنتج في طابور
  /// مزامنة الصفوف ليرتفع الرابط إلى Supabase. يعيد عدد ما
  /// نُفّذ بنجاح؛ الفاشل يبقى معلّقاً للمحاولة التالية،
  /// ومنتج محذوف أو صورة تغيّرت بعد تسجيل المهمة تُسقَط مهمته.
  Future<int> uploadPending() async {
    if (_supabase == null) {
      return 0;
    }
    var done = 0;
    for (final entry in pendingUploads) {
      final productId = entry['product_id'] as String? ?? '';
      final localPath = entry['local_path'] as String? ?? '';
      final raw = _store.products.get(productId);
      if (raw == null) {
        // المنتج حُذف — مهمته بلا معنى.
        await _store.imageUploadQueue.delete(productId);
        continue;
      }
      final product =
          Product.fromMap(Map<String, dynamic>.from(raw as Map));
      if (product.imagePath != localPath) {
        // الصورة تغيّرت أو أُزيلت بعد تسجيل المهمة — تُسقَط.
        await _store.imageUploadQueue.delete(productId);
        continue;
      }
      final url = await uploadProductImage(
        productId: productId,
        localPath: localPath,
      );
      if (url == null) {
        continue;
      }
      await _store.products
          .put(productId, product.copyWith(imagePath: url).toMap());
      await _store.enqueueSync(Boxes.products, productId, 'upsert');
      await _store.imageUploadQueue.delete(productId);
      done++;
    }
    return done;
  }
}
