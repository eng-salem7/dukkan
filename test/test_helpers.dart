// مساعد اختبارات: يهيّئ Hive في مجلد مؤقت ويفتح صناديق المخزن المحلي.

import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:dukkan/core/local_store.dart';

Future<Directory> initTestStore() async {
  final dir = await Directory.systemTemp.createTemp('dukkan_test_');
  Hive.init(dir.path);
  await LocalStore.instance.open();
  await LocalStore.instance.clearAll();
  return dir;
}

Future<void> disposeTestStore(Directory dir) async {
  await LocalStore.instance.close();
  await Hive.deleteFromDisk();
  if (await dir.exists()) {
    await dir.delete(recursive: true);
  }
}
