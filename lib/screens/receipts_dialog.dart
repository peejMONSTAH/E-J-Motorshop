import 'package:fluent_ui/fluent_ui.dart';
import 'package:intl/intl.dart';

import '../data/database.dart';
import '../main.dart';
import '../services/approval.dart';
import '../services/labels.dart';
import '../services/receipt.dart';
import '../services/session.dart';
import 'ui.dart';

final _dt = DateFormat('MMM d · h:mm a');

/// Past receipts: search, reprint, return items, void, make invoice.
Future<void> showReceipts(BuildContext context, {Shift? shift}) {
  return showDialog(
    context: context,
    builder: (_) => _ReceiptsDialog(shift: shift),
  );
}

class _ReceiptsDialog extends StatefulWidget {
  const _ReceiptsDialog({this.shift});
  final Shift? shift;

  @override
  State<_ReceiptsDialog> createState() => _ReceiptsDialogState();
}

class _ReceiptsDialogState extends State<_ReceiptsDialog> {
  static const _ranges = {
    0: 'Today',
    1: 'Yesterday',
    7: 'Last 7 days',
    30: 'Last 30 days',
  };
  int _days = 0;
  String _query = '';
  int? _selected;
  int _refresh = 0; // bump to reload the detail after an action

  (DateTime, DateTime) get _range {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));
    return switch (_days) {
      0 => (today, tomorrow),
      1 => (today.subtract(const Duration(days: 1)), today),
      _ => (today.subtract(Duration(days: _days - 1)), tomorrow),
    };
  }

  @override
  Widget build(BuildContext context) {
    final (from, to) = _range;
    return ContentDialog(
      constraints: const BoxConstraints(maxWidth: 1000, maxHeight: 720),
      title: const Text('Receipts'),
      content: SizedBox(
        height: 560,
        child: StreamBuilder<List<Sale>>(
          stream: db.watchSales(from, to),
          builder: (context, snap) {
            final q = _query.toLowerCase();
            final rows = (snap.data ?? const <Sale>[])
                .where(
                  (s) =>
                      q.isEmpty ||
                      s.receiptNo.toLowerCase().contains(q) ||
                      (s.customerName ?? '').toLowerCase().contains(q),
                )
                .toList();
            final selected = rows.where((s) => s.id == _selected).firstOrNull;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 400,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextBox(
                              autofocus: true,
                              placeholder: 'Receipt # or customer',
                              prefix: const Padding(
                                padding: EdgeInsets.only(left: 8),
                                child: Icon(FluentIcons.search, size: 13),
                              ),
                              onChanged: (v) =>
                                  setState(() => _query = v.trim()),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 140,
                            child: ComboBox<int>(
                              value: _days,
                              isExpanded: true,
                              items: [
                                for (final e in _ranges.entries)
                                  ComboBoxItem(
                                    value: e.key,
                                    child: Text(e.value),
                                  ),
                              ],
                              onChanged: (v) => setState(() {
                                _days = v ?? 0;
                                _selected = null;
                              }),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: Panel(
                          padding: EdgeInsets.zero,
                          child: rows.isEmpty
                              ? const Center(
                                  child: Text(
                                    'No receipts.',
                                    style: TextStyle(color: kMuted),
                                  ),
                                )
                              : ListView(
                                  children: [
                                    for (final s in rows)
                                      ListRow(
                                        selected: s.id == _selected,
                                        onTap: () =>
                                            setState(() => _selected = s.id),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    '#${s.receiptNo}',
                                                    style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
                                                  Text(
                                                    '${_dt.format(s.createdAt)} · ${methodName(s.paymentMethod)}${s.customerName == null ? '' : ' · ${s.customerName}'}',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      color: kMuted,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            if (s.status == 'void') ...[
                                              const Pill('Void', Tone.bad),
                                              const SizedBox(width: 8),
                                            ],
                                            Text(
                                              peso.format(s.total),
                                              style: TextStyle(
                                                fontWeight: FontWeight.w600,
                                                decoration: s.status == 'void'
                                                    ? TextDecoration.lineThrough
                                                    : null,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: selected == null
                      ? const Panel(
                          child: Center(
                            child: Text(
                              'Select a receipt.',
                              style: TextStyle(color: kMuted),
                            ),
                          ),
                        )
                      : _Detail(
                          key: ValueKey(
                            '${selected.id}-${selected.status}-$_refresh',
                          ),
                          sale: selected,
                          shift: widget.shift,
                          onChanged: () => setState(() => _refresh++),
                        ),
                ),
              ],
            );
          },
        ),
      ),
      actions: [
        Button(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail({
    super.key,
    required this.sale,
    required this.shift,
    required this.onChanged,
  });
  final Sale sale;
  final Shift? shift;
  final VoidCallback onChanged;

  Future<(List<SaleItem>, List<SalePayment>, List<Refund>, Invoice?)>
  _load() async => (
    await db.itemsOf(sale.id),
    await db.paymentsOf(sale.id),
    await db.refundsOf(sale.id),
    await db.invoiceOfSale(sale.id),
  );

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: _load(),
      builder: (context, snap) {
        if (!snap.hasData)
          return const Panel(child: Center(child: ProgressRing()));
        final (items, pays, refunds, invoice) = snap.data!;
        final isVoid = sale.status == 'void';
        final returnable = items.any((i) => i.qty - i.returnedQty > 0);
        final onAccount = pays.any((p) => p.method == 'account');
        return Panel(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Receipt #${sale.receiptNo}',
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            '${_dt.format(sale.createdAt)} · ${sale.cashier ?? '—'}',
                            style: const TextStyle(color: kMuted),
                          ),
                        ],
                      ),
                    ),
                    if (isVoid)
                      const Pill('Void', Tone.bad)
                    else if (refunds.isNotEmpty)
                      const Pill('Partly returned', Tone.warn),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Button(
                      child: const Text('Reprint'),
                      onPressed: () => printReceipt(db, sale, reprint: true),
                    ),
                    if (!isVoid && returnable && !onAccount)
                      Button(
                        child: const Text('Return items…'),
                        onPressed: () async {
                          if (await _returnDialog(
                                context,
                                sale,
                                items,
                                shift,
                              ) ==
                              true)
                            onChanged();
                        },
                      ),
                    if (!isVoid && refunds.isEmpty)
                      Button(
                        child: const Text('Void sale…'),
                        onPressed: () async {
                          if (await _voidDialog(context, sale, shift) == true)
                            onChanged();
                        },
                      ),
                    if (!isVoid && invoice == null)
                      Button(
                        child: const Text('Make invoice'),
                        onPressed: () async {
                          final inv = await db.invoiceFromSale(sale);
                          final c =
                              await (db.select(db.customers)
                                    ..where((t) => t.id.equals(inv.customerId)))
                                  .getSingle();
                          await printInvoice(
                            inv,
                            c,
                            await db.invoiceItemsOf(inv.id),
                          );
                          onChanged();
                        },
                      ),
                  ],
                ),
              ),
              if (onAccount && !isVoid)
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text(
                    'Charged to an account: returns are handled on its invoice.',
                    style: TextStyle(fontSize: 12, color: kMuted),
                  ),
                ),
              const SizedBox(height: 10),
              const Divider(),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    for (final i in items)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${i.qty} × ${i.name}'),
                                  Text(
                                    '${peso.format(i.unitPrice)} each'
                                    '${i.lineDiscount > 0 ? ' · −${peso.format(i.lineDiscount)}' : ''}'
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
                            ),
                          ],
                        ),
                      ),
                    const Divider(),
                    const SizedBox(height: 6),
                    _kv('Subtotal', peso.format(sale.subtotal)),
                    if (sale.discount > 0)
                      _kv('Discount', '−${peso.format(sale.discount)}'),
                    _kv('Total', peso.format(sale.total), strong: true),
                    const SizedBox(height: 8),
                    for (final p in pays)
                      _kv(
                        '${methodName(p.method)}${p.reference == null ? '' : ' · ${p.reference}'}',
                        peso.format(p.amount),
                      ),
                    if (sale.changeGiven > 0)
                      _kv('Change given', peso.format(sale.changeGiven)),
                    if (refunds.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      const SectionLabel('Refunds'),
                      for (final r in refunds)
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${r.refundNo} · ${methodName(r.method)}${r.reason == null ? '' : ' · ${r.reason}'}',
                              ),
                            ),
                            Text('−${peso.format(r.amount)}'),
                            IconButton(
                              icon: const Icon(FluentIcons.print, size: 13),
                              onPressed: () => printRefundSlip(db, r, sale),
                            ),
                          ],
                        ),
                    ],
                    if (isVoid) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Voided ${sale.voidedAt == null ? '' : _dt.format(sale.voidedAt!)} by ${sale.voidedBy ?? '—'}: ${sale.voidReason ?? ''}',
                        style: const TextStyle(color: Color(0xFFB91C1C)),
                      ),
                    ],
                    if (invoice != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Invoice ${invoice.invoiceNo} (${invoice.status})',
                        style: const TextStyle(color: kMuted),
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
          child: Text(k, style: TextStyle(color: strong ? null : kMuted)),
        ),
        Text(
          v,
          style: TextStyle(
            fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ],
    ),
  );
}

