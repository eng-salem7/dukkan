// حسابات الزبائن: دخول برقم الجوال وكلمة مرور (PIN) يضعها المالك،
// للطلب والشراء بالدين، وديونهم مربوطة بدفتر الديون الموجود
// (كل طلب بالدين فاتورة آجلة تُسجَّل ديناً على الزبون نفسه).
// التحقق محلي: تجزئة PBKDF2-HMAC-SHA256 لكلمة المرور مع ملح
// عشوائي، تُحفظ في سجل الزبون نفسه (pin_hash/pin_salt) — بلا
// كلمة مرور كنص أبداً. الصيغة القديمة (SHA-256 لمرة واحدة)
// تُقبل عند التحقق فقط لترحيلها عند أول دخول ناجح.
// يعمل في الوضع المحلي وأوفلاين؛ وفي وضع Supabase تُقرأ بيانات
// الزبون من النسخة المحلية المزامَنة، وربط الزبون بحساب auth.users
// عمل لاحق في المرحلة 2 (الطلب عن بُعد)، وليس هنا.

import 'package:flutter/foundation.dart';
import 'audit_log.dart';
import 'local_auth_store.dart' show localSessionValidity;
import 'local_store.dart';
import 'login_lockout.dart';
import 'models.dart';
import 'password_hashing.dart';
import 'shop_context.dart';
import 'sync_service.dart';

/// نتيجة دخول زبون: الزبون عند النجاح أو رسالة خطأ عربية.
class CustomerAuthResult {
  const CustomerAuthResult.ok(this.customer) : error = null;
  const CustomerAuthResult.error(this.error) : customer = null;
  final Customer? customer;
  final String? error;
  bool get isOk => error == null;
}

/// نتيجة تسجيل زبون ذاتي: الزبون عند النجاح أو رسالة خطأ عربية.
class CustomerRegistrationResult {
  const CustomerRegistrationResult.ok(this.customer) : error = null;
  const CustomerRegistrationResult.error(this.error) : customer = null;
  final Customer? customer;
  final String? error;
  bool get isOk => error == null;
}

class CustomerAuthService {
  CustomerAuthService({LocalStore? store, SyncService? sync})
      : _store = store ?? LocalStore.instance,
        _sync = sync ?? SyncService(store: store ?? LocalStore.instance);

  static final CustomerAuthService instance = CustomerAuthService();

  final LocalStore _store;
  final SyncService _sync;

  /// للاختبارات: ساعة بديلة لعدّاد قفل محاولات الدخول.
  DateTime Function()? clockOverride;

  LoginLockout get _lockout => LoginLockout(
        _store.session,
        now: clockOverride,
      );

  final ValueNotifier<Customer?> currentCustomer = ValueNotifier<Customer?>(null);

  bool get isSignedIn => currentCustomer.value != null;

  Customer? get customer => currentCustomer.value;

  /// تجزئة كلمة المرور مع ملحها (PBKDF2-HMAC-SHA256) — نفس طريقة
  /// حسابات المالك.
  static String hashPin(String pin, String salt) => pbkdf2Hash(pin, salt);

  /// ملح عشوائي جديد (16 بايت بصيغة hex).
  static String newSalt() => newPasswordSalt();

  /// هل كلمة مرور الزبون المخزّنة بالصيغة القديمة (SHA-256 لمرة
  /// واحدة) وتحتاج ترحيلاً عند أول دخول ناجح؟
  static bool isLegacyHash(String storedHash) =>
      isLegacyPasswordHash(storedHash);

  /// هل كلمة المرور المدخلة تطابق التجزئة المحفوظة للزبون؟
  /// يقبل الصيغة القديمة (SHA-256 لمرة واحدة) لترحيلها فقط.
  static bool verifyPin(Customer customer, String pin) =>
      verifyPasswordHash(pin, customer.pinSalt, customer.pinHash);

  Customer? _findById(String id) {
    final raw = _store.customers.get(id);
    if (raw == null) return null;
    return Customer.fromMap(Map<String, dynamic>.from(raw as Map));
  }

