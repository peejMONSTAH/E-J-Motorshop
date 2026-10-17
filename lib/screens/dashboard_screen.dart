import 'package:fluent_ui/fluent_ui.dart';

import '../data/database.dart';
import '../main.dart';
import '../services/labels.dart';
import 'ui.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key, required this.onOpenStock});
  final VoidCallback onOpenStock;

  @override
  Widget build(BuildContext context) {
    return ScaffoldPage(
      header: const PageHeader(title: Text('Dashboard')),
      content: StreamBuilder<List<Product>>(
        stream: db.watchProducts(),
        builder: (context, snap) {
          final items = snap.data ?? const <Product>[];
          final costValue = items.fold<double>(
            0,
            (s, p) => s + p.costPrice * p.quantity,
          );
          final retailValue = items.fold<double>(
            0,
            (s, p) => s + p.sellPrice * p.quantity,
          );
          final low = items.where((p) => statusOf(p) != StockStatus.ok).toList()
            ..sort((a, b) => a.quantity.compareTo(b.quantity));
          final out = low.where((p) => p.quantity <= 0).length;

          return ListView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            children: [
              // IntrinsicHeight + stretch: all four cards take the tallest card's height.
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Stat(
                      'Products',
                      '${items.length}',
                      FluentIcons.product,
                      sub:
                          '${items.fold<int>(0, (s, p) => s + p.quantity)} units in stock',
                    ),
                    const SizedBox(width: 16),
                    _Stat(
                      'Stock value (cost)',
                      peso.format(costValue),
                      FluentIcons.money,
                      sub: 'Retail ${peso.format(retailValue)}',
                    ),
                    const SizedBox(width: 16),
                    StreamBuilder<List<Sale>>(
                      stream: db.watchTodaySales(),
                      builder: (_, s) => _Stat(
                        "Today's POS sales",
                        peso.format(
                          (s.data ?? const <Sale>[]).fold<double>(
                            0,
                            (a, b) => a + b.total,
                          ),
                        ),
                        FluentIcons.shopping_cart,
                        sub: () {
                          final n = s.data?.length ?? 0;
                          return '$n receipt${n == 1 ? '' : 's'}';
                        }(),
                      ),
                    ),
                    const SizedBox(width: 16),
                    _Stat(
                      'Low / out of stock',
                      '${low.length - out} / $out',
                      FluentIcons.warning,
                      alert: low.isNotEmpty,
                      sub: low.isEmpty ? 'All stocked' : 'Reorder soon',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              Panel(
                padding: EdgeInsets.zero,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
                      child: Row(
                        children: [
                          const Text(
                            'Needs reordering',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const Spacer(),
                          HyperlinkButton(
                            onPressed: onOpenStock,
                            child: const Text('Open stock'),
                          ),
                        ],
                      ),
                    ),
                    const Divider(),
                    if (low.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'Everything is above its reorder level.',
                          style: TextStyle(color: kMuted),
                        ),
                      ),
                    for (final p in low.take(12))
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        decoration: const BoxDecoration(
                          border: Border(bottom: BorderSide(color: kBorder)),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: Text(
                                p.name,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                p.sku,
                                style: const TextStyle(color: kMuted),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                '${p.quantity} / min ${p.reorderLevel}',
                              ),
                            ),
                            StatusBadge(statusOf(p)),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(
    this.label,
    this.value,
    this.icon, {
    this.alert = false,
    this.sub,
  });
  final String label;
  final String value;
  final IconData icon;
  final bool alert;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Panel(
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: alert
                    ? const Color(0xFFFEF3C7)
                    : const Color(0xFFF4F4F5),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                icon,
                size: 18,
                color: alert ? const Color(0xFFB45309) : kMuted,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(color: kMuted, fontSize: 12),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    value,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (sub != null)
                    Text(
                      sub!,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: kMuted, fontSize: 11),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
