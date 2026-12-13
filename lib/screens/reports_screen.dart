import 'dart:io';

import 'package:drift/drift.dart' show Variable;
import 'package:fluent_ui/fluent_ui.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/database.dart';
import '../main.dart';
import '../services/labels.dart';
import '../services/receipt.dart' show methodName;
import 'ui.dart';

class _Range {
  const _Range(this.label, this.from, this.to);
  final String label;
  final DateTime from;
  final DateTime to; // exclusive
}

List<_Range> _ranges() {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final tomorrow = today.add(const Duration(days: 1));
  return [
    _Range('Today', today, tomorrow),
    _Range('Yesterday', today.subtract(const Duration(days: 1)), today),
    _Range('Last 7 days', today.subtract(const Duration(days: 6)), tomorrow),
    _Range('This month', DateTime(now.year, now.month), tomorrow),
    _Range(
      'Last month',
      DateTime(now.year, now.month - 1),
      DateTime(now.year, now.month),
    ),
    _Range('Last 30 days', today.subtract(const Duration(days: 29)), tomorrow),
    _Range('This year', DateTime(now.year), tomorrow),
  ];
}

class _Report {
  _Report({
    required this.lines,
    required this.sales,
    required this.invoiceCount,
    required this.products,
    required this.openInvoices,
    required this.byMethod,
    required this.refunds,
  });
  final List<SoldLine> lines; // sales and negative refunds in their own periods
  final List<Sale> sales; // completed only
  final int invoiceCount;
  final List<Product> products;
  final List<Invoice> openInvoices;
  final Map<String, double> byMethod;
  final List<Refund> refunds; // made during the period

  /// At the prices charged, before any discount.
  double get gross => lines.fold(0, (s, l) => s + l.gross);

  /// What was actually earned: line and whole-sale discounts already taken off.
  double get revenue => lines.fold(0, (s, l) => s + l.net);
  double get discounts => money(gross - revenue);
  double get cogs => lines.fold(0, (s, l) => s + l.qty * l.cost);
  double get profit => revenue - cogs;
  int get transactions => sales.length + invoiceCount;
  double get refundTotal => refunds.fold(0, (s, r) => s + r.amount);
}

