// حفظ صور المنتجات محلياً.
// الصورة الملتقطة/المختارة تُنسخ إلى مجلد مستندات التطبيق
// (dukkan/product_images) باسم آمن مولّد من معرّف المنتج،
// ويُسجَّل مسارها في المنتج فقط. رفع الملف إلى Supabase
// Storage وتسجيل رابط العام بدل المسار المحلي في
// ProductImageSync (lib/core/product_image_sync.dart).

import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

/// مجلد صور المنتجات داخل مجلد مستندات التطبيق.
const String productImagesFolder = 'dukkan/product_images';

/// امتدادات الصور المقبولة؛ غيرها يُحفظ بامتداد jpg.
const Set<String> _allowedImageExtensions = {
  'jpg',
  'jpeg',
  'png',
  'webp',
  'gif',
  'heic',
  'heif',
};

/// يولّد اسم ملف آمن لصورة منتج من معرّف المنتج وامتداد المصدر.
/// تُستبدل كل الأحرف غير الآمنة (ومنها / و..) بشرطة سفلية،
/// فلا يمكن لمعرّف خبيث أو غريب أن يخرج بالمسار عن مجلد الصور.
String productImageFilename(String productId, String sourcePath) {
  final safeId = productId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
  final ext = _imageExtension(sourcePath);
  return 'product_${safeId.isEmpty ? 'unknown' : safeId}.$ext';
}

/// امتداد ملف المصدر إن كان صورة معروفة، وإلا jpg.
String _imageExtension(String sourcePath) {
  final dot = sourcePath.lastIndexOf('.');
  if (dot < 0 || dot == sourcePath.length - 1) {
    return 'jpg';
  }
  final ext = sourcePath.substring(dot + 1).toLowerCase();
  return _allowedImageExtensions.contains(ext) ? ext : 'jpg';
}

/// يحفظ صور المنتجات ويمسحها من مجلد مستندات التطبيق.
/// يقبل [documentsDirectory] في الاختبارات بدل مجلد التطبيق الحقيقي.
class ProductImageStore {
  ProductImageStore({this._documentsDirectory});

  final Directory? _documentsDirectory;

  Future<Directory> _imagesDirectory() async {
    final base =
        _documentsDirectory ?? await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/$productImagesFolder');
    await dir.create(recursive: true);
    return dir;
  }

  /// ينسخ صورة ملتقطة/مختارة إلى مجلد صور المنتجات باسم آمن
  /// مولّد من معرّف المنتج، ويعيد مسار الملف المحفوظ.
  /// الحفظ مرة ثانية للمنتج نفسه يستبدل صورته القديمة (نفس الاسم).
  Future<String> saveProductImage({
    required String productId,
    required XFile source,
  }) async {
    final dir = await _imagesDirectory();
    final filename = productImageFilename(productId, source.path);
    final saved = await File(source.path).copy('${dir.path}/$filename');
    return saved.path;
  }

  /// يحذف ملف صورة منتج إن وُجد؛ غياب الملف لا يُعتبر خطأً.
  Future<void> deleteProductImage(String imagePath) async {
    if (imagePath.isEmpty) {
      return;
    }
    final file = File(imagePath);
    if (await file.exists()) {
      await file.delete();
    }
  }
}
