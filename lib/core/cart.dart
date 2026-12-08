// سلة نقطة البيع: إضافة بالبحث أو الباركود، تعديل كمية، إلغاء.
// التحقق من المخزون هنا قبل إتمام البيع، ورسالة واضحة عند تجاوزه.

import '../core/models.dart';

/// نتيجة محاولة إضافة/تعديل كمية في السلة.
class CartResult {
  const CartResult.ok() : error = null;
  const CartResult.error(this.error);
  final String? error;
  bool get isOk => error == null;
}

class CartLine {
  CartLine({required this.product, required this.qty});
  final Product product;
  double qty;

  double get lineTotal => qty * product.priceYer;
}

class Cart {
  final List<CartLine> _lines = [];

  List<CartLine> get lines => List.unmodifiable(_lines);
  bool get isEmpty => _lines.isEmpty;
  int get itemCount => _lines.length;

  double get total =>
      _lines.fold(0, (sum, line) => sum + line.lineTotal);

  CartLine? lineFor(String productId) {
    for (final line in _lines) {
      if (line.product.id == productId) {
        return line;
      }
    }
    return null;
  }

  /// يضيف منتجاً (كمية ١) أو يزيد كميته إن كان موجوداً.
  /// يرفض الكمية التي تتجاوز المخزون المتاح برسالة واضحة.
  CartResult add(Product product, {double qty = 1}) {
    if (!product.isActive) {
      return const CartResult.error('هذا المنتج غير مفعّل');
    }
    final existing = lineFor(product.id);
    final nextQty = (existing?.qty ?? 0) + qty;
    if (nextQty > product.stock) {
      return CartResult.error(
        'الكمية المطلوبة من «${product.name}» أكبر من المخزون المتاح '
        '(${product.stock.toStringAsFixed(product.stock.truncateToDouble() == product.stock ? 0 : 2)} ${product.unit})',
      );
    }
    if (existing != null) {
      existing.qty = nextQty;
    } else {
      _lines.add(CartLine(product: product, qty: qty));
    }
    return const CartResult.ok();
  }

  /// يضبط كمية سطر؛ صفر أو أقل يحذف السطر.
  CartResult setQty(String productId, double qty) {
    final line = lineFor(productId);
    if (line == null) {
      return const CartResult.error('المنتج غير موجود في السلة');
    }
    if (qty <= 0) {
      _lines.remove(line);
      return const CartResult.ok();
    }
    if (qty > line.product.stock) {
      return CartResult.error(
        'الكمية المطلوبة من «${line.product.name}» أكبر من المخزون المتاح',
      );
    }
    line.qty = qty;
    return const CartResult.ok();
  }

  void remove(String productId) {
    _lines.removeWhere((line) => line.product.id == productId);
  }

  void clear() => _lines.clear();
}
