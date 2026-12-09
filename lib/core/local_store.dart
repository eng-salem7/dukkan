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

  /// طلبات الزبائن عن بُعد (المرحلة 7) وأصنافها.
  static const String orders = 'orders';
  static const String orderItems = 'order_items';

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
    orders,
    orderItems,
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
  Box<dynamic> get orders => box(Boxes.orders);
  Box<dynamic> get orderItems => box(Boxes.orderItems);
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

  /// معرّف فريد بصيغة UUID v4 — صالح كمعرّف في جداول Supabase
  /// (أعمدتها uuid)، فأي معرّف بصيغة أخرى يرفضه إدخال قاعدة
  /// البيانات. كان newId() يولّد سابقاً «زمن_عدّاد_عشوائي» فتفشل
  /// مزامنة أي صف جديد إلى Supabase بصمت ويبقى في الطابور
  /// (ومنها طلبات الزبائن المجهولة، التي لا يقبل إدخالها بلا
  /// معرّف صالح). الصفوف القديمة بمعرّفات غير UUID تبقى كما هي.
  String newId() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40; // الإصدار 4
    bytes[8] = (bytes[8] & 0x3f) | 0x80; // المتغير 10
    String hex(int b) => b.toRadixString(16).padLeft(2, '0');
    String part(int from, int to) =>
        bytes.sublist(from, to).map(hex).join();
    return '${part(0, 4)}-${part(4, 6)}-${part(6, 8)}-'
        '${part(8, 10)}-${part(10, 16)}';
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
