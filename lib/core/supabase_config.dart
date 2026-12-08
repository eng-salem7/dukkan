// إعداد Supabase عبر --dart-define فقط — لا مفاتيح حقيقية في المستودع أبداً.
// التشغيل بعد الربط:
//   flutter run --dart-define=SUPABASE_URL=https://<project>.supabase.co \
//               --dart-define=SUPABASE_ANON_KEY=<anon-key>

/// إعداد Supabase من متغيرات dart-define.
class SupabaseConfig {
  const SupabaseConfig._();

  /// رابط مشروع Supabase (فارغ إن لم يُمرَّر).
  static const String url = String.fromEnvironment('SUPABASE_URL');

  /// المفتاح العام (anon) لمشروع Supabase (فارغ إن لم يُمرَّر).
  static const String anonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  /// هل تم تمرير الإعداد كاملاً؟
  static bool get isConfigured => url.isNotEmpty && anonKey.isNotEmpty;

  /// رسالة الحالة المعروضة في التطبيق.
  static String get statusMessage => isConfigured
      ? 'متصل بـ Supabase'
      : 'لم يُربط Supabase بعد — يعمل التطبيق محلياً (أوفلاين) وستُزامَن البيانات عند الربط';
}
