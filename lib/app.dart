// واجهة التطبيق: عربي RTL بالكامل، ٦ تبويبات.

import 'package:material_ui/material_ui.dart';
import 'core/auth_service.dart';
import 'core/formatting.dart';
import 'core/supabase_config.dart';
import 'core/theme.dart';
import 'features/auth/auth_gate.dart';
import 'features/barcode/barcode_catalog_screen.dart';
import 'features/debts/debts_screen.dart';
import 'features/orders/owner_orders_screen.dart';
import 'features/pos/pos_screen.dart';
import 'features/products/products_screen.dart';
import 'features/reports/reports_screen.dart';

class DukkanApp extends StatelessWidget {
  const DukkanApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'دكان',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(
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
        bottomNavigationBarTheme: const BottomNavigationBarThemeData(
          selectedItemColor: AppColors.deepGreen,
          unselectedItemColor: AppColors.muted,
          selectedLabelStyle: TextStyle(fontSize: AppTextSizes.labelSmall),
          unselectedLabelStyle: TextStyle(fontSize: AppTextSizes.labelSmall),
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
      home: const AuthGate(child: HomeScreen()),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  var _index = 1;

  /// تبويبات المالك الستة: المنتجات، نقطة البيع، الديون، التقارير،
  /// الباركود، الطلبات.
  static const _titles = [
    'المنتجات',
    'نقطة البيع',
    'الديون',
    'التقارير',
    'الباركود',
    'الطلبات',
  ];

  static const _pages = [
    ProductsScreen(),
    PosScreen(),
    DebtsScreen(),
    ReportsScreen(),
    BarcodeCatalogScreen(),
    OwnerOrdersScreen(),
  ];

  static const _navItems = [
    BottomNavigationBarItem(
      icon: Icon(Icons.inventory_2),
      label: 'المنتجات',
    ),
    BottomNavigationBarItem(
      icon: Icon(Icons.point_of_sale),
      label: 'نقطة البيع',
    ),
    BottomNavigationBarItem(
      icon: Icon(Icons.book),
      label: 'الديون',
    ),
    BottomNavigationBarItem(
      icon: Icon(Icons.bar_chart),
      label: 'التقارير',
    ),
    BottomNavigationBarItem(
      icon: Icon(Icons.qr_code_scanner),
      label: 'الباركود',
    ),
    BottomNavigationBarItem(
      icon: Icon(Icons.receipt_long),
      label: 'الطلبات',
    ),
  ];

  @override
  void initState() {
    super.initState();
    // الافتراضي: نقطة البيع (تبويب ١).
    _index = 1;
  }

  Future<void> _signOut() async {
    final result = await AuthService.instance.signOut();
    if (!mounted) return;
    if (!result.isOk) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.error!)),
      );
    }
    // عند النجاح يعيد AuthGate البناء إلى شاشة الدخول تلقائياً.
  }

  @override
  Widget build(BuildContext context) {
    final user = AuthService.instance.user;
    final pages = _pages;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: Text('دكان — ${_titles[_index]}'),
          actions: [
            if (user != null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    user.email,
                    style: const TextStyle(
                      fontSize: AppTextSizes.labelSmall,
                    ),
                  ),
                ),
              ),
            IconButton(
              icon: const Icon(Icons.logout),
              tooltip: 'تسجيل الخروج',
              onPressed: _signOut,
            ),
          ],
        ),
        body: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              color: SupabaseConfig.isConfigured
                  ? AppColors.sageSoft
                  : AppColors.goldSoft,
              child: Row(
                children: [
                  Icon(
                    SupabaseConfig.isConfigured
                        ? Icons.cloud_done
                        : Icons.cloud_off,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      SupabaseConfig.statusMessage,
                      style: const TextStyle(
                        fontSize: AppTextSizes.bodySmall,
                        color: AppColors.muted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(child: pages[_index]),
          ],
        ),
        bottomNavigationBar: BottomNavigationBar(
          currentIndex: _index,
          type: BottomNavigationBarType.fixed,
          onTap: (value) => setState(() => _index = value),
          items: _navItems,
        ),
      ),
    );
  }
}

/// شارة نقص المخزون الظاهرة في القوائم.
class LowStockBadge extends StatelessWidget {
  const LowStockBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: AppColors.dangerSoft,
        borderRadius: BorderRadius.circular(12),
      ),
      child: const Text(
        'مخزون ناقص',
        style: TextStyle(
          color: AppColors.danger,
          fontSize: AppTextSizes.labelSmall,
        ),
      ),
    );
  }
}

/// بطاقة رقم واحدة (عنوان + قيمة) تُستخدم في التقارير ونقطة البيع.
class StatCard extends StatelessWidget {
  const StatCard({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: 4),
            Text(
              toEasternDigits(value),
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ],
        ),
      ),
    );
  }
}
