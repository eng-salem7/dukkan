// البحث بالباركود — منطق بلا كاميرا ولا واجهة ليُختبَر وحده.
// الترتيب: قاعدة الدكان أولاً (مطابقة تامة مع حقل barcode فقط)،
// ثم قاعدة Open Food Facts العامة المجانية لجلب الاسم فقط.
// السعر دائماً من الدكان نفسه أو يدخله المالك — لا أسعار مخترعة أبداً.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/formatting.dart';
import '../../core/models.dart';
import '../products/products_repository.dart';

/// يُرمى عند تعذّر الوصول إلى القاعدة العامة بسبب الشبكة
/// (لا اتصال، مهلة، خطأ شبكة) — ليُميَّز عن «غير معروف».
class BarcodeOfflineException implements Exception {
  const BarcodeOfflineException([this.message = 'لا يوجد اتصال بالإنترنت']);
  final String message;
}

/// يوحّد الباركود قبل المطابقة: إزالة كل الفراغات (خارجية
/// وداخلية — فباركود محفوظ مثل «6223 001234567» يجب أن يطابق
/// المسح «6223001234567») وتحويل الأرقام المشرقية إلى لاتينية
/// (قد يُدخَل يدوياً بأي منهما).
String normalizeBarcode(String raw) =>
    toLatinDigits(raw).replaceAll(RegExp(r'\s+'), '');

/// يستخرج اسم المنتج من استجابة Open Food Facts
/// (GET ‎/api/v2/product/CODE.json‎ حيث CODE هو الباركود) أو null إن لم يوجد اسم.
/// يُفضَّل الاسم العربي عند توفره، ثم الاسم العام، ثم الاسم الوصفي.
/// لا يُستخرج أي سعر من هنا إطلاقاً — القاعدة العامة لا تعطي
/// سعراً موثوقاً لدكان يمني، والسعر من الدكان أو من المالك فقط.
String? parseOpenFoodFactsName(Map<String, dynamic> json) {
  final product = json['product'];
  if (product is! Map<String, dynamic>) {
    return null;
  }
  for (final key in ['product_name_ar', 'product_name', 'generic_name']) {
    final value = product[key];
    if (value is String && value.trim().isNotEmpty) {
      return value.trim();
    }
  }
  return null;
}

/// دالة جلب قابلة للحقن في الاختبارات: تعيد خريطة استجابة
/// Open Food Facts، أو null إن لم يوجد المنتج فيها،
/// وترمي [BarcodeOfflineException] عند تعذّر الاتصال.
typedef OpenFoodFactsFetcher = Future<Map<String, dynamic>?> Function(
  String barcode,
);

/// الجلب الحقيقي من Open Food Facts عبر HttpClient مباشرة
/// (بلا حزمة http إضافية). مهلة ٨ ثوانٍ.
Future<Map<String, dynamic>?> fetchFromOpenFoodFacts(String barcode) async {
  final client = HttpClient();
  client.connectionTimeout = const Duration(seconds: 8);
  try {
    final uri = Uri.https(
      'world.openfoodfacts.org',
      '/api/v2/product/$barcode.json',
    );
    final request = await client.getUrl(uri);
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'Dukkan/1.0 (grocery store app; Yemen)',
    );
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response =
        await request.close().timeout(const Duration(seconds: 8));
    if (response.statusCode != HttpStatus.ok) {
      // 404 مثلاً = المنتج غير موجود في القاعدة العامة.
      return null;
    }
    final body = await response.transform(utf8.decoder).join();
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) {
      return null;
    }
    return decoded;
  } on SocketException {
    throw const BarcodeOfflineException();
  } on TimeoutException {
    throw const BarcodeOfflineException();
  } on HttpException {
    throw const BarcodeOfflineException();
  } finally {
    client.close();
  }
}

enum BarcodeLookupStatus {
  /// وُجد في قاعدة الدكان بسعره المسجّل.
  foundLocal,

  /// غير مسجّل في الدكان، لكن القاعدة العامة أعطت اسمه
  /// (بلا سعر — يؤكده المالك مرة واحدة عند الحفظ).
  foundOnline,

  /// لا في الدكان ولا في القاعدة العامة.
  unknown,

  /// تعذّر الوصول إلى القاعدة العامة (لا اتصال).
  offline,
}

/// نتيجة البحث بالباركود.
class BarcodeLookupResult {
  const BarcodeLookupResult._({
    required this.status,
    required this.barcode,
    this.product,
    this.onlineName,
  });

  /// ليست const لأنها تقرأ حقلاً من المنتج الممرَّر.
  BarcodeLookupResult.foundLocal(Product product)
      : this._(
          status: BarcodeLookupStatus.foundLocal,
          barcode: product.barcode,
          product: product,
        );

  const BarcodeLookupResult.foundOnline({
    required String barcode,
    required String name,
  }) : this._(
          status: BarcodeLookupStatus.foundOnline,
          barcode: barcode,
          onlineName: name,
        );

  const BarcodeLookupResult.unknown(String barcode)
      : this._(status: BarcodeLookupStatus.unknown, barcode: barcode);

  const BarcodeLookupResult.offline(String barcode)
      : this._(status: BarcodeLookupStatus.offline, barcode: barcode);

  final BarcodeLookupStatus status;
  final String barcode;

  /// المنتج المسجّل في الدكان (عند foundLocal فقط).
  final Product? product;

  /// الاسم الآتي من القاعدة العامة (عند foundOnline فقط).
  final String? onlineName;

  bool get isFoundLocal => status == BarcodeLookupStatus.foundLocal;
  bool get isFoundOnline => status == BarcodeLookupStatus.foundOnline;
  bool get isUnknown => status == BarcodeLookupStatus.unknown;
  bool get isOffline => status == BarcodeLookupStatus.offline;
}

/// يبحث بالباركود: الدكان أولاً، ثم Open Food Facts.
class BarcodeLookupService {
  BarcodeLookupService({
    required this.productsRepository,
    OpenFoodFactsFetcher? fetcher,
  }) : _fetcher = fetcher ?? fetchFromOpenFoodFacts;

  final ProductsRepository productsRepository;
  final OpenFoodFactsFetcher _fetcher;

  Future<BarcodeLookupResult> lookup(String rawBarcode) async {
    final barcode = normalizeBarcode(rawBarcode);
    if (barcode.isEmpty) {
      return const BarcodeLookupResult.unknown('');
    }
    final local = productsRepository.findByBarcode(barcode);
    if (local != null) {
      return BarcodeLookupResult.foundLocal(local);
    }
    try {
      final json = await _fetcher(barcode);
      final name = json == null ? null : parseOpenFoodFactsName(json);
      if (name == null) {
        return BarcodeLookupResult.unknown(barcode);
      }
      return BarcodeLookupResult.foundOnline(barcode: barcode, name: name);
    } on BarcodeOfflineException {
      return BarcodeLookupResult.offline(barcode);
    }
  }
}