Future<_Report> _load(_Range r) async {
  final inv = await db
      .customSelect(
        "SELECT COUNT(*) AS c FROM invoices "
        "WHERE sale_id IS NULL AND status != 'void' AND issue_date >= ? AND issue_date < ?",
        variables: [Variable.withDateTime(r.from), Variable.withDateTime(r.to)],
      )
      .getSingle();
  return _Report(
    lines: await db.soldLines(r.from, r.to),
    sales: await db.salesBetween(r.from, r.to),
    invoiceCount: inv.read<int>('c'),
    products: await db.allProducts(),
    openInvoices: await db.openInvoices(),
    byMethod: await db.paymentTotals(r.from, r.to),
    refunds: await db.refundsBetween(r.from, r.to),
  );
}

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  int _rangeIdx = 3;
  late Future<_Report> _future = _load(_ranges()[_rangeIdx]);

  void _setRange(int i) => setState(() {
    _rangeIdx = i;
    _future = _load(_ranges()[i]);
  });

  Future<void> _exportCsv(_Report rep, _Range range) async {
    final dir = Directory(
      p.join(
        (await getApplicationDocumentsDirectory()).path,
        'Motorshop Exports',
      ),
    );
    await dir.create(recursive: true);
    final fmt = DateFormat('yyyy-MM-dd');
    final file = File(
      p.join(
        dir.path,
        'sales_${fmt.format(range.from)}_to_${fmt.format(range.to.subtract(const Duration(days: 1)))}.csv',
      ),
    );
    String esc(String s) => '"${s.replaceAll('"', '""')}"';
    final buf = StringBuffer(
      'date,item,qty,unit_price,unit_cost,revenue,profit\n',
    );
    for (final l in rep.lines) {
      buf.writeln(
        [
          DateFormat('yyyy-MM-dd HH:mm').format(l.at),
          esc(l.name),
          l.qty,
          l.price.toStringAsFixed(2),
          l.cost.toStringAsFixed(2),
          l.revenue.toStringAsFixed(2),
          l.profit.toStringAsFixed(2),
        ].join(','),
      );
    }
    await file.writeAsString(buf.toString());
    await Process.run('explorer', ['/select,', file.path]);
  }

  @override
  Widget build(BuildContext context) {
    final ranges = _ranges();
    final range = ranges[_rangeIdx];
    return ScaffoldPage(
      header: PageHeader(
        title: const Text('Reports'),
        commandBar: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 180,
              child: ComboBox<int>(
                value: _rangeIdx,
                isExpanded: true,
                items: [
                  for (var i = 0; i < ranges.length; i++)
                    ComboBoxItem(value: i, child: Text(ranges[i].label)),
                ],
                onChanged: (v) => _setRange(v ?? 3),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              icon: const Icon(FluentIcons.sync, size: 14),
              onPressed: () => _setRange(_rangeIdx),
            ),
            const SizedBox(width: 8),
            FutureBuilder<_Report>(
              future: _future,
              builder: (_, s) => FilledButton(
                onPressed: s.data == null
                    ? null
                    : () => _exportCsv(s.data!, range),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(FluentIcons.download, size: 14),
                    SizedBox(width: 8),
                    Text('Export CSV'),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      content: FutureBuilder<_Report>(
        future: _future,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Reports could not be loaded.'),
                  const SizedBox(height: 12),
                  Button(
                    onPressed: () => _setRange(_rangeIdx),
                    child: const Text('Try again'),
                  ),
                ],
              ),
            );
          }
          if (!snap.hasData) return const Center(child: ProgressRing());
          final r = snap.data!;
          return ListView(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            children: [
              // Each row uses IntrinsicHeight + stretch so cards side by side share one height.
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Kpi(
                      'Net sales',
                      peso.format(r.revenue),
                      dark: true,
                      sub:
                          '${r.sales.length} POS · ${r.invoiceCount} invoice${r.invoiceCount == 1 ? '' : 's'}',
                    ),
                    const SizedBox(width: 16),
                    _Kpi(
                      'Gross profit',
                      peso.format(r.profit),
                      sub: r.revenue > 0
                          ? '${(r.profit / r.revenue * 100).toStringAsFixed(1)}% margin'
                          : 'no sales yet',
                    ),
                    const SizedBox(width: 16),
                    _Kpi(
                      'Cost of goods',
                      peso.format(r.cogs),
                      muted: true,
                      sub:
                          '${r.lines.fold<int>(0, (s, l) => s + l.qty)} units sold',
                    ),
                    const SizedBox(width: 16),
                    _Kpi(
                      'Transactions',
                      '${r.transactions}',
                      sub: r.transactions > 0
                          ? 'avg ${peso.format(r.revenue / r.transactions)}'
                          : 'no sales yet',
                    ),
                    const SizedBox(width: 16),
                    _Kpi(
                      'Discounts given',
                      peso.format(r.discounts),
                      muted: true,
                      sub: r.gross > 0 && r.discounts > 0
                          ? '${(r.discounts / r.gross * 100).toStringAsFixed(1)}% of gross sales'
                          : 'none this period',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      flex: 3,
                      child: _DailyChart(range: range, lines: r.lines),
                    ),
                    const SizedBox(width: 16),
                    Expanded(flex: 2, child: _sideStats(r)),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: _topProducts(r)),
                    const SizedBox(width: 16),
                    Expanded(child: _slowMovers(r)),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _card(String title, Widget child, {String? trailing}) => Panel(
    padding: EdgeInsets.zero,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 20, 22, 14),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (trailing != null)
                Text(
                  trailing,
                  style: const TextStyle(color: kMuted, fontSize: 12),
                ),
            ],
          ),
        ),
        const Divider(),
        child,
      ],
    ),
  );

  Widget _row(String a, String b, String c, {bool head = false}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: kBorder)),
    ),
    child: Row(
      children: [
        Expanded(
          child: head
              ? SectionLabel(a)
              : Text(a, overflow: TextOverflow.ellipsis),
        ),
        SizedBox(
          width: 90,
          child: Align(
            alignment: Alignment.centerRight,
            child: head ? SectionLabel(b) : Text(b),
          ),
        ),
        SizedBox(
          width: 120,
          child: Align(
            alignment: Alignment.centerRight,
            child: head
                ? SectionLabel(c)
                : Text(c, style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
        ),
      ],
    ),
  );

  Widget _sideStats(_Report r) {
    final byMethod = r.byMethod;
    final now = DateTime.now();
    final receivable = r.openInvoices.fold<double>(
      0,
      (s, i) => s + i.total - i.amountPaid,
    );
    final overdue = r.openInvoices
        .where((i) => i.dueDate.isBefore(now))
        .fold<double>(0, (s, i) => s + i.total - i.amountPaid);
    final stockCost = r.products.fold<double>(
      0,
      (s, p) => s + p.costPrice * p.quantity,
    );
    final stockRetail = r.products.fold<double>(
      0,
      (s, p) => s + p.retailPrice * p.quantity,
    );

    Widget kv(String k, String v, {bool alert = false}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        children: [
          Text(k, style: const TextStyle(color: kMuted)),
          const Spacer(),
          Text(
            v,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              color: alert ? const Color(0xFFB91C1C) : null,
            ),
          ),
        ],
      ),
    );

    return _card(
      'Money',
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 2),
              child: SectionLabel('POS sales by payment'),
            ),
            if (byMethod.isEmpty) kv('No POS sales', '—'),
            for (final e in byMethod.entries)
              kv(methodName(e.key), peso.format(e.value)),
            if (r.refunds.isNotEmpty)
              kv(
                'Refunds paid out (${r.refunds.length})',
                '−${peso.format(r.refundTotal)}',
                alert: true,
              ),
            const SizedBox(height: 8),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 2),
              child: SectionLabel('Receivables (all time)'),
            ),
            kv(
              'Unpaid invoices',
              '${r.openInvoices.length} · ${peso.format(receivable)}',
            ),
            kv('Overdue', peso.format(overdue), alert: overdue > 0),
            const SizedBox(height: 8),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 2),
              child: SectionLabel('Inventory now'),
            ),
            kv('Value at cost', peso.format(stockCost)),
            kv('Value at retail', peso.format(stockRetail)),
            kv('Potential profit', peso.format(stockRetail - stockCost)),
          ],
        ),
      ),
    );
  }

  Widget _topProducts(_Report r) {
    final agg = <String, (int, double, double)>{};
    for (final l in r.lines) {
      final k = l.name;
      final (q, rev, pr) = agg[k] ?? (0, 0.0, 0.0);
      agg[k] = (q + l.qty, rev + l.revenue, pr + l.profit);
    }
    final top = agg.entries.toList()
      ..sort((a, b) => b.value.$2.compareTo(a.value.$2));
    return _card(
      'Top sellers',
      Column(
        children: [
          _row('Item', 'Qty', 'Revenue', head: true),
          if (top.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'No sales in this period.',
                style: TextStyle(color: kMuted),
              ),
            ),
          for (final e in top.take(10))
            _row(e.key, '${e.value.$1}', peso.format(e.value.$2)),
        ],
      ),
      trailing: 'by revenue',
    );
  }

  Widget _slowMovers(_Report r) {
    final sold = {for (final l in r.lines) l.productId};
    final slow =
        r.products.where((p) => p.quantity > 0 && !sold.contains(p.id)).toList()
          ..sort(
            (a, b) =>
                (b.costPrice * b.quantity).compareTo(a.costPrice * a.quantity),
          );
    return _card(
      'Not selling',
      Column(
        children: [
          _row('Item', 'On hand', 'Tied up (cost)', head: true),
          if (slow.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Every stocked item sold this period.',
                style: TextStyle(color: kMuted),
              ),
            ),
          for (final p in slow.take(10))
            _row(
              p.name,
              '${p.quantity}',
              peso.format(p.costPrice * p.quantity),
            ),
        ],
      ),
      trailing: 'no sales in period',
    );
  }
}

