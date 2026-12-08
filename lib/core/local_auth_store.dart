// مخزن حسابات المستخدمين المحلي (الوضع المحلي بلا Supabase) + الجلسة المحفوظة.
// كلمات المرور لا تُحفظ أبداً كنص: تُحفظ تجزئة PBKDF2-HMAC-SHA256
// (100,000 تكرار مع ملح عشوائي) — انظر password_hashing.dart.
// في وضع Supabase تُدار كلمات المرور من Auth نفسه، وهذا المخزن يحفظ
// ملف المستخدم (للعرض أوفلاين) والجلسة الأخيرة فقط.

import 'local_store.dart';
import 'password_hashing.dart';
import 'users.dart';

/// سجل مستخدم محلي: ملف المستخدم + تجزئة كلمة مروره وملحها.
class LocalUserRecord {
  LocalUserRecord({
    required this.user,
    required this.passwordHash,
    required this.passwordSalt,
  });

  final AppUser user;
  final String passwordHash;
  final String passwordSalt;

  Map<String, dynamic> toMap() => {
        ...user.toMap(),
        'password_hash': passwordHash,
        'password_salt': passwordSalt,
      };

  factory LocalUserRecord.fromMap(Map<String, dynamic> map) =>
      LocalUserRecord(
        user: AppUser.fromMap(map),
        passwordHash: map['password_hash'] as String? ?? '',
        passwordSalt: map['password_salt'] as String? ?? '',
      );
}

/// مدة صلاحية الجلسة المحلية: 30 يوماً من آخر دخول ناجح.
/// بعدها يلزم الدخول مجدداً (للمالك والزبون).
const Duration localSessionValidity = Duration(days: 30);

/// مخزن الحسابات المحلية والجلسة في صندوقي app_users وsession.
class LocalAuthStore {
  LocalAuthStore({LocalStore? store}) : _store = store ?? LocalStore.instance;

  final LocalStore _store;

  /// تجزئة كلمة المرور مع ملحها (PBKDF2-HMAC-SHA256).
  static String hashPassword(String password, String salt) =>
      pbkdf2Hash(password, salt);

  /// ملح عشوائي جديد (16 بايت بصيغة hex).
  static String newSalt() => newPasswordSalt();

  /// هل تجزئة كلمة المرور المخزّنة بالصيغة القديمة (SHA-256 لمرة
  /// واحدة) وتحتاج ترحيلاً عند أول دخول ناجح؟
  static bool isLegacyHash(String storedHash) =>
      isLegacyPasswordHash(storedHash);

  List<LocalUserRecord> listRecords() => _store
      .readAll(Boxes.appUsers)
      .map(LocalUserRecord.fromMap)
      .toList()
    ..sort((a, b) => a.user.email.compareTo(b.user.email));

  LocalUserRecord? findById(String id) {
    final raw = _store.appUsers.get(id);
    if (raw == null) return null;
    return LocalUserRecord.fromMap(Map<String, dynamic>.from(raw as Map));
  }

  /// البحث بالبريد بلا حساسية لحالة الأحرف.
  LocalUserRecord? findByEmail(String email) {
    final clean = email.trim().toLowerCase();
    for (final record in listRecords()) {
      if (record.user.email.trim().toLowerCase() == clean) {
        return record;
      }
    }
    return null;
  }

  /// ينشئ حساب المالك المحلي. يرمي إن كان البريد مستخدماً.
  Future<LocalUserRecord> createUser({
    required String email,
    required String password,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    if (findByEmail(cleanEmail) != null) {
      throw StateError('يوجد حساب محلي بهذا البريد بالفعل');
    }
    final salt = newSalt();
    final record = LocalUserRecord(
      user: AppUser(
        id: _store.newId(),
        email: cleanEmail,
      ),
      passwordHash: hashPassword(password, salt),
      passwordSalt: salt,
    );
    await _store.appUsers.put(record.user.id, record.toMap());
    return record;
  }

  /// يحدّث ملف مستخدم (الدور أو الحالة) مع بقاء كلمة مروره.
  Future<void> updateUser(AppUser user) async {
    final record = findById(user.id);
    if (record == null) {
      throw StateError('المستخدم غير موجود');
    }
    final updated = LocalUserRecord(
      user: user,
      passwordHash: record.passwordHash,
      passwordSalt: record.passwordSalt,
    );
    await _store.appUsers.put(user.id, updated.toMap());
  }

  /// يغيّر كلمة مرور مستخدم محلي.
  Future<void> updatePassword(String id, String newPassword) async {
    final record = findById(id);
    if (record == null) {
      throw StateError('المستخدم غير موجود');
    }
    final salt = newSalt();
    final updated = LocalUserRecord(
      user: record.user,
      passwordHash: hashPassword(newPassword, salt),
      passwordSalt: salt,
    );
    await _store.appUsers.put(id, updated.toMap());
  }

  Future<void> deleteUser(String id) async {
    await _store.appUsers.delete(id);
  }

  /// هل كلمة المرور المدخلة تطابق التجزئة المحفوظة؟
  /// يقبل الصيغة القديمة (SHA-256 لمرة واحدة) لترحيلها فقط.
  bool verifyPassword(LocalUserRecord record, String password) =>
      verifyPasswordHash(password, record.passwordSalt, record.passwordHash);

  // -- الجلسة المحفوظة -------------------------------------------------------
  // تحفظ ملف آخر مستخدم سجّل دخوله مع وقت الحفظ، ليفتح التطبيق
  // أوفلاين بحسابه دون إنترنت (في وضع Supabase تُستعاد جلسة Auth
  // نفسها أيضاً). الجلسة صالحة 30 يوماً من آخر دخول ناجح فقط؛
  // بعدها (أو إن كانت بصيغة قديمة بلا وقت حفظ) تُرفض ويُلزم
  // الدخول مجدداً.

  Future<void> saveSession(AppUser user, {DateTime? now}) async {
    await _store.session.put('current', {
      'user': user.toMap(),
      'saved_at_ms': (now ?? DateTime.now()).millisecondsSinceEpoch,
    });
  }

  AppUser? loadSession({DateTime? now}) {
    final raw = _store.session.get('current');
    if (raw == null) return null;
    final map = Map<String, dynamic>.from(raw as Map);
    final savedAtMs = map['saved_at_ms'] as int?;
    final userMap = map['user'] as Map?;
    if (savedAtMs == null || userMap == null) return null;
    final savedAt = DateTime.fromMillisecondsSinceEpoch(savedAtMs);
    if ((now ?? DateTime.now()).difference(savedAt) >
        localSessionValidity) {
      return null;
    }
    return AppUser.fromMap(Map<String, dynamic>.from(userMap));
  }

  Future<void> clearSession() async {
    await _store.session.delete('current');
  }
}
