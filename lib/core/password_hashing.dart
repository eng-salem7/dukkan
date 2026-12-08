// تجزئة كلمات المرور وPIN الزبون بتابع اشتقاق مفاتيح بطيء (KDF).
//
// الصيغة الحالية: PBKDF2-HMAC-SHA256 بـ 100,000 تكرار وملح عشوائي
// (16 بايت بصيغة hex) ومخرجات 32 بايت؛ تُحفظ التجزئة بصيغة:
//   pbkdf2$100000$<hex>
//
// الصيغة القديمة (قبل هذا الإصلاح): SHA-256 لمرة واحدة بصيغة
// `sha256('$salt:$secret')` وتُحفظ كـ 64 حرف hex بلا بادئة.
// تُقبل الصيغة القديمة عند التحقق فقط لترحيلها: عند أول دخول
// ناجح بكلمة مخزّنة بالصيغة القديمة تُعاد تجزئتها بالصيغة
// الجديدة فوراً (انظر LocalAuthStore وCustomerAuthService).
// لا تُنشأ تجزئات جديدة أبداً بالصيغة القديمة.

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart';

/// عدد تكرارات PBKDF2.
const int pbkdf2Iterations = 100000;

/// طول مفتاح PBKDF2 المشتق بالبايت.
const int pbkdf2KeyLength = 32;

/// بادئة تجزئات PBKDF2 المحفوظة.
const String _pbkdf2Prefix = 'pbkdf2';

/// ملح عشوائي جديد (16 بايت بصيغة hex).
String newPasswordSalt() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// بايتات الملح: ترميز UTF-8 لنص الملح كما هو (الملح المولّد
/// من newPasswordSalt نص hex، لكن أي نص ملح مقبول هنا).
Uint8List _saltBytes(String salt) =>
    Uint8List.fromList(utf8.encode(salt));

String _toHex(Uint8List bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// يشتق تجزئة PBKDF2-HMAC-SHA256 جديدة لكلمة سر/‏PIN مع ملحها.
/// الناتج بصيغة `pbkdf2$100000$<hex>`.
String pbkdf2Hash(String secret, String saltHex) {
  final derivator = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64));
  derivator.init(
    Pbkdf2Parameters(
      _saltBytes(saltHex),
      pbkdf2Iterations,
      pbkdf2KeyLength,
    ),
  );
  final key = derivator.process(Uint8List.fromList(utf8.encode(secret)));
  return '$_pbkdf2Prefix\$$pbkdf2Iterations\$${_toHex(key)}';
}

/// هل التجزئة المحفوظة بالصيغة القديمة (SHA-256 لمرة واحدة)؟
bool isLegacyPasswordHash(String storedHash) =>
    !storedHash.startsWith('$_pbkdf2Prefix\$');

/// يتحقق من كلمة سر/‏PIN مقابل تجزئة محفوظة بأي صيغة
/// (جديدة PBKDF2 أو قديمة SHA-256 لمرة واحدة).
/// يعيد false لأي صيغة غير معروفة أو ملح تالف، ولا يرمي.
bool verifyPasswordHash(String secret, String saltHex, String storedHash) {
  try {
    if (isLegacyPasswordHash(storedHash)) {
      // الصيغة القديمة: sha256('$salt:$secret') بصيغة hex.
      final legacy = crypto.sha256
          .convert(utf8.encode('$saltHex:$secret'))
          .toString();
      return _constantTimeEquals(legacy, storedHash);
    }
    final parts = storedHash.split('\$');
    if (parts.length != 3) return false;
    final iterations = int.tryParse(parts[1]);
    if (iterations == null || iterations <= 0) return false;
    final derivator = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64));
    derivator.init(
      Pbkdf2Parameters(
        _saltBytes(saltHex),
        iterations,
        pbkdf2KeyLength,
      ),
    );
    final key = derivator.process(Uint8List.fromList(utf8.encode(secret)));
    return _constantTimeEquals(_toHex(key), parts[2]);
  } catch (_) {
    return false;
  }
}

/// مقارنة ثابتة الزمن لسلسلتين hex لتفادي تسريب التوقيت.
bool _constantTimeEquals(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}
