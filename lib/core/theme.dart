// سمة «دكان» الموحدة: ألوان كلاسيكية وخطوط متوازنة.
// الأخضر العميق لون أساسي، والذهبي الهادئ للتمييز، وخلفيات
// محايدة دافئة (كريمي) بدل الألوان الصارخة. الخطوط أصغر وأوضح:
// عناوين معتدلة ونصوص أصغر بتباعد متناسق.
// هذا الملف يحمل القيم فقط (dart:ui)؛ وكل مكتبة واجهة
// (material_ui للتطبيق، وFlutter الأصلية لشاشات الحسابات وPDF)
// تبني ThemeData الخاصة بها من هذه القيم.

import 'dart:ui';

/// ألوان السمة.
abstract final class AppColors {
  /// الأخضر العميق — اللون الأساسي (بدل الأخضر السابق #0A6B4A).
  static const Color deepGreen = Color(0xFF0B3D2E);

  /// أخضر أعمق للشريط العلوي والترويسات.
  static const Color deepGreenDark = Color(0xFF072A20);

  /// أخضر متوسط للأيقونات والنجاح.
  static const Color midGreen = Color(0xFF1E5C46);

  /// ذهبي هادئ للتمييز (أسعار الإجمالي، الفواصل، الشارات).
  static const Color gold = Color(0xFFB98A1F);

  /// ذهبي فاتح لخلفيات التمييز.
  static const Color goldSoft = Color(0xFFF3EAD8);

  /// خلفية التطبيق: أبيض مائل للكريمي.
  static const Color cream = Color(0xFFFAF7F0);

  /// خلفية البطاقات.
  static const Color surface = Color(0xFFFFFFFF);

  /// خلفية ثانوية دافئة (قسم السلة وغيرها).
  static const Color surfaceWarm = Color(0xFFF3EEE3);

  /// لون النص الأساسي.
  static const Color ink = Color(0xFF22302A);

  /// لون النص الثانوي.
  static const Color muted = Color(0xFF6E6A5E);

  /// لون الحدود والفواصل.
  static const Color line = Color(0xFFE7E0D2);

  /// أحمر هادئ للأخطاء والديون.
  static const Color danger = Color(0xFF9B2C2C);

  /// خلفية هادئة للتنبيهات.
  static const Color dangerSoft = Color(0xFFF6E3E0);

  /// أخضر باهت لشارة الاتصال.
  static const Color sageSoft = Color(0xFFE9EFEA);
}

/// أحجام الخطوط (متوازنة واحترافية — أصغر من الافتراضي).
abstract final class AppTextSizes {
  static const double titleLarge = 19;
  static const double titleMedium = 16;
  static const double titleSmall = 14;
  static const double bodyLarge = 14;
  static const double bodyMedium = 13;
  static const double bodySmall = 12;
  static const double labelLarge = 13;
  static const double labelMedium = 12;
  static const double labelSmall = 11;
}

/// تباعد متناسق بين العناصر.
abstract final class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
}