  Customer? _findByPhone(String phone, {String? shopId}) {
    final clean = phone.trim();
    if (clean.isEmpty) return null;
    for (final customer in _store
        .readAll(Boxes.customers)
        .map(Customer.fromMap)) {
      if (customer.phone.trim() != clean) continue;
      // مع نطاق دكان: الجوال نفسه قد يوجد في دكان آخر؛
      // فيُطابَق زبون هذا الدكان فقط. وبلا نطاق (صفوف قديمة
      // أو وضع محلي) يُطابَق أي زبون بالجوال كما قبل.
      if (shopId != null &&
          shopId.isNotEmpty &&
          customer.shopId.isNotEmpty &&
          customer.shopId != shopId) {
        continue;
      }
      return customer;
    }
    return null;
  }

  /// معرّف دكان الزبون الحالي (من سياق الدكان) لحصر البحث
  /// بالجوال داخل دكانه؛ null بلا رمز محفوظ.
  String? _currentShopId() {
    try {
      return ShopContext.instance.customerShopId;
    } catch (_) {
      return null;
    }
  }

  /// تسجيل زبون جديد بنفسه (المرحلة 7): الاسم + رقم الجوال +
  /// PIN من ٦ أحرف يختاره الزبون ويُحفظ محلياً فقط على جهازه
  /// (PBKDF2)؛ ويدخل مباشرة بعد التسجيل.
  /// الصف يُدفع إلى Supabase بدون تجزئة PIN أبداً (يستثنيها
  /// sanitizeRowForSync، وسياسة الإدخال المجهول في ترحيل 0004
  /// ترفض أي صف يحمل قيماً فيهما).
  /// قيد: منع تكرار رقم الجوال داخل الدكان نفسه — فحص محلي على
  /// هذا الجهاز أولاً، ويؤكده قيد فريد (shop_id, phone) في
  /// قاعدة البيانات بعد تطبيق ترحيل 0007 (المرحلة 9)؛ فإن
  /// تجاوز التسجيل الفحص المحلي (مثلاً من جهازين معاً) رفض
  /// الخادم الإدخال، وتُسقَط العملية من طابور المزامنة ويبقى
  /// الصف محلياً فقط (انظر SyncService).
  /// (المرحلة 8) الزبون يُربط بدكانه: [shopId] معرّف الدكان
  /// من رمزه (يُحلّ من سياق الدكان إن لم يُمرَّر)، ومنع
  /// التكرار والبحث بالجوال داخل الدكان نفسه فقط — فالجوال
  /// نفسه في دكان آخر زبون مختلف.
  Future<CustomerRegistrationResult> registerSelf({
    required String name,
    required String phone,
    required String pin,
    String? shopId,
  }) async {
    final cleanName = name.trim();
    final cleanPhone = phone.trim();
    if (cleanName.isEmpty) {
      return const CustomerRegistrationResult.error('أدخل اسمك');
    }
    if (cleanPhone.isEmpty) {
      return const CustomerRegistrationResult.error('أدخل رقم الجوال');
    }
    if (pin.length < 6) {
      return const CustomerRegistrationResult.error(
        'كلمة المرور ٦ أحرف على الأقل',
      );
    }
    final resolvedShopId =
        shopId ?? _currentShopId() ?? await _resolveCurrentShopId();
    if (_findByPhone(cleanPhone, shopId: resolvedShopId) != null) {
      return const CustomerRegistrationResult.error(
        'هذا الجوال مسجّل في دكانك أصلاً — سجّل دخولك به',
      );
    }
    final salt = newSalt();
    final customer = Customer(
      id: _store.newId(),
      name: cleanName,
      phone: cleanPhone,
      pinHash: hashPin(pin, salt),
      pinSalt: salt,
      // غير موافق عليه بعد: ينتظر موافقة المالك من جهازه
      // (ترحيل 0005) — فلا يتصفح ولا يطلب قبلها.
      isApproved: false,
      shopId: resolvedShopId ?? '',
    );
    await _store.customers.put(customer.id, customer.toMap());
    await _sync.recordAndTry(Boxes.customers, customer.id, 'upsert');
    currentCustomer.value = customer;
    await _saveCustomerSession(customer);
    return CustomerRegistrationResult.ok(customer);
  }

