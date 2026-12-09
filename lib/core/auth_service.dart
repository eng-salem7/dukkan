// خدمة المصادقة والحسابات — وضعان:
// - Supabase: دخول عبر Supabase Auth وملفات من جدول profiles.
// - محلي (بلا إعداد Supabase): حسابات محلية في Hive بكلمات مرور مجزّأة.
// الجلسة محفوظة محلياً، فيفتح التطبيق أوفلاين بحسابه الأخير.
// تبديل المستخدم أوفلاين في وضع Supabase ممنوع برسالة واضحة،
// لأن التحقق من كلمة المرور يحتاج إنترنت؛ أما الوضع المحلي فيتحقق أوفلاين.

import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'audit_log.dart';
import 'local_auth_store.dart';
import 'local_store.dart';
import 'login_lockout.dart';
import 'shop_context.dart';
import 'supabase_config.dart';
import 'users.dart';

/// وضع المصادقة الحالي.
enum AuthMode { local, supabase }

/// نتيجة عملية مصادقة: مستخدم عند النجاح أو رسالة خطأ عربية.
class AuthResult {
  const AuthResult.ok(this.user) : error = null;
  const AuthResult.error(this.error) : user = null;
  final AppUser? user;
  final String? error;
  bool get isOk => error == null;
}

class AuthService {
  AuthService._();

  static final AuthService instance = AuthService._();

  /// للاختبارات: حقن فاحص اتصال بديل.
  Future<bool> Function()? onlineCheckOverride;

  /// للاختبارات: تثبيت وضع المصادقة بدل قراءة إعداد Supabase.
  AuthMode? modeOverride;

  /// للاختبارات: ساعة بديلة لعدّاد قفل محاولات الدخول.
  DateTime Function()? clockOverride;

  /// للاختبارات: بديل لدخول Supabase يعيد معرّف مستخدم Auth
  /// (أو يرمي AuthException) بدل الاتصال الحقيقي.
  Future<String?> Function(String email, String password)?
      supabaseSignInOverride;

  /// للاختبارات: بديل لتسجيل صاحب دكان جديد في Supabase
  /// يعيد معرّف مستخدم Auth (أو null عند الفشل).
  Future<String?> Function(String email, String password)?
      supabaseSignUpOverride;

  /// للاختبارات: بديل لجلب معرّف دكان المالك (my_shop_id):
  /// يعيد المعرّف أو null (دكان غير معتمد بعد).
  Future<String?> Function()? myShopIdFetcherOverride;

  /// للاختبارات: بديل لإرسال رمز إعادة تعيين كلمة المرور.
  Future<void> Function(String email)? supabaseOtpSendOverride;

  /// للاختبارات: بديل للتحقق من رمز إعادة تعيين كلمة المرور.
  Future<void> Function(String email, String token)?
      supabaseOtpVerifyOverride;

  /// للاختبارات: بديل لتحديث كلمة المرور بعد التحقق من الرمز.
  Future<void> Function(String password)? supabaseUpdatePasswordOverride;

  /// للاختبارات: بديل لجلب ملف المالك من جدول profiles.
  Future<AppUser?> Function(String id)? fetchProfileOverride;

  LoginLockout get _lockout => LoginLockout(
        LocalStore.instance.session,
        now: clockOverride,
      );

  final ValueNotifier<AppUser?> currentUser = ValueNotifier<AppUser?>(null);
  final LocalAuthStore _localAuth = LocalAuthStore();

  AuthMode get mode =>
      modeOverride ??
      (SupabaseConfig.isConfigured ? AuthMode.supabase : AuthMode.local);

  bool get isSignedIn => currentUser.value != null;

  AppUser? get user => currentUser.value;

  /// معرّف الدكان الذي تنتمي إليه سجلات المستخدم الحالي
  /// (يُستخدم لختم owner_id عند المزامنة).
  String? get shopOwnerId => user?.shopOwnerId;

