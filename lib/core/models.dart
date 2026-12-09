// نماذج بيانات دكان — خرائط Hive/Supabase بدون توليد كود.
// كل نموذج يتحوّل إلى Map<String, dynamic> ليُخزَّن محلياً في Hive
// ويُزامَن كما هو مع جداول Supabase (نفس أسماء الأعمدة).

/// نوع البيع: كاش أو آجل (دين).
enum SaleType { cash, credit }

extension SaleTypeX on SaleType {
  String get value => name;
  String get label => this == SaleType.cash ? 'كاش' : 'آجل';
  static SaleType fromValue(String value) =>
      value == 'credit' ? SaleType.credit : SaleType.cash;
}

/// نوع حركة دفتر الديون: دين جديد أو تسديد.
enum DebtKind { debt, payment }

extension DebtKindX on DebtKind {
  String get value => name;
  String get label => this == DebtKind.debt ? 'دين' : 'تسديد';
  static DebtKind fromValue(String value) =>
      value == 'payment' ? DebtKind.payment : DebtKind.debt;
}

class Category {
  Category({required this.id, required this.name, this.sortOrder = 0});
  final String id;
  final String name;
  final int sortOrder;

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'sort_order': sortOrder,
      };

  factory Category.fromMap(Map<String, dynamic> map) => Category(
        id: map['id'] as String,
        name: map['name'] as String,
        sortOrder: (map['sort_order'] as num?)?.toInt() ?? 0,
      );
}

class Product {
  const Product({
    required this.id,
    required this.categoryId,
    required this.name,
    required this.priceYer,
    this.barcode = '',
    this.unit = 'قطعة',
    this.stock = 0,
    this.lowStockThreshold = 0,
    this.isActive = true,
    this.imagePath = '',
    this.description = '',
    this.costPrice,
  });

  final String id;
  final String categoryId;
  final String name;
  final double priceYer;
  final String barcode;
  final String unit;
  final double stock;
  final double lowStockThreshold;
  final bool isActive;

  /// مسار صورة المنتج: رابط عام في Storage (الحاوية
  /// product-images) عند الرفع، أو مسار ملف محفوظ على جهاز
  /// المالك عند غياب الربط أو الاتصال؛ فارغ = بلا صورة.
  /// الرابط يراه أي جهاز، أما المسار المحلي فصالح على جهاز
  /// المالك فقط حتى يُرفع (انظر ProductImageSync).
  final String imagePath;

  /// وصف اختياري للمنتج (يظهر في قائمة المنتجات).
  final String description;

  /// سعر الشراء/التكلفة اختياري (للمقارنة مع سعر البيع).
  final double? costPrice;

  /// هل للمنتج صورة محفوظة؟
  bool get hasImage => imagePath.isNotEmpty;

  /// هل المخزون عند حد النقص أو دونه؟
  bool get isLowStock => stock <= lowStockThreshold;

  Product copyWith({
    String? categoryId,
    String? name,
    double? priceYer,
    String? barcode,
    String? unit,
    double? stock,
    double? lowStockThreshold,
    bool? isActive,
    String? imagePath,
    String? description,
    double? costPrice,
  }) =>
      Product(
        id: id,
        categoryId: categoryId ?? this.categoryId,
        name: name ?? this.name,
        priceYer: priceYer ?? this.priceYer,
        barcode: barcode ?? this.barcode,
        unit: unit ?? this.unit,
        stock: stock ?? this.stock,
        lowStockThreshold: lowStockThreshold ?? this.lowStockThreshold,
        isActive: isActive ?? this.isActive,
        imagePath: imagePath ?? this.imagePath,
        description: description ?? this.description,
        costPrice: costPrice ?? this.costPrice,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'category_id': categoryId,
        'name': name,
        'price_yer': priceYer,
        'barcode': barcode,
        'unit': unit,
        'stock': stock,
        'low_stock_threshold': lowStockThreshold,
        'is_active': isActive,
        'image_path': imagePath,
        'description': description,
        'cost_price': costPrice,
      };

