// شاشة مسح الباركود بالكاميرا (حزمة mobile_scanner).
// تعيد الباركود المقروء عبر Navigator.pop، أو null عند الإلغاء.
// تمنع القراءة المكررة: أول قراءة صالحة توقف الكاميرا وتغلق الشاشة.
// معها إدخال يدوي للباركود (لمن لا كاميرا لديه، أو باركود تالف الطباعة).

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../../core/theme.dart';

class BarcodeScannerScreen extends StatefulWidget {
  const BarcodeScannerScreen({super.key});

  @override
  State<BarcodeScannerScreen> createState() => _BarcodeScannerScreenState();
}

class _BarcodeScannerScreenState extends State<BarcodeScannerScreen> {
  late final MobileScannerController _controller;
  final _manualController = TextEditingController();
  var _handled = false;
  var _torchOn = false;

  @override
  void initState() {
    super.initState();
    _controller = MobileScannerController(
      detectionSpeed: DetectionSpeed.noDuplicates,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    _manualController.dispose();
    super.dispose();
  }

  /// أول قراءة صالحة: أوقف الكاميرا وأعد الباركود إلى نقطة البيع.
  Future<void> _accept(String? rawValue) async {
    final code = rawValue?.trim() ?? '';
    if (_handled || code.isEmpty) {
      return;
    }
    _handled = true;
    await _controller.stop();
    if (mounted) {
      Navigator.pop(context, code);
    }
  }

  void _submitManual() {
    final code = _manualController.text.trim();
    if (code.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('أدخل الباركود أولاً')),
      );
      return;
    }
    Navigator.pop(context, code);
  }

  Future<void> _toggleTorch() async {
    await _controller.toggleTorch();
    if (mounted) {
      setState(() => _torchOn = !_torchOn);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('مسح باركود'),
        actions: [
          IconButton(
            icon: Icon(_torchOn ? Icons.flash_on : Icons.flash_off),
            tooltip: 'الكشّاف',
            onPressed: _toggleTorch,
          ),
          IconButton(
            icon: const Icon(Icons.cameraswitch),
            tooltip: 'تبديل الكاميرا',
            onPressed: () => _controller.switchCamera(),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              alignment: Alignment.center,
              children: [
                MobileScanner(
                  controller: _controller,
                  onDetect: (capture) {
                    for (final barcode in capture.barcodes) {
                      if (barcode.rawValue != null &&
                          barcode.rawValue!.trim().isNotEmpty) {
                        _accept(barcode.rawValue);
                        break;
                      }
                    }
                  },
                  errorBuilder: (context, error) {
                    final denied = error.errorCode ==
                        MobileScannerErrorCode.permissionDenied;
                    return Container(
                      color: AppColors.cream,
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.no_photography, size: 48),
                          const SizedBox(height: 12),
                          Text(
                            denied
                                ? 'تعذّر الوصول إلى الكاميرا — الإذن مرفوض. '
                                    'فعّل إذن الكاميرا من إعدادات التطبيق '
                                    'ثم أعد المحاولة، أو أدخل الباركود يدوياً بالأسفل.'
                                : 'تعذّر تشغيل الكاميرا — أدخل الباركود يدوياً بالأسفل.',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('رجوع'),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                // إطار يوجّه المالك لوضع الباركود داخله.
                IgnorePointer(
                  child: Container(
                    width: 260,
                    height: 160,
                    decoration: BoxDecoration(
                      border: Border.all(color: AppColors.gold, width: 3),
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const Positioned(
                  bottom: 16,
                  child: Text(
                    'وجّه الكاميرا نحو باركود المنتج',
                    style: TextStyle(color: Colors.white, fontSize: 16),
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.all(12),
            color: AppColors.surfaceWarm,
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _manualController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'أو أدخل الباركود يدوياً',
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _submitManual(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _submitManual,
                  child: const Text('بحث'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
