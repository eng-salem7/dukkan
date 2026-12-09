// حارس مخطط الترحيلين 0006 و0007 — إصلاح 9 ديسمبر 2026.
// بعد فشل تطبيقهما حياً، يُثبّت هذا الملف ما يلي على نص
// الترحيلين نفسهما (بلا شبكة ولا قاعدة بيانات):
// 1. ترحيل 0006 يمنح المصدّقين قراءة جدول shops وتحديثه:
//    فبلا هذا المنح تفشل قراءة الدكاكين وتحديث حالتها من
//    التطبيق بـ permission denied رغم سياسات RLS.
// 2. ترحيل 0007 يعبّئ الجداول الخمسة بلا shop_id (لا الزبائن
//    وحدهم): فصف بلا shop_id يختفي عن مالكه تحت سياسات 0006.
// 3. إدخال أرشيف التكرارات في 0007 null-safe بـ coalesce:
//    فحص حي أظهر أن name في customers ليست NOT NULL رغم 0001.
// 4. لا إشارة في الترحيلين إلى جداول/أعمدة غير موجودة في
//    مخطط 0001–0005 الحقيقي (expenses، memberships،
//    total_amount، products.price، p.is_admin): فخطأا التطبيق
//    الحي المبلَّغ عنهما لا يمكن أن يصدرا عن هذين الملفين.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _readMigration(String name) {
  final file = File('supabase/migrations/$name');
  expect(
    file.existsSync(),
    isTrue,
    reason: 'ملف الترحيل $name غير موجود — شغّل الاختبار من جذر المستودع',
  );
  return file.readAsStringSync();
}

/// نص الترحيل بلا تعليقات `--`: فحص الحارس يطال SQL المنفَّذ
/// فقط، لا توثيق الترويسة (الذي يقتبس نصيّ الخطأين الحيّين
/// حرفياً للتوثيق). آمن هنا: لا سلسلة نصية في الترحيلين
/// تحوي `--` داخلها.
String _executableSql(String sql) => sql
    .split('\n')
    .map((line) {
      final idx = line.indexOf('--');
      return idx == -1 ? line : line.substring(0, idx);
    })
    .join('\n');

void main() {
  group('ترحيل 0006 — منح جدول shops', () {
    late String sql;
    setUpAll(() => sql = _readMigration('0006_multi_shop.sql'));

    test('يمنح المصدّقين قراءة shops وتحديثها', () {
      expect(
        sql,
        contains('grant select, update on public.shops to authenticated'),
      );
    });

    test('لا يمنح الإدخال أو الحذف على shops عبر API', () {
      expect(sql, isNot(contains('grant insert on public.shops')));
      expect(sql, isNot(contains('grant delete on public.shops')));
      expect(sql, isNot(contains('grant all on public.shops')));
    });

    test('ينشئ جدول shops وعمود is_admin قبل استخدامهما', () {
      final shopsAt = sql.indexOf('create table if not exists public.shops');
      final grantAt = sql.indexOf('grant select, update on public.shops');
      expect(shopsAt, isNot(-1));
      expect(grantAt, greaterThan(shopsAt));
      expect(sql, contains('add column if not exists is_admin'));
    });
  });

  group('ترحيل 0007 — تعبئة وأرشيف آمنان', () {
    late String sql;
    setUpAll(() => sql = _readMigration('0007_hardening.sql'));

    test('يعبّئ الجداول الخمسة بلا shop_id بدكان سالم', () {
      for (final table in [
        'products',
        'categories',
        'customers',
        'orders',
        'sales',
      ]) {
        expect(
          sql,
          contains('update public.$table'),
          reason: 'القسم 2 لا يعبّئ جدول $table',
        );
      }
      expect(sql, contains("where code = 'DK-0001'"));
    });

    test('إدخال الأرشيف null-safe بـ coalesce', () {
      expect(sql, contains("coalesce(name, '')"));
      expect(sql, contains("coalesce(phone, '')"));
      expect(sql, contains('coalesce(is_active, true)'));
      expect(sql, contains('coalesce(is_approved, false)'));
    });

    test('حارس الترتيب يرفض التطبيق قبل 0006', () {
      expect(sql, contains("to_regclass('public.shops') is null"));
    });
  });

  group('الترحيلان — بلا إشارات لمخطط غير موجود', () {
    test('لا إشارة إلى جداول غير موجودة حياً', () {
      for (final name in ['0006_multi_shop.sql', '0007_hardening.sql']) {
        final sql = _executableSql(_readMigration(name));
        for (final bad in [
          'public.expenses',
          'public.memberships',
          'public.debts',
          'public.payments',
        ]) {
          expect(sql, isNot(contains(bad)), reason: '$name يشير إلى $bad');
        }
      }
    });

    test('لا إشارة إلى أعمدة غير موجودة حياً', () {
      for (final name in ['0006_multi_shop.sql', '0007_hardening.sql']) {
        final sql = _executableSql(_readMigration(name));
        for (final bad in ['total_amount', 'p.is_admin']) {
          expect(sql, isNot(contains(bad)), reason: '$name يشير إلى $bad');
        }
        // عمود سعر بيع مفرد باسم price وحده (لا price_yer ولا
        // price_snapshot ولا cost_price): غير موجود في المخطط.
        expect(
          RegExp(r'\bprice\b(?![_a-z])').hasMatch(sql),
          isFalse,
          reason: '$name يشير إلى عمود price غير موجود',
        );
      }
    });

    test('يستخدمان أسماء الأعمدة الحقيقية للمبالغ', () {
      final sql7 = _readMigration('0007_hardening.sql');
      expect(sql7, contains('total_yer'));
      expect(sql7, contains('price_snapshot'));
    });
  });
}
