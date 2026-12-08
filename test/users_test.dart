// اختبارات ملف المالك وحقول حساب الزبون.
// الدكان له مالك واحد بكل الصلاحيات؛ فلا أدوار هنا.
// حساب الزبون سجل في جدول customers مع كلمة مرور اختيارية.

import 'package:dukkan/core/models.dart';
import 'package:dukkan/core/users.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppUser', () {
    test('تحويل Map ذهاباً وإياباً يحفظ كل الحقول', () {
      final user = AppUser(
        id: 'u1',
        email: 'owner@dukkan.ye',
        isActive: true,
        createdAt: DateTime(2026, 12, 8, 10, 30),
      );
      final restored = AppUser.fromMap(user.toMap());
      expect(restored.id, 'u1');
      expect(restored.email, 'owner@dukkan.ye');
      expect(restored.isActive, isTrue);
      expect(restored.shopOwnerId, 'u1');
      expect(restored.createdAt, DateTime(2026, 12, 8, 10, 30));
    });

    test('copyWith يغيّر الحالة فقط', () {
      final user = AppUser(id: 'u1', email: 'owner@dukkan.ye');
      final disabled = user.copyWith(isActive: false);
      expect(disabled.isActive, isFalse);
      expect(disabled.id, 'u1');
      expect(disabled.email, 'owner@dukkan.ye');
    });

    test('fromMap يفترض الحساب مفعّلاً عند غياب الحقل', () {
      final user = AppUser.fromMap({'id': 'u9', 'email': 'x@y.ye'});
      expect(user.isActive, isTrue);
    });
  });

  group('Customer — حساب الطلب', () {
    test('زبون بلا كلمة مرور بلا حساب دخول', () {
      final customer = Customer(
        id: 'c1',
        name: 'أحمد',
        phone: '777000111',
      );
      expect(customer.hasAccount, isFalse);
      expect(customer.isActive, isTrue);
    });

    test('زبون بكلمة مرور له حساب دخول', () {
      final customer = Customer(
        id: 'c1',
        name: 'أحمد',
        phone: '777000111',
        pinHash: 'abc',
        pinSalt: 's1',
      );
      expect(customer.hasAccount, isTrue);
    });

    test('تحويل Map ذهاباً وإياباً يحفظ حقول الحساب', () {
      final customer = Customer(
        id: 'c1',
        name: 'أحمد',
        phone: '777000111',
        pinHash: 'h',
        pinSalt: 's',
        isActive: false,
      );
      final restored = Customer.fromMap(customer.toMap());
      expect(restored.pinHash, 'h');
      expect(restored.pinSalt, 's');
      expect(restored.isActive, isFalse);
      expect(restored.hasAccount, isTrue);
    });

    test('fromMap يفترض قيماً افتراضية لصفوف قديمة بلا حقول حساب', () {
      final customer = Customer.fromMap({'id': 'c9', 'name': 'قديم'});
      expect(customer.hasAccount, isFalse);
      expect(customer.isActive, isTrue);
      expect(customer.phone, '');
    });

    test('copyWith يغيّر كلمة المرور فقط', () {
      final customer = Customer(
        id: 'c1',
        name: 'أحمد',
        phone: '777000111',
      );
      final withPin = customer.copyWith(pinHash: 'h', pinSalt: 's');
      expect(withPin.hasAccount, isTrue);
      expect(withPin.name, 'أحمد');
      expect(withPin.phone, '777000111');
    });
  });
}