class _Kpi extends StatelessWidget {
  const _Kpi(
    this.label,
    this.value, {
    this.sub,
    this.dark = false,
    this.muted = false,
  });
  final String label;
  final String value;
  final String? sub;
  final bool dark;
  final bool muted;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: dark
            ? kInk
            : muted
            ? const Color(0xFFE2E3DF)
            : Colors.white,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: dark ? const Color(0xFFCBCECA) : kMuted,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 12),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                color: dark ? Colors.white : kInk,
                fontSize: 27,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.9,
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (sub != null)
            Text(
              sub!,
              style: TextStyle(
                color: dark ? const Color(0xFFCBCECA) : kMuted,
                fontSize: 12,
              ),
            ),
        ],
      ),
    ),
  );
}

/// Simple bar chart of revenue per day (or per month for long ranges).
class _DailyChart extends StatelessWidget {
  const _DailyChart({required this.range, required this.lines});
  final _Range range;
  final List<SoldLine> lines;

  @override
  Widget build(BuildContext context) {
    final days = range.to.difference(range.from).inDays;
    final monthly = days > 62;
    final buckets = <DateTime, double>{};
    if (monthly) {
      for (
        var d = DateTime(range.from.year, range.from.month);
        d.isBefore(range.to);
        d = DateTime(d.year, d.month + 1)
      ) {
        buckets[d] = 0;
      }
    } else {
      for (var i = 0; i < days; i++) {
        final d = range.from.add(Duration(days: i));
        buckets[DateTime(d.year, d.month, d.day)] = 0;
      }
    }
    for (final l in lines) {
      final k = monthly
          ? DateTime(l.at.year, l.at.month)
          : DateTime(l.at.year, l.at.month, l.at.day);
      buckets[k] = (buckets[k] ?? 0) + l.revenue;
    }
    final maxV = buckets.values.fold<double>(0, (a, b) => b > a ? b : a);
    final minV = buckets.values.fold<double>(0, (a, b) => b < a ? b : a);
    final top = maxV == 0 && minV == 0 ? 1.0 : maxV;
    final span = top - minV;
    final baseline = top / span;
    final labelFmt = monthly
        ? DateFormat('MMM')
        : (days <= 7 ? DateFormat('EEE') : DateFormat('d'));
    final entries = buckets.entries.toList();
    final lastActive = entries.lastIndexWhere((e) => e.value != 0);
    final total = buckets.values.fold<double>(0, (sum, value) => sum + value);
    final axisFormat = NumberFormat.compactCurrency(
      locale: 'en_PH',
      symbol: '₱',
      decimalDigits: 0,
    );

    return Panel(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                monthly ? 'Sales by month' : 'Sales by day',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFF0F1EE),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  range.label,
                  style: const TextStyle(fontSize: 11, color: kMuted),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            peso.format(total),
            style: const TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w600,
              letterSpacing: -1,
            ),
          ),
          Text(
            '${DateFormat('MMM d, yyyy').format(range.from)} – '
            '${DateFormat('MMM d, yyyy').format(range.to.subtract(const Duration(days: 1)))}',
            style: const TextStyle(color: kMuted, fontSize: 12),
          ),
          const SizedBox(height: 24),
          SizedBox(
            height: 210,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 48,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 22),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = 0; i <= 4; i++)
                          Text(
                            axisFormat.format(top - span * i / 4),
                            style: const TextStyle(fontSize: 10, color: kMuted),
                          ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: Column(
                    children: [
                      Expanded(
                        child: CustomPaint(
                          painter: _RevenueGrid(baseline),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (var i = 0; i < entries.length; i++)
                                Expanded(
                                  child: Tooltip(
                                    message:
                                        '${DateFormat(monthly ? 'MMMM yyyy' : 'EEE, MMM d').format(entries[i].key)}\n${peso.format(entries[i].value)}',
                                    child: LayoutBuilder(
                                      builder: (context, constraints) {
                                        final value = entries[i].value;
                                        final barHeight =
                                            value.abs() /
                                            span *
                                            constraints.maxHeight;
                                        final barTop = value >= 0
                                            ? (top - value) /
                                                  span *
                                                  constraints.maxHeight
                                            : baseline * constraints.maxHeight;
                                        final inset =
                                            ((constraints.maxWidth - 48) / 2)
                                                .clamp(
                                                  entries.length > 20
                                                      ? 2.0
                                                      : 4.0,
                                                  double.infinity,
                                                );
                                        return Stack(
                                          children: [
                                            Positioned(
                                              top: barTop,
                                              height: barHeight,
                                              left: inset,
                                              right: inset,
                                              child: DecoratedBox(
                                                decoration: BoxDecoration(
                                                  color: value < 0
                                                      ? const Color(0xFF7D514C)
                                                      : i == lastActive
                                                      ? kInk
                                                      : const Color(0xFFBEC1BB),
                                                  borderRadius:
                                                      BorderRadius.circular(9),
                                                ),
                                              ),
                                            ),
                                          ],
                                        );
                                      },
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 14,
                        child: Row(
                          children: [
                            for (final e in entries)
                              Expanded(
                                child: Text(
                                  entries.length > 15 &&
                                          e.key.day % 5 != 1 &&
                                          !monthly
                                      ? ''
                                      : labelFmt.format(e.key),
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 10,
                                    color: kMuted,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (lines.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text(
                'No sales or refunds in this period.',
                style: TextStyle(color: kMuted, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }
}

class _RevenueGrid extends CustomPainter {
  const _RevenueGrid(this.baseline);
  final double baseline;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = kBorder
      ..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final y = (size.height * i / 4).clamp(0.5, size.height - 0.5);
      for (var x = 0.0; x < size.width; x += 6) {
        canvas.drawLine(
          Offset(x, y),
          Offset((x + 3).clamp(0, size.width), y),
          paint,
        );
      }
    }
    canvas.drawLine(
      Offset(0, size.height * baseline),
      Offset(size.width, size.height * baseline),
      paint..color = const Color(0xFFADB1AA),
    );
  }

  @override
  bool shouldRepaint(_RevenueGrid oldDelegate) =>
      baseline != oldDelegate.baseline;
}