  /// يحلّ رمز الدكان المحفوظ إلى معرّفه عبر الخادم؛ null بلا
  /// رمز أو عند فشل الحل (ومنها قبل تطبيق ترحيل 0006 حياً).
  Future<String?> _resolveCurrentShopId() async {
    try {
      final code = ShopContext.instance.shopCode;
      if (code == null || code.isEmpty) return null;
      return await ShopContext.instance.resolveShopId(code);
    } catch (_) {
      return null;
    }
  }

  /// يضع المالك كلمة مرور طلب لزبون (أو يغيّرها). كلمة المرور
  /// ٦ أحرف على الأقل؛ ويعيد سجل الزبون المحدَّث.
  Future<Customer> setPin(Customer customer, String pin) async {
    if (pin.length < 6) {
      throw ArgumentError('كلمة المرور ٦ أحرف على الأقل');
    }
    final salt = newSalt();
    final updated = customer.copyWith(
      pinHash: hashPin(pin, salt),
      pinSalt: salt,
    );
    await _store.customers.put(updated.id, updated.toMap());
    await _sync.recordAndTry(Boxes.customers, updated.id, 'upsert');
    await AuditLog.instance.logPinChanged(updated.id);
    if (currentCustomer.value?.id == updated.id) {
      currentCustomer.value = updated;
    }
    return updated;
  }

  /// يزيل كلمة مرور الطلب (يعود الزبون زبون دفتر فقط بلا حساب دخول).
  Future<Customer> clearPin(Customer customer) async {
    final updated = customer.copyWith(pinHash: '', pinSalt: '');
    await _store.customers.put(updated.id, updated.toMap());
    await _sync.recordAndTry(Boxes.customers, updated.id, 'upsert');
    await AuditLog.instance.logPinCleared(updated.id);
    return updated;
  }

  /// يفعّل/يعطّل حساب زبون (المعطّل لا يستطيع الدخول).
  Future<Customer> setActive(Customer customer, bool active) async {
    final updated = customer.copyWith(isActive: active);
    await _store.customers.put(updated.id, updated.toMap());
    await _sync.recordAndTry(Boxes.customers, updated.id, 'upsert');
    if (!active && currentCustomer.value?.id == updated.id) {
      await signOut();
    }
    return updated;
  }

  /// دخول الزبون برقم الجوال وكلمة المرور.
  /// رسالة الخطأ موحّدة («بيانات الدخول غير صحيحة») بلا تمييز
  /// بين رقم غير موجود وكلمة مرور خاطئة، وبعد ٥ محاولات
  /// فاشلة متتالية يُقفل الحساب ١٥ دقيقة.
  Future<CustomerAuthResult> signIn({
    required String phone,
    required String pin,
  }) async {
    final cleanPhone = phone.trim();
    if (cleanPhone.isEmpty || pin.isEmpty) {
      return const CustomerAuthResult.error('أدخل رقم الجوال وكلمة المرور');
    }
    final locked = _lockout.lockedMessage('customer', cleanPhone);
    if (locked != null) {
      return CustomerAuthResult.error(locked);
    }
    // الدخول داخل دكان الزبون الحالي (من رمزه) عند وجوده.
    final found = _findByPhone(cleanPhone, shopId: _currentShopId());
    if (found == null) {
      _lockout.recordFailure('customer', cleanPhone);
      await AuditLog.instance.logFailedSignIn(
        event: AuditEvent.customerSignInFailed,
        identifier: cleanPhone,
      );
      return const CustomerAuthResult.error('بيانات الدخول غير صحيحة');
    }
    if (!found.isActive) {
      return const CustomerAuthResult.error(
        'هذا الحساب معطّل — راجع صاحب الدكان',
      );
    }
    if (!found.hasAccount) {
      return const CustomerAuthResult.error(
        'هذا الزبون بلا حساب دخول — اطلب من صاحب الدكان تعيين كلمة مرور',
      );
    }
    if (!verifyPin(found, pin)) {
      _lockout.recordFailure('customer', cleanPhone);
      await AuditLog.instance.logFailedSignIn(
        event: AuditEvent.customerSignInFailed,
        identifier: cleanPhone,
      );
      return const CustomerAuthResult.error('بيانات الدخول غير صحيحة');
    }
    // ترحيل آمن: كلمة مرور مخزّنة بالصيغة القديمة (SHA-256 لمرة
    // واحدة) تُعاد تجزئتها بـ PBKDF2 فور أول دخول ناجح بها،
    // مع الإبقاء على كلمة المرور نفسها حتى لو كانت أقصر من الحد
    // الأدنى الحالي (يغيّرها المالك لاحقاً من شاشة الزبون).
    if (isLegacyHash(found.pinHash)) {
      final salt = newSalt();
      final migrated = found.copyWith(
        pinHash: hashPin(pin, salt),
        pinSalt: salt,
      );
      await _store.customers.put(migrated.id, migrated.toMap());
      await _sync.recordAndTry(Boxes.customers, migrated.id, 'upsert');
      currentCustomer.value = migrated;
      await _saveCustomerSession(migrated);
      _lockout.recordSuccess('customer', cleanPhone);
      return CustomerAuthResult.ok(migrated);
    }
    _lockout.recordSuccess('customer', cleanPhone);
    currentCustomer.value = found;
    await _saveCustomerSession(found);
    return CustomerAuthResult.ok(found);
  }