  SupabaseClient? get _client =>
      SupabaseConfig.isConfigured ? Supabase.instance.client : null;

  /// هل يوجد اتصال بالإنترنت؟ (فحص DNS قصير بمهلة 3 ثوانٍ).
  Future<bool> get isOnline async {
    if (onlineCheckOverride != null) {
      return onlineCheckOverride!();
    }
    try {
      final host = SupabaseConfig.isConfigured
          ? Uri.parse(SupabaseConfig.url).host
          : 'example.com';
      final result = await InternetAddress.lookup(host)
          .timeout(const Duration(seconds: 3));
      return result.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// يستعيد الجلسة الأخيرة عند بدء التطبيق.
  Future<void> init() async {
    if (mode == AuthMode.local) {
      final saved = _localAuth.loadSession(now: clockOverride?.call());
      if (saved != null && saved.isActive) {
        currentUser.value = saved;
      }
      return;
    }
    final session = _client?.auth.currentSession;
    if (session == null) {
      return;
    }
    if (await isOnline) {
      final profile = await _fetchProfile(session.user.id);
      if (profile != null && profile.isActive) {
        currentUser.value = profile;
        await _localAuth.saveSession(profile, now: clockOverride?.call());
        // دكان المالك المعتمد (ترحيل 0006) لختم الصفوف عند
        // المزامنة؛ وبلا دكان معتمد (بانتظار موافقة سالم) تُرفض
        // الجلسة المستعادة كما في signIn. وقبل تطبيق 0006
        // حياً (الدالة غير موجودة) تبقى الجلسة كما هي.
        final shop = await _fetchMyShopId();
        if (shop.shopId != null && shop.shopId!.isNotEmpty) {
          await _saveOwnerShopId(shop.shopId!);
        } else if (shop.checked && !profile.isAdmin) {
          await _client?.auth.signOut();
          await _localAuth.clearSession();
          currentUser.value = null;
        }
      } else {
        await _client?.auth.signOut();
        await _localAuth.clearSession();
      }
    } else {
      // أوفلاين: افتح بالملف المحفوظ إن كان لنفس المستخدم.
      final cached = _localAuth.loadSession(now: clockOverride?.call());
      if (cached != null &&
          cached.id == session.user.id &&
          cached.isActive) {
        currentUser.value = cached;
      }
    }
  }

  /// يجلب معرّف دكان المالك المعتمد من الخادم (my_shop_id،
  /// ترحيل 0006). يعيد (المعرّف، هل تم الفحص فعلاً): فحص
  /// مكتمل بلا معرّف يعني دكاناً غير معتمد بعد؛ أما فحص لم
  /// يتم (بلا ربط، أو فشل الاستدعاء ومنها قبل تطبيق 0006)
  /// فيعني «غير معلوم» لا «بلا دكان» — فيُسمح بالدخول
  /// بالمسار القديم حتى يُطبَّق الترحيل.
  Future<({String? shopId, bool checked})> _fetchMyShopId() async {
    if (myShopIdFetcherOverride != null) {
      try {
        return (shopId: await myShopIdFetcherOverride!(), checked: true);
      } catch (_) {
        return (shopId: null, checked: false);
      }
    }
    final client = _client;
    if (client == null) return (shopId: null, checked: false);
    try {
      final result = await client.rpc('my_shop_id');
      final id = result as String?;
      return (shopId: id, checked: true);
    } catch (_) {
      return (shopId: null, checked: false);
    }
  }

  /// يحفظ معرّف دكان المالك محلياً (لختم الصفوف عند المزامنة)؛
  /// لا يرمي أبداً (الجلسة قد لا تكون مفتوحة في الاختبارات).
  Future<void> _saveOwnerShopId(String shopId) async {
    try {
      await ShopContext.instance.saveOwnerShopId(shopId);
    } catch (_) {
      // تجاهل: الختم يُعاد حسابه من سياق الدكان عند الحاجة.
    }
  }

  /// يجلب ملف المالك من جدول profiles؛ null إن لم يوجد ملف.
  /// لا يُنشأ ملف مالك هنا أبداً: حساب المالك يُنشأ من لوحة
  /// تحكم Supabase فقط (انظر docs/phase-1.md)، فحساب Auth بلا
  /// ملف يُرفض عند الدخول برسالة واضحة.
  Future<AppUser?> _fetchProfile(String id) async {
    if (fetchProfileOverride != null) {
      return fetchProfileOverride!(id);
    }
    try {
      final res = await _client!
          .from('profiles')
          .select()
          .eq('id', id)
          .maybeSingle();
      if (res == null) return null;
      return AppUser.fromMap(Map<String, dynamic>.from(res as Map));
    } catch (_) {
      return null;
    }
  }

  /// تسجيل الدخول بالبريد وكلمة المرور.
  /// رسالة الخطأ موحّدة («بيانات الدخول غير صحيحة») بلا تمييز
  /// بين بريد غير موجود وكلمة مرور خاطئة، وبعد ٥ محاولات
  /// فاشلة متتالية يُقفل الحساب ١٥ دقيقة.
  Future<AuthResult> signIn({
    required String email,
    required String password,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty || password.isEmpty) {
      return const AuthResult.error('أدخل البريد الإلكتروني وكلمة المرور');
    }
    final locked = _lockout.lockedMessage('owner', cleanEmail);
    if (locked != null) {
      return AuthResult.error(locked);
    }
    if (mode == AuthMode.local) {
      final record = _localAuth.findByEmail(cleanEmail);
      if (record == null) {
        _lockout.recordFailure('owner', cleanEmail);
        await AuditLog.instance.logFailedSignIn(
          event: AuditEvent.ownerSignInFailed,
          identifier: cleanEmail,
        );
        return const AuthResult.error('بيانات الدخول غير صحيحة');
      }
      if (!record.user.isActive) {
        return const AuthResult.error('الحساب معطّل — راجع مالك الدكان');
      }
      if (!_localAuth.verifyPassword(record, password)) {
        _lockout.recordFailure('owner', cleanEmail);
        await AuditLog.instance.logFailedSignIn(
          event: AuditEvent.ownerSignInFailed,
          identifier: cleanEmail,
        );
        return const AuthResult.error('بيانات الدخول غير صحيحة');
      }
      // ترحيل آمن: كلمة مرور مخزّنة بالصيغة القديمة (SHA-256 لمرة
      // واحدة) تُعاد تجزئتها بـ PBKDF2 فور أول دخول ناجح بها.
      if (LocalAuthStore.isLegacyHash(record.passwordHash)) {
        await _localAuth.updatePassword(record.user.id, password);
      }
      _lockout.recordSuccess('owner', cleanEmail);
      currentUser.value = record.user;
      await _localAuth.saveSession(record.user, now: clockOverride?.call());
      return AuthResult.ok(record.user);
    }
    if (!await isOnline) {
      return const AuthResult.error(
        'لا يوجد اتصال بالإنترنت — لا يمكن تسجيل الدخول دون اتصال',
      );
    }
    try {
      final String? authUserId;
      if (supabaseSignInOverride != null) {
        authUserId = await supabaseSignInOverride!(cleanEmail, password);
      } else {
        final res = await _client!.auth.signInWithPassword(
          email: cleanEmail,
          password: password,
        );
        authUserId = res.user?.id;
      }
      if (authUserId == null) {
        return const AuthResult.error('تعذّر تسجيل الدخول');
      }
      final profile = await _fetchProfile(authUserId);
      if (profile == null) {
        await _client?.auth.signOut();
        return const AuthResult.error(
          'لا يوجد ملف مالك لهذا الحساب — أنشئ حساب المالك من لوحة '
          'تحكم Supabase',
        );
      }
      if (!profile.isActive) {
        await _client?.auth.signOut();
        return const AuthResult.error('الحساب معطّل — راجع مالك الدكان');
      }
      // دكان المالك المعتمد (ترحيل 0006): بلا دكان معتمد بعد
      // (بانتظار موافقة سالم) يُرفض الدخول برسالة واضحة —
      // إلا مدير المنصة (سالم) فيدخل دائماً. وقبل تطبيق 0006
      // حياً (الدالة غير موجودة) يُسمح بالدخول كما قبل.
      final shop = await _fetchMyShopId();
      if (shop.shopId != null && shop.shopId!.isNotEmpty) {
        await _saveOwnerShopId(shop.shopId!);
      } else if (shop.checked && !profile.isAdmin) {
        await _client?.auth.signOut();
        return const AuthResult.error(
          'دكانك لم يُعتمد بعد — بانتظار موافقة سالم (مدير المنصة)',
        );
      }
      _lockout.recordSuccess('owner', cleanEmail);
      currentUser.value = profile;
      await _localAuth.saveSession(profile, now: clockOverride?.call());
      return AuthResult.ok(profile);
    } on AuthException catch (e) {
      _lockout.recordFailure('owner', cleanEmail);
      await AuditLog.instance.logFailedSignIn(
        event: AuditEvent.ownerSignInFailed,
        identifier: cleanEmail,
      );
      return AuthResult.error(_translateAuthError(e.message));
    } catch (_) {
      return const AuthResult.error(
        'تعذّر تسجيل الدخول — تحقق من الاتصال وحاول مجدداً',
      );
    }
  }

  /// تسجيل صاحب دكان جديد بنفسه (المرحلة 8 — ترحيل 0006):
  /// بريده وكلمة مروره عبر Supabase Auth (signUp). ملف المالك
  /// يُنشأ تلقائياً بمحفّز handle_new_user في الخادم، فلا
  /// يحتاج لوحة التحكم. لا يضبط currentUser ولا يحفظ جلسة
  /// محلية: بعد التسجيل ينشئ طلب دكان من شاشة الدخول
  /// (ShopService.requestShop) ويبقى بانتظار موافقة سالم؛
  /// والدخول العادي (signIn) مرفوض حتى اعتماد دكانه.
  /// يتطلب تفعيل «Allow new users to sign up» في لوحة تحكم
  /// Supabase (انظر docs/phase-8-multi-shop.md)؛ وإن كان
  /// تأكيد البريد مفعّلاً يعيد رسالة تأكيد البريد بدل إنشاء
  /// الحساب الكامل.
  Future<AuthResult> signUpOwner({
    required String email,
    required String password,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty || password.isEmpty) {
      return const AuthResult.error('أدخل البريد الإلكتروني وكلمة المرور');
    }
    if (password.length < 6) {
      return const AuthResult.error('كلمة المرور من ٦ أحرف على الأقل');
    }
    if (mode != AuthMode.supabase) {
      return const AuthResult.error(
        'تسجيل صاحب دكان جديد يحتاج ربط Supabase — اربط التطبيق '
        'أولاً ثم أعد المحاولة',
      );
    }
    if (!await isOnline) {
      return const AuthResult.error(
        'لا يوجد اتصال بالإنترنت — لا يمكن التسجيل دون اتصال',
      );
    }
    try {
      final String? authUserId;
      if (supabaseSignUpOverride != null) {
        authUserId = await supabaseSignUpOverride!(cleanEmail, password);
      } else {
        final res = await _client!.auth.signUp(
          email: cleanEmail,
          password: password,
        );
        if (res.session == null) {
          return const AuthResult.error(
            'أُرسلت رسالة تأكيد إلى بريدك — أكّد بريدك من الرسالة '
            'ثم سجّل دخولك',
          );
        }
        authUserId = res.user?.id;
      }
      if (authUserId == null) {
        return const AuthResult.error('تعذّر إنشاء الحساب — حاول مجدداً');
      }
      final profile = await _fetchProfile(authUserId);
      if (profile == null) {
        await _client?.auth.signOut();
        return const AuthResult.error(
          'لا يوجد ملف مالك لهذا الحساب — طبّق ترحيل 0006 من لوحة '
          'تحكم Supabase (محفّز إنشاء الملف) ثم أعد المحاولة',
        );
      }
      if (!profile.isActive) {
        await _client?.auth.signOut();
        return const AuthResult.error('الحساب معطّل — راجع مالك الدكان');
      }
      // الحساب جاهز؛ والدخول الفعلي يتم من signIn بعد اعتماد
      // الدكان (انظر أعلاه). لا currentUser هنا حتى لا تدخل
      // البوابة إلى التطبيق قبل إرسال طلب الدكان.
      _lockout.recordSuccess('owner', cleanEmail);
      return AuthResult.ok(profile);
    } on AuthException catch (e) {
      _lockout.recordFailure('owner', cleanEmail);
      await AuditLog.instance.logFailedSignIn(
        event: AuditEvent.ownerSignInFailed,
        identifier: cleanEmail,
      );
      return AuthResult.error(_translateAuthError(e.message));
    } catch (_) {
      return const AuthResult.error(
        'تعذّر إنشاء الحساب — تحقق من الاتصال وحاول مجدداً',
      );
    }
  }

  /// تسجيل الخروج. في وضع Supabase يمنع أوفلاين برسالة واضحة،
  /// لأن إعادة الدخول بعدها تحتاج إنترنت.
  Future<AuthResult> signOut() async {
    if (!isSignedIn) {
      return const AuthResult.error('لا يوجد مستخدم مسجّل');
    }
    if (mode == AuthMode.supabase && !await isOnline) {
      return const AuthResult.error(
        'لا يمكن تسجيل الخروج دون إنترنت — ستفقد الجلسة ولا يمكن '
        'الدخول مجدداً حتى عودة الاتصال',
      );
    }
    if (mode == AuthMode.supabase) {
      try {
        await _client?.auth.signOut();
      } catch (_) {
        // تجاهل خطأ الخروج من الخادم؛ الجلسة المحلية تُمسح دائماً.
      }
    }
    await _localAuth.clearSession();
    currentUser.value = null;
    try {
      await ShopContext.instance.clearOwnerShopId();
    } catch (_) {
      // تجاهل: معرّف الدكان يُعاد حفظه عند الدخول التالي.
    }
    return const AuthResult.ok(null);
  }

  /// إرسال رابط استعادة كلمة المرور إلى البريد (وضع Supabase فقط).
  /// ملاحظة: لا يُرسل رابط خارجي أبداً — رابط localhost القديم كان
  /// يفشل بـ ERR_CONNECTION_REFUSED لأنه لا توجد صفحة ويب للمتجر.
  /// في وضع Supabase يُرسل بدلاً منه رمز تحقق من ٦ أرقام يُدخل
  /// داخل التطبيق (انظر sendPasswordResetOtp).
  Future<AuthResult> sendPasswordReset(String email) async {
    if (mode == AuthMode.local) {
      return const AuthResult.error(
        'الوضع المحلي بلا استعادة بالبريد — لإعادة تعيين الحساب '
        'المحلي امسح بيانات التطبيق من إعدادات جهازك (الإعدادات ← '
        'التطبيقات ← دكان ← التخزين ← مسح البيانات)، ثم أنشئ حساب '
        'مالك جديداً عند فتح التطبيق. تنبيه: مسح بيانات التطبيق '
        'يحذف كل بيانات الدكان المحفوظة على هذا الجهاز.',
      );
    }
    return sendPasswordResetOtp(email);
  }

  /// إرسال رمز تحقق من ٦ أرقام إلى بريد المالك لإعادة تعيين كلمة
  /// المرور (وضع Supabase فقط). الرمز يصل بالإيميل ويُدخل داخل
  /// التطبيق — بلا أي رابط خارجي.
  /// الرسالة موحّدة: بريد غير مسجّل يعيد نجاحاً ظاهرياً ولا يكشف
  /// وجود الحساب، والرمز عندها لا يصل أصلاً.
  Future<AuthResult> sendPasswordResetOtp(String email) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty) {
      return const AuthResult.error('أدخل البريد الإلكتروني أولاً');
    }
    if (mode == AuthMode.local) {
      return const AuthResult.error(
        'الوضع المحلي بلا استعادة بالبريد — لإعادة تعيين الحساب '
        'المحلي امسح بيانات التطبيق من إعدادات جهازك (الإعدادات ← '
        'التطبيقات ← دكان ← التخزين ← مسح البيانات)، ثم أنشئ حساب '
        'مالك جديداً عند فتح التطبيق. تنبيه: مسح بيانات التطبيق '
        'يحذف كل بيانات الدكان المحفوظة على هذا الجهاز.',
      );
    }
    if (!await isOnline) {
      return const AuthResult.error(
        'لا يوجد اتصال بالإنترنت — تحقق من الاتصال وحاول مجدداً',
      );
    }
    try {
      if (supabaseOtpSendOverride != null) {
        await supabaseOtpSendOverride!(cleanEmail);
      } else {
        // shouldCreateUser: false حتى لا يُنشأ حساب جديد لمن يجرّب
        // بريداً عشوائياً؛ والبريد غير المسجّل يعيد خطأ نترجمه
        // إلى نجاح ظاهري موحّد أدناه.
        await _client!.auth.signInWithOtp(
          email: cleanEmail,
          shouldCreateUser: false,
        );
      }
      return const AuthResult.ok(null);
    } on AuthException catch (e) {
      if (_isUnknownEmailError(e.message)) {
        return const AuthResult.ok(null);
      }
      return AuthResult.error(_translateAuthError(e.message));
    } catch (_) {
      return const AuthResult.error(
        'تعذّر إرسال الرمز — تحقق من الاتصال وحاول مجدداً',
      );
    }
  }