Future<bool?> _voidDialog(BuildContext context, Sale sale, Shift? shift) =>
    showVoidSaleDialog(context, sale, shift: shift);

Future<bool?> showVoidSaleDialog(
  BuildContext context,
  Sale sale, {
  Shift? shift,
}) async {
  final reason = TextEditingController();
  return showDialog<bool>(
    context: context,
    builder: (ctx) => ContentDialog(
      constraints: const BoxConstraints(maxWidth: 440),
      title: Text('Void receipt #${sale.receiptNo}?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'All items go back into stock and ${peso.format(sale.total)} is taken off the sales. '
            'Give back any cash to the customer from the drawer.',
          ),
          const SizedBox(height: 12),
          InfoLabel(
            label: 'Reason',
            child: TextBox(
              controller: reason,
              autofocus: true,
              placeholder: 'e.g. wrong item rung up',
            ),
          ),
        ],
      ),
      actions: [
        Button(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        FilledButton(
          child: const Text('Void sale'),
          onPressed: () async {
            if (reason.text.trim().isEmpty) {
              showToast(
                ctx,
                'Enter a reason.',
                severity: InfoBarSeverity.warning,
              );
              return;
            }
            final by = await requireAdmin(
              ctx,
              'Void receipt #${sale.receiptNo} (${peso.format(sale.total)})',
            );
            if (by == null) return;
            try {
              await db.voidSale(
                sale,
                reason: reason.text.trim(),
                by: by,
                shiftId: shift?.id,
              );
              if (ctx.mounted) Navigator.pop(ctx, true);
            } catch (e) {
              if (ctx.mounted)
                showToast(ctx, _msg(e), severity: InfoBarSeverity.error);
            }
          },
        ),
      ],
    ),
  );
}

