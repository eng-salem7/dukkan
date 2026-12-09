// شاشة طلبات الدكاكين لمدير المنصة (سالم) — المرحلة 8.
// تظهر تبويباً سابعاً في شاشة المالك لمن كان ملفه is_admin
// فقط (انظر app.dart). تعرض طلبات الدكاكين المعلّقة (الأقدم
// أولاً) مع رمز كل دكان وتاريخ طلبه، وزرا موافقة ورفض.
// الرفض بحوار تأكيد. عند الموافقة يصير رمز الدكان صالحاً
// لزبائنه، ويستطيع مالكه الدخول وإدارة دكانه.

import 'package:flutter/material.dart';
import '../../core/formatting.dart';
import '../../core/models.dart';
import '../../core/shop_service.dart';
import '../auth/auth_gate.dart';
import '../auth/shop_qr_code.dart';

class ShopRequestsScreen extends StatefulWidget {
  const ShopRequestsScreen({super.key, this.service});

  /// خدمة دكاكين قابلة للحقن (للاختبارات)؛ الافتراضي خدمة حية.
  final ShopService? service;

  @override
  State<ShopRequestsScreen> createState() => _ShopRequestsScreenState();
}

class _ShopRequestsScreenState extends State<ShopRequestsScreen> {
  ShopService get _service => widget.service ?? ShopService();

  var _loading = true;
  var _busyId = '';
  String? _message;
  var _requests = <Shop>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final requests = await _service.pendingShops();
    if (!mounted) return;
    setState(() {
      _requests = requests;
      _loading = false;
    });
  }

  Future<void> _decide(Shop shop, ShopStatus status) async {
    setState(() {
      _busyId = shop.id;
      _message = null;
    });
    final result = await _service.setShopStatus(shop, status);
    if (!mounted) return;
    setState(() => _busyId = '');
    if (!result.isOk) {
      setState(() => _message = result.error);
      return;
    }
    setState(() {
      _requests.removeWhere((s) => s.id == shop.id);
      _message = status == ShopStatus.approved
          ? 'تمت الموافقة على دكان ${shop.code} — صار رمزه صالحاً'
          : 'تم رفض دكان ${shop.code}';
    });
  }

  Future<void> _confirmReject(Shop shop) async {
    final confirmed = await showDialog<bool>(
      context: context,
      // الحوار يُدرج في Overlay خارج شجرة الشاشة، فلا يرث توطين
      // Flutter من النطاق الأب — يُغلَّف محتواه هنا مباشرة.
      builder: (context) => FlutterMaterialScope(
        child: AlertDialog(
          title: const Text('رفض دكان؟'),
          content: Text(
            'سيُرفض طلب دكان ${shop.code}، ولن يعمل رمزه. '
            'يستطيع صاحبه تقديم طلب جديد برمز آخر.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('رفض'),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true) {
      await _decide(shop, ShopStatus.rejected);
    }
  }

  /// حوار رمز QR لدكان: يعرضه سالم لصاحب الدكان (أو يرسله
  /// له) فيعرضه بدوره لزبائنه فيمسحونه ويدخلون دكانه مباشرة.
  Future<void> _showShopQr(Shop shop) async {
    await showDialog<void>(
      context: context,
      builder: (context) => FlutterMaterialScope(
        child: AlertDialog(
          title: Text('رمز QR — دكان ${shop.code}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ShopQrCode(code: shop.code, size: 200),
              const SizedBox(height: 12),
              Text(
                'امسح هذا الرمز للدخول إلى دكان ${shop.code} مباشرة.',
                textAlign: TextAlign.center,
              ),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('إغلاق'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'طلبات انضمام (${_requests.length})',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            TextButton.icon(
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh),
              label: const Text('تحديث'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        const Text(
          'دكان جديد يبقى بانتظار موافقتك حتى يعمل رمزه '
          'ويستطيع مالكه الدخول.',
        ),
        const SizedBox(height: 12),
        if (_message != null) ...[
          Text(
            _message!,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
        ],
        if (_requests.isEmpty)
          const Text('لا توجد طلبات دكاكين معلّقة')
        else
          ..._requests.map(
            (shop) => Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'دكان ${shop.code}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                'طلب في ${formatDate(shop.createdAt)}',
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          key: Key('shop-qr-${shop.id}'),
                          icon: const Icon(Icons.qr_code_2),
                          tooltip: 'رمز QR للدكان',
                          onPressed: () => _showShopQr(shop),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        FilledButton(
                          key: Key('approve-shop-${shop.id}'),
                          onPressed: _busyId == shop.id
                              ? null
                              : () => _decide(shop, ShopStatus.approved),
                          child: const Text('موافقة'),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          key: Key('reject-shop-${shop.id}'),
                          onPressed: _busyId == shop.id
                              ? null
                              : () => _confirmReject(shop),
                          child: const Text('رفض'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
