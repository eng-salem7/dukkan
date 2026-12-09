// اختبارات واجهة دكان: دخول المالك، والتبويبات الأربعة،
// ودخول الزبون وطلبه بالدين.
// الدكان له مالك واحد وزبائن يطلبون؛ فلا أمين صندوق ولا إدارة موظفين هنا.

import 'dart:io';
import 'package:dukkan/app.dart';
import 'package:dukkan/core/auth_service.dart';
import 'package:dukkan/core/cart.dart';
import 'package:dukkan/core/customer_auth.dart';
import 'package:dukkan/core/local_auth_store.dart';
import 'package:dukkan/core/local_store.dart';
import 'package:dukkan/core/login_lockout.dart';
import 'package:dukkan/core/models.dart';
import 'package:dukkan/features/debts/debts_repository.dart';
import 'package:dukkan/features/orders/orders_service.dart';
import 'package:dukkan/features/pos/pos_service.dart';
import 'package:dukkan/features/products/products_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'test_helpers.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await initTestStore();
    AuthService.instance.currentUser.value = null;
    CustomerAuthService.instance.currentCustomer.value = null;
  });

  tearDown(() async {
    AuthService.instance.currentUser.value = null;
    CustomerAuthService.instance.currentCustomer.value = null;
    await disposeTestStore(dir);
  });

  /// ينشئ مالكاً ويسجّل دخوله (الوضع المحلي).
  Future<void> signInAsOwner() async {
    final store = LocalAuthStore();
    await store.createUser(
      email: 'owner@dukkan.ye',
      password: 'owner123',
    );
    final result = await AuthService.instance.signIn(
      email: 'owner@dukkan.ye',
      password: 'owner123',
    );
    expect(result.isOk, isTrue);
  }

  /// ينشئ منتجاً وزبوناً بكلمة مرور طلب (واختيارياً: فاتورة آجلة سابقة).
  /// كما ينشئ حساب مالك (بلا دخول) حتى تعرض شاشة الدخول وضع الزبون
  /// بدل شاشة إنشاء حساب المالك الأول.
  Future<Customer> seedCustomer({bool withCreditSale = false}) async {
    await LocalAuthStore().createUser(
      email: 'owner@dukkan.ye',
      password: 'owner123',
    );
    final product = Product(
      id: 'prod-1',
      categoryId: '',
      name: 'سكر',
      priceYer: 1000,
      stock: 10,
    );
    await ProductsRepository().addProduct(product);
    final salt = CustomerAuthService.newSalt();
    final customer = Customer(
      id: 'c1',
      name: 'أحمد',
      phone: '777000111',
      pinHash: CustomerAuthService.hashPin('1234', salt),
      pinSalt: salt,
    );
    await CustomersRepository().addCustomer(customer);
    if (withCreditSale) {
      final cart = Cart();
      cart.add(product);
      final result = await PosService().checkout(
        cart: cart,
        type: SaleType.credit,
        customerId: customer.id,
      );
      expect(result.isOk, isTrue);
    }
    return customer;
  }

  /// ينفّذ عملية Hive حقيقية (إدخال/إخراج ملفات) داخل runAsync،
  /// لأن هذه العمليات لا تكتمل أبداً داخل منطقة FakeAsync
  /// الخاصة بـ testWidgets — فيثبت pumpAndSettle أو يتجمد await.
  /// [waitFor] شرط يُنتظر تحققه في الزمن الحقيقي (مهلة 10 ثوانٍ)
  /// بعد العمليات التي تُطلق من معالج زر (fire-and-forget).
  Future<void> runReal(
    WidgetTester tester,
    Future<void> Function() action, {
    bool Function()? waitFor,
  }) async {
    await tester.runAsync(() async {
      await action();
      if (waitFor != null) {
        final deadline = DateTime.now().add(const Duration(seconds: 10));
        while (!waitFor() && DateTime.now().isBefore(deadline)) {
          await Future.delayed(const Duration(milliseconds: 20));
        }
        // مهلة تصريف: حالة الصندوق تتحدث لحظة استدعاء put، قبل
        // اكتمال بقية سلسلة المعالج (حفظ الجلسة/إعادة البناء)
        // في الزمن الحقيقي — فتُترك لها فرصة قبل العودة إلى FakeAsync.
        await Future.delayed(const Duration(milliseconds: 300));
      }
    });
  }

  /// يدخل الزبون من واجهة الدخول (وضع الزبون).
  Future<void> signInAsCustomerViaUi(WidgetTester tester) async {
    await tester.tap(find.text('دخول زبون'));
    await tester.pump();
    await tester.enterText(
      find.byType(TextField).at(0),
      '777000111',
    );
    await tester.enterText(find.byType(TextField).at(1), '1234');
    await runReal(
      tester,
      () async => tester.tap(find.widgetWithText(FilledButton, 'دخول الزبون')),
      waitFor: () =>
          CustomerAuthService.instance.currentCustomer.value != null,
    );
    await tester.pumpAndSettle();
  }

  testWidgets('متجر جديد بلا حسابات يعرض إنشاء حساب المالك', (tester) async {
    await tester.pumpWidget(const DukkanApp());
    await tester.pumpAndSettle();
    expect(find.text('إنشاء حساب المالك'), findsOneWidget);
    expect(find.text('دكان — نقطة البيع'), findsNothing);
  });

  testWidgets('إنشاء المالك من الشاشة يفتح التبويبات الستة', (tester) async {
    await tester.pumpWidget(const DukkanApp());
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).at(0),
      'owner@dukkan.ye',
    );
    await tester.enterText(find.byType(TextField).at(1), 'owner123');
    await tester.enterText(find.byType(TextField).at(2), 'owner123');
    await runReal(
      tester,
      () async => tester.tap(find.text('إنشاء الحساب')),
      waitFor: () => AuthService.instance.currentUser.value != null,
    );
    await tester.pumpAndSettle();
    expect(find.text('دكان — نقطة البيع'), findsOneWidget);
    expect(find.text('المنتجات'), findsWidgets);
    expect(find.text('نقطة البيع'), findsWidgets);
    expect(find.text('الديون'), findsWidgets);
    expect(find.text('التقارير'), findsWidgets);
    expect(find.text('الباركود'), findsWidgets);
    expect(find.text('الطلبات'), findsWidgets);
    // الإيميل وشريط حالة Supabase مخفيان من الواجهة بأمر
    // المستخدم — فلا يظهر أيٌّ منهما بعد إنشاء الحساب.
    expect(find.textContaining('owner@dukkan.ye'), findsNothing);
    expect(find.textContaining('لم يُربط Supabase بعد'), findsNothing);
  });

  testWidgets('تبويب المنتجات يعرض حالة فارغة وزر بحث', (tester) async {
    await tester.runAsync(signInAsOwner);
    await tester.pumpWidget(const DukkanApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('المنتجات').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('لا توجد منتجات بعد'), findsOneWidget);
    expect(find.text('بحث بالاسم أو الباركود'), findsOneWidget);
    expect(find.text('إضافة منتج'), findsOneWidget);
  });

  testWidgets('المالك يرى أزرار إدارة المنتجات', (tester) async {
    await tester.runAsync(signInAsOwner);
    await tester.runAsync(() async {
      await ProductsRepository().addProduct(
        Product(
          id: LocalStore.instance.newId(),
          categoryId: '',
          name: 'سكر',
          priceYer: 1000,
          stock: 5,
        ),
      );
    });
    await tester.pumpWidget(const DukkanApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('المنتجات').first);
    await tester.pumpAndSettle();
    expect(find.text('سكر'), findsOneWidget);
    expect(find.text('إضافة منتج'), findsOneWidget);
    expect(find.byIcon(Icons.edit), findsOneWidget);
    expect(find.byIcon(Icons.delete), findsOneWidget);
  });

  testWidgets('تسجيل الخروج يعيد إلى شاشة الدخول', (tester) async {
    await tester.runAsync(signInAsOwner);
    await tester.pumpWidget(const DukkanApp());
    await tester.pumpAndSettle();
    expect(find.text('دكان — نقطة البيع'), findsOneWidget);
    await runReal(
      tester,
      () async => tester.tap(find.byIcon(Icons.logout)),
      waitFor: () => AuthService.instance.currentUser.value == null,
    );
    await tester.pumpAndSettle();
    expect(find.text('تسجيل الدخول'), findsOneWidget);
    expect(find.text('دكان — نقطة البيع'), findsNothing);
  });

  testWidgets('دخول الزبون برقم جواله يعرض حسابه ودينه', (tester) async {
    await tester.runAsync(
      () async => seedCustomer(withCreditSale: true),
    );
    await tester.pumpWidget(const DukkanApp());
    await tester.pumpAndSettle();
    await signInAsCustomerViaUi(tester);
    expect(find.text('حساب أحمد'), findsOneWidget);
    expect(find.text('دينك الحالي'), findsOneWidget);
    // ١٬٠٠٠ ر.ي. في بطاقة الدين وفي سعر المنتج المعروض في الشبكة.
    expect(find.text('١٬٠٠٠ ر.ي.'), findsWidgets);
    expect(find.text('مشترياتي'), findsOneWidget);
    expect(find.textContaining('المتبقي: ١٬٠٠٠ ر.ي.'), findsOneWidget);
  });

  testWidgets(
      'طلب الزبون بالدين يُنشأ قيد الانتظار ولا يضيف إلى دينه '
      'قبل تأكيد المالك', (tester) async {
    await tester.runAsync(() async => seedCustomer());
    await tester.pumpWidget(const DukkanApp());
    await tester.pumpAndSettle();
    await signInAsCustomerViaUi(tester);
    expect(find.text('سكر'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('order-add-prod-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('order-add-prod-1')));
    await tester.pump();
    expect(find.textContaining('الإجمالي:'), findsOneWidget);
    // الطريقة الافتراضية توصيل وتحتاج عنواناً — اختر «بالدين».
    await tester.ensureVisible(find.text('بالدين'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('بالدين'));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('confirm-order')));
    await tester.pumpAndSettle();
    await runReal(
      tester,
      () async =>
          tester.tap(find.byKey(const Key('confirm-order'))),
      waitFor: () => OrdersService().myOrders('777000111').isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('تم إرسال طلبك'), findsOneWidget);
    expect(find.text('قيد الانتظار'), findsOneWidget);
    // الدين لا يُسجَّل إلا عند تأكيد المالك (انظر orders_service).
    expect(DebtsService().balanceOf('c1'), 0);
  });

  testWidgets('المالك يؤكد طلب توصيل من تبويب الطلبات فيُخصم المخزون',
      (tester) async {
    await tester.runAsync(() async {
      final customer = await seedCustomer();
      final cart = Cart();
      final product = ProductsRepository().findById('prod-1')!;
      cart.add(product, qty: 2);
      final created = await OrdersService().createOrder(
        customer: customer,
        cart: cart,
        method: OrderMethod.delivery,
        address: 'شارع حدة',
      );
      expect(created.isOk, isTrue);
    });
    // seedCustomer أنشأ حساب المالك أصلاً — فسجّل دخوله مباشرة
    // بلا إنشاء جديد.
    await tester.runAsync(() async {
      final signedIn = await AuthService.instance.signIn(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      expect(signedIn.isOk, isTrue);
    });
    await tester.pumpWidget(const DukkanApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('الطلبات'));
    await tester.pumpAndSettle();
    expect(find.text('دكان — الطلبات'), findsOneWidget);
    expect(find.text('أحمد'), findsOneWidget);
    expect(find.text('قيد الانتظار'), findsOneWidget);
    await runReal(
      tester,
      () async => tester
          .tap(find.widgetWithText(FilledButton, 'تأكيد')),
      waitFor: () =>
          ProductsRepository().findById('prod-1')!.stock == 8,
    );
    await tester.pumpAndSettle();
    expect(find.text('مؤكد'), findsOneWidget);
    expect(find.text('قيد الانتظار'), findsNothing);
  });

  testWidgets('دخول الزبون بكلمة مرور خاطئة يظهر خطأ', (tester) async {
    await tester.runAsync(() async => seedCustomer());
    await tester.pumpWidget(const DukkanApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('دخول زبون'));
    await tester.pump();
    await tester.enterText(
      find.byType(TextField).at(0),
      '777000111',
    );
    await tester.enterText(find.byType(TextField).at(1), '9999');
    // محاولة الدخول الفاشلة تكتب في صندوق Hive (عدّاد القفل)،
    // فتُنفَّذ داخل runReal كما في بقية اختبارات الدخول من الواجهة.
    await runReal(
      tester,
      () async =>
          tester.tap(find.widgetWithText(FilledButton, 'دخول الزبون')),
      waitFor: () =>
          LoginLockout(LocalStore.instance.session)
              .failureCount('customer', '777000111') >
          0,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('بيانات الدخول غير صحيحة'), findsOneWidget);
    expect(find.text('حساب أحمد'), findsNothing);
  });

  testWidgets('الزبون غير الموافق عليه يرى شاشة انتظار بلا تصفح',
      (tester) async {
    await tester.runAsync(() async {
      await LocalAuthStore().createUser(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      // التسجيل عبر النسخة الوحيدة: واجهة التطبيق تستمع إليها.
      await CustomerAuthService.instance.registerSelf(
        name: 'أحمد',
        phone: '777000111',
        pin: '123456',
      );
    });
    await tester.pumpWidget(const DukkanApp());
    await tester.pumpAndSettle();
    expect(find.text('حساب أحمد'), findsOneWidget);
    expect(find.text('بانتظار موافقة صاحب الدكان'), findsOneWidget);
    expect(find.text('تحقق من الموافقة'), findsOneWidget);
    expect(find.text('تصفح المنتجات'), findsNothing);
    expect(find.text('دينك الحالي'), findsNothing);
  });

  testWidgets('المالك يوافق على طلب انضمام من شاشة الديون',
      (tester) async {
    await tester.runAsync(() async {
      await LocalAuthStore().createUser(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      // التسجيل عبر النسخة الوحيدة: واجهة التطبيق تستمع إليها.
      await CustomerAuthService.instance.registerSelf(
        name: 'أحمد',
        phone: '777000111',
        pin: '123456',
      );
      await CustomerAuthService.instance.signOut();
    });
    await tester.runAsync(() async {
      // حساب المالك أُنشئ أعلاه — فسجّل دخوله مباشرة بلا إنشاء جديد.
      final signedIn = await AuthService.instance.signIn(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      expect(signedIn.isOk, isTrue);
    });
    await tester.pumpWidget(const DukkanApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('الديون'));
    await tester.pumpAndSettle();
    expect(find.text('طلبات انضمام (1)'), findsOneWidget);
    expect(find.text('أحمد'), findsWidgets);
    await runReal(
      tester,
      // شاشة الديون من مكتبة material_ui (فئة TextButton مختلفة)،
      // فالضغط على نص الزر نفسه بدل البحث عن نوعه.
      () async => tester.tap(find.text('موافقة')),
      waitFor: () => CustomersRepository()
          .listCustomers()
          .firstWhere((c) => c.phone == '777000111')
          .isApproved,
    );
    await tester.pumpAndSettle();
    expect(find.text('طلبات انضمام (0)'), findsOneWidget);
    // والزبون الموافق عليه يظهر في قائمة زبائن المالك.
    expect(find.text('أحمد'), findsOneWidget);
  });

  testWidgets('بيع الكاشير كاش من نقطة البيع حتى الإيصال بزر دفع واحد',
      (tester) async {
    await tester.runAsync(signInAsOwner);
    await tester.runAsync(() async {
      await ProductsRepository().addProduct(
        Product(
          id: 'prod-1',
          categoryId: '',
          name: 'سكر',
          priceYer: 1000,
          stock: 10,
        ),
      );
    });
    await tester.pumpWidget(const DukkanApp());
    await tester.pumpAndSettle();
    // نقطة البيع هي التبويب الافتراضي، وترويستها توضح دورها
    // مقابل تبويب الطلبات.
    expect(find.text('دكان — نقطة البيع'), findsOneWidget);
    expect(
      find.text('بيع داخل الدكان — للزبون الحاضر'),
      findsOneWidget,
    );
    expect(find.text('مسح باركود'), findsOneWidget);
    await tester.tap(find.text('سكر'));
    await tester.pump();
    expect(find.textContaining('الإجمالي:'), findsOneWidget);
    // زر الدفع أسفل الشاشة القابلة للتمرير — أظهره أولاً.
    await tester.ensureVisible(find.byKey(const Key('pos-pay-cash')));
    await tester.pumpAndSettle();
    await runReal(
      tester,
      () async => tester.tap(find.byKey(const Key('pos-pay-cash'))),
      waitFor: () =>
          ProductsRepository().findById('prod-1')!.stock == 9,
    );
    await tester.pumpAndSettle();
    // الإيصال يظهر فوراً بعد الدفع.
    expect(find.text('إيصال البيع'), findsOneWidget);
    expect(find.textContaining('الإجمالي: ١٬٠٠٠ ر.ي.'), findsWidgets);
    await tester.tap(find.byKey(const Key('receipt-done')));
    await tester.pumpAndSettle();
    expect(find.text('إيصال البيع'), findsNothing);
    expect(
      find.text('السلة فارغة — أضف منتجات من الأعلى'),
      findsOneWidget,
    );
  });

  testWidgets('إضافة منتج بالحقول الضرورية فقط من تبويب المنتجات',
      (tester) async {
    await tester.runAsync(signInAsOwner);
    await tester.pumpWidget(const DukkanApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('المنتجات').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('إضافة منتج'));
    await tester.pumpAndSettle();
    // الضروري أولاً، وزر المسح بجانب الباركود، والثانوي مطوي.
    expect(find.byKey(const Key('product-form-name')), findsOneWidget);
    expect(find.byKey(const Key('product-form-price')), findsOneWidget);
    expect(find.byKey(const Key('product-form-barcode')), findsOneWidget);
    expect(find.byKey(const Key('product-form-scan')), findsOneWidget);
    expect(find.text('تفاصيل إضافية (اختياري)'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('product-form-name')),
      'سكر',
    );
    await tester.enterText(
      find.byKey(const Key('product-form-price')),
      '1000',
    );
    await tester.enterText(
      find.byKey(const Key('product-form-barcode')),
      '622300000001',
    );
    await runReal(
      tester,
      () async =>
          tester.tap(find.byKey(const Key('product-form-save'))),
      waitFor: () => ProductsRepository()
          .listProducts()
          .any((p) => p.name == 'سكر'),
    );
    await tester.pumpAndSettle();
    expect(find.text('سكر'), findsOneWidget);
    expect(find.textContaining('622300000001'), findsOneWidget);
  });

  testWidgets('تأكيد طلب بزر واحد في كل خطوة حتى التوصيل',
      (tester) async {
    await tester.runAsync(() async {
      final customer = await seedCustomer();
      final cart = Cart();
      final product = ProductsRepository().findById('prod-1')!;
      cart.add(product, qty: 2);
      final created = await OrdersService().createOrder(
        customer: customer,
        cart: cart,
        method: OrderMethod.delivery,
        address: 'شارع حدة',
      );
      expect(created.isOk, isTrue);
    });
    await tester.runAsync(() async {
      final signedIn = await AuthService.instance.signIn(
        email: 'owner@dukkan.ye',
        password: 'owner123',
      );
      expect(signedIn.isOk, isTrue);
    });
    await tester.pumpWidget(const DukkanApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('الطلبات'));
    await tester.pumpAndSettle();
    // زر واحد واضح وخطوته مكتوبة فوقه.
    expect(
      find.text('الخطوة التالية: تأكيد الطلب (يخصم المخزون)'),
      findsOneWidget,
    );
    expect(find.widgetWithText(FilledButton, 'تأكيد'), findsOneWidget);
    await runReal(
      tester,
      () async => tester.tap(find.widgetWithText(FilledButton, 'تأكيد')),
      waitFor: () =>
          OrdersService().listOrders().first.status ==
          OrderStatus.confirmed,
    );
    await tester.pumpAndSettle();
    expect(find.text('مؤكد'), findsOneWidget);
    expect(find.text('الخطوة التالية: تجهيز الطلب'), findsOneWidget);
    await runReal(
      tester,
      () async => tester.tap(find.widgetWithText(FilledButton, 'جاهز')),
      waitFor: () =>
          OrdersService().listOrders().first.status == OrderStatus.ready,
    );
    await tester.pumpAndSettle();
    expect(find.text('جاهز'), findsOneWidget);
    expect(find.text('الخطوة التالية: إتمام التوصيل'), findsOneWidget);
    await runReal(
      tester,
      () async =>
          tester.tap(find.widgetWithText(FilledButton, 'تم التوصيل')),
      waitFor: () =>
          OrdersService().listOrders().first.status ==
          OrderStatus.delivered,
    );
    await tester.pumpAndSettle();
    expect(find.text('تم التوصيل/الاستلام'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'تأكيد'), findsNothing);
  });

  testWidgets('التبويب الافتراضي نقطة البيع والطلبات تليه مباشرة',
      (tester) async {
    await tester.runAsync(signInAsOwner);
    await tester.pumpWidget(const DukkanApp());
    await tester.pumpAndSettle();
    expect(find.text('دكان — نقطة البيع'), findsOneWidget);
    await tester.tap(find.text('الطلبات'));
    await tester.pumpAndSettle();
    expect(find.text('دكان — الطلبات'), findsOneWidget);
    await tester.tap(find.text('المنتجات'));
    await tester.pumpAndSettle();
    expect(find.text('دكان — المنتجات'), findsOneWidget);
  });
}
