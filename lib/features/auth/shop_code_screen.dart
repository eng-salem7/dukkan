// شاشة رمز الدكان الأولى (المرحلة 8 — دكاكين متعددة).
// الزبون يدخل رمز دكانه (مثل DK-0001) قبل التسجيل والتصفح؛
// والرمز يُحفظ محلياً في صندوق الجلسة فيُعرض التصفح والطلب
// من دكانه فقط في كل فتح لاحق. تظهر هذه الشاشة أولاً عند
// الربط بـ Supabase وغياب رمز محفوظ (انظر AuthGate)؛ وفي
// الوضع المحلي (دكان واحد بلا ربط) لا تظهر أصلاً.
// مكتبة Flutter الأصلية فقط (تُغلَّف بـ FlutterMaterialScope).

import 'package:flutter/material.dart';
import '../../core/shop_context.dart';
import '../barcode/barcode_scanner_screen.dart';
import 'shop_code_barcode.dart';

class ShopCodeScreen extends StatefulWidget {
  const ShopCodeScreen({super.key, this.checker, this.scanQrCode});

  /// فاحص رمز قابل للحقن (للاختبارات)؛ الافتراضي من سياق الدكان.
  final ShopCodeChecker? checker;

  /// ماسح رمز QR قابل للحقن (للاختبارات)؛ يعيد النص الممسوح
  /// أو null عند الإلغاء. الافتراضي يفتح شاشة الماسح بالكاميرا.
  final Future<String?> Function()? scanQrCode;

  @override
  State<ShopCodeScreen> createState() => _ShopCodeScreenState();
}

class _ShopCodeScreenState extends State<ShopCodeScreen> {
  final _codeController = TextEditingController();
  var _busy = false;
  String? _error;
  String? _message;

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final code = normalizeShopCode(_codeController.text);
    if (code.isEmpty) {
      setState(() {
        _error = 'أدخل رمز دكانك';
        _message = null;
      });
      return;
    }
    if (!isValidShopCode(code)) {
      setState(() {
        _error = 'الرمز بصيغة DK-0001 — أربعة أرقام بعد DK-';
        _message = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      final checker =
          widget.checker ?? ShopContext.instance.checkShopCode;
      final status = await checker(code);
      if (!mounted) return;
      switch (status) {
        case ShopCodeStatus.approved:
          // تبديل الدكان يمسح ذاكرة الدكان السابق أولاً حتى لا
          // يرى زبون دكان منتجات دكان سابق على الجهاز نفسه.
          final previous = ShopContext.instance.shopCode;
          if (previous != null && previous != code) {
            await ShopContext.instance.clearShopCache();
          }
          await ShopContext.instance.saveShopCode(code);
          // عند الحفظ يعيد AuthGate البناء إلى شاشة الدخول
          // تلقائياً (shopCodeNotifier).
          break;
        case ShopCodeStatus.pending:
          setState(() {
            _message = 'دكانك بانتظار موافقة سالم — سيعمل رمزك '
                'بعد اعتماد الدكان';
          });
          break;
        case ShopCodeStatus.rejected:
          setState(() {
            _error = 'رُفض طلب هذا الدكان — راجع سالم';
          });
          break;
        case ShopCodeStatus.notFound:
          setState(() {
            _error = 'الرمز غير صحيح — تأكد من رمز دكانك';
          });
          break;
        case ShopCodeStatus.unknown:
          setState(() {
            _error = 'تعذّر التحقق من الرمز — تحقق من الاتصال '
                'وحاول مجدداً';
          });
          break;
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  /// مسح رمز QR للدكان: يفتح الماسح بالكاميرا (أو الماسح
  /// المحقون في الاختبارات)، ويستخرج رمز الدكان من النص
  /// الممسوح فيملأ به الحقل ويرسله تلقائياً — أبسط من إدخاله
  /// يدوياً. قيمة بلا رمز دكان صالح (مثلاً باركود منتج) تُظهر
  /// خطأً واضحاً ويبقى الإدخال اليدوي بديلاً.
  Future<void> _scanQrCode() async {
    if (_busy) return;
    final raw = widget.scanQrCode != null
        ? await widget.scanQrCode!()
        : await Navigator.push<String>(
            context,
            MaterialPageRoute(
              builder: (_) => const BarcodeScannerScreen(
                title: 'مسح رمز QR للدكان',
                hint: 'وجّه الكاميرا نحو رمز QR الخاص بالدكان',
              ),
            ),
          );
    if (!mounted) return;
    // إلغاء المسح (رجوع بلا قراءة) لا يغيّر شيئاً ولا يُظهر خطأً.
    if (raw == null) return;
    final code = extractShopCodeFromScan(raw);
    if (code == null) {
      setState(() {
        _error =
            'هذا ليس رمز QR لدكان — امسح رمز QR الخاص بالدكان (DK-0001)';
        _message = null;
      });
      return;
    }
    _codeController.text = code;
    setState(() {
      _error = null;
      _message = null;
    });
    await _submit();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('دكان')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'رمز دكانك',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'أدخل رمز الدكان الذي تطلب منه (يعطيك إياه صاحب '
                    'الدكان) لتصفح منتجاته وتطلب منها — كل دكان له '
                    'رمزه الخاص. أو امسح رمز QR الخاص بالدكان '
                    'فيُملأ الرمز تلقائياً.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  TextField(
                    controller: _codeController,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: 'رمز الدكان (مثل DK-0001)',
                      prefixIcon: Icon(Icons.store),
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _submit(),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    key: const Key('shop-code-scan-qr'),
                    onPressed: _busy ? null : _scanQrCode,
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('مسح رمز QR للدكان'),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                  if (_message != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _message!,
                      textAlign: TextAlign.center,
                    ),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                    key: const Key('shop-code-submit'),
                    onPressed: _busy ? null : _submit,
                    child: _busy
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('متابعة'),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => ShopContext.instance.ownerModeNotifier
                            .value = true,
                    child: const Text('أنا صاحب دكان — دخول المالك'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
