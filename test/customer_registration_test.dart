// اختبارات التسجيل الذاتي للزبون — المرحلة 7.
// التسجيل محلي (PBKDF2) والصف يُدفع بلا تجزئة PIN أبداً.

import 'dart:io';

import 'package:dukkan/core/customer_auth.dart';
import 'package:dukkan/core/local_store.dart';
import 'package:dukkan/core/sync_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

void main() {
  late Directory dir;
  late CustomerAuthService auth;

  setUp(() async {
    dir = await initTestStore();
    auth = CustomerAuthService();
  });

  tearDown(() async {
    await disposeTestStore(dir);
  });

  test('التسجيل ينشئ زبوناً بـ PIN مجزأ ويدخله مباشرة', () async {
    final result = await auth.registerSelf(
      name: 'أحمد',
      phone: '777000111',
      pin: '123456',
    );
    expect(result.isOk, isTrue);
    final customer = result.customer!;
    expect(customer.name, 'أحمد');
    expect(customer.phone, '777000111');
    expect(customer.hasAccount, isTrue);
    expect(customer.pinHash, isNotEmpty);
    expect(customer.pinHash, isNot(contains('123456')));
    expect(CustomerAuthService.verifyPin(customer, '123456'), isTrue);
    expect(CustomerAuthService.verifyPin(customer, '654321'), isFalse);
    expect(auth.isSignedIn, isTrue);
    expect(auth.customer?.id, customer.id);
    // معرّف UUID صالح (يقبله إدخال Supabase).
    expect(
      RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      ).hasMatch(customer.id),
      isTrue,
    );
  });

  test('المسجّل ذاتياً يستطيع الدخول لاحقاً برقم جواله وPIN', () async {
    await auth.registerSelf(name: 'أحمد', phone: '777000111', pin: '123456');
    await auth.signOut();
    final result = await auth.signIn(phone: '777000111', pin: '123456');
    expect(result.isOk, isTrue);
    expect(result.customer?.name, 'أحمد');
  });

  test('PIN أقصر من ٦ أحرف مرفوض', () async {
    final result = await auth.registerSelf(
      name: 'أحمد',
      phone: '777000111',
      pin: '12345',
    );
    expect(result.isOk, isFalse);
    expect(result.error, contains('٦'));
    expect(LocalStore.instance.customers.isEmpty, isTrue);
  });

  test('الاسم أو الجوال الفارغ مرفوض', () async {
    final noName = await auth.registerSelf(
      name: '  ',
      phone: '777000111',
      pin: '123456',
    );
    expect(noName.isOk, isFalse);
    final noPhone = await auth.registerSelf(
      name: 'أحمد',
      phone: '  ',
      pin: '123456',
    );
    expect(noPhone.isOk, isFalse);
    expect(LocalStore.instance.customers.isEmpty, isTrue);
  });

  test('رقم الجوال المسجّل من قبل مرفوض', () async {
    await auth.registerSelf(name: 'أحمد', phone: '777000111', pin: '123456');
    final again = await auth.registerSelf(
      name: 'محمد',
      phone: '777000111',
      pin: '654321',
    );
    expect(again.isOk, isFalse);
    expect(again.error, contains('مسجّل'));
    expect(LocalStore.instance.customers.length, 1);
  });

  test('حمولة مزامنة الزبون المسجّل ذاتياً بلا أي تجزئة PIN', () async {
    final result = await auth.registerSelf(
      name: 'أحمد',
      phone: '777000111',
      pin: '123456',
    );
    final payload = sanitizeRowForSync(
      Boxes.customers,
      result.customer!.toMap(),
      null,
    );
    expect(payload.containsKey('pin_hash'), isFalse);
    expect(payload.containsKey('pin_salt'), isFalse);
    expect(payload['name'], 'أحمد');
    expect(payload['phone'], '777000111');
  });

  test('التسجيل يسجّل عملية مزامنة في الطابور', () async {
    await auth.registerSelf(name: 'أحمد', phone: '777000111', pin: '123456');
    expect(LocalStore.instance.syncQueue.isNotEmpty, isTrue);
  });
}
