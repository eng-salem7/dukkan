// رمز QR لرمز دكان (مثل DK-0001) — يعرضه المالك لزبائنه
// فيمسحونه فيدخلون دكانه بلا إدخال يدوي.
// يُرسم بـ QrPainter مباشرة داخل صندوق ثابت بدل QrImageView:
// فـ QrImageView يستخدم LayoutBuilder فلا يعمل داخل AlertDialog
// (يقيس الحوار أبعاده الذاتية فينهار التخطيط)، أما الرسم
// المباشر هنا فيعمل في كل موضع — حواراً كان أو بطاقة.

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

class ShopQrCode extends StatelessWidget {
  const ShopQrCode({super.key, required this.code, this.size = 180});

  /// رمز الدكان المرمّز في رمز QR.
  final String code;

  /// طول ضلع رمز QR بالبكسل.
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      color: Colors.white,
      child: CustomPaint(
        size: Size(size, size),
        painter: QrPainter(data: code, version: QrVersions.auto),
      ),
    );
  }
}
