// التخزين المحلي أوفلاين أولاً (Hive).
// كل البيانات تُحفظ محلياً فوراً في صناديق Hive بصيغة Map،
// وتُزامَن مع Supabase عند توفر الاتصال والإعداد (انظر SyncService).
// لا حاجة لأي اتصال ليعمل التطبيق: إن لم يُربط Supabase بعد يبقى كل شيء محلياً.

import 'dart:math';
import 'dart:typed_data';
import 'package:hive/hive.dart';

/// أسماء صناديق Hive — تطابق أسماء جداول Supabase.
class Boxes {
  static const String categories = 'categories';
  static const String products = 'products';
  static const String customers = 'customers';
  static const String sales = 'sales';
  static const String saleItems = 'sale_items';
  static const String debtLedger = 'debt_ledger';
  static const String syncQueue = 'sync_queue';

  /// حسابات المستخدمين المحلية (الوضع المحلي) + الجلسة المحفوظة.
  static const String appUsers = 'app_users';
  static const String session = 'session';

  /// سجل التدقيق المحلي (محاولات دخول فاشلة، تغيير PIN،
  /// تسديدات...) — بلا كلمات سر أو مفاتيح أبداً.
  static const String auditLog = 'audit_log';

  /// مهام رفع صور المنتجات المعلّقة إلى Storage:
  /// مفتاحها معرّف المنتج، وقيمتها {product_id, local_path}.
  static const String imageUploadQueue = 'image_upload_queue';

  static const List<String> all = [
    categories,
    products,
    customers,
    sales,
    saleItems,
    debtLedger,
    syncQueue,
    appUsers,
    session,
    auditLog,
    imageUploadQueue,
  ];
}

/// مخزن محلي واحد يملك كل الصناديق ويولّد المعرّفات.
class LocalStore {
  LocalStore._();

  static final LocalStore instance = LocalStore._();

  final Map<String, Box<dynamic>> _boxes = {};
  var _counter = 0;
  final _random = Random();

  /// يفتح كل الصناديق. يُستدعى مرة واحدة عند بدء التطبيق
  /// بعد Hive.init / Hive.initFlutter، أو في الاختبارات بعد Hive.init(dir).
  /// مع تمرير [encryptionCipher] تُفتح الصناديق مشفّرة (انظر
  /// openEncrypted للترحيل من صناديق قديمة بلا تشفير).
  Future<void> open({HiveCipher? encryptionCipher}) async {
    for (final name in Boxes.all) {
      _boxes[name] = await Hive.openBox<dynamic>(
        name,
        encryptionCipher: encryptionCipher,
      );
    }
  }

  /// يفتح كل الصناديق مشفّرة بمفتاح [key].
  /// لا يستدعِه إلا بعد التأكد أن الصناديق مشفّرة بهذا المفتاح
  /// أو غير موجودة أصلاً: فتح صندوق غير مشفّر بمفتاح يعتبره
  /// Hive تالفاً ويمسح بياناته، فالترحيل من صناديق قديمة بلا
  /// تشفير له طريقته الخاصة (migratePlaintextToEncrypted).
  Future<void> openEncrypted(Uint8List key) async {
    await open(encryptionCipher: HiveAesCipher(key));
  }

  /// ينقل صناديق قديمة بلا تشفير إلى صناديق مشفّرة بمفتاح [key]:
  /// تُقرأ كل البيانات في الذاكرة، تُحذف الملفات القديمة، ثم
  /// تُعاد كتابتها مشفّرة. يُستدعى فقط عندما تكون الصناديق بلا
  /// تشفير فعلاً (لا مفتاح محفوظ بعد) — وإلا فُقدت البيانات.
  Future<void> migratePlaintextToEncrypted(Uint8List key) async {
    await open();
    final snapshot = <String, Map<dynamic, dynamic>>{
      for (final name in Boxes.all)
        name: Map<dynamic, dynamic>.from(box(name).toMap()),
    };
    await close();
    await Hive.deleteFromDisk();
    await open(encryptionCipher: HiveAesCipher(key));
    for (final entry in snapshot.entries) {
      await box(entry.key).putAll(entry.value);
    }
  }

  /// يغلق كل الصناديق (للاختبارات بالأساس).
  Future<void> close() async {
    for (final box in _boxes.values) {
      await box.close();
    }
    _boxes.clear();
  }

  Box<dynamic> box(String name) {
    final box = _boxes[name];
    if (box == null) {
      throw StateError('الصندوق $name غير مفتوح — استدعِ LocalStore.open() أولاً');
    }
    return box;
  }

  Box<dynamic> get categories => box(Boxes.categories);
  Box<dynamic> get products => box(Boxes.products);
  Box<dynamic> get customers => box(Boxes.customers);
  Box<dynamic> get sales => box(Boxes.sales);
  Box<dynamic> get saleItems => box(Boxes.saleItems);
  Box<dynamic> get debtLedger => box(Boxes.debtLedger);
  Box<dynamic> get syncQueue => box(Boxes.syncQueue);
  Box<dynamic> get appUsers => box(Boxes.appUsers);
  Box<dynamic> get session => box(Boxes.session);
  Box<dynamic> get auditLog => box(Boxes.auditLog);
  Box<dynamic> get imageUploadQueue => box(Boxes.imageUploadQueue);

  /// يمسح كل البيانات المحلية (يُستخدم في الاختبارات فقط).
  Future<void> clearAll() async {
    for (final box in _boxes.values) {
      await box.clear();
    }
  }

  /// معرّف فريد محلي (زمن + عدّاد + عشوائي قصير).
  String newId() {
    _counter++;
    return '${DateTime.now().microsecondsSinceEpoch}_$_counter'
        '${_random.nextInt(1000).toString().padLeft(3, '0')}';
  }

  /// يقرأ كل السجلات من صندوق كخرائط.
  List<Map<String, dynamic>> readAll(String name) => box(name)
      .values
      .map((value) => Map<String, dynamic>.from(value as Map))
      .toList();

  /// يسجّل عملية مزامنة معلّقة لتُرسَل إلى Supabase عند عودة الاتصال.
  Future<void> enqueueSync(String table, String id, String operation) async {
    await syncQueue.put(
      '${DateTime.now().microsecondsSinceEpoch}_$id',
      {'table': table, 'id': id, 'operation': operation},
    );
  }
}
