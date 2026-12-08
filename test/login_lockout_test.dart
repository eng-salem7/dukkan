// اختبارات عدّاد قفل محاولات الدخول (lib/core/login_lockout.dart):
// القفل بعد ٥ محاولات فاشلة، والفتح بعد انتهاء المهلة، والتصفير
// عند دخول ناجح. الساعة محقونة لاختبار انتهاء المهلة بلا انتظار.

import 'dart:io';
import 'package:dukkan/core/local_store.dart';
import 'package:dukkan/core/login_lockout.dart';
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

  test('لا قفل قبل ٥ محاولات، وقفل بعد الخامسة مع مدة ١٥ دقيقة', () {
    var now = DateTime(2026, 12, 8, 12, 0);
    final lockout = LoginLockout(
      LocalStore.instance.session,
      now: () => now,
    );
    for (var i = 0; i < 4; i++) {
      lockout.recordFailure('owner', 'a@dukkan.ye');
      expect(lockout.isLocked('owner', 'a@dukkan.ye'), isFalse);
    }
    lockout.recordFailure('owner', 'a@dukkan.ye');
    expect(lockout.isLocked('owner', 'a@dukkan.ye'), isTrue);
    expect(
      lockout.lockedMessage('owner', 'a@dukkan.ye'),
      contains('15 دقيقة'),
    );
    // حساب آخر غير مقفل.
    expect(lockout.isLocked('owner', 'b@dukkan.ye'), isFalse);
    expect(lockout.isLocked('customer', '777000111'), isFalse);
    // بعد ١٥ دقيقة تنتهي المهلة ويُفتح الحساب.
    now = now.add(const Duration(minutes: 15));
    expect(lockout.isLocked('owner', 'a@dukkan.ye'), isFalse);
  });

  test('دخول ناجح يصفّر العدّاد والمهلة', () {
    final lockout = LoginLockout(LocalStore.instance.session);
    for (var i = 0; i < 5; i++) {
      lockout.recordFailure('customer', '777000111');
    }
    expect(lockout.isLocked('customer', '777000111'), isTrue);
    lockout.recordSuccess('customer', '777000111');
    expect(lockout.isLocked('customer', '777000111'), isFalse);
  });

  test('محاولة فاشلة بعد انتهاء القفل تبدأ عدّاداً جديداً', () {
    var now = DateTime(2026, 12, 8, 12, 0);
    final lockout = LoginLockout(
      LocalStore.instance.session,
      now: () => now,
    );
    for (var i = 0; i < 5; i++) {
      lockout.recordFailure('owner', 'a@dukkan.ye');
    }
    expect(lockout.isLocked('owner', 'a@dukkan.ye'), isTrue);
    now = now.add(const Duration(minutes: 16));
    expect(lockout.isLocked('owner', 'a@dukkan.ye'), isFalse);
    lockout.recordFailure('owner', 'a@dukkan.ye');
    // محاولة واحدة بعد انتهاء القفل لا تقفل الحساب.
    expect(lockout.isLocked('owner', 'a@dukkan.ye'), isFalse);
  });
}