  factory Product.fromMap(Map<String, dynamic> map) => Product(
        id: map['id'] as String,
        categoryId: map['category_id'] as String? ?? '',
        name: map['name'] as String,
        priceYer: (map['price_yer'] as num).toDouble(),
        barcode: map['barcode'] as String? ?? '',
        unit: map['unit'] as String? ?? 'قطعة',
        stock: (map['stock'] as num? ?? 0).toDouble(),
        lowStockThreshold: (map['low_stock_threshold'] as num? ?? 0).toDouble(),
        isActive: map['is_active'] as bool? ?? true,
        imagePath: map['image_path'] as String? ?? '',
        description: map['description'] as String? ?? '',
        costPrice: (map['cost_price'] as num?)?.toDouble(),
      );
}

class Customer {
  Customer({
    required this.id,
    required this.name,
    this.phone = '',
    this.notes = '',
    this.pinHash = '',
    this.pinSalt = '',
    this.isActive = true,
    this.isApproved = true,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  final String id;
  final String name;
  final String phone;
  final String notes;

  /// تجزئة كلمة مرور الطلب (PIN) مع ملحها؛ فارغان = زبون دفتر فقط بلا حساب دخول.
  final String pinHash;
  final String pinSalt;

  /// false تعني الحساب معطّل ولا يستطيع الزبون الدخول.
  final bool isActive;

  /// هل وافق المالك على انضمام هذا الزبون؟ (موافقة المالك —
  /// ترحيل 0005). الزبون الذي أضافه المالك بنفسه موافق عليه
  /// أصلاً؛ أما المسجّل ذاتياً فينتظر موافقة المالك فلا يتصفح
  /// ولا يطلب قبلها. القيمة الافتراضية true للصفوف القديمة
  /// (قبل عمود is_approved) ولزبائن المالك.
  final bool isApproved;

  /// تاريخ إنشاء السجل (تاريخ التسجيل — يظهر في طلبات الانضمام).
  final DateTime createdAt;

  /// هل لهذا الزبون حساب دخول للطلب والشراء بالدين؟
  bool get hasAccount => pinHash.isNotEmpty;

  Customer copyWith({
    String? name,
    String? phone,
    String? notes,
    String? pinHash,
    String? pinSalt,
    bool? isActive,
    bool? isApproved,
    DateTime? createdAt,
  }) =>
      Customer(
        id: id,
        name: name ?? this.name,
        phone: phone ?? this.phone,
        notes: notes ?? this.notes,
        pinHash: pinHash ?? this.pinHash,
        pinSalt: pinSalt ?? this.pinSalt,
        isActive: isActive ?? this.isActive,
        isApproved: isApproved ?? this.isApproved,
        createdAt: createdAt ?? this.createdAt,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'phone': phone,
        'notes': notes,
        'pin_hash': pinHash,
        'pin_salt': pinSalt,
        'is_active': isActive,
        'is_approved': isApproved,
        'created_at': createdAt.toIso8601String(),
      };

  factory Customer.fromMap(Map<String, dynamic> map) => Customer(
        id: map['id'] as String,
        name: map['name'] as String,
        phone: map['phone'] as String? ?? '',
        notes: map['notes'] as String? ?? '',
        pinHash: map['pin_hash'] as String? ?? '',
        pinSalt: map['pin_salt'] as String? ?? '',
        isActive: map['is_active'] as bool? ?? true,
        isApproved: map['is_approved'] as bool? ?? true,
        createdAt: map['created_at'] == null
            ? null
            : DateTime.parse(map['created_at'] as String),
      );
}

class Sale {
  Sale({
    required this.id,
    this.customerId,
    required this.type,
    required this.totalYer,
    required this.paidYer,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  final String id;
  final String? customerId;
  final SaleType type;
  final double totalYer;
  final double paidYer;
  final DateTime createdAt;

  /// المتبقي على الزبون في بيع آجل (صفر للكاش المكتمل).
  double get remainingYer => totalYer - paidYer;

  Map<String, dynamic> toMap() => {
        'id': id,
        'customer_id': customerId,
        'type': type.value,
        'total_yer': totalYer,
        'paid_yer': paidYer,
        'created_at': createdAt.toIso8601String(),
      };

  factory Sale.fromMap(Map<String, dynamic> map) => Sale(
        id: map['id'] as String,
        customerId: map['customer_id'] as String?,
        type: SaleTypeX.fromValue(map['type'] as String? ?? 'cash'),
        totalYer: (map['total_yer'] as num).toDouble(),
        paidYer: (map['paid_yer'] as num).toDouble(),
        createdAt: DateTime.parse(map['created_at'] as String),
      );
}

class SaleItem {
  const SaleItem({
    required this.id,
    required this.saleId,
    required this.productId,
    required this.qty,
    required this.priceSnapshot,
  });

  final String id;
  final String saleId;
  final String productId;
  final double qty;
  final double priceSnapshot;

  double get lineTotal => qty * priceSnapshot;

  Map<String, dynamic> toMap() => {
        'id': id,
        'sale_id': saleId,
        'product_id': productId,
        'qty': qty,
        'price_snapshot': priceSnapshot,
      };

  factory SaleItem.fromMap(Map<String, dynamic> map) => SaleItem(
        id: map['id'] as String,
        saleId: map['sale_id'] as String,
        productId: map['product_id'] as String,
        qty: (map['qty'] as num).toDouble(),
        priceSnapshot: (map['price_snapshot'] as num).toDouble(),
      );
}

class DebtEntry {
  DebtEntry({
    required this.id,
    required this.customerId,
    this.saleId,
    required this.kind,
    required this.amountYer,
    required this.balanceAfter,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  final String id;
  final String customerId;
  final String? saleId;
  final DebtKind kind;
  final double amountYer;
  final double balanceAfter;
  final DateTime createdAt;

  Map<String, dynamic> toMap() => {
        'id': id,
        'customer_id': customerId,
        'sale_id': saleId,
        'kind': kind.value,
        'amount_yer': amountYer,
        'balance_after': balanceAfter,
        'created_at': createdAt.toIso8601String(),
      };

  factory DebtEntry.fromMap(Map<String, dynamic> map) => DebtEntry(
        id: map['id'] as String,
        customerId: map['customer_id'] as String,
        saleId: map['sale_id'] as String?,
        kind: DebtKindX.fromValue(map['kind'] as String? ?? 'debt'),
        amountYer: (map['amount_yer'] as num).toDouble(),
        balanceAfter: (map['balance_after'] as num).toDouble(),
        createdAt: DateTime.parse(map['created_at'] as String),
      );
}

/// طريقة استلام طلب الزبون عن بُعد (المرحلة 7).
enum OrderMethod { delivery, pickup, credit }

extension OrderMethodX on OrderMethod {
  String get value => name;

  String get label => switch (this) {
        OrderMethod.delivery => 'توصيل (كاش عند الاستلام)',
        OrderMethod.pickup => 'استلام من الدكان',
        OrderMethod.credit => 'بالدين',
      };

  static OrderMethod fromValue(String value) => switch (value) {
        'delivery' => OrderMethod.delivery,
        'pickup' => OrderMethod.pickup,
        _ => OrderMethod.credit,
      };
}

/// حالة طلب الزبون: قيد الانتظار ← تأكيد ← جاهز ← تم التوصيل/الاستلام.
/// الإلغاء ممكن من قيد الانتظار أو التأكيد أو الجاهز فقط.
enum OrderStatus { pending, confirmed, ready, delivered, cancelled }

extension OrderStatusX on OrderStatus {
  String get value => name;

  String get label => switch (this) {
        OrderStatus.pending => 'قيد الانتظار',
        OrderStatus.confirmed => 'مؤكد',
        OrderStatus.ready => 'جاهز',
        OrderStatus.delivered => 'تم التوصيل/الاستلام',
        OrderStatus.cancelled => 'ملغى',
      };

  static OrderStatus fromValue(String value) => switch (value) {
        'pending' => OrderStatus.pending,
        'confirmed' => OrderStatus.confirmed,
        'ready' => OrderStatus.ready,
        'delivered' => OrderStatus.delivered,
        'cancelled' => OrderStatus.cancelled,
        _ => OrderStatus.pending,
      };

  /// هل الحالة نهائية (لا انتقال بعدها)؟
  bool get isTerminal =>
      this == OrderStatus.delivered || this == OrderStatus.cancelled;

  /// الانتقالات المسموحة من هذه الحالة.
  List<OrderStatus> get allowedNext => switch (this) {
        OrderStatus.pending => [OrderStatus.confirmed, OrderStatus.cancelled],
        OrderStatus.confirmed => [OrderStatus.ready, OrderStatus.cancelled],
        OrderStatus.ready => [OrderStatus.delivered, OrderStatus.cancelled],
        OrderStatus.delivered => [],
        OrderStatus.cancelled => [],
      };
}

/// طلب زبون عن بُعد (المرحلة 7).
/// يُنشأ على جهاز الزبون بمعرّف UUID ويُدفع إلى Supabase بإدخال
/// مجهول (الزبون بلا حساب Supabase Auth)؛ ويقرأه المالك من جهازه.
/// customerId معرّف محلي لسجل الزبون (قد لا يوجد على جهاز المالك
/// بعد — الربط الأساسي برقم الجوال والاسم).
class CustomerOrder {
  CustomerOrder({
    required this.id,
    this.customerId,
    required this.customerName,
    required this.customerPhone,
    required this.method,
    this.address = '',
    this.status = OrderStatus.pending,
    required this.totalYer,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  final String id;
  final String? customerId;
  final String customerName;
  final String customerPhone;
  final OrderMethod method;
  final String address;
  final OrderStatus status;
  final double totalYer;
  final DateTime createdAt;

  CustomerOrder copyWith({
    String? customerId,
    String? customerName,
    String? customerPhone,
    OrderMethod? method,
    String? address,
    OrderStatus? status,
    double? totalYer,
  }) =>
      CustomerOrder(
        id: id,
        customerId: customerId ?? this.customerId,
        customerName: customerName ?? this.customerName,
        customerPhone: customerPhone ?? this.customerPhone,
        method: method ?? this.method,
        address: address ?? this.address,
        status: status ?? this.status,
        totalYer: totalYer ?? this.totalYer,
        createdAt: createdAt,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'customer_id': customerId,
        'customer_name': customerName,
        'customer_phone': customerPhone,
        'method': method.value,
        'address': address,
        'status': status.value,
        'total_yer': totalYer,
        'created_at': createdAt.toIso8601String(),
      };

  factory CustomerOrder.fromMap(Map<String, dynamic> map) => CustomerOrder(
        id: map['id'] as String,
        customerId: map['customer_id'] as String?,
        customerName: map['customer_name'] as String? ?? '',
        customerPhone: map['customer_phone'] as String? ?? '',
        method: OrderMethodX.fromValue(map['method'] as String? ?? 'credit'),
        address: map['address'] as String? ?? '',
        status: OrderStatusX.fromValue(map['status'] as String? ?? 'pending'),
        totalYer: (map['total_yer'] as num).toDouble(),
        createdAt: DateTime.parse(map['created_at'] as String),
      );
}

/// صنف من أصناف طلب الزبون (سعر لحظة الطلب محفوظ كنسخة).
class OrderItem {
  const OrderItem({
    required this.id,
    required this.orderId,
    required this.productId,
    required this.qty,
    required this.priceSnapshot,
  });

  final String id;
  final String orderId;
  final String productId;
  final double qty;
  final double priceSnapshot;

  double get lineTotal => qty * priceSnapshot;

  Map<String, dynamic> toMap() => {
        'id': id,
        'order_id': orderId,
        'product_id': productId,
        'qty': qty,
        'price_snapshot': priceSnapshot,
      };

  factory OrderItem.fromMap(Map<String, dynamic> map) => OrderItem(
        id: map['id'] as String,
        orderId: map['order_id'] as String,
        productId: map['product_id'] as String,
        qty: (map['qty'] as num).toDouble(),
        priceSnapshot: (map['price_snapshot'] as num).toDouble(),
      );
}