Future<bool?> _returnDialog(
  BuildContext context,
  Sale sale,
  List<SaleItem> items,
  Shift? shift,
) => showReturnItemsDialog(context, sale, items, shift: shift);

Future<bool?> showReturnItemsDialog(
  BuildContext context,
  Sale sale,
  List<SaleItem> items, {
  Shift? shift,
}) async {
  final refunded = await db.refundedByItem(sale.id);
  if (!context.mounted) return null;
  final qty = {for (final i in items) i.id: 0};
  final reason = TextEditingController();
  var method = 'cash';
  return showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        final amount = money(
          items.fold<double>(
            0,
            (s, i) =>
                s +
                AppDatabase.refundAmount(
                  sale,
                  items,
                  i,
                  qty[i.id] ?? 0,
                  refunded[i.id] ?? 0,
                ),
          ),
        );
        return ContentDialog(
          constraints: const BoxConstraints(maxWidth: 560),
          title: Text('Return items · #${sale.receiptNo}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Choose how many of each item come back. They return to stock.',
                style: TextStyle(color: kMuted),
              ),
              const SizedBox(height: 10),
              for (final i in items)
                if (i.qty - i.returnedQty > 0)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(i.name),
                              Text(
                                '${peso.format(AppDatabase.netUnit(sale, i))} each · ${i.qty - i.returnedQty} can be returned',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: kMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(FluentIcons.remove, size: 12),
                          onPressed: qty[i.id]! > 0
                              ? () => setLocal(() => qty[i.id] = qty[i.id]! - 1)
                              : null,
                        ),
                        SizedBox(
                          width: 30,
                          child: Text(
                            '${qty[i.id]}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(FluentIcons.add, size: 12),
                          onPressed: qty[i.id]! < i.qty - i.returnedQty
                              ? () => setLocal(() => qty[i.id] = qty[i.id]! + 1)
                              : null,
                        ),
                        HyperlinkButton(
                          child: const Text('All'),
                          onPressed: () =>
                              setLocal(() => qty[i.id] = i.qty - i.returnedQty),
                        ),
                      ],
                    ),
                  ),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Text('Refund by'),
                  const SizedBox(width: 10),
                  for (final m in const ['cash', 'gcash', 'card'])
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ToggleButton(
                        checked: method == m,
                        onChanged: (_) => setLocal(() => method = m),
                        child: Text(methodName(m)),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              InfoLabel(
                label: 'Reason',
                child: TextBox(
                  controller: reason,
                  placeholder: 'e.g. wrong size, defective',
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Text('Refund amount', style: TextStyle(fontSize: 16)),
                  const Spacer(),
                  Text(
                    peso.format(amount),
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            Button(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: amount <= 0
                  ? null
                  : () async {
                      if (reason.text.trim().isEmpty) {
                        showToast(
                          ctx,
                          'Enter a reason.',
                          severity: InfoBarSeverity.warning,
                        );
                        return;
                      }
                      final by = await requireAdmin(
                        ctx,
                        'Refund ${peso.format(amount)} on receipt #${sale.receiptNo}',
                      );
                      if (by == null) return;
                      try {
                        final r = await db.returnItems(
                          sale,
                          qty,
                          method: method,
                          reason: reason.text.trim(),
                          by: by,
                          shiftId: shift?.id,
                        );
                        if (ctx.mounted) Navigator.pop(ctx, true);
                        await printRefundSlip(
                          db,
                          r,
                          sale,
                          direct: Session.autoPrintReceipt,
                        );
                      } catch (e) {
                        if (ctx.mounted)
                          showToast(
                            ctx,
                            _msg(e),
                            severity: InfoBarSeverity.error,
                          );
                      }
                    },
              child: const Text('Refund'),
            ),
          ],
        );
      },
    ),
  );
}

String _msg(Object e) => e is StateError ? e.message : '$e';
