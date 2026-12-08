// مفتاح تشفير صناديق Hive: 32 بايت عشوائية مولّدة مرة واحدة
// ومحفوظة في التخزين الآمن للنظام (Keystore/Keychain عبر
// flutter_secure_storage)، لا في Hive نفسه ولا في الكود.
// يُستخدم المفتاح لفتح كل الصناديق عبر HiveAesCipher.
// القراءة والكتابة قابلة للحقن (للاختبارات)؛ والافتراضي هو
// FlutterSecureStorage الحقيقي.

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class HiveEncryptionKeyProvider {
  HiveEncryptionKeyProvider({
    Future<String?> Function(String key)? read,
    Future<void> Function(String key, String value)? write,
  })  : _read = read ??
            ((key) => const FlutterSecureStorage().read(key: key)),
        _write = write ??
            ((key, value) =>
                const FlutterSecureStorage().write(key: key, value: value));

  final Future<String?> Function(String key) _read;
  final Future<void> Function(String key, String value) _write;

  static const String _keyName = 'dukkan_hive_key';

  /// يولّد مفتاح تشفير جديداً (32 بايت عشوائية) بلا حفظ.
  static Uint8List generateKey() => Uint8List.fromList(
        List<int>.generate(32, (_) => Random.secure().nextInt(256)),
      );

  /// يقرأ المفتاح المحفوظ بلا توليد؛ null إن لم يوجد أو كان تالفاً.
  Future<Uint8List?> peekKey() async {
    final stored = await _read(_keyName);
    if (stored == null) return null;
    try {
      final bytes = base64Decode(stored);
      if (bytes.length == 32) return Uint8List.fromList(bytes);
    } catch (_) {
      // قيمة تالفة.
    }
    return null;
  }

  /// يحفظ مفتاح تشفير في التخزين الآمن.
  Future<void> storeKey(Uint8List key) async {
    await _write(_keyName, base64Encode(key));
  }

  /// يعيد مفتاح التشفير المحفوظ، أو يولّد واحداً جديداً ويحفظه
  /// إن لم يوجد أو كان تالفاً (ليس 32 بايت base64 صالحاً).
  Future<Uint8List> getOrCreateKey() async {
    final existing = await peekKey();
    if (existing != null) return existing;
    final key = generateKey();
    await storeKey(key);
    return key;
  }
}
