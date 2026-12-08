// مصغّرة صورة المنتج — تُستخدم في قائمة المنتجات ونقطة البيع.
// تعرض صورة الشبكة (رابط Storage العام) أو صورة الملف المحفوظ
// محلياً، أو أيقونة افتراضية عند غياب الصورة أو تعذّر قراءتها
// أو تعذّر تحميلها. ألوانها من السمة الكلاسيكية المعتمدة
// (ذهبي هادئ على خلفية كريمية بحدود دافئة).

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/product_image_sync.dart';
import '../../core/theme.dart';

class ProductImageThumbnail extends StatelessWidget {
  const ProductImageThumbnail({
    super.key,
    required this.imagePath,
    this.size = 48,
  });

  /// مسار صورة المنتج: رابط شبكة (Storage) أو مسار ملف محلي؛
  /// فارغ = بلا صورة.
  final String imagePath;

  /// ضلع المصغّرة المربعة بالبكسل.
  final double size;

  Widget _placeholder() => Icon(
        Icons.inventory_2_outlined,
        color: AppColors.midGreen,
        size: size * 0.55,
      );

  @override
  Widget build(BuildContext context) {
    final Widget image = imagePath.isEmpty
        ? _placeholder()
        : isRemoteImagePath(imagePath)
            ? Image.network(
                imagePath,
                width: size,
                height: size,
                fit: BoxFit.cover,
                loadingBuilder: (context, child, progress) =>
                    progress == null ? child : _placeholder(),
                errorBuilder: (_, _, _) => _placeholder(),
              )
            : Image.file(
                File(imagePath),
                width: size,
                height: size,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => _placeholder(),
              );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AppColors.goldSoft,
        border: Border.all(color: AppColors.line),
        borderRadius: BorderRadius.circular(8),
      ),
      clipBehavior: Clip.antiAlias,
      child: image,
    );
  }
}
