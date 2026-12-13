import 'dart:math' as math;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:intl/intl.dart' hide TextDirection;

import '../data/database.dart';
import '../main.dart';
import '../services/labels.dart';
import 'ui.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({
    super.key,
    required this.onOpenStock,
    this.onOpenSalesHistory,
  });
  final VoidCallback onOpenStock;
  final VoidCallback? onOpenSalesHistory;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return ScaffoldPage(
      header: const PageHeader(title: Text('Dashboard')),
      content: StreamBuilder<List<Product>>(
        stream: db.watchProducts(),
        builder: (context, productsSnapshot) => StreamBuilder<List<Sale>>(
          stream: db.watchSales(DateTime(now.year), DateTime(now.year + 1)),
          builder: (context, salesSnapshot) {
            if (productsSnapshot.hasError || salesSnapshot.hasError) {
              return const Center(
                child: Text(
                  'Unable to load the dashboard. Reopen this page to try again.',
                ),
              );
            }
            if (!productsSnapshot.hasData || !salesSnapshot.hasData) {
              return const Center(child: ProgressRing());
            }
            final products = productsSnapshot.data!;
            final sales = salesSnapshot.data!
                .where((s) => s.status == 'completed')
                .toList();
            final todaySales = sales
                .where((s) => !s.createdAt.isBefore(today))
                .toList();
            final monthSales = sales
                .where((s) => s.createdAt.month == now.month)
                .toList();
            double total(Iterable<Sale> list) =>
                list.fold(0, (sum, s) => sum + s.total);
            final low =
                products.where((p) => statusOf(p) != StockStatus.ok).toList()
                  ..sort((a, b) => a.quantity.compareTo(b.quantity));
            final stocked = products.where((p) => p.quantity > 0).length;
            final units = products.fold<int>(0, (sum, p) => sum + p.quantity);
            final cost = products.fold<double>(
              0,
              (sum, p) => sum + p.quantity * p.costPrice,
            );
            final retail = products.fold<double>(
              0,
              (sum, p) => sum + p.quantity * p.retailPrice,
            );
            final monthly = List<double>.filled(12, 0);
            for (final sale in sales) {
              monthly[sale.createdAt.month - 1] += sale.total;
            }
            return LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 1050;
                final stats = [
                  _Metric(
                    label: "Today's POS sales",
                    value: peso.format(total(todaySales)),
                    detail: '${todaySales.length} completed receipts',
                    dark: true,
                    footer: 'View sales history',
                    onPressed: onOpenSalesHistory,
                  ),
                  _Metric(
                    label: 'This month',
                    value: peso.format(total(monthSales)),
                    detail: '${monthSales.length} completed receipts',
                    footer: DateFormat('MMMM yyyy').format(now),
                  ),
                  _Metric(
                    label: 'Units in stock',
                    value: NumberFormat.decimalPattern().format(units),
                    detail: '${products.length} products in your catalog',
                    color: const Color(0xFFE2E3DF),
                    footer: 'Browse inventory',
                    onPressed: onOpenStock,
                  ),
                  _Metric(
                    label: 'Needs reordering',
                    value: '${low.length}',
                    detail:
                        '${low.where((p) => p.quantity <= 0).length} products out of stock',
                    color: const Color(0xFFD3D4CE),
                    footer: 'Review stock levels',
                    onPressed: onOpenStock,
                  ),
                ];
                final gauge = _Availability(
                  stocked: stocked,
                  products: products.length,
                  cost: cost,
                  retail: retail,
                );
                final chart = _SalesChart(
                  values: monthly,
                  month: now.month,
                  year: now.year,
                );
                return ListView(
                  padding: const EdgeInsets.fromLTRB(24, 4, 24, 28),
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 17,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: kSurface,
                            borderRadius: BorderRadius.circular(30),
                          ),
                          child: const Text(
                            'Store overview',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        const Spacer(),
                        Icon(FluentIcons.clock, size: 14, color: kMuted),
                        const SizedBox(width: 7),
                        Text(
                          DateFormat('MMMM d, yyyy').format(now),
                          style: const TextStyle(color: kMuted, fontSize: 12),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    if (wide)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (var i = 0; i < stats.length; i++) ...[
                            if (i > 0) const SizedBox(width: 14),
                            Expanded(child: stats[i]),
                          ],
                        ],
                      )
                    else
                      Wrap(
                        spacing: 14,
                        runSpacing: 14,
                        children: [
                          for (final stat in stats)
                            SizedBox(
                              width: (constraints.maxWidth - 62) / 2,
                              child: stat,
                            ),
                        ],
                      ),
                    const SizedBox(height: 18),
                    if (wide)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 4, child: gauge),
                          const SizedBox(width: 16),
                          Expanded(flex: 7, child: chart),
                        ],
                      )
                    else ...[
                      chart,
                      const SizedBox(height: 16),
                      gauge,
                    ],
                    const SizedBox(height: 18),
                    if (wide)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: _recent(todaySales)),
                          const SizedBox(width: 16),
                          Expanded(child: _reorder(low)),
                        ],
                      )
                    else ...[
                      _recent(todaySales),
                      const SizedBox(height: 16),
                      _reorder(low),
                    ],
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }

  Widget _recent(List<Sale> sales) => Panel(
    padding: const EdgeInsets.all(22),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionTitle(
          'Recent sales today',
          action: onOpenSalesHistory,
          actionLabel: 'View sales history',
        ),
        const SizedBox(height: 12),
        if (sales.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 28),
            child: Text(
              'No sales recorded today yet.',
              style: TextStyle(color: kMuted),
            ),
          ),
        for (final sale in sales.take(5))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 11),
            child: Row(
              children: [
                Container(
                  width: 35,
                  height: 35,
                  decoration: BoxDecoration(
                    color: kCanvas,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(FluentIcons.receipt_check, size: 16),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '#${sale.receiptNo}',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${sale.customerName ?? 'Walk-in'} · ${DateFormat('h:mm a').format(sale.createdAt)}',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: kMuted, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  peso.format(sale.total),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
      ],
    ),
  );

  Widget _reorder(List<Product> low) => Panel(
    padding: const EdgeInsets.all(22),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionTitle(
          'Needs reordering',
          action: onOpenStock,
          actionLabel: 'Open stock',
        ),
        const SizedBox(height: 12),
        if (low.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 28),
            child: Text(
              'Everything is above its reorder level.',
              style: TextStyle(color: kMuted),
            ),
          ),
        for (final product in low.take(5))
          Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: kBorder)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        product.name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        product.sku,
                        style: const TextStyle(color: kMuted, fontSize: 11),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${product.quantity} left',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(width: 10),
                StatusBadge(statusOf(product)),
              ],
            ),
          ),
      ],
    ),
  );
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title, {this.action, this.actionLabel});
  final String title;
  final VoidCallback? action;
  final String? actionLabel;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          title,
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
        ),
      ),
      if (action != null)
        HyperlinkButton(
          onPressed: action,
          child: Text(actionLabel!, style: const TextStyle(fontSize: 12)),
        ),
    ],
  );
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.label,
    required this.value,
    required this.detail,
    required this.footer,
    this.dark = false,
    this.color = kSurface,
    this.onPressed,
  });
  final String label, value, detail, footer;
  final bool dark;
  final Color color;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) {
    final ink = dark ? Colors.white : kInk;
    final muted = dark ? const Color(0xFFB8BFBB) : kMuted;
    return Container(
      height: 163,
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 13),
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF121513) : color,
        borderRadius: BorderRadius.circular(23),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(color: muted, fontSize: 12)),
          const SizedBox(height: 8),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: ink,
              fontWeight: FontWeight.w600,
              fontSize: 25,
              letterSpacing: -0.8,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: muted, fontSize: 11),
          ),
          const Spacer(),
          Container(height: 1, color: muted.withValues(alpha: 0.25)),
          const SizedBox(height: 9),
          if (onPressed == null)
            Text(footer, style: TextStyle(fontSize: 11, color: muted))
          else
            HoverButton(
              onPressed: onPressed,
              builder: (_, states) => Text(
                '$footer  ↗',
                style: TextStyle(
                  fontSize: 11,
                  color: ink,
                  decoration: states.isHovered
                      ? TextDecoration.underline
                      : null,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Availability extends StatelessWidget {
  const _Availability({
    required this.stocked,
    required this.products,
    required this.cost,
    required this.retail,
  });
  final int stocked, products;
  final double cost, retail;
  @override
  Widget build(BuildContext context) {
    final ratio = products > 0 ? stocked / products : 0.0;
    return Container(
      height: 330,
      padding: const EdgeInsets.all(23),
      decoration: BoxDecoration(
        color: const Color(0xFF121513),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Inventory availability',
            style: TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: Center(
              child: SizedBox(
                width: 260,
                height: 155,
                child: CustomPaint(
                  painter: _GaugePainter(ratio),
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            products == 0 ? '—' : '${(ratio * 100).round()}%',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 33,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -1,
                            ),
                          ),
                          const Text(
                            'of products in stock',
                            style: TextStyle(
                              color: Color(0xFFB8BFBB),
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            '$stocked of $products products available',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w600,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 11),
          Row(
            children: [
              Expanded(child: _whiteLabel('Stock at cost', peso.format(cost))),
              Expanded(child: _whiteLabel('Retail value', peso.format(retail))),
            ],
          ),
        ],
      ),
    );
  }

  Widget _whiteLabel(String label, String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: const TextStyle(color: Color(0xFFB8BFBB), fontSize: 10),
      ),
      const SizedBox(height: 4),
      Text(
        value,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
      ),
    ],
  );
}

class _GaugePainter extends CustomPainter {
  _GaugePainter(this.ratio);
  final double ratio;
  @override
  void paint(Canvas canvas, Size size) {
    final radius = math.min(size.width / 2 - 20, size.height - 25);
    final center = Offset(size.width / 2, size.height - 9);
    final arc = Rect.fromCircle(center: center, radius: radius);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 15
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      arc,
      math.pi,
      math.pi,
      false,
      paint..color = const Color(0xFF343834),
    );
    canvas.drawArc(
      arc,
      math.pi,
      math.pi * ratio.clamp(0, 1),
      false,
      paint..color = const Color(0xFFD7DCD5),
    );
    for (var i = 0; i <= 26; i++) {
      final angle = math.pi + math.pi * i / 26;
      final outer =
          center + Offset(math.cos(angle), math.sin(angle)) * (radius + 19);
      final inner =
          center + Offset(math.cos(angle), math.sin(angle)) * (radius + 13);
      canvas.drawLine(
        inner,
        outer,
        Paint()
          ..color = const Color(0xFF8D9690)
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _GaugePainter oldDelegate) =>
      ratio != oldDelegate.ratio;
}

class _SalesChart extends StatelessWidget {
  const _SalesChart({
    required this.values,
    required this.month,
    required this.year,
  });
  final List<double> values;
  final int month, year;
  @override
  Widget build(BuildContext context) => Container(
    height: 330,
    padding: const EdgeInsets.all(23),
    decoration: BoxDecoration(
      color: kSurface,
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: Colors.white),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text(
              'POS sales',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                '$year · completed receipts',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: kMuted, fontSize: 11),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: kCanvas,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                '$year',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          '${peso.format(values.fold<double>(0, (sum, value) => sum + value))} this year',
          style: const TextStyle(color: kMuted, fontSize: 12),
        ),
        const SizedBox(height: 18),
        Expanded(
          child: CustomPaint(
            size: Size.infinite,
            painter: _BarsPainter(values, month),
          ),
        ),
        if (values.every((value) => value == 0))
          const Padding(
            padding: EdgeInsets.only(top: 7),
            child: Text(
              'Sales will appear here after the first completed checkout.',
              style: TextStyle(color: kMuted, fontSize: 11),
            ),
          ),
      ],
    ),
  );
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(this.values, this.month);
  final List<double> values;
  final int month;
  void _text(
    Canvas canvas,
    String value,
    Offset position, {
    Color color = kMuted,
    double size = 10,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: value,
        style: TextStyle(color: color, fontSize: size, fontFamily: 'Geist'),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, position);
  }

  @override
  void paint(Canvas canvas, Size size) {
    const left = 42.0;
    final height = size.height - 24;
    final width = size.width - left;
    final maxValue = values.fold<double>(0, math.max);
    final ceiling = maxValue == 0 ? 100.0 : maxValue * 1.18;
    for (var i = 0; i <= 3; i++) {
      final y = height * (1 - i / 3);
      for (double x = left; x < size.width; x += 6) {
        canvas.drawLine(
          Offset(x, y),
          Offset(math.min(x + 3, size.width), y),
          Paint()
            ..color = kBorder
            ..strokeWidth = 1,
        );
      }
      _text(
        canvas,
        NumberFormat.compact().format(ceiling * i / 3),
        Offset(0, y - 5),
        size: 9,
      );
    }
    const labels = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final step = width / 12;
    final barWidth = math.min(28.0, step * 0.43);
    for (var i = 0; i < 12; i++) {
      final x = left + step * (i + 0.5);
      final barHeight = values[i] / ceiling * height;
      if (barHeight > 0) {
        final rect = RRect.fromRectAndRadius(
          Rect.fromLTWH(
            x - barWidth / 2,
            height - barHeight,
            barWidth,
            barHeight,
          ),
          const Radius.circular(12),
        );
        canvas.drawRRect(
          rect,
          Paint()..color = i == month - 1 ? kInk : const Color(0xFFD5D8D1),
        );
        if (i != month - 1) {
          canvas.save();
          canvas.clipRRect(rect);
          for (
            double y = height - barHeight - barWidth;
            y < height + barWidth;
            y += 7
          ) {
            canvas.drawLine(
              Offset(x - barWidth / 2, y + barWidth),
              Offset(x + barWidth / 2, y),
              Paint()
                ..color = const Color(0xFFAEB4AB)
                ..strokeWidth = 1,
            );
          }
          canvas.restore();
        }
      }
      _text(
        canvas,
        labels[i],
        Offset(x - 9, height + 9),
        color: i == month - 1 ? kInk : kMuted,
        size: 9,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BarsPainter oldDelegate) =>
      month != oldDelegate.month || values != oldDelegate.values;
}
