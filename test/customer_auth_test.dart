// اختبارات حسابات الزبائن: تعيين كلمة المرور، والدخول برقم الجوال
// وكلمة المرور، والجلسة المحفوظة أوفلاين.
// في الاختبارات يكون الوضع محلياً دائماً (بلا --dart-define).

import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dukkan/core/customer_auth.dart';
import 'package:dukkan/core/local_store.dart';
import 'package:dukkan/core/models.dart';
import 'package:dukkan/features/debts/debts_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'test_helpers.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await initTestStore();
    CustomerAuthService.instance.currentCustomer.value = null;
    CustomerAuthService.instance.clockOverride = null;
  });

  tearDown(() async {
    CustomerAuthService.instance.currentCustomer.value = null;
    CustomerAuthService.instance.clockOverride = null;
    await disposeTestStore(dir);
  });

  /// ينشئ زبوناً بكلمة مرور طلب (أو بلا كلمة مرور).
  Future<Customer> seedCustomer({
    String phone = '777000111',
    String? pin,
  }) async {
    final salt = pin == null ? '' : CustomerAuthService.newSalt();
    final customer = Customer(
      id: LocalStore.instance.newId(),
      name: 'أحمد',
      phone: phone,
      pinHash: pin == null ? '' : CustomerAuthService.hashPin(pin, salt),
      pinSalt: salt,
    );
    await CustomersRepository().addCustomer(customer);
    return customer;
  }

  group('تجزئة كلمة المرور', () {
    test('نفس كلمة المرور لزبونين تعطي تجزئتين مختلفتين (ملح مختلف)', () {
      final hash1 = CustomerAuthService.hashPin('123456', 'salt-aaa');
      final hash2 = CustomerAuthService.hashPin('123456', 'salt-bbb');
      expect(hash1, isNot(hash2));
      expect(CustomerAuthService.hashPin('123456', 'salt-aaa'), hash1);
    });

    test('التجزئة الجديدة بصيغة PBKDF2 وليست SHA-256 لمرة واحدة', () {
      final hash = CustomerAuthService.hashPin('123456', 'salt-aaa');
      expect(hash.startsWith('pbkdf2\$100000\$'), isTrue);
      expect(CustomerAuthService.isLegacyHash(hash), isFalse);
    });

    test('دخول ناجح بكلمة مرور قديمة (SHA-256) يرحّلها إلى PBKDF2',
        () async {
      final auth = CustomerAuthService.instance;
      // بذر زبون بتجزئة قديمة كما كانت تُحفظ قبل الإصلاح.
      final salt = CustomerAuthService.newSalt();
      final legacyHash =
          sha256.convert(utf8.encode('$salt:1234')).toString();
      final customer = Customer(
        id: LocalStore.instance.newId(),
        name: 'أحمد',
        phone: '777000111',
        pinHash: legacyHash,
        pinSalt: salt,
      );
      await CustomersRepository().addCustomer(customer);
      expect(CustomerAuthService.isLegacyHash(legacyHash), isTrue);

      final result = await auth.signIn(phone: '777000111', pin: '1234');
      expect(result.isOk, isTrue);
      // التجزئة المخزّنة صارت PBKDF2، وكلمة المرور نفسها ما زالت تعمل.
      final stored = Customer.fromMap(
        Map<String, dynamic>.from(
          LocalStore.instance.customers.get(customer.id) as Map,
        ),
      );
      expect(CustomerAuthService.isLegacyHash(stored.pinHash), isFalse);
      expect(stored.pinHash.startsWith('pbkdf2\$100000\$'), isTrue);
      await auth.signOut();
      final again = await auth.signIn(phone: '777000111', pin: '1234');
      expect(again.isOk, isTrue);
    });

    test('كلمة مرور خاطئة مرفوضة حتى مع تجزئة قديمة (SHA-256)', () async {
      final auth = CustomerAuthService.instance;
      final salt = CustomerAuthService.newSalt();
      final legacyHash =
          sha256.convert(utf8.encode('$salt:1234')).toString();
      final customer = Customer(
        id: LocalStore.instance.newId(),
        name: 'أحمد',
        phone: '777000111',
        pinHash: legacyHash,
        pinSalt: salt,
      );
      await CustomersRepository().addCustomer(customer);
      final result = await auth.signIn(phone: '777000111', pin: '9999');
      expect(result.isOk, isFalse);
      expect(result.error, 'بيانات الدخول غير صحيحة');
    });
  });

  group('تعيين كلمة المرور', () {
    test('setPin ينشئ حساب دخول للزبون', () async {
      final auth = CustomerAuthService.instance;
      final customer = await seedCustomer(pin: null);
      expect(customer.hasAccount, isFalse);
      final updated = await auth.setPin(customer, '123456');
      expect(updated.hasAccount, isTrue);
      final again = await auth.signIn(phone: '777000111', pin: '123456');
      expect(again.isOk, isTrue);
    });

    test('setPin يرفض كلمة مرور أقصر من ٦ أحرف', () async {
      final auth = CustomerAuthService.instance;
      final customer = await seedCustomer(pin: null);
      await expectLater(
        auth.setPin(customer, '12345'),
        throwsArgumentError,
      );
    });

    test('clearPin يزيل حساب الدخول', () async {
      final auth = CustomerAuthService.instance;
      final customer = await seedCustomer(pin: '1234');
      expect(customer.hasAccount, isTrue);
      final cleared = await auth.clearPin(customer);
      expect(cleared.hasAccount, isFalse);
      final attempt = await auth.signIn(phone: '777000111', pin: '1234');
      expect(attempt.isOk, isFalse);
      expect(attempt.error, contains('بلا حساب دخول'));
    });
  });

  group('دخول الزبون', () {
    test('دخول صحيح برقم الجوال وكلمة المرور وحفظ الجلسة', () async {
      final auth = CustomerAuthService.instance;
      await seedCustomer(pin: '1234');
      final result =
          await auth.signIn(phone: '777000111', pin: '1234');
      expect(result.isOk, isTrue);
      expect(result.customer?.name, 'أحمد');
      expect(auth.isSignedIn, isTrue);

      // الجلسة المحفوظة تُستعاد عند إعادة التهيئة.
      auth.currentCustomer.value = null;
      await auth.init();
      expect(auth.isSignedIn, isTrue);
      expect(auth.customer?.phone, '777000111');
    });

    test('كلمة مرور خاطئة ورقم غير موجود مرفوضان برسالة موحّدة', () async {
      final auth = CustomerAuthService.instance;
      await seedCustomer(pin: '1234');
      final wrongPin =
          await auth.signIn(phone: '777000111', pin: '9999');
      expect(wrongPin.isOk, isFalse);
      expect(wrongPin.error, 'بيانات الدخول غير صحيحة');
      final unknown =
          await auth.signIn(phone: '700000000', pin: '1234');
      expect(unknown.isOk, isFalse);
      expect(unknown.error, 'بيانات الدخول غير صحيحة');
      expect(auth.isSignedIn, isFalse);
    });

    test('زبون بلا حساب دخول مرفوض برسالة واضحة', () async {
      final auth = CustomerAuthService.instance;
      await seedCustomer(pin: null);
      final result =
          await auth.signIn(phone: '777000111', pin: '1234');
      expect(result.isOk, isFalse);
      expect(result.error, contains('بلا حساب دخول'));
    });

    test('الحساب المعطّل لا يدخل', () async {
      final auth = CustomerAuthService.instance;
      final customer = await seedCustomer(pin: '1234');
      await auth.setActive(customer, false);
      final attempt =
          await auth.signIn(phone: '777000111', pin: '1234');
      expect(attempt.isOk, isFalse);
      expect(attempt.error, contains('معطّل'));
    });

    test('تعطيل حساب مسجّل يخرجه فوراً', () async {
      final auth = CustomerAuthService.instance;
      final customer = await seedCustomer(pin: '1234');
      await auth.signIn(phone: '777000111', pin: '1234');
      expect(auth.isSignedIn, isTrue);
      await auth.setActive(customer, false);
      expect(auth.isSignedIn, isFalse);
    });

    test('جلسة الزبون تنتهي بعد 30 يوماً من آخر دخول ناجح', () async {
      final auth = CustomerAuthService.instance;
      var now = DateTime(2026, 12, 8, 12, 0);
      auth.clockOverride = () => now;
      await seedCustomer(pin: '123456');
      final result =
          await auth.signIn(phone: '777000111', pin: '123456');
      expect(result.isOk, isTrue);
      // محاكاة إعادة تشغيل التطبيق بعد 29 يوماً: الجلسة ما زالت صالحة.
      auth.currentCustomer.value = null;
      now = now.add(const Duration(days: 29));
      await auth.init();
      expect(auth.isSignedIn, isTrue);
      // بعد 31 يوماً من الدخول: الجلسة منتهية ويلزم الدخول مجدداً.
      auth.currentCustomer.value = null;
      now = now.add(const Duration(days: 2));
      await auth.init();
      expect(auth.isSignedIn, isFalse);
    });

    test('تسجيل الخروج يمسح الجلسة المحفوظة', () async {
      final auth = CustomerAuthService.instance;
      await seedCustomer(pin: '1234');
      await auth.signIn(phone: '777000111', pin: '1234');
      expect(auth.isSignedIn, isTrue);
      await auth.signOut();
      expect(auth.isSignedIn, isFalse);
      await auth.init();
      expect(auth.isSignedIn, isFalse);
    });
  });

  group('قفل محاولات دخول الزبون', () {
    test('القفل بعد المحاولة الخامسة الفاشلة ويُفتح بعد انتهاء المهلة',
        () async {
      final auth = CustomerAuthService.instance;
      var now = DateTime(2026, 12, 8, 12, 0);
      auth.clockOverride = () => now;
      await seedCustomer(pin: '1234');
      for (var i = 0; i < 5; i++) {
        final failed = await auth.signIn(phone: '777000111', pin: '9999');
        expect(failed.isOk, isFalse);
        expect(failed.error, 'بيانات الدخول غير صحيحة');
      }
      // حتى كلمة المرور الصحيحة مرفوضة أثناء القفل.
      final locked = await auth.signIn(phone: '777000111', pin: '1234');
      expect(locked.isOk, isFalse);
      expect(locked.error, contains('مقفل'));
      expect(locked.error, contains('دقيقة'));
      expect(auth.isSignedIn, isFalse);
      // بعد ١٦ دقيقة (أكثر من مهلة ١٥ دقيقة) يُفتح الحساب.
      now = now.add(const Duration(minutes: 16));
      final ok = await auth.signIn(phone: '777000111', pin: '1234');
      expect(ok.isOk, isTrue);
    });

    test('دخول ناجح يصفّر عدّاد المحاولات الفاشلة', () async {
      final auth = CustomerAuthService.instance;
      await seedCustomer(pin: '1234');
      for (var i = 0; i < 4; i++) {
        final failed = await auth.signIn(phone: '777000111', pin: '9999');
        expect(failed.error, 'بيانات الدخول غير صحيحة');
      }
      final ok = await auth.signIn(phone: '777000111', pin: '1234');
      expect(ok.isOk, isTrue);
      await auth.signOut();
      // بعد التصفير: ٤ محاولات فاشلة جديدة لا تقفل الحساب.
      for (var i = 0; i < 4; i++) {
        final failed = await auth.signIn(phone: '777000111', pin: '9999');
        expect(failed.error, 'بيانات الدخول غير صحيحة');
      }
      final stillOpen = await auth.signIn(phone: '777000111', pin: '1234');
      expect(stillOpen.isOk, isTrue);
    });
  });
}