  /// التحقق من رمز إعادة تعيين كلمة المرور (٦ أرقام). عند النجاح
  /// تُنشأ جلسة مؤقتة تسمح بتحديث كلمة المرور، ولا تُسجَّل دخولاً
  /// في التطبيق (currentUser لا يتغير).
  Future<AuthResult> verifyPasswordResetOtp({
    required String email,
    required String token,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    final cleanToken = token.trim();
    if (cleanEmail.isEmpty || cleanToken.isEmpty) {
      return const AuthResult.error('أدخل البريد الإلكتروني ورمز التحقق');
    }
    if (cleanToken.length != 6 || int.tryParse(cleanToken) == null) {
      return const AuthResult.error('رمز التحقق من ٦ أرقام');
    }
    if (mode == AuthMode.local) {
      return const AuthResult.error(
        'الوضع المحلي بلا استعادة بالبريد — لإعادة تعيين الحساب '
        'المحلي امسح بيانات التطبيق من إعدادات جهازك (الإعدادات ← '
        'التطبيقات ← دكان ← التخزين ← مسح البيانات)، ثم أنشئ حساب '
        'مالك جديداً عند فتح التطبيق. تنبيه: مسح بيانات التطبيق '
        'يحذف كل بيانات الدكان المحفوظة على هذا الجهاز.',
      );
    }
    if (!await isOnline) {
      return const AuthResult.error(
        'لا يوجد اتصال بالإنترنت — تحقق من الاتصال وحاول مجدداً',
      );
    }
    try {
      if (supabaseOtpVerifyOverride != null) {
        await supabaseOtpVerifyOverride!(cleanEmail, cleanToken);
      } else {
        await _client!.auth.verifyOTP(
          email: cleanEmail,
          token: cleanToken,
          type: OtpType.email,
        );
      }
      return const AuthResult.ok(null);
    } on AuthException catch (e) {
      return AuthResult.error(_translateAuthError(e.message));
    } catch (_) {
      return const AuthResult.error(
        'تعذّر التحقق من الرمز — تحقق من الاتصال وحاول مجدداً',
      );
    }
  }

  /// تعيين كلمة المرور الجديدة بعد التحقق من الرمز. تُنهي جلسة
  /// الاسترداد المؤقتة بعد النجاح، فيعود المستخدم لشاشة الدخول
  /// ويدخل بكلمة المرور الجديدة.
  Future<AuthResult> updatePasswordAfterReset({
    required String newPassword,
    required String confirmPassword,
  }) async {
    if (newPassword.length < 6) {
      return const AuthResult.error('كلمة المرور من ٦ أحرف على الأقل');
    }
    if (newPassword != confirmPassword) {
      return const AuthResult.error('كلمتا المرور غير متطابقتين');
    }
    if (mode == AuthMode.local) {
      return const AuthResult.error(
        'الوضع المحلي بلا استعادة بالبريد — لإعادة تعيين الحساب '
        'المحلي امسح بيانات التطبيق من إعدادات جهازك (الإعدادات ← '
        'التطبيقات ← دكان ← التخزين ← مسح البيانات)، ثم أنشئ حساب '
        'مالك جديداً عند فتح التطبيق. تنبيه: مسح بيانات التطبيق '
        'يحذف كل بيانات الدكان المحفوظة على هذا الجهاز.',
      );
    }
    if (!await isOnline) {
      return const AuthResult.error(
        'لا يوجد اتصال بالإنترنت — تحقق من الاتصال وحاول مجدداً',
      );
    }
    try {
      if (supabaseUpdatePasswordOverride != null) {
        await supabaseUpdatePasswordOverride!(newPassword);
      } else {
        await _client!.auth.updateUser(
          UserAttributes(password: newPassword),
        );
      }
      try {
        await _client?.auth.signOut();
      } catch (_) {
        // تجاهل خطأ الخروج؛ كلمة المرور تغيّرت فعلاً.
      }
      return const AuthResult.ok(null);
    } on AuthException catch (e) {
      return AuthResult.error(_translateAuthError(e.message));
    } catch (_) {
      return const AuthResult.error(
        'تعذّر تغيير كلمة المرور — تحقق من الاتصال وحاول مجدداً',
      );
    }
  }

  /// هل خطأ Supabase يعني بريداً غير مسجّل؟ (يُترجم إلى نجاح
  /// ظاهري موحّد حتى لا يكشف وجود الحساب).
  bool _isUnknownEmailError(String message) {
    final lower = message.toLowerCase();
    return lower.contains('user not found') ||
        lower.contains('no user') ||
        lower.contains('user does not exist');
  }

  /// يترجم رسائل خطأ Supabase الشائعة إلى عربية واضحة.
  String _translateAuthError(String message) {
    final lower = message.toLowerCase();
    if (lower.contains('invalid login credentials')) {
      return 'بيانات الدخول غير صحيحة';
    }
    if (lower.contains('user already registered')) {
      return 'يوجد حساب بهذا البريد بالفعل';
    }
    if (lower.contains('email not confirmed')) {
      return 'البريد غير مؤكد — أكّد بريدك من الرسالة المرسلة إليك';
    }
    if (lower.contains('password should be')) {
      return 'كلمة المرور ضعيفة — استخدم ٦ أحرف على الأقل';
    }
    if (lower.contains('token has expired') ||
        lower.contains('expired') ||
        lower.contains('invalid token') ||
        lower.contains('token is invalid') ||
        lower.contains('otp expired')) {
      return 'الرمز غير صحيح أو منتهي — تحقق من الرمز أو اطلب رمزاً جديداً';
    }
    if (lower.contains('rate limit') || lower.contains('429')) {
      return 'تجاوزت حد إرسال الرسائل — انتظر قليلاً ثم أعد المحاولة '
          '(رسالتان في الساعة كحد أقصى من خدمة البريد المدمجة)';
    }
    if (lower.contains('auth session missing') ||
        lower.contains('session missing')) {
      return 'انتهت صلاحية الرمز — اطلب رمزاً جديداً';
    }
    return message;
  }
}
