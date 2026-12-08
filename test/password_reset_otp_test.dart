// اختبارات إعادة تعيين كلمة مرور المالك برمز تحقق (وضع Supabase).
// التدفق: إرسال رمز ٦ أرقام بالبريد ← التحقق منه ← تحديث كلمة
// المرور داخل التطبيق — بلا أي رابط خارجي. المصادقة محاكاة
// عبر بدائل AuthService، فلا اتصال حي هنا.
import 'dart:io';
import 'package:dukkan/core/auth_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'test_helpers.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await initTestStore();
    final auth = AuthService.instance;
    auth.currentUser.value = null;
    auth.onlineCheckOverride = () async => true;
    auth.modeOverride = AuthMode.supabase;
    auth.clockOverride = null;
    auth.supabaseSignInOverride = null;
    auth.fetchProfileOverride = null;
    auth.supabaseOtpSendOverride = null;
    auth.supabaseOtpVerifyOverride = null;
    auth.supabaseUpdatePasswordOverride = null;
  });

  tearDown(() async {
    final auth = AuthService.instance;
    auth.currentUser.value = null;
    auth.onlineCheckOverride = null;
    auth.modeOverride = null;
    auth.clockOverride = null;
    auth.supabaseSignInOverride = null;
    auth.fetchProfileOverride = null;
    auth.supabaseOtpSendOverride = null;
    auth.supabaseOtpVerifyOverride = null;
    auth.supabaseUpdatePasswordOverride = null;
    await disposeTestStore(dir);
  });

  group('إرسال رمز إعادة التعيين', () {
    test('بريد فارغ مرفوض', () async {
      final result =
          await AuthService.instance.sendPasswordResetOtp('   ');
      expect(result.isOk, isFalse);
      expect(result.error, contains('البريد الإلكتروني'));
    });

    test('الوضع المحلي مرفوض برسالة مسح البيانات', () async {
      final auth = AuthService.instance;
      auth.modeOverride = AuthMode.local;
      final result =
          await auth.sendPasswordResetOtp('owner@dukkan.ye');
      expect(result.isOk, isFalse);
      expect(result.error, contains('الوضع المحلي'));
      expect(result.error, contains('مسح بيانات التطبيق'));
    });

    test('بلا اتصال مرفوض برسالة واضحة', () async {
      final auth = AuthService.instance;
      auth.onlineCheckOverride = () async => false;
      final result =
          await auth.sendPasswordResetOtp('owner@dukkan.ye');
      expect(result.isOk, isFalse);
      expect(result.error, contains('لا يوجد اتصال'));
    });

    test('إرسال ناجح يمرر البريد منظفاً وبحروف صغيرة', () async {
      final auth = AuthService.instance;
      var sentTo = '';
      auth.supabaseOtpSendOverride = (email) async {
        sentTo = email;
      };
      final result = await auth.sendPasswordResetOtp('  Owner@Dukkan.YE ');
      expect(result.isOk, isTrue);
      expect(sentTo, 'owner@dukkan.ye');
    });

    test('بريد غير مسجّل يعيد نجاحاً ظاهرياً ولا يكشف وجود الحساب',
        () async {
      final auth = AuthService.instance;
      auth.supabaseOtpSendOverride = (email) async {
        throw const AuthException('User not found');
      };
      final result =
          await auth.sendPasswordResetOtp('nobody@dukkan.ye');
      expect(result.isOk, isTrue);
    });

    test('تجاوز حد الإرسال يعيد رسالة الحد بالساعة', () async {
      final auth = AuthService.instance;
      auth.supabaseOtpSendOverride = (email) async {
        throw const AuthException('Email rate limit exceeded');
      };
      final result =
          await auth.sendPasswordResetOtp('owner@dukkan.ye');
      expect(result.isOk, isFalse);
      expect(result.error, contains('حد إرسال'));
      expect(result.error, contains('ساعة'));
    });

    test('sendPasswordReset في وضع Supabase يرسل رمزاً لا رابطاً',
        () async {
      final auth = AuthService.instance;
      var sent = false;
      auth.supabaseOtpSendOverride = (email) async {
        sent = true;
      };
      final result = await auth.sendPasswordReset('owner@dukkan.ye');
      expect(result.isOk, isTrue);
      expect(sent, isTrue);
    });
  });

  group('التحقق من الرمز', () {
    test('رمز أقصر من ٦ أرقام مرفوض قبل أي اتصال', () async {
      final auth = AuthService.instance;
      var called = false;
      auth.supabaseOtpVerifyOverride = (email, token) async {
        called = true;
      };
      final short = await auth.verifyPasswordResetOtp(
        email: 'owner@dukkan.ye',
        token: '123',
      );
      expect(short.isOk, isFalse);
      expect(short.error, contains('٦ أرقام'));
      final letters = await auth.verifyPasswordResetOtp(
        email: 'owner@dukkan.ye',
        token: 'abcdef',
      );
      expect(letters.isOk, isFalse);
      expect(letters.error, contains('٦ أرقام'));
      expect(called, isFalse);
    });

    test('رمز صحيح يتحقق بنجاح', () async {
      final auth = AuthService.instance;
      var verified = '';
      auth.supabaseOtpVerifyOverride = (email, token) async {
        verified = '$email:$token';
      };
      final result = await auth.verifyPasswordResetOtp(
        email: 'owner@dukkan.ye',
        token: '482913',
      );
      expect(result.isOk, isTrue);
      expect(verified, 'owner@dukkan.ye:482913');
    });

    test('رمز خاطئ أو منتهي يعيد رسالة واضحة', () async {
      final auth = AuthService.instance;
      auth.supabaseOtpVerifyOverride = (email, token) async {
        throw const AuthException('Token has expired or is invalid');
      };
      final result = await auth.verifyPasswordResetOtp(
        email: 'owner@dukkan.ye',
        token: '000000',
      );
      expect(result.isOk, isFalse);
      expect(result.error, contains('غير صحيح أو منتهي'));
    });
  });

  group('تحديث كلمة المرور بعد التحقق', () {
    test('كلمة أقصر من ٦ أحرف مرفوضة', () async {
      final result = await AuthService.instance.updatePasswordAfterReset(
        newPassword: 'abc',
        confirmPassword: 'abc',
      );
      expect(result.isOk, isFalse);
      expect(result.error, contains('٦ أحرف'));
    });

    test('كلمتا مرور غير متطابقتين مرفوضتان', () async {
      final result = await AuthService.instance.updatePasswordAfterReset(
        newPassword: 'newpass1',
        confirmPassword: 'newpass2',
      );
      expect(result.isOk, isFalse);
      expect(result.error, contains('غير متطابقتين'));
    });

    test('تحديث ناجح يمرر كلمة المرور الجديدة', () async {
      final auth = AuthService.instance;
      var updated = '';
      auth.supabaseUpdatePasswordOverride = (password) async {
        updated = password;
      };
      final result = await auth.updatePasswordAfterReset(
        newPassword: 'newpass1',
        confirmPassword: 'newpass1',
      );
      expect(result.isOk, isTrue);
      expect(updated, 'newpass1');
    });

    test('جلسة مفقودة تعيد رسالة انتهاء الرمز', () async {
      final auth = AuthService.instance;
      auth.supabaseUpdatePasswordOverride = (password) async {
        throw AuthSessionMissingException();
      };
      final result = await auth.updatePasswordAfterReset(
        newPassword: 'newpass1',
        confirmPassword: 'newpass1',
      );
      expect(result.isOk, isFalse);
      expect(result.error, contains('انتهت صلاحية الرمز'));
    });

    test('التدفق الكامل: إرسال ثم تحقق ثم تحديث', () async {
      final auth = AuthService.instance;
      final calls = <String>[];
      auth.supabaseOtpSendOverride = (email) async {
        calls.add('send:$email');
      };
      auth.supabaseOtpVerifyOverride = (email, token) async {
        calls.add('verify:$token');
      };
      auth.supabaseUpdatePasswordOverride = (password) async {
        calls.add('update');
      };
      final sent =
          await auth.sendPasswordResetOtp('owner@dukkan.ye');
      expect(sent.isOk, isTrue);
      final verified = await auth.verifyPasswordResetOtp(
        email: 'owner@dukkan.ye',
        token: '482913',
      );
      expect(verified.isOk, isTrue);
      final updated = await auth.updatePasswordAfterReset(
        newPassword: 'newpass1',
        confirmPassword: 'newpass1',
      );
      expect(updated.isOk, isTrue);
      expect(
        calls,
        ['send:owner@dukkan.ye', 'verify:482913', 'update'],
      );
    });
  });
}
