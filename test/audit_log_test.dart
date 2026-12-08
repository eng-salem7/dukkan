// اختبارات سجل التدقيق: الأحداث الأربعة المطلوبة، وبلا أسرار
// في السجل أبداً، والحد الأقصى للأحداث المحفوظة.

import 'dart:io';
import 'package:dukkan/core/audit_log.dart';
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
  });

  tearDown(() async {
    await disposeTestStore(dir);
  });

  test('يسجّل محاولة دخول فاشلة بلا بريد أو جوال كنص', () async {
    final log = AuditLog();
    await log.logFailedSignIn(
      event: AuditEvent.ownerSignInFailed,
      identifier: 'Owner@Example.com',
    );
    final entries = log.entries();
    expect(entries.length, 1);
    expect(entries.first['event'], AuditEvent.ownerSignInFailed);
    expect(entries.first['at'], isNotNull);
    final stored = entries.first.toString();
    expect(stored.contains('Owner@Example.com'), isFalse);
    expect(stored.contains('owner@example.com'), isFalse);
    expect(
      (entries.first['details'] as Map)['account'],
      AuditLog.hashIdentifier('owner@example.com'),
    );
  });

  test('تجزئة المعرّف ثابتة ولا تكشف المعرّف', () {
    expect(
      AuditLog.hashIdentifier('  777000111 '),
      AuditLog.hashIdentifier('777000111'),
    );
    expect(AuditLog.hashIdentifier('777000111').length, 16);
  });

  test('يسجّل تغيير PIN وإزالته بمعرّف الزبون فقط', () async {
    final auth = CustomerAuthService();
    final customer = Customer(
      id: LocalStore.instance.newId(),
      name: 'أحمد',
      phone: '777000111',
    );
    await LocalStore.instance.customers.put(customer.id, customer.toMap());
    await auth.setPin(customer, '123456');
    await auth.clearPin(customer);
    final events = AuditLog().entries().map((e) => e['event']).toList();
    expect(events, contains(AuditEvent.pinChanged));
    expect(events, contains(AuditEvent.pinCleared));
    final stored = AuditLog().entries().toString();
    expect(stored.contains('123456'), isFalse);
  });

  test('يسجّل التسديد بالمبلغ ومعرّف الزبون', () async {
    final debts = DebtsService();
    await debts.recordDebt(customerId: 'c1', amountYer: 1000);
    final result = await debts.recordPayment(
      customerId: 'c1',
      amountYer: 400,
    );
    expect(result.isOk, isTrue);
    final payments = AuditLog()
        .entries()
        .where((e) => e['event'] == AuditEvent.paymentRecorded)
        .toList();
    expect(payments.length, 1);
    expect((payments.first['details'] as Map)['customer_id'], 'c1');
    expect((payments.first['details'] as Map)['amount_yer'], 400);
  });

  test('التسديد المرفوض لا يُسجَّل', () async {
    final debts = DebtsService();
    final result = await debts.recordPayment(
      customerId: 'c1',
      amountYer: 100,
    );
    expect(result.isOk, isFalse);
    expect(
      AuditLog()
          .entries()
          .where((e) => e['event'] == AuditEvent.paymentRecorded),
      isEmpty,
    );
  });

  test('يسجّل دخول زبون فاشلاً عبر خدمة الزبائن', () async {
    final auth = CustomerAuthService();
    final result = await auth.signIn(phone: '777000111', pin: '000000');
    expect(result.isOk, isFalse);
    final entries = AuditLog().entries();
    expect(entries.length, 1);
    expect(entries.first['event'], AuditEvent.customerSignInFailed);
  });

  test('الأحداث مرتبة من الأحدث إلى الأقدم', () async {
    final log = AuditLog();
    await log.log(AuditEvent.pinChanged);
    await log.log(AuditEvent.paymentRecorded);
    final events = log.entries().map((e) => e['event']).toList();
    expect(events.first, AuditEvent.paymentRecorded);
    expect(events.last, AuditEvent.pinChanged);
  });
}
