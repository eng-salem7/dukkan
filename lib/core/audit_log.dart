// سجل تدقيق أدنى (تدقيق #25): محاولات الدخول الفاشلة، وتغيير
// كلمة مرور الزبون أو إزالتها، ومسح الحسابات، والتسديدات.
// يُحفظ محلياً فقط في صندوق Hive مستقل (audit_log) مشفّر مع
// بقية الصناديق، ولا يُزامَن إلى Supabase أبداً.
// بلا كلمات سر أو مفاتيح أو قيم حساسة أبداً: معرّف الحساب في
// محاولة دخول فاشلة لا يُحفظ كنص، بل تجزئة SHA-256 مختصرة منه
// (16 حرفاً) تكفي لربط المحاولات المتكررة على الحساب نفسه
// دون كشف البريد أو رقم الجوال. والمبالغ ومعرّفات الزبائن
// المحلية في التسديدات بيانات عمل عادية لا أسرار.

import 'package:crypto/crypto.dart';
import 'dart:convert';
import 'local_store.dart';

/// أسماء أحداث سجل التدقيق.
class AuditEvent {
  static const String ownerSignInFailed = 'owner_signin_failed';
  static const String customerSignInFailed = 'customer_signin_failed';
  static const String pinChanged = 'pin_changed';
  static const String pinCleared = 'pin_cleared';
  static const String paymentRecorded = 'payment_recorded';
  static const String localAccountsCleared = 'local_accounts_cleared';
}

/// أقصى عدد أحداث محفوظة؛ الأقدم يُحذف عند التجاوز.
const int auditLogMaxEntries = 500;

class AuditLog {
  AuditLog({LocalStore? store, DateTime Function()? clock})
      : _store = store ?? LocalStore.instance,
        _clock = clock ?? DateTime.now;

  static final AuditLog instance = AuditLog();

  final LocalStore _store;
  final DateTime Function() _clock;
  var _seq = 0;

  /// تجزئة مختصرة لمعرّف حساب (بريد أو جوال) لربط المحاولات
  /// دون حفظ المعرّف نفسه. ليست كلمة سر ولا تُستخدم للتحقق.
  static String hashIdentifier(String identifier) =>
      sha256.convert(utf8.encode(identifier.trim().toLowerCase()))
          .toString()
          .substring(0, 16);

  /// يسجّل حدثاً بتفاصيل اختيارية (بلا أسرار أبداً).
  /// لا يرمي أبداً: فشل التسجيل لا يعطّل العملية التي سُجّلت.
  Future<void> log(
    String event, {
    Map<String, dynamic>? details,
  }) async {
    try {
      final now = _clock();
      final key = '${now.microsecondsSinceEpoch}_${_seq++}';
      final entry = <String, dynamic>{
        'event': event,
        'at': now.toIso8601String(),
      };
      if (details != null) entry['details'] = details;
      await _store.auditLog.put(key, entry);
      await _trim();
    } catch (_) {
      // سجل التدقيق لا يعطّل التطبيق أبداً.
    }
  }

  /// محاولة دخول فاشلة لمالك أو زبون (بلا تمييز السبب).
  Future<void> logFailedSignIn({
    required String event,
    required String identifier,
  }) =>
      log(event, details: {'account': hashIdentifier(identifier)});

  /// تغيير كلمة مرور طلب زبون (تعيين أو تغيير).
  Future<void> logPinChanged(String customerId) =>
      log(AuditEvent.pinChanged, details: {'customer_id': customerId});

  /// إزالة كلمة مرور طلب زبون (عودته زبون دفتر فقط).
  Future<void> logPinCleared(String customerId) =>
      log(AuditEvent.pinCleared, details: {'customer_id': customerId});

  /// تسديد دين (المبلغ ومعرّف الزبون بيانات عمل عادية).
  Future<void> logPayment({
    required String customerId,
    required double amountYer,
  }) =>
      log(
        AuditEvent.paymentRecorded,
        details: {'customer_id': customerId, 'amount_yer': amountYer},
      );

  /// مسح الحسابات المحلية (إن أُعيدت هذه العملية يوماً إلى
  /// التطبيق بإثبات هوية؛ حالياً لا يوجد مسار داخل التطبيق
  /// يمسح الحسابات — انظر docs/phase-1.md).
  Future<void> logLocalAccountsCleared() =>
      log(AuditEvent.localAccountsCleared);

  /// كل الأحداث مرتبة من الأحدث إلى الأقدم (الأحدث أولاً).
  List<Map<String, dynamic>> entries() {
    try {
      final all = _store.auditLog.values
          .map((v) => Map<String, dynamic>.from(v as Map))
          .toList()
        ..sort((a, b) => (b['at'] as String).compareTo(a['at'] as String));
      return all;
    } catch (_) {
      return const [];
    }
  }

  /// يحذف الأقدم عند تجاوز الحد الأقصى.
  Future<void> _trim() async {
    final box = _store.auditLog;
    if (box.length <= auditLogMaxEntries) return;
    final keys = box.keys.toList()..sort();
    final excess = box.length - auditLogMaxEntries;
    for (final key in keys.take(excess)) {
      await box.delete(key);
    }
  }
}
