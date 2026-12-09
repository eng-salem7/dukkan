// شاشة طلبات المالك — قائمة الطلبات الواردة من الزبائن عن بُعد.
// الجديد أولاً، مع اسم الزبون وجواله والمنتجات والمجموع والطريقة
// والعنوان (للتوصيل) والحالة، وأزرار حسب الحالة:
// قيد الانتظار ← تأكيد/إلغاء؛ مؤكد ← جاهز/إلغاء؛ جاهز ← تم
// التوصيل أو الاستلام/إلغاء؛ والحالات النهائية بلا أزرار.
// التأكيد يخصم المخزون (أو يُتمّ البيع الآجل لطلب الدين)،
// والإلغاء بعد التأكيد يرجع المخزون (انظر OrdersService).

import 'package:flutter/material.dart';
import '../../core/formatting.dart';
import '../../core/models.dart';
import '../../core/sync_service.dart';
import '../../core/theme.dart';
import '../products/products_repository.dart';
import 'orders_service.dart';

class OwnerOrdersScreen extends StatefulWidget {
  const OwnerOrdersScreen({super.key});

  @override
  State<OwnerOrdersScreen> createState() => _OwnerOrdersScreenState();
}

class _OwnerOrdersScreenState extends State<OwnerOrdersScreen> {
  final _ordersService = OrdersService();
  final _productsRepo = ProductsRepository();
  var _syncing = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  /// يسحب الطلبات الجديدة من Supabase عند فتح الشاشة وعند
  /// الضغط على تحديث — فالطلبات تُنشأ على أجهزة الزبائن.
  Future<void> _refresh() async {
    setState(() => _syncing = true);
    try {
      await SyncService().pullAll();
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _changeStatus(CustomerOrder order, OrderStatus next) async {
    final result = await _ordersService.setStatus(order, next);
    if (!mounted) return;
    setState(() {
      _message = result.isOk
          ? 'تم تحديث الطلب إلى «${next.label}»'
          : result.error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final orders = _ordersService.listOrders();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'الطلبات الواردة من الزبائن',
                      style: TextStyle(
                        fontSize: AppTextSizes.titleSmall,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: _syncing
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh),
                    tooltip: 'تحديث الطلبات',
                    onPressed: _syncing ? null : _refresh,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              const Text(
                'طلبات من جوالات الزبائن فقط — أما بيع الزبون الحاضر '
                'في الدكان ففي تبويب «نقطة البيع».',
                style: TextStyle(
                  fontSize: AppTextSizes.bodySmall,
                  color: AppColors.muted,
                ),
              ),
            ],
          ),
        ),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: Text(
              _message!,
              style: const TextStyle(color: AppColors.midGreen),
              textAlign: TextAlign.center,
            ),
          ),
        Expanded(
          child: orders.isEmpty
              ? const Center(child: Text('لا توجد طلبات بعد'))
              : ListView.builder(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  itemCount: orders.length,
                  itemBuilder: (context, index) =>
                      _orderCard(orders[index]),
                ),
        ),
      ],
    );
  }

  Widget _orderCard(CustomerOrder order) {
    final items = _ordersService.itemsOf(order.id);
    // زر الإجراء التالي واحد بارز، والإلغاء ثانوي بجانبه.
    final actions = _actionButtons(order);
    return Card(
      color: AppColors.surface,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    order.customerName,
                    style: const TextStyle(
                      fontSize: AppTextSizes.titleSmall,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  order.status.label,
                  style: TextStyle(
                    color: order.status == OrderStatus.cancelled
                        ? AppColors.danger
                        : order.status == OrderStatus.delivered
                            ? AppColors.midGreen
                            : AppColors.gold,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              '${order.customerPhone} • ${formatDate(order.createdAt)} '
              '${formatTime(order.createdAt)}',
              style: const TextStyle(
                fontSize: AppTextSizes.bodySmall,
                color: AppColors.muted,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            ...items.map((item) {
              final product = _productsRepo.findById(item.productId);
              return Text(
                '• ${product?.name ?? 'منتج محذوف'} — '
                '${formatQty(item.qty, product?.unit ?? 'قطعة')} × '
                '${formatYer(item.priceSnapshot)} = '
                '${formatYer(item.lineTotal)}',
              );
            }),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${order.method.label}'
                    '${order.method == OrderMethod.delivery && order.address.isNotEmpty ? ' • ${order.address}' : ''}',
                  ),
                ),
                Text(
                  formatYer(order.totalYer),
                  style: const TextStyle(
                    fontSize: AppTextSizes.titleSmall,
                    fontWeight: FontWeight.bold,
                    color: AppColors.gold,
                  ),
                ),
              ],
            ),
            if (!order.status.isTerminal) ...[
              const SizedBox(height: AppSpacing.sm),
              // الخطوة التالية مكتوبة نصاً فوق الزر، والزر نفسه
              // واحد بارز بعرض البطاقة — بلا تنقّل ولا أزرار متعددة.
              Text(
                _nextStepText(order),
                style: const TextStyle(
                  fontSize: AppTextSizes.bodySmall,
                  color: AppColors.muted,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Row(
                children: [
                  Expanded(child: actions.first),
                  const SizedBox(width: AppSpacing.sm),
                  ...actions.skip(1),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// نص الخطوة التالية حسب حالة الطلب — يشرح زر الإجراء الواحد.
  String _nextStepText(CustomerOrder order) {
    switch (order.status) {
      case OrderStatus.pending:
        return 'الخطوة التالية: تأكيد الطلب (يخصم المخزون)';
      case OrderStatus.confirmed:
        return 'الخطوة التالية: تجهيز الطلب';
      case OrderStatus.ready:
        return order.method == OrderMethod.pickup
            ? 'الخطوة التالية: تسليم الطلب للزبون عند استلامه'
            : 'الخطوة التالية: إتمام التوصيل';
      case OrderStatus.delivered:
      case OrderStatus.cancelled:
        return '';
    }
  }

  List<Widget> _actionButtons(CustomerOrder order) {
    final buttons = <Widget>[];
    switch (order.status) {
      case OrderStatus.pending:
        buttons.add(
          FilledButton(
            key: Key('order-confirm-${order.id}'),
            onPressed: () =>
                _changeStatus(order, OrderStatus.confirmed),
            child: const Text('تأكيد'),
          ),
        );
        break;
      case OrderStatus.confirmed:
        buttons.add(
          FilledButton(
            key: Key('order-ready-${order.id}'),
            onPressed: () => _changeStatus(order, OrderStatus.ready),
            child: const Text('جاهز'),
          ),
        );
        break;
      case OrderStatus.ready:
        buttons.add(
          FilledButton(
            key: Key('order-deliver-${order.id}'),
            onPressed: () =>
                _changeStatus(order, OrderStatus.delivered),
            child: Text(
              order.method == OrderMethod.pickup
                  ? 'تم الاستلام'
                  : 'تم التوصيل',
            ),
          ),
        );
        break;
      case OrderStatus.delivered:
      case OrderStatus.cancelled:
        break;
    }
    if (order.status != OrderStatus.delivered &&
        order.status != OrderStatus.cancelled) {
      buttons.add(
        OutlinedButton(
          key: Key('order-cancel-${order.id}'),
          onPressed: () => _changeStatus(order, OrderStatus.cancelled),
          child: const Text('إلغاء'),
        ),
      );
    }
    return buttons;
  }
}
