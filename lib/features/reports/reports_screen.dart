// شاشة تقارير المبيعات اليومية (الجزء ٥):
// مبيعات اليوم (عدد الفواتير والإجمالي)، الكاش مقابل الآجل،
// الأكثر مبيعاً (أصناف وكمية)، وأرصدة الديون الإجمالية المستحقة.

import 'package:material_ui/material_ui.dart';
import '../../app.dart';
import '../../core/formatting.dart';
import '../../core/local_store.dart';
import '../../core/models.dart';
import '../../core/reports.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  var _selectedDate = DateTime.now();

  DailyReport _buildReport() {
    final store = LocalStore.instance;
    final sales =
        store.readAll(Boxes.sales).map(Sale.fromMap).toList();
    final items =
        store.readAll(Boxes.saleItems).map(SaleItem.fromMap).toList();
    final products =
        store.readAll(Boxes.products).map(Product.fromMap).toList();
    final ledger =
        store.readAll(Boxes.debtLedger).map(DebtEntry.fromMap).toList();
    return buildDailyReport(
      date: _selectedDate,
      sales: sales,
      items: items,
      products: products,
      ledger: ledger,
    );
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2025),
      lastDate: DateTime.now(),
    );
    if (picked != null) {
      setState(() => _selectedDate = picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final report = _buildReport();
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'تقرير يوم ${formatDate(_selectedDate)}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              TextButton.icon(
                onPressed: _pickDate,
                icon: const Icon(Icons.calendar_today),
                label: const Text('تغيير اليوم'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            childAspectRatio: 2.2,
            children: [
              StatCard(
                label: 'عدد الفواتير',
                value: formatCount(report.invoiceCount),
              ),
              StatCard(
                label: 'إجمالي المبيعات',
                value: formatYer(report.totalYer),
              ),
              StatCard(
                label: 'مبيعات الكاش',
                value: formatYer(report.cashTotalYer),
              ),
              StatCard(
                label: 'مبيعات الآجل',
                value: formatYer(report.creditTotalYer),
              ),
            ],
          ),
          const SizedBox(height: 8),
          StatCard(
            label: 'إجمالي الديون المستحقة',
            value: formatYer(report.totalOutstandingYer),
          ),
          const SizedBox(height: 16),
          Text(
            'الأكثر مبيعاً',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          if (report.topSellers.isEmpty)
            const Text('لا توجد مبيعات في هذا اليوم بعد')
          else
            ...report.topSellers.map(
              (seller) => ListTile(
                title: Text(seller.name),
                trailing: Text(
                  'الكمية: ${formatCount(seller.qty.truncate())}',
                ),
              ),
            ),
        ],
      ),
    );
  }
}
