# دكان (Dukkan) — إدارة بقالة

تطبيق Flutter لإدارة دكان بقالة: منتجات ومخزون، نقطة بيع، دفتر ديون،
وتقارير مبيعات يومية. عربي RTL بالكامل، العملة ريال يمني (YER)،
والأرقام بالأرقام المشرقية (٠١٢٣٤٥٦٧٨٩). Android أولاً.

المرحلة 1 (الإدارة) مكتملة — التفاصيل والنتائج في `docs/phase-1.md`.

## التشغيل

```bash
flutter pub get
flutter run
```

يعمل التطبيق محلياً (أوفلاين) دون أي إعداد، ويعرض
«لم يُربط Supabase بعد». للربط بـ Supabase لاحقاً:

```bash
flutter run --dart-define=SUPABASE_URL=https://<project>.supabase.co \
            --dart-define=SUPABASE_ANON_KEY=<anon-key>
```

لا تضع أي مفتاح حقيقي في أي ملف؛ `.env.example` يحمل أسماء المتغيرات فقط.

## الفحص والاختبار

```bash
flutter analyze   # No issues found
flutter test      # All tests passed (24 اختباراً)
```

## الترحيلات

`supabase/migrations/0001_init.sql` — الجداول الستة + RLS للمستخدم المسجّل فقط.
يُطبَّق من محرر SQL في لوحة تحكم Supabase بعد إنشاء المشروع (لم يُنشأ أي مشروع
فعلي في هذه المرحلة).
