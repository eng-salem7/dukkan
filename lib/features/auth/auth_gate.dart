// بوابة المصادقة: تعرض شاشة الدخول إن لم يكن أحد مسجّلاً،
// وإلا تعرض التطبيق نفسه. تستمع إلى AuthService.currentUser
// فيُعاد البناء تلقائياً عند الدخول والخروج.
// مكتبة Flutter الأصلية فقط.

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import '../../core/auth_service.dart';
import '../../core/customer_auth.dart';
import '../../core/models.dart';
import '../../core/shop_context.dart';
import '../../core/supabase_config.dart';
import '../../core/theme.dart';
import '../../core/users.dart';
import '../customer/customer_home_screen.dart';
import 'login_screen.dart';
import 'shop_code_screen.dart';

/// يغلّف شاشات مكتبة Flutter الأصلية بما تحتاجه من توطين وTheme و
/// ScaffoldMessenger واتجاه نص، لأن MaterialApp الأعلى من material_ui
/// (نسخة منفصلة من مكتبة material) لا يزوّدها بنسخ Flutter منها —
/// فبدون هذا الغلاف تفشل TextField برسالة No MaterialLocalizations found.
class FlutterMaterialScope extends StatelessWidget {
  const FlutterMaterialScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: AppColors.deepGreen,
          primary: AppColors.deepGreen,
          secondary: AppColors.gold,
          surface: AppColors.surface,
        ),
        scaffoldBackgroundColor: AppColors.cream,
        appBarTheme: const AppBarTheme(
          backgroundColor: AppColors.deepGreenDark,
          foregroundColor: AppColors.cream,
          titleTextStyle: TextStyle(
            fontSize: AppTextSizes.titleMedium,
            fontWeight: FontWeight.w600,
            color: AppColors.cream,
          ),
        ),
        textTheme: const TextTheme(
          titleLarge: TextStyle(fontSize: AppTextSizes.titleLarge),
          titleMedium: TextStyle(fontSize: AppTextSizes.titleMedium),
          titleSmall: TextStyle(fontSize: AppTextSizes.titleSmall),
          bodyLarge: TextStyle(fontSize: AppTextSizes.bodyLarge),
          bodyMedium: TextStyle(fontSize: AppTextSizes.bodyMedium),
          bodySmall: TextStyle(fontSize: AppTextSizes.bodySmall),
          labelLarge: TextStyle(fontSize: AppTextSizes.labelLarge),
          labelMedium: TextStyle(fontSize: AppTextSizes.labelMedium),
          labelSmall: TextStyle(fontSize: AppTextSizes.labelSmall),
        ),
        useMaterial3: true,
      ),
      child: ScaffoldMessenger(
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Localizations(
            locale: const Locale('ar'),
            delegates: [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            child: child,
          ),
        ),
      ),
    );
  }
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key, required this.child});

  final Widget child;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  @override
  void initState() {
    super.initState();
    // يحمّل رمز الدكان المحفوظ (إن وجد) فيُشعِر notifier به،
    // فلا تومض شاشة الرمز لمن أدخل رمزه من قبل.
    ShopContext.instance.shopCode;
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppUser?>(
      valueListenable: AuthService.instance.currentUser,
      builder: (context, user, _) {
        // المالك أولاً (جلسته مقدمة على جلسة الزبون إن وجدتا معاً).
        if (user != null) return widget.child;
        return ValueListenableBuilder<Customer?>(
          valueListenable: CustomerAuthService.instance.currentCustomer,
          builder: (context, customer, _) {
            if (customer != null) {
              return const FlutterMaterialScope(child: CustomerHomeScreen());
            }
            return ValueListenableBuilder<String?>(
              valueListenable: ShopContext.instance.shopCodeNotifier,
              builder: (context, shopCode, _) {
                return ValueListenableBuilder<bool>(
                  valueListenable:
                      ShopContext.instance.ownerModeNotifier,
                  builder: (context, ownerMode, _) {
                    // (المرحلة 8) الزبون يدخل رمز دكانه أولاً قبل
                    // التسجيل والتصفح — في وضع Supabase فقط
                    // (الوضع المحلي دكان واحد بلا رمز)؛ وصاحب
                    // الدكان يتخطاها بزر «دخول المالك».
                    if (SupabaseConfig.isConfigured &&
                        shopCode == null &&
                        !ownerMode) {
                      return const FlutterMaterialScope(
                        child: ShopCodeScreen(),
                      );
                    }
                    return const FlutterMaterialScope(child: LoginScreen());
                  },
                );
              },
            );
          },
        );
      },
    );
  }
}
