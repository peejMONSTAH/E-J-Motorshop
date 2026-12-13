import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/database.dart';
import '../main.dart';
import '../services/labels.dart';
import '../services/receipt.dart';
import 'receipts_dialog.dart';
import 'ui.dart';

final _dt = DateFormat('MMM d, yyyy · h:mm a');
final _dateOnly = DateFormat('MMM d, yyyy');

class SalesHistoryScreen extends StatefulWidget {
  const SalesHistoryScreen({super.key, this.initialSaleId});
  final int? initialSaleId;

  @override
  State<SalesHistoryScreen> createState() => _SalesHistoryScreenState();
}

class _SalesHistoryScreenState extends State<SalesHistoryScreen> {
  static const _ranges = {
    'today': 'Today',
    'yesterday': 'Yesterday',
    '7d': 'Last 7 days',
    '30d': 'Last 30 days',
    'month': 'This month',
    'last_month': 'Last month',
    'all': 'All time',
  };

  String _rangeKey = 'today';
  String _statusFilter = 'all';
  String _methodFilter = 'all';
  String _query = '';
  int? _selectedId;
  int _refresh = 0;

  @override
  void initState() {
    super.initState();
    _selectedId = widget.initialSaleId;
  }

  (DateTime, DateTime) get _range {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));
    return switch (_rangeKey) {
      'today' => (today, tomorrow),
      'yesterday' => (today.subtract(const Duration(days: 1)), today),
      '7d' => (today.subtract(const Duration(days: 6)), tomorrow),
      '30d' => (today.subtract(const Duration(days: 29)), tomorrow),
      'month' => (DateTime(now.year, now.month), tomorrow),
      'last_month' => (
        DateTime(now.year, now.month - 1),
        DateTime(now.year, now.month),
      ),
      'all' => (DateTime(2020), tomorrow.add(const Duration(days: 365))),
      _ => (today, tomorrow),
    };
  }

  Future<void> _exportCsv(List<Sale> rows) async {
    final dir = Directory(
      p.join(
        (await getApplicationDocumentsDirectory()).path,
        'Motorshop Exports',
      ),
    );
    await dir.create(recursive: true);
    final fmt = DateFormat('yyyy-MM-dd');
    final (from, to) = _range;
    final file = File(
      p.join(
        dir.path,
        'sales_history_${fmt.format(from)}_to_${fmt.format(to.subtract(const Duration(seconds: 1)))}.csv',
      ),
    );

    String esc(String s) => '"${s.replaceAll('"', '""')}"';
    final buf = StringBuffer(
      'Receipt #,Date,Cashier,Customer,Payment Method,Status,Subtotal,Discount,Total,Change Given\n',
    );
    for (final s in rows) {
      buf.writeln([
        esc(s.receiptNo),
        esc(DateFormat('yyyy-MM-dd HH:mm').format(s.createdAt)),
        esc(s.cashier ?? ''),
        esc(s.customerName ?? ''),
        esc(methodName(s.paymentMethod)),
        esc(s.status),
        s.subtotal.toStringAsFixed(2),
        s.discount.toStringAsFixed(2),
        s.total.toStringAsFixed(2),
        s.changeGiven.toStringAsFixed(2),
      ].join(','));
    }
    await file.writeAsString(buf.toString());
    if (mounted) {
      showToast(context, 'Exported ${rows.length} sales to CSV.');
    }
    await Process.run('explorer', ['/select,', file.path]);
  }

  @override
  Widget build(BuildContext context) {
    final (from, to) = _range;

    return ScaffoldPage(
      header: PageHeader(
        title: const Text('Sales History'),
        commandBar: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 150,
              child: ComboBox<String>(
                value: _rangeKey,
                isExpanded: true,
                items: [
                  for (final e in _ranges.entries)
                    ComboBoxItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: (v) => setState(() {
                  _rangeKey = v ?? 'today';
                  _selectedId = null;
                }),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              icon: const Icon(FluentIcons.sync, size: 14),
              onPressed: () => setState(() => _refresh++),
            ),
          ],
        ),
      ),
      content: StreamBuilder<List<Sale>>(
        key: ValueKey('sales-stream-$_rangeKey-$_refresh'),
        stream: db.watchSales(from, to),
        builder: (context, snap) {
          final all = snap.data ?? const <Sale>[];
          final q = _query.toLowerCase();

          final filtered = all.where((s) {
            final matchQuery = q.isEmpty ||
                s.receiptNo.toLowerCase().contains(q) ||
                (s.customerName ?? '').toLowerCase().contains(q) ||
                (s.cashier ?? '').toLowerCase().contains(q);

            final matchStatus = switch (_statusFilter) {
              'completed' => s.status == 'completed',
              'void' => s.status == 'void',
              _ => true,
            };

            final matchMethod = switch (_methodFilter) {
              'cash' => s.paymentMethod.toLowerCase() == 'cash',
              'gcash' => s.paymentMethod.toLowerCase() == 'gcash',
              'card' => s.paymentMethod.toLowerCase() == 'card',
              'account' => s.paymentMethod.toLowerCase() == 'account',
              _ => true,
            };

            return matchQuery && matchStatus && matchMethod;
          }).toList();

          final completedSales = filtered.where((s) => s.status == 'completed');
          final totalSales = completedSales.fold<double>(
            0,
            (sum, s) => sum + s.total,
          );
          final voidSalesCount = filtered.where((s) => s.status == 'void').length;
          final selected = filtered.where((s) => s.id == _selectedId).firstOrNull ??
              (all.where((s) => s.id == _selectedId).firstOrNull);

          return Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Top filter bar & quick stats
                Row(
                  children: [
                    for (final f in const {
                      'all': 'All',
                      'completed': 'Completed',
                      'void': 'Void',
                    }.entries)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ToggleButton(
                          checked: _statusFilter == f.key,
                          onChanged: (_) => setState(() => _statusFilter = f.key),
                          child: Text(f.value),
                        ),
                      ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 125,
                      child: ComboBox<String>(
                        value: _methodFilter,
                        isExpanded: true,
                        items: const [
                          ComboBoxItem(value: 'all', child: Text('All payments')),
                          ComboBoxItem(value: 'cash', child: Text('Cash')),
                          ComboBoxItem(value: 'gcash', child: Text('GCash')),
                          ComboBoxItem(value: 'card', child: Text('Card')),
                          ComboBoxItem(value: 'account', child: Text('Account')),
                        ],
                        onChanged: (v) => setState(() => _methodFilter = v ?? 'all'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 240),
                        child: TextBox(
                          placeholder: 'Search receipt, customer, cashier',
                          prefix: const Padding(
                            padding: EdgeInsets.only(left: 8),
                            child: Icon(FluentIcons.search, size: 13),
                          ),
                          onChanged: (v) => setState(() => _query = v.trim()),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Button(
                      onPressed: filtered.isEmpty ? null : () => _exportCsv(filtered),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(FluentIcons.download, size: 12),
                          SizedBox(width: 6),
                          Text('Export CSV'),
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),
                    Text(
                      'Total: ',
                      style: const TextStyle(color: kMuted),
                    ),
                    Text(
                      peso.format(totalSales),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (voidSalesCount > 0) ...[
                      const SizedBox(width: 8),
                      Text(
                        '· $voidSalesCount void',
                        style: const TextStyle(color: kMuted, fontSize: 13),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: MasterDetail(
                    master: Panel(
                      padding: EdgeInsets.zero,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Padding(
                            padding: EdgeInsets.fromLTRB(16, 12, 16, 10),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 150,
                                  child: SectionLabel('Receipt #'),
                                ),
                                SizedBox(
                                  width: 150,
                                  child: SectionLabel('Date & Time'),
                                ),
                                Expanded(
                                  child: SectionLabel('Customer / Cashier'),
                                ),
                                SizedBox(
                                  width: 110,
                                  child: SectionLabel('Payment'),
                                ),
                                SizedBox(
                                  width: 90,
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: SectionLabel('Status'),
                                  ),
                                ),
                                SizedBox(
                                  width: 110,
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: SectionLabel('Total'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Divider(),
                          Expanded(
                            child: filtered.isEmpty
                                ? const Center(
                                    child: Text(
                                      'No sales recorded for this period.',
                                      style: TextStyle(color: kMuted),
                                    ),
                                  )
                                : ListView.builder(
                                    itemCount: filtered.length,
                                    itemBuilder: (context, index) {
                                      final s = filtered[index];
                                      final isVoid = s.status == 'void';
                                      return ListRow(
                                        selected: s.id == _selectedId,
                                        onTap: () => setState(() => _selectedId = s.id),
                                        child: Row(
                                          children: [
                                            SizedBox(
                                              width: 150,
                                              child: Text(
                                                '#${s.receiptNo}',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                            SizedBox(
                                              width: 150,
                                              child: Text(
                                                DateFormat('MMM d · h:mm a').format(s.createdAt),
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  color: kMuted,
                                                ),
                                              ),
                                            ),
                                            Expanded(
                                              child: Text(
                                                '${s.customerName ?? 'Walk-in'}'
                                                '${s.cashier != null ? ' · ${s.cashier}' : ''}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(color: kInk),
                                              ),
                                            ),
                                            SizedBox(
                                              width: 110,
                                              child: Text(
                                                methodName(s.paymentMethod),
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  color: kMuted,
                                                ),
                                              ),
                                            ),
                                            SizedBox(
                                              width: 90,
                                              child: Align(
                                                alignment: Alignment.centerRight,
                                                child: isVoid
                                                    ? const Pill('Void', Tone.bad)
                                                    : const Pill('Completed', Tone.good),
                                              ),
                                            ),
                                            SizedBox(
                                              width: 110,
                                              child: Align(
                                                alignment: Alignment.centerRight,
                                                child: Text(
                                                  peso.format(s.total),
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.w700,
                                                    decoration: isVoid
                                                        ? TextDecoration.lineThrough
                                                        : null,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                          ),
                        ],
                      ),
                    ),
                    detail: selected == null
                        ? const Panel(
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    FluentIcons.receipt_check,
                                    size: 40,
                                    color: kMuted,
                                  ),
                                  SizedBox(height: 12),
                                  Text(
                                    'Select a sale to view items, payments, and actions.',
                                    style: TextStyle(color: kMuted),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : _SaleDetailCard(
                            key: ValueKey(
                              'sale-${selected.id}-${selected.status}-$_refresh',
                            ),
                            sale: selected,
                            onClose: () => setState(() => _selectedId = null),
                            onChanged: () => setState(() => _refresh++),
                          ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _SaleDetailCard extends StatelessWidget {
  const _SaleDetailCard({
    super.key,
    required this.sale,
    required this.onClose,
    required this.onChanged,
  });

  final Sale sale;
  final VoidCallback onClose;
  final VoidCallback onChanged;

  Future<(List<SaleItem>, List<SalePayment>, List<Refund>, Invoice?)> _load() async {
    return (
      await db.itemsOf(sale.id),
      await db.paymentsOf(sale.id),
      await db.refundsOf(sale.id),
      await db.invoiceOfSale(sale.id),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: _load(),
      builder: (context, snap) {
        if (!snap.hasData) {
          return const Panel(child: Center(child: ProgressRing()));
        }

        final (items, payments, refunds, invoice) = snap.data!;
        final isVoid = sale.status == 'void';
        final returnable = items.any((i) => i.qty - i.returnedQty > 0);
        final onAccount = payments.any((p) => p.method == 'account');

        return Panel(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Receipt #${sale.receiptNo}',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${_dt.format(sale.createdAt)} · Cashier: ${sale.cashier ?? '—'}',
                            style: const TextStyle(fontSize: 12, color: kMuted),
                          ),
                        ],
                      ),
                    ),
                    if (isVoid)
                      const Pill('Void', Tone.bad)
                    else if (refunds.isNotEmpty)
                      const Pill('Partly returned', Tone.warn)
                    else
                      const Pill('Completed', Tone.good),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(FluentIcons.cancel, size: 12),
                      onPressed: onClose,
                    ),
                  ],
                ),
              ),

              // Action buttons bar
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Button(
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(FluentIcons.print, size: 12),
                          SizedBox(width: 6),
                          Text('Reprint receipt'),
                        ],
                      ),
                      onPressed: () => printReceipt(db, sale, reprint: true),
                    ),
                    if (!isVoid && returnable && !onAccount)
                      Button(
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(FluentIcons.return_key, size: 12),
                            SizedBox(width: 6),
                            Text('Return items…'),
                          ],
                        ),
                        onPressed: () async {
                          final ok = await showReturnItemsDialog(
                            context,
                            sale,
                            items,
                          );
                          if (ok == true) {
                            onChanged();
                          }
                        },
                      ),
                    if (!isVoid && refunds.isEmpty)
                      Button(
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(FluentIcons.delete, size: 12),
                            SizedBox(width: 6),
                            Text('Void sale…'),
                          ],
                        ),
                        onPressed: () async {
                          final ok = await showVoidSaleDialog(context, sale);
                          if (ok == true) {
                            onChanged();
                          }
                        },
                      ),
                    if (!isVoid && invoice == null)
                      Button(
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(FluentIcons.invoice, size: 12),
                            SizedBox(width: 6),
                            Text('Make invoice'),
                          ],
                        ),
                        onPressed: () async {
                          final inv = await db.invoiceFromSale(sale);
                          final c = await (db.select(db.customers)
                                ..where((t) => t.id.equals(inv.customerId)))
                              .getSingle();
                          await printInvoice(
                            inv,
                            c,
                            await db.invoiceItemsOf(inv.id),
                          );
                          onChanged();
                        },
                      )
                    else if (invoice != null)
                      Button(
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(FluentIcons.invoice, size: 12),
                            SizedBox(width: 6),
                            Text('View invoice'),
                          ],
                        ),
                        onPressed: () async {
                          final c = await (db.select(db.customers)
                                ..where((t) => t.id.equals(invoice.customerId)))
                              .getSingle();
                          await printInvoice(
                            invoice,
                            c,
                            await db.invoiceItemsOf(invoice.id),
                          );
                        },
                      ),
                  ],
                ),
              ),

              if (onAccount && !isVoid)
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text(
                    'Charged to account: returns are handled on its invoice.',
                    style: TextStyle(fontSize: 12, color: kMuted),
                  ),
                ),

              const SizedBox(height: 10),
              const Divider(),

              // Items and financial breakdown
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (sale.customerName != null && sale.customerName!.isNotEmpty) ...[
                      _kv('Customer', sale.customerName!),
                      const SizedBox(height: 8),
                    ],

                    SectionLabel('Items sold (${items.length})'),
                    const SizedBox(height: 6),
                    for (final i in items)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${i.qty} × ${i.name}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  Text(
                                    '${peso.format(i.unitPrice)} each'
                                    '${i.lineDiscount > 0 ? ' · -${peso.format(i.lineDiscount)} discount' : ''}'
                                    '${i.returnedQty > 0 ? ' · ${i.returnedQty} returned' : ''}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: kMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              peso.format(i.qty * i.unitPrice - i.lineDiscount),
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),

                    const Divider(),
                    const SizedBox(height: 6),
                    _kv('Subtotal', peso.format(sale.subtotal)),
                    if (sale.discount > 0)
                      _kv('Discount', '-${peso.format(sale.discount)}'),
                    _kv('Total', peso.format(sale.total), strong: true),
                    const SizedBox(height: 10),

                    const SectionLabel('Payment method'),
                    const SizedBox(height: 4),
                    for (final p in payments)
                      _kv(
                        '${methodName(p.method)}${p.reference == null || p.reference!.isEmpty ? '' : ' (${p.reference})'}',
                        peso.format(p.amount),
                      ),
                    if (sale.changeGiven > 0)
                      _kv('Change given', peso.format(sale.changeGiven)),

                    if (refunds.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      const SectionLabel('Refunds & returns'),
                      const SizedBox(height: 4),
                      for (final r in refunds)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${r.refundNo} · ${methodName(r.method)}${r.reason == null ? '' : ' · ${r.reason}'}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFFB45309),
                                  ),
                                ),
                              ),
                              Text(
                                '-${peso.format(r.amount)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFFB45309),
                                ),
                              ),
                              const SizedBox(width: 4),
                              IconButton(
                                icon: const Icon(FluentIcons.print, size: 12),
                                onPressed: () => printRefundSlip(db, r, sale),
                              ),
                            ],
                          ),
                        ),
                    ],

                    if (isVoid) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEE2E2),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'Voided ${sale.voidedAt == null ? '' : _dateOnly.format(sale.voidedAt!)} '
                          'by ${sale.voidedBy ?? '—'}: ${sale.voidReason ?? 'No reason given'}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFFB91C1C),
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],

                    if (invoice != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFDBEAFE),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'Converted to Invoice #${invoice.invoiceNo} (${invoice.status.toUpperCase()})',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF1D4ED8),
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _kv(String k, String v, {bool strong = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Expanded(
              child: Text(
                k,
                style: TextStyle(
                  color: strong ? null : kMuted,
                  fontWeight: strong ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
            Text(
              v,
              style: TextStyle(
                fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
                fontSize: strong ? 15 : 13,
              ),
            ),
          ],
        ),
      );
}
