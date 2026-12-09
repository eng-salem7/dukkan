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

/// دالة سرد ملفات Storage — تُحقن في الاختبارات بمحاكاة
/// بدل الاتصال الحي. تعيد مدخلات مسار (ملفات ومجلدات)
/// بأسمائها فقط (بلا مسار كامل)؛ والمسار '' هو جذر الحاوية.
typedef StorageListFn = Future<List<StorageEntry>> Function({
  required String bucket,
  required String path,
});

/// مدخل واحد من سرد Storage: ملف أو مجلد باسمه.
class StorageEntry {
  const StorageEntry({required this.name, required this.isFolder});
  final String name;
  final bool isFolder;
}

/// دالة حذف ملفات من Storage — تُحقن في الاختبارات بمحاكاة.
/// تعيد المسارات المحذوفة فعلاً (بصيغتها الكاملة داخل الحاوية).
typedef StorageDeleteFn = Future<List<String>> Function({
  required String bucket,
  required List<String> paths,
});

/// نتيجة تنظيف صور غير مستخدمة: عدد ما فُحص وحُذف،
/// أو رسالة خطأ عربية عند الفشل (عندها لم يُحذف شيء مؤكد).
class ImageCleanupResult {
  const ImageCleanupResult({
    this.deleted = const [],
    this.scanned = 0,
    this.error,
  });
  final List<String> deleted;
  final int scanned;
  final String? error;
  bool get isOk => error == null;
  int get deletedCount => deleted.length;
}

/// يستخرج مسار ملف داخل حاوية صور المنتجات من رابط عام،
/// أو null إن لم يكن الرابط من هذه الحاوية (مسار محلي مثلاً).
String? storagePathFromImageUrl(String imagePath) {
  const marker = '/$productImagesBucket/';
  final index = imagePath.indexOf(marker);
  if (index < 0) return null;
  final path = imagePath.substring(index + marker.length);
  return path.isEmpty ? null : path;
}

/// هل المسار بصيغة ملف صورة منتج (<معرّف-منتج>/<ملف product_...> )؟
/// أي مسار بصيغة أخرى (ملف في الجذر، أو مجلد غير متوقع) لا
/// يُحذف أبداً في التنظيف، ولو كان غير مستخدم.
bool isProductImageStoragePath(String path) {
  final parts = path.split('/');
  return parts.length == 2 &&
      parts[0].isNotEmpty &&
      parts[1].startsWith('product_');
}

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

  // -- تنظيف صور Storage اليتيمة (المرحلة 9) -------------------------
  // ملف يتيم: ملف في الحاوية بصيغة صورة منتج لا يرتبط بأي
  // منتج حالي (منتج حُذف، أو أُزيلت صورته). التنظيف آمن
  // بالتصميم:
  // 1. يسرد الحاوية كاملة أولاً؛ وأي فشل في السرد يوقف
  //    التنظيف بلا حذف (لا حذف دون مقارنة كاملة).
  // 2. يقارن بروابط صور المنتجات في الصندوق المحلي؛ وصورة
  //    منتج موجود لا تُحذف أبداً.
  // 3. لا يحذف إلا مسارات بصيغة صورة منتج؛ وأي مسار بصيغة
  //    أخرى يُترك ولو كان غير مستخدم.
  // 4. فشل الحذف نفسه لا يحذف شيئاً مؤكداً.
  // تنبيه: المقارنة بصندوق المنتجات المحلي، فتُسحب أحدث
  // نسخة من الكتالوج قبل التنظيف (شاشة المنتجات تفعل ذلك)؛
  // وإلا عُدّت صورة منتج غير مسحوب بعد يتيمة خطأً.
  // ولا تُحذف صور منتجات بلا رابط بعيد (مسار محلي لم يُرفع
  // بعد): فهي ليست في الحاوية أصلاً.

  /// يسرد كل ملفات الحاوية (مسارات كاملة) عبر [listFn]
  /// (أو العميل الفعلي): ملفات الجذر، ثم ملفات كل مجلد.
  Future<List<String>> _listAllStoredPaths(StorageListFn list) async {
    final paths = <String>[];
    final root = await list(bucket: productImagesBucket, path: '');
    for (final entry in root) {
      if (entry.isFolder) {
        final files =
            await list(bucket: productImagesBucket, path: entry.name);
        for (final file in files) {
          if (!file.isFolder) paths.add('${entry.name}/${file.name}');
        }
      } else {
        paths.add(entry.name);
      }
    }
    return paths;
  }

  /// السرد الفعلي من Storage: مجلد = مدخل بلا معرّف.
  Future<List<StorageEntry>> _defaultList({
    required String bucket,
    required String path,
  }) async {
    final client = _supabase;
    if (client == null) throw StateError('Supabase غير مهيأ');
    final objects = await client.storage.from(bucket).list(path: path);
    return objects
        .map(
          (object) => StorageEntry(
            name: object.name,
            isFolder: object.id == null,
          ),
        )
        .toList();
  }

  /// الحذف الفعلي من Storage؛ يعيد المسارات المحذوفة.
  Future<List<String>> _defaultDelete({
    required String bucket,
    required List<String> paths,
  }) async {
    final client = _supabase;
    if (client == null) throw StateError('Supabase غير مهيأ');
    final removed = await client.storage.from(bucket).remove(paths);
    final names = removed.map((object) => object.name).toList();
    return names.isEmpty ? paths : names;
  }

  /// ينظّف صور الحاوية اليتيمة ويعيد النتيجة (عدد المحذوفات
  /// أو رسالة خطأ). لا يرمي خطأً أبداً — الفشل يُعاد في
  /// النتيجة، ولا يُحذف شيء عند أي فشل قبل اكتمال المقارنة.
  Future<ImageCleanupResult> cleanupOrphanedImages({
    StorageListFn? listFn,
    StorageDeleteFn? deleteFn,
  }) async {
    if (_supabase == null) {
      return const ImageCleanupResult(
        error: 'Supabase غير مهيأ — اربط التطبيق أولاً',
      );
    }
    late final List<String> storedPaths;
    try {
      storedPaths = await _listAllStoredPaths(listFn ?? _defaultList);
    } catch (_) {
      return const ImageCleanupResult(
        error:
            'تعذّرت قراءة ملفات الحاوية — لم يُحذف شيء. تحقّق من الاتصال ثم أعد المحاولة',
      );
    }
    final used = <String>{};
    for (final raw in _store.readAll(Boxes.products)) {
      final product = Product.fromMap(Map<String, dynamic>.from(raw as Map));
      final path = storagePathFromImageUrl(product.imagePath);
      if (path != null) used.add(path);
    }
    final orphans = storedPaths
        .where(
          (path) => isProductImageStoragePath(path) && !used.contains(path),
        )
        .toList();
    if (orphans.isEmpty) {
      return ImageCleanupResult(scanned: storedPaths.length);
    }
    try {
      final deleted = await (deleteFn ?? _defaultDelete)(
        bucket: productImagesBucket,
        paths: orphans,
      );
      return ImageCleanupResult(
        deleted: deleted,
        scanned: storedPaths.length,
      );
    } catch (_) {
      return ImageCleanupResult(
        scanned: storedPaths.length,
        error: 'تعذّر حذف الصور غير المستخدمة — لم يُحذف شيء مؤكد. أعد المحاولة',
      );
    }
  }
}
