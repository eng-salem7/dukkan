import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'app.dart';
import 'core/auth_service.dart';
import 'core/customer_auth.dart';
import 'core/hive_encryption.dart';
import 'core/local_store.dart';
import 'core/shop_context.dart';
import 'core/supabase_config.dart';
import 'core/sync_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter();
  // كل الصناديق مشفّرة بمفتاح عشوائي محفوظ في التخزين الآمن
  // للنظام. وجود المفتاح يعني أن الصناديق مشفّرة به أصلاً؛
  // وغيابه مع وجود ملفات صناديق يعني إصداراً قديماً بلا تشفير
  // فتُرحَّل بياناته إلى صناديق مشفّرة. والمفتاح لا يُحفظ إلا
  // بعد نجاح الترحيل، حتى لا تُفقد البيانات إن تعطّل التطبيق
  // أثناءه. ملاحظة: فتح صندوق غير مشفّر بمفتاح يعتبره Hive
  // تالفاً ويمسح بياناته، فلا يُفتح بالمفتاح إلا بهذا الترتيب.
  final keyProvider = HiveEncryptionKeyProvider();
  final existingKey = await keyProvider.peekKey();
  if (existingKey != null) {
    await LocalStore.instance.openEncrypted(existingKey);
  } else {
    final docsDir = await getApplicationDocumentsDirectory();
    final hasLegacyBoxes = await docsDir
        .list()
        .any((entity) => entity.path.endsWith('.hive'));
    if (hasLegacyBoxes) {
      final key = HiveEncryptionKeyProvider.generateKey();
      await LocalStore.instance.migratePlaintextToEncrypted(key);
      await keyProvider.storeKey(key);
    } else {
      final key = await keyProvider.getOrCreateKey();
      await LocalStore.instance.openEncrypted(key);
    }
  }
  // الربط بـ Supabase اختياري: بدون --dart-define يعمل التطبيق محلياً فقط.
  if (SupabaseConfig.isConfigured) {
    await Supabase.initialize(
      url: SupabaseConfig.url,
      publishableKey: SupabaseConfig.anonKey,
    );
  }
  // استعادة الجلسة الأخيرة (أوفلاين بحسابه الأخير إن وجدت):
  // جلسة المالك وجلسة الزبون مستقلتان؛ وAuthGate يقدّم المالك.
  await AuthService.instance.init();
  await CustomerAuthService.instance.init();
  // سحب الكتالوج (والطلبات) من Supabase في الخلفية عند فتح
  // التطبيق: بلا ربط أو بلا اتصال يعود السحب صفراً دون تعطّل.
  // لا يُنتظر هنا حتى لا يؤخر فتح التطبيق؛ وشاشة الزبون تسحب
  // أيضاً عند فتحها.
  unawaited(
    SyncService().pullAll(
      customerPhone: CustomerAuthService.instance.customer?.phone,
      // (المرحلة 8) كتالوج دكان الزبون من رمزه المحفوظ فقط.
      shopCode: ShopContext.instance.shopCode,
    ),
  );
  runApp(const DukkanApp());
}