  /// يحفظ جلسة الزبون مع وقت الحفظ؛ صالحة 30 يوماً من آخر
  /// دخول ناجح (انظر init).
  Future<void> _saveCustomerSession(Customer customer) async {
    await _store.session.put('customer', {
      'customer': customer.toMap(),
      'saved_at_ms':
          (clockOverride?.call() ?? DateTime.now()).millisecondsSinceEpoch,
    });
  }

  /// يقرأ جلسة الزبون المحفوظة؛ null إن لم توجد أو انتهت
  /// (30 يوماً) أو كانت بصيغة قديمة بلا وقت حفظ.
  Customer? _loadCustomerSession() {
    final raw = _store.session.get('customer');
    if (raw == null) return null;
    final map = Map<String, dynamic>.from(raw as Map);
    final savedAtMs = map['saved_at_ms'] as int?;
    final customerMap = map['customer'] as Map?;
    if (savedAtMs == null || customerMap == null) return null;
    final savedAt = DateTime.fromMillisecondsSinceEpoch(savedAtMs);
    final now = clockOverride?.call() ?? DateTime.now();
    if (now.difference(savedAt) > localSessionValidity) return null;
    return Customer.fromMap(Map<String, dynamic>.from(customerMap));
  }

  /// يعيد قراءة الزبون الحالي من الصندوق المحلي (بعد تحديث
  /// خارجي لحالته، مثل موافقة المالك على انضمامه) ويحدّث
  /// الإشعار والجلسة المحفوظة.
  /// بلا تغيير لا يكتب شيئاً: كتابة Hive غير المتزامنة لا تكتمل
  /// أبداً داخل منطقة FakeAsync في اختبارات الواجهة فتعلّقها.
  Future<void> refreshCurrentCustomer() async {
    final current = currentCustomer.value;
    if (current == null) return;
    final fresh = _findById(current.id);
    if (fresh == null) return;
    if (fresh.isApproved == current.isApproved &&
        fresh.isActive == current.isActive &&
        fresh.shopId == current.shopId &&
        fresh.pinHash == current.pinHash &&
        fresh.name == current.name &&
        fresh.phone == current.phone) {
      return;
    }
    currentCustomer.value = fresh;
    await _saveCustomerSession(fresh);
  }

  /// تسجيل خروج الزبون (يمسح جلسة الزبون فقط).
  Future<void> signOut() async {
    await _store.session.delete('customer');
    currentCustomer.value = null;
  }

  /// يستعيد جلسة الزبون الأخيرة عند بدء التطبيق
  /// (يفتح التطبيق أوفلاين بحسابه الأخير).
  /// الجلسة صالحة 30 يوماً من آخر دخول ناجح فقط.
  Future<void> init() async {
    final saved = _loadCustomerSession();
    if (saved == null) return;
    final current = _findById(saved.id);
    if (current != null && current.isActive && current.hasAccount) {
      currentCustomer.value = current;
    }
  }
}
