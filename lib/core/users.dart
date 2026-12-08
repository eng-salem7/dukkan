// ملف مالك الدكان — كود خالص بلا أي اعتماد على واجهات.
// الدكان له مالك واحد بكل الصلاحيات (منتجات، مبيعات، ديون، تقارير،
// إدارة الزبائن)؛ فلا يوجد تمييز أدوار هنا.
// حسابات الزبائن ليست ملفات مستخدمين: الزبون سجل في جدول customers
// مع كلمة مرور (PIN) اختيارية للدخول والطلب بالدين (انظر models.dart
// و customer_auth.dart).
// الملف محفوظ في جدول profiles في Supabase، وينعكس محلياً في صندوق app_users.

/// ملف مالك الدكان — يطابق جدول profiles في Supabase
/// (نفس أسماء الأعمدة) ويُخزَّن محلياً في صندوق app_users.
class AppUser {
  AppUser({
    required this.id,
    required this.email,
    this.isActive = true,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  /// المعرّف: في وضع Supabase هو معرّف auth.users (UUID)،
  /// وفي الوضع المحلي معرّف محلي من LocalStore.
  final String id;

  /// البريد الإلكتروني (اسم الدخول).
  final String email;

  /// false تعني الحساب معطّل ولا يستطيع الدخول.
  final bool isActive;

  final DateTime createdAt;

  /// معرّف الدكان الذي تنتمي إليه سجلات هذا المستخدم: نفسه دائماً.
  String get shopOwnerId => id;

  AppUser copyWith({
    String? email,
    bool? isActive,
  }) =>
      AppUser(
        id: id,
        email: email ?? this.email,
        isActive: isActive ?? this.isActive,
        createdAt: createdAt,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'email': email,
        'is_active': isActive,
        'created_at': createdAt.toIso8601String(),
      };

  factory AppUser.fromMap(Map<String, dynamic> map) => AppUser(
        id: map['id'] as String,
        email: map['email'] as String,
        isActive: map['is_active'] as bool? ?? true,
        createdAt: map['created_at'] == null
            ? DateTime.now()
            : DateTime.parse(map['created_at'] as String),
      );
}
