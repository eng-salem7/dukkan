// قفل محاولات الدخول: بعد ٥ محاولات فاشلة متتالية لحساب واحد
// يُقفل الحساب محلياً ١٥ دقيقة، ثم يُفتح تلقائياً.
// العدّاد والمهلة محفوظان في صندوق الجلسة (Hive) فيبقيان بعد
// إعادة تشغيل التطبيق، ويُصفَّران عند دخول ناجح.
// لا تُحفظ هنا أي كلمة مرور — عدّاد ومهلة فقط.
// كل العمليات متزامنة عمداً: قراءة الصندوق وكتابته (`Box.get`
// و`Box.put`) تحدّثان الذاكرة فوراً، فلا يُنتظر أي عملية قرص
// داخل مسار الدخول (وإلا علّق اختبار الواجهة).

import 'package:hive/hive.dart';

class LoginLockout {
  LoginLockout(
    this._box, {
    this.maxAttempts = 5,
    this.lockDuration = const Duration(minutes: 15),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Box<dynamic> _box;
  final int maxAttempts;
  final Duration lockDuration;
  final DateTime Function() _now;

  String _key(String kind, String id) => 'login_lockout:$kind:$id';

  Map<String, dynamic> _read(String key) {
    final raw = _box.get(key);
    if (raw == null) return {};
    return Map<String, dynamic>.from(raw as Map);
  }

  /// رسالة القفل إن كان الحساب مقفلاً الآن، وإلا null.
  /// تتضمن مدة القفل المتبقية بالدقائق.
  String? lockedMessage(String kind, String id) {
    final state = _read(_key(kind, id));
    final untilMs = state['locked_until_ms'] as int?;
    if (untilMs == null) return null;
    final remaining =
        DateTime.fromMillisecondsSinceEpoch(untilMs).difference(_now());
    if (remaining <= Duration.zero) return null;
    final minutes = (remaining.inSeconds / 60).ceil();
    return 'الحساب مقفل مؤقتاً بعد $maxAttempts محاولات دخول فاشلة — '
        'حاول مجدداً بعد $minutes دقيقة';
  }

  bool isLocked(String kind, String id) => lockedMessage(kind, id) != null;

  /// عدد المحاولات الفاشلة المتتالية المسجلة لحساب (للتشخيص والاختبارات).
  int failureCount(String kind, String id) {
    final state = _read(_key(kind, id));
    final untilMs = state['locked_until_ms'] as int?;
    if (untilMs != null &&
        DateTime.fromMillisecondsSinceEpoch(untilMs).difference(_now()) <=
            Duration.zero) {
      return 0;
    }
    return state['failures'] as int? ?? 0;
  }

  /// يسجّل محاولة فاشلة؛ عند بلوغ الحد يُفعَّل القفل.
  /// إن انتهت مهلة قفل سابقة يبدأ العدّاد من جديد.
  void recordFailure(String kind, String id) {
    final key = _key(kind, id);
    final state = _read(key);
    final untilMs = state['locked_until_ms'] as int?;
    final expired = untilMs != null &&
        DateTime.fromMillisecondsSinceEpoch(untilMs).difference(_now()) <=
            Duration.zero;
    var failures = expired ? 0 : (state['failures'] as int? ?? 0);
    failures += 1;
    final next = <String, dynamic>{'failures': failures};
    if (failures >= maxAttempts) {
      next['locked_until_ms'] =
          _now().add(lockDuration).millisecondsSinceEpoch;
    }
    _box.put(key, next);
  }

  /// يصفّر العدّاد والمهلة عند دخول ناجح.
  void recordSuccess(String kind, String id) {
    _box.delete(_key(kind, id));
  }
}
