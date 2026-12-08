// اختبارات المصادقة المحلية للمالك (الوضع المحلي بلا Supabase)
// وختم owner_id عند المزامنة.
// في الاختبارات لا تُمرَّر --dart-define فيكون الوضع محلياً دائماً.
// الدكان له مالك واحد؛ فلا أدوار ولا إدارة موظفين هنا.

import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dukkan/core/auth_service.dart';
import 'package:dukkan/core/local_auth_store.dart';
import 'package:dukkan/core/local_store.dart';
import 'package:dukkan/core/sync_service.dart';
import 'package:dukkan/core/users.dart';
import 'package:flutter_test/flutter_test.dart';
import 'test_helpers.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await initTestStore();
    AuthService.instance.currentUser.value = null;
    AuthService.instance.onlineCheckOverride = null;
    AuthService.instance.modeOverride = null;
    AuthService.instance.clockOverride = null;
    AuthService.instance.supabaseSignInOverride = null;
    AuthService.instance.fetchProfileOverride = null;
  });

  tearDown(() async {
    AuthService.instance.currentUser.value = null;
    AuthService.instance.onlineCheckOverride = null;
    AuthService.instance.modeOverride = null;
    AuthService.instance.clockOverride = null;
    AuthService.instance.supabaseSignInOverride = null;
    AuthService.instance.fetchProfileOverride = null;
    await disposeTestStore(dir);
  });

  Future<AppUser> signInOwner() async {
    final auth = AuthService.instance;
    final store = LocalAuthStore();
    await store.createUser(
      email: 'owner@dukkan.ye',
      password: 'owner123',
    );
    final result = await auth.signIn(
      email: 'owner@dukkan.ye',
      password: 'owner123',
    );
    expect(result.isOk, isTrue);
    return result.user!;
  }

  group('LocalAuthStore', () {
    test('نفس كلمة المرور لشخصين تعطي تجزئتين مختلفتين (ملح مختلف)', () {
      final hash1 = LocalAuthStore.hashPassword('secret1', 'salt-aaa');
      final hash2 = LocalAuthStore.hashPassword('secret1', 'salt-bbb');
      expect(hash1, isNot(hash2));
      expect(
        LocalAuthStore.hashPassword('secret1', 'salt-aaa'),
        hash1,
      );
    });

    test('التجزئة الجديدة بصيغة PBKDF2 وليست SHA-256 لمرة واحدة', () {
      final hash = LocalAuthStore.hashPassword('secret1', 'salt-aaa');
      expect(hash.startsWith('pbkdf2\$100000\$'), isTrue);
      expect(LocalAuthStore.isLegacyHash(hash), isFalse);
    });

    test('دخول ناجح بكلمة مرور قديمة (SHA-256) يرحّلها إلى PBKDF2',
        () async {
      final store = LocalAuthStore();
      final record = await store.createUser(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      // استبدال التجزئة بالصيغة القديمة كما كانت تُحفظ قبل الإصلاح.
      final salt = LocalAuthStore.newSalt();
      final legacyHash =
          sha256.convert(utf8.encode('$salt:owner123')).toString();
      await LocalStore.instance.appUsers.put(record.user.id, {
        ...record.toMap(),
        'password_hash': legacyHash,
        'password_salt': salt,
      });
      expect(LocalAuthStore.isLegacyHash(legacyHash), isTrue);

      final auth = AuthService.instance;
      final result = await auth.signIn(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      expect(result.isOk, isTrue);
      // التجزئة المخزّنة صارت PBKDF2، وكلمة المرور نفسها ما زالت تعمل.
      final migrated = store.findByEmail('owner@dukkan.ye')!;
      expect(LocalAuthStore.isLegacyHash(migrated.passwordHash), isFalse);
      expect(migrated.passwordHash.startsWith('pbkdf2\$100000\$'), isTrue);
      await auth.signOut();
      final again = await auth.signIn(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      expect(again.isOk, isTrue);
    });

    test('كلمة مرور خاطئة مرفوضة حتى مع تجزئة قديمة (SHA-256)', () async {
      final store = LocalAuthStore();
      final record = await store.createUser(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      final salt = LocalAuthStore.newSalt();
      final legacyHash =
          sha256.convert(utf8.encode('$salt:owner123')).toString();
      await LocalStore.instance.appUsers.put(record.user.id, {
        ...record.toMap(),
        'password_hash': legacyHash,
        'password_salt': salt,
      });
      final auth = AuthService.instance;
      final result = await auth.signIn(
        email: 'owner@dukkan.ye',
        password: 'wrong!',
      );
      expect(result.isOk, isFalse);
      expect(result.error, 'بيانات الدخول غير صحيحة');
      // التجزئة القديمة لم تُرحَّل لأن الدخول لم ينجح.
      expect(
        LocalAuthStore.isLegacyHash(
          store.findByEmail('owner@dukkan.ye')!.passwordHash,
        ),
        isTrue,
      );
    });

    test('إنشاء حساب المالك والتحقق من كلمته', () async {
      final store = LocalAuthStore();
      final record = await store.createUser(
        email: 'Owner@Dukkan.ye',
        password: 'owner123',
      );
      expect(record.user.email, 'owner@dukkan.ye');
      expect(store.verifyPassword(record, 'owner123'), isTrue);
      expect(store.verifyPassword(record, 'wrong'), isFalse);
      expect(store.findByEmail('OWNER@dukkan.ye')?.user.id,
          record.user.id);
    });

    test('البريد المكرر مرفوض', () async {
      final store = LocalAuthStore();
      await store.createUser(
        email: 'a@dukkan.ye',
        password: 'pass123',
      );
      await expectLater(
        store.createUser(
          email: 'A@dukkan.ye',
          password: 'pass123',
        ),
        throwsStateError,
      );
    });
  });

  group('AuthService — الوضع المحلي', () {
    test('دخول المالك بكلمة صحيحة وخروج واستعادة الجلسة', () async {
      final auth = AuthService.instance;
      expect(auth.mode, AuthMode.local);
      final owner = await signInOwner();
      expect(auth.isSignedIn, isTrue);
      expect(owner.email, 'owner@dukkan.ye');
      expect(auth.shopOwnerId, owner.id);

      final signedOut = await auth.signOut();
      expect(signedOut.isOk, isTrue);
      expect(auth.isSignedIn, isFalse);

      // الجلسة المحفوظة تُستعاد عند إعادة التهيئة.
      await auth.signIn(email: 'owner@dukkan.ye', password: 'owner123');
      await auth.init();
      expect(auth.isSignedIn, isTrue);
      expect(auth.user?.email, 'owner@dukkan.ye');
    });

    test('كلمة مرور خاطئة وبريد غير موجود مرفوضان برسالة موحّدة', () async {
      final auth = AuthService.instance;
      await signInOwner();
      await auth.signOut();
      final wrongPass = await auth.signIn(
        email: 'owner@dukkan.ye',
        password: 'wrong!',
      );
      expect(wrongPass.isOk, isFalse);
      expect(wrongPass.error, 'بيانات الدخول غير صحيحة');
      final unknown = await auth.signIn(
        email: 'nobody@dukkan.ye',
        password: 'whatever',
      );
      expect(unknown.isOk, isFalse);
      expect(unknown.error, 'بيانات الدخول غير صحيحة');
      expect(auth.isSignedIn, isFalse);
    });

    test('الحساب المعطّل لا يدخل', () async {
      final auth = AuthService.instance;
      final store = LocalAuthStore();
      final record = await store.createUser(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      await store.updateUser(record.user.copyWith(isActive: false));
      final attempt = await auth.signIn(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      expect(attempt.isOk, isFalse);
      expect(attempt.error, contains('معطّل'));
    });

    test('الجلسة المحلية تنتهي بعد 30 يوماً من آخر دخول ناجح', () async {
      final auth = AuthService.instance;
      var now = DateTime(2026, 12, 8, 12, 0);
      auth.clockOverride = () => now;
      await signInOwner();
      // محاكاة إعادة تشغيل التطبيق بعد 29 يوماً: الجلسة ما زالت صالحة.
      auth.currentUser.value = null;
      now = now.add(const Duration(days: 29));
      await auth.init();
      expect(auth.isSignedIn, isTrue);
      // بعد 31 يوماً من الدخول: الجلسة منتهية ويلزم الدخول مجدداً.
      auth.currentUser.value = null;
      now = now.add(const Duration(days: 2));
      await auth.init();
      expect(auth.isSignedIn, isFalse);
    });

    test('استعادة كلمة المرور في الوضع المحلي مرفوضة برسالة واضحة',
        () async {
      final auth = AuthService.instance;
      final result = await auth.sendPasswordReset('owner@dukkan.ye');
      expect(result.isOk, isFalse);
      expect(result.error, contains('الوضع المحلي'));
    });

    test('لا توجد طريقة برمجية لمسح الحسابات المحلية بلا هوية', () async {
      // أُلغي resetLocalAccounts: استعادة الوضع المحلي تتطلب مسح
      // بيانات التطبيق من إعدادات الجهاز نفسه، والرسالة توجّه لذلك.
      final auth = AuthService.instance;
      await signInOwner();
      final result = await auth.sendPasswordReset('owner@dukkan.ye');
      expect(result.isOk, isFalse);
      expect(result.error, contains('مسح بيانات التطبيق'));
      expect(result.error, contains('إعدادات جهازك'));
      // والحساب ما زال موجوداً وقابلاً للدخول.
      await auth.signOut();
      final again = await auth.signIn(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      expect(again.isOk, isTrue);
    });
  });

  group('AuthService — وضع Supabase: لا إنشاء تلقائي لملف المالك', () {
    void useSupabaseMode() {
      final auth = AuthService.instance;
      auth.modeOverride = AuthMode.supabase;
      auth.onlineCheckOverride = () async => true;
      auth.supabaseSignInOverride =
          (email, password) async => 'auth-uid-1';
    }

    test('حساب Auth بلا ملف مالك يُرفض برسالة واضحة ولا يُنشأ له ملف',
        () async {
      final auth = AuthService.instance;
      useSupabaseMode();
      auth.fetchProfileOverride = (id) async => null;
      final result = await auth.signIn(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      expect(result.isOk, isFalse);
      expect(
        result.error,
        'لا يوجد ملف مالك لهذا الحساب — أنشئ حساب المالك من لوحة '
        'تحكم Supabase',
      );
      expect(auth.isSignedIn, isFalse);
    });

    test('حساب Auth بملف مالك موجود يدخل بنجاح', () async {
      final auth = AuthService.instance;
      useSupabaseMode();
      auth.fetchProfileOverride = (id) async => AppUser(
            id: 'auth-uid-1',
            email: 'owner@dukkan.ye',
          );
      final result = await auth.signIn(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      expect(result.isOk, isTrue);
      expect(result.user?.id, 'auth-uid-1');
      expect(auth.isSignedIn, isTrue);
    });
  });

  group('AuthService — قفل محاولات الدخول', () {
    test('القفل بعد المحاولة الخامسة الفاشلة ويُفتح بعد انتهاء المهلة',
        () async {
      final auth = AuthService.instance;
      var now = DateTime(2026, 12, 8, 12, 0);
      auth.clockOverride = () => now;
      final store = LocalAuthStore();
      await store.createUser(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      for (var i = 0; i < 5; i++) {
        final failed = await auth.signIn(
          email: 'owner@dukkan.ye',
          password: 'wrong!',
        );
        expect(failed.isOk, isFalse);
        expect(failed.error, 'بيانات الدخول غير صحيحة');
      }
      // حتى كلمة المرور الصحيحة مرفوضة أثناء القفل.
      final locked = await auth.signIn(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      expect(locked.isOk, isFalse);
      expect(locked.error, contains('مقفل'));
      expect(locked.error, contains('دقيقة'));
      expect(auth.isSignedIn, isFalse);
      // بعد ١٦ دقيقة (أكثر من مهلة ١٥ دقيقة) يُفتح الحساب.
      now = now.add(const Duration(minutes: 16));
      final ok = await auth.signIn(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      expect(ok.isOk, isTrue);
    });

    test('دخول ناجح يصفّر عدّاد المحاولات الفاشلة', () async {
      final auth = AuthService.instance;
      await signInOwner();
      await auth.signOut();
      for (var i = 0; i < 4; i++) {
        final failed = await auth.signIn(
          email: 'owner@dukkan.ye',
          password: 'wrong!',
        );
        expect(failed.error, 'بيانات الدخول غير صحيحة');
      }
      final ok = await auth.signIn(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      expect(ok.isOk, isTrue);
      await auth.signOut();
      // بعد التصفير: ٤ محاولات فاشلة جديدة لا تقفل الحساب.
      for (var i = 0; i < 4; i++) {
        final failed = await auth.signIn(
          email: 'owner@dukkan.ye',
          password: 'wrong!',
        );
        expect(failed.error, 'بيانات الدخول غير صحيحة');
      }
      final stillOpen = await auth.signIn(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      expect(stillOpen.isOk, isTrue);
    });

    test('قفل حساب لا يقفل حساباً آخر', () async {
      final auth = AuthService.instance;
      final store = LocalAuthStore();
      await store.createUser(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      await store.createUser(
        email: 'other@dukkan.ye',
        password: 'other123',
      );
      for (var i = 0; i < 5; i++) {
        await auth.signIn(email: 'owner@dukkan.ye', password: 'wrong!');
      }
      final other = await auth.signIn(
        email: 'other@dukkan.ye',
        password: 'other123',
      );
      expect(other.isOk, isTrue);
    });
  });

  group('stampOwnerId', () {
    test('يختم UUID صالحاً ويترك غيره كما هو', () {
      const uuid = '123e4567-e89b-12d3-a456-426614174000';
      final stamped = stampOwnerId({'id': 'p1', 'name': 'سكر'}, uuid);
      expect(stamped['owner_id'], uuid);
      expect(stamped['id'], 'p1');

      const localId = '1765000000000000_1_042';
      expect(stampOwnerId({'id': 'p1'}, localId), {'id': 'p1'});
      expect(stampOwnerId({'id': 'p1'}, null), {'id': 'p1'});
      expect(stampOwnerId({'id': 'p1'}, 'not-a-uuid'), {'id': 'p1'});
    });

    test('isUuid يميّز الصيغة الصحيحة', () {
      expect(isUuid('123e4567-e89b-12d3-a456-426614174000'), isTrue);
      expect(isUuid('123E4567-E89B-12D3-A456-426614174000'), isTrue);
      expect(isUuid('123e4567e89b12d3a456426614174000'), isFalse);
      expect(isUuid(''), isFalse);
    });
  });
}
