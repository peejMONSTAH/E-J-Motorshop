import 'package:drift/drift.dart' show Value;
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../data/database.dart';
import '../main.dart';
import '../services/labels.dart';
import '../services/approval.dart';
import '../services/receipt.dart';
import '../services/session.dart';
import 'ui.dart';

final _date = DateFormat('MMM d, yyyy');
const _methods = {
  'cash': 'Cash',
  'gcash': 'GCash',
  'card': 'Card',
  'bank': 'Bank transfer',
  'check': 'Check',
};

bool _overdue(Invoice i) =>
    (i.status == 'unpaid' || i.status == 'partial') &&
    i.dueDate.isBefore(DateTime.now());

class InvoicesScreen extends StatefulWidget {
  const InvoicesScreen({super.key});

  @override
  State<InvoicesScreen> createState() => _InvoicesScreenState();
}

class _InvoicesScreenState extends State<InvoicesScreen> {
  String _filter = 'open';
  String _query = '';
  int? _selectedId;

  @override
  Widget build(BuildContext context) {
    return ScaffoldPage(
      header: PageHeader(
        title: const Text('Invoices'),
        commandBar: FilledButton(
          onPressed: () async {
            final id = await showInvoiceEditor(context);
            if (id != null) setState(() => _selectedId = id);
          },
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(FluentIcons.add, size: 12),
              SizedBox(width: 8),
              Text('New invoice'),
            ],
          ),
        ),
      ),
      content: StreamBuilder<List<(Invoice, Customer)>>(
        stream: db.watchInvoices(),
        builder: (context, snap) {
          final all = snap.data ?? const <(Invoice, Customer)>[];
          final q = _query.toLowerCase();
          final rows = all.where((e) {
            final (i, c) = e;
            final ok = switch (_filter) {
              'open' => i.status == 'unpaid' || i.status == 'partial',
              'overdue' => _overdue(i),
              'paid' => i.status == 'paid',
              _ => true,
            };
            return ok &&
                (q.isEmpty ||
                    i.invoiceNo.toLowerCase().contains(q) ||
                    c.name.toLowerCase().contains(q));
          }).toList();
          final receivable = all
              .where((e) => e.$1.status == 'unpaid' || e.$1.status == 'partial')
              .fold<double>(0, (s, e) => s + e.$1.total - e.$1.amountPaid);
          final selected = all.where((e) => e.$1.id == _selectedId).firstOrNull;

          return Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    for (final f in const {
                      'open': 'Open',
                      'overdue': 'Overdue',
                      'paid': 'Paid',
                      'all': 'All',
                    }.entries)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ToggleButton(
                          checked: _filter == f.key,
                          onChanged: (_) => setState(() => _filter = f.key),
                          child: Text(f.value),
                        ),
                      ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 280,
                      child: TextBox(
                        placeholder: 'Search invoice # or customer',
                        prefix: const Padding(
                          padding: EdgeInsets.only(left: 10),
                          child: Icon(FluentIcons.search, size: 14),
                        ),
                        onChanged: (v) => setState(() => _query = v.trim()),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      'Receivables: ',
                      style: const TextStyle(color: kMuted),
                    ),
                    Text(
                      peso.format(receivable),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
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
                                  child: SectionLabel('Invoice'),
                                ),
                                Expanded(child: SectionLabel('Customer')),
                                SizedBox(
                                  width: 110,
                                  child: SectionLabel('Due'),
                                ),
                                SizedBox(
                                  width: 120,
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: SectionLabel('Total'),
                                  ),
                                ),
                                SizedBox(
                                  width: 120,
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: SectionLabel('Balance'),
                                  ),
                                ),
                                SizedBox(
                                  width: 130,
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: SectionLabel('Status'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Divider(),
                          Expanded(
                            child: rows.isEmpty
                                ? const Center(
                                    child: Text(
                                      'No invoices here.',
                                      style: TextStyle(color: kMuted),
                                    ),
                                  )
                                : ListView(
                                    children: [
                                      for (final (i, c) in rows)
                                        ListRow(
                                          selected: i.id == _selectedId,
                                          onTap: () => setState(
                                            () => _selectedId = i.id,
                                          ),
                                          child: Row(
                                            children: [
                                              SizedBox(
                                                width: 150,
                                                child: Text(
                                                  i.invoiceNo,
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w500,
                                                  ),
                                                ),
                                              ),
                                              Expanded(
                                                child: Text(
                                                  c.name,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                              SizedBox(
                                                width: 110,
                                                child: Text(
                                                  _date.format(i.dueDate),
                                                ),
                                              ),
                                              SizedBox(
                                                width: 120,
                                                child: Text(
                                                  peso.format(i.total),
                                                  textAlign: TextAlign.right,
                                                ),
                                              ),
                                              SizedBox(
                                                width: 120,
                                                child: Text(
                                                  i.status == 'void'
                                                      ? '—'
                                                      : peso.format(
                                                          i.total -
                                                              i.amountPaid,
                                                        ),
                                                  textAlign: TextAlign.right,
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                              SizedBox(
                                                width: 130,
                                                child: Align(
                                                  alignment:
                                                      Alignment.centerRight,
                                                  child: invoiceStatusPill(
                                                    i.status,
                                                    overdue: _overdue(i),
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
                    detail: selected == null
                        ? null
                        : _InvoiceDetail(
                            key: ValueKey(selected.$1.id),
                            invoice: selected.$1,
                            customer: selected.$2,
                            onClose: () => setState(() => _selectedId = null),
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

class _InvoiceDetail extends StatelessWidget {
  const _InvoiceDetail({
    super.key,
    required this.invoice,
    required this.customer,
    required this.onClose,
  });
  final Invoice invoice;
  final Customer customer;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final i = invoice;
    final balance = i.total - i.amountPaid;
    final open = i.status == 'unpaid' || i.status == 'partial';
    final (vatable, vat) = vatSplit(i.total, i.vatRate);

    Widget kv(String k, String v, {bool strong = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Text(k, style: const TextStyle(color: kMuted)),
          const Spacer(),
          Text(
            v,
            style: TextStyle(
              fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );

    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        i.invoiceNo,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        customer.name,
                        style: const TextStyle(color: kMuted),
                      ),
                    ],
                  ),
                ),
                invoiceStatusPill(i.status, overdue: _overdue(i)),
                IconButton(
                  icon: const Icon(FluentIcons.cancel, size: 12),
                  onPressed: onClose,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (open)
                  FilledButton(
                    child: const Text('Record payment'),
                    onPressed: () => _recordPayment(context, i),
                  ),
                Button(
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(FluentIcons.print, size: 14),
                      SizedBox(width: 6),
                      Text('Print / PDF'),
                    ],
                  ),
                  onPressed: () async =>
                      printInvoice(i, customer, await db.invoiceItemsOf(i.id)),
                ),
                if (i.status != 'void' &&
                    i.saleId == null &&
                    i.amountPaid <= 0 &&
                    Session.isAdmin)
                  Button(
                    child: const Text('Void'),
                    onPressed: () async {
                      final ok = await confirm(
                        context,
                        'Void ${i.invoiceNo}?',
                        i.saleId == null
                            ? 'The items on this invoice will be put back into stock.'
                            : 'This invoice came from a POS sale; stock is not changed.',
                        action: 'Void invoice',
                      );
                      if (ok) {
                        try {
                          await db.voidInvoice(i);
                        } catch (e) {
                          if (context.mounted)
                            showToast(
                              context,
                              '$e',
                              severity: InfoBarSeverity.error,
                            );
                        }
                      }
                    },
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          const Divider(),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                kv('Issued', _date.format(i.issueDate)),
                kv('Due', _date.format(i.dueDate)),
                if (customer.phone != null) kv('Phone', customer.phone!),
                const SizedBox(height: 12),
                const SectionLabel('Items'),
                const SizedBox(height: 6),
                FutureBuilder<List<InvoiceItem>>(
                  future: db.invoiceItemsOf(i.id),
                  builder: (_, snap) => Column(
                    children: [
                      for (final it in snap.data ?? const <InvoiceItem>[])
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text('${it.qty} × ${it.description}'),
                              ),
                              Text(peso.format(it.qty * it.unitPrice)),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                const Divider(),
                const SizedBox(height: 8),
                kv('Subtotal', peso.format(i.subtotal)),
                if (i.discount > 0)
                  kv('Discount', '-${peso.format(i.discount)}'),
                if (vat > 0) ...[
                  kv('VATable sales', peso.format(vatable)),
                  kv('VAT ${i.vatRate.toStringAsFixed(0)}%', peso.format(vat)),
                ],
                kv('Total', peso.format(i.total), strong: true),
                kv('Paid', peso.format(i.amountPaid)),
                if (i.status != 'void')
                  kv('Balance', peso.format(balance), strong: true),
                const SizedBox(height: 16),
                const SectionLabel('Payments'),
                const SizedBox(height: 6),
                StreamBuilder<List<InvoicePayment>>(
                  stream: db.watchInvoicePayments(i.id),
                  builder: (_, snap) {
                    final ps = snap.data ?? const <InvoicePayment>[];
                    if (ps.isEmpty)
                      return const Text(
                        'No payments yet.',
                        style: TextStyle(color: kMuted),
                      );
                    return Column(
                      children: [
                        for (final p in ps)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${_date.format(p.paidAt)} · ${_methods[p.method] ?? p.method}${p.reference != null ? ' · ${p.reference}' : ''}',
                                  ),
                                ),
                                Text(
                                  peso.format(p.amount),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    );
                  },
                ),
                if (i.notes != null) ...[
                  const SizedBox(height: 16),
                  const SectionLabel('Notes'),
                  const SizedBox(height: 4),
                  Text(i.notes!),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _recordPayment(BuildContext context, Invoice inv) async {
  final balance = inv.total - inv.amountPaid;
  if (inv.status == 'void' || balance <= 0) return;
  final amount = TextEditingController(text: balance.toStringAsFixed(2));
  final ref = TextEditingController();
  var method = 'cash';
  String? error;
  await showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => ContentDialog(
        title: Text('Payment for ${inv.invoiceNo}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (error != null)
              InfoBar(title: Text(error!), severity: InfoBarSeverity.error),
            Text(
              'Balance ${peso.format(balance)}',
              style: const TextStyle(color: kMuted),
            ),
            const SizedBox(height: 12),
            InfoLabel(
              label: 'Amount (₱)',
              child: TextBox(
                controller: amount,
                autofocus: true,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                ],
              ),
            ),
            const SizedBox(height: 12),
            InfoLabel(
              label: 'Method',
              child: ComboBox<String>(
                value: method,
                isExpanded: true,
                items: [
                  for (final e in _methods.entries)
                    ComboBoxItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: (v) => setLocal(() => method = v ?? 'cash'),
              ),
            ),
            const SizedBox(height: 12),
            InfoLabel(
              label: 'Reference (optional)',
              child: TextBox(
                controller: ref,
                placeholder: 'GCash ref, check no...',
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
            child: const Text('Save payment'),
            onPressed: () async {
              final a = double.tryParse(amount.text);
              if (a == null || !a.isFinite || a <= 0 || a > balance + 0.001) {
                return setLocal(
                  () => error =
                      'Enter an amount greater than zero and no more than the balance.',
                );
              }
              try {
                final shift = method == 'cash' ? await db.openShift() : null;
                if (method == 'cash' && shift == null) {
                  return setLocal(
                    () => error =
                        'Open a cash shift in POS before collecting cash.',
                  );
                }
                await db.addInvoicePayment(
                  inv.id,
                  a,
                  method,
                  reference: ref.text.trim().isEmpty ? null : ref.text.trim(),
                  shiftId: shift?.id,
                  cashier: Session.user?.name,
                );
                if (ctx.mounted) Navigator.pop(ctx);
              } catch (e) {
                if (ctx.mounted) setLocal(() => error = '$e');
              }
            },
          ),
        ],
      ),
    ),
  );
}

/// New-invoice editor. Returns the new invoice id.
Future<int?> showInvoiceEditor(BuildContext context) async {
  final products = await db.allProducts();
  final customers = await db.watchCustomers().first;
  if (!context.mounted) return null;

  Customer? customer;
  final lines = <DraftLine>[];
  final discount = TextEditingController();
  final paidNow = TextEditingController();
  final notes = TextEditingController();
  var due = DateTime.now().add(Duration(days: Session.invoiceTermsDays));
  var method = 'cash';
  String? error;

  return showDialog<int>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        final subtotal = lines.fold<double>(0, (s, l) => s + l.total);
        final disc = (double.tryParse(discount.text) ?? 0)
            .clamp(0, subtotal)
            .toDouble();
        final total = subtotal - disc;
        final (_, vat) = vatSplit(total, Session.vatRate);

        void addProduct(Product p) => setLocal(() {
          final existing = lines
              .where((l) => l.product?.id == p.id)
              .firstOrNull;
          if (existing != null) {
            existing.qty++;
          } else {
            lines.add(
              DraftLine(
                product: p,
                description: p.name,
                qty: 1,
                unitPrice: p.retailPrice,
                priceTier: PriceTier.retail,
              ),
            );
          }
        });

        Future<void> save() async {
          if (customer == null)
            return setLocal(() => error = 'Choose a customer.');
          if (lines.isEmpty)
            return setLocal(() => error = 'Add at least one item.');
          for (final l in lines) {
            final p = l.product;
            if (p != null && l.qty > p.quantity) {
              return setLocal(
                () => error = 'Only ${p.quantity} of ${p.name} in stock.',
              );
            }
          }
          final paid = double.tryParse(
            paidNow.text.trim().isEmpty ? '0' : paidNow.text,
          );
          final requestedDiscount = double.tryParse(
            discount.text.trim().isEmpty ? '0' : discount.text,
          );
          if (paid == null ||
              !paid.isFinite ||
              paid < 0 ||
              paid > total + 0.001 ||
              requestedDiscount == null ||
              !requestedDiscount.isFinite ||
              requestedDiscount < 0 ||
              requestedDiscount > subtotal) {
            return setLocal(
              () => error =
                  'Check payment and discount amounts. Payment must not exceed the total.',
            );
          }
          var approved = Session.isAdmin;
          if (!approved &&
              subtotal > 0 &&
              disc / subtotal * 100 > Session.maxCashierDiscountPct + 0.001) {
            final by = await requireAdmin(
              ctx,
              'Invoice discount ${peso.format(disc)} on ${peso.format(subtotal)}',
            );
            if (by == null || !ctx.mounted) return;
            approved = true;
          }
          try {
            final shift = method == 'cash' && paid > 0
                ? await db.openShift()
                : null;
            if (method == 'cash' && paid > 0 && shift == null) {
              return setLocal(
                () =>
                    error = 'Open a cash shift in POS before collecting cash.',
              );
            }
            final inv = await db.createInvoice(
              customerId: customer!.id,
              lines: lines,
              discount: disc,
              vatRate: Session.vatRate,
              dueDate: due,
              amountPaid: paid,
              paymentMethod: method,
              notes: notes.text.trim().isEmpty ? null : notes.text.trim(),
              shiftId: shift?.id,
              cashier: Session.user?.name,
              maxDiscountPct: Session.maxCashierDiscountPct,
              discountApproved: approved,
            );
            if (ctx.mounted) Navigator.pop(ctx, inv.id);
          } catch (e) {
            if (ctx.mounted) setLocal(() => error = '$e');
          }
        }

        return ContentDialog(
          constraints: const BoxConstraints(maxWidth: 820, maxHeight: 760),
          title: const Text('New invoice'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (error != null) ...[
                  InfoBar(title: Text(error!), severity: InfoBarSeverity.error),
                  const SizedBox(height: 12),
                ],
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: InfoLabel(
                        label: 'Customer',
                        child: AutoSuggestBox<Customer>(
                          placeholder: customer?.name ?? 'Search customer...',
                          items: [
                            for (final c in customers)
                              AutoSuggestBoxItem(
                                value: c,
                                label: '${c.name} ${c.phone ?? ''}',
                                child: Text(c.name),
                              ),
                          ],
                          onSelected: (it) =>
                              setLocal(() => customer = it.value),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Button(
                      child: const Text('New customer'),
                      onPressed: () async {
                        final c = await showCustomerDialog(ctx);
                        if (c != null) {
                          customers.add(c);
                          setLocal(() => customer = c);
                        }
                      },
                    ),
                    const SizedBox(width: 16),
                    SizedBox(
                      width: 230,
                      child: InfoLabel(
                        label: 'Due date',
                        child: DatePicker(
                          selected: due,
                          onChanged: (d) => setLocal(() => due = d),
                        ),
                      ),
                    ),
                  ],
                ),
                if (customer != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Billing: ${customer!.name}${customer!.address != null ? ' · ${customer!.address}' : ''}',
                      style: const TextStyle(color: kMuted),
                    ),
                  ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: AutoSuggestBox<Product>(
                        placeholder: 'Add product by name, SKU or barcode...',
                        clearButtonEnabled: true,
                        items: [
                          for (final p in products.where((p) => p.quantity > 0))
                            AutoSuggestBoxItem(
                              value: p,
                              label: '${p.name} ${p.sku} ${p.barcode}',
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      p.name,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  Text(
                                    '${p.quantity} · ${peso.format(p.retailPrice)}',
                                    style: const TextStyle(color: kMuted),
                                  ),
                                ],
                              ),
                            ),
                        ],
                        onSelected: (it) {
                          if (it.value != null) addProduct(it.value!);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Button(
                      child: const Text('Custom line'),
                      onPressed: () => setLocal(
                        () => lines.add(
                          DraftLine(
                            description: 'Service / other',
                            qty: 1,
                            unitPrice: 0,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Panel(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      if (lines.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(20),
                          child: Text(
                            'No items yet.',
                            style: TextStyle(color: kMuted),
                          ),
                        ),
                      for (final l in lines)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          decoration: const BoxDecoration(
                            border: Border(bottom: BorderSide(color: kBorder)),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: l.product != null
                                    ? Text(l.description)
                                    : TextBox(
                                        controller: _ctrl(
                                          l,
                                          'd',
                                          l.description,
                                        ),
                                        onChanged: (v) => l.description = v,
                                      ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 70,
                                child: TextBox(
                                  controller: _ctrl(l, 'q', '${l.qty}'),
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly,
                                  ],
                                  onChanged: (v) => setLocal(
                                    () => l.qty = int.tryParse(v) ?? 1,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (l.product != null)
                                SizedBox(
                                  width: 130,
                                  child: ComboBox<PriceTier>(
                                    value: l.priceTier,
                                    isExpanded: true,
                                    items: const [
                                      ComboBoxItem(
                                        value: PriceTier.retail,
                                        child: Text('Retail'),
                                      ),
                                      ComboBoxItem(
                                        value: PriceTier.selling,
                                        child: Text('Selling'),
                                      ),
                                    ],
                                    onChanged: (tier) {
                                      if (tier == null) return;
                                      setLocal(() {
                                        l.priceTier = tier;
                                        l.unitPrice = l.product!.priceFor(tier);
                                      });
                                    },
                                  ),
                                ),
                              SizedBox(
                                width: 110,
                                child: l.product != null
                                    ? Text(
                                        peso.format(l.unitPrice),
                                        textAlign: TextAlign.right,
                                      )
                                    : TextBox(
                                        controller: _ctrl(
                                          l,
                                          'p',
                                          l.unitPrice.toStringAsFixed(2),
                                        ),
                                        prefix: const Text('  ₱'),
                                        inputFormatters: [
                                          FilteringTextInputFormatter.allow(
                                            RegExp(r'[0-9.]'),
                                          ),
                                        ],
                                        onChanged: (v) => setLocal(
                                          () => l.unitPrice =
                                              double.tryParse(v) ?? 0,
                                        ),
                                      ),
                              ),
                              SizedBox(
                                width: 110,
                                child: Text(
                                  peso.format(l.total),
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              IconButton(
                                icon: const Icon(FluentIcons.delete, size: 14),
                                onPressed: () =>
                                    setLocal(() => lines.remove(l)),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          InfoLabel(
                            label: 'Notes',
                            child: TextBox(
                              controller: notes,
                              maxLines: 3,
                              placeholder: 'Terms, PO reference...',
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: InfoLabel(
                                  label: 'Paid now (₱, optional)',
                                  child: TextBox(
                                    controller: paidNow,
                                    placeholder: '0.00',
                                    inputFormatters: [
                                      FilteringTextInputFormatter.allow(
                                        RegExp(r'[0-9.]'),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: InfoLabel(
                                  label: 'Method',
                                  child: ComboBox<String>(
                                    value: method,
                                    isExpanded: true,
                                    items: [
                                      for (final e in _methods.entries)
                                        ComboBoxItem(
                                          value: e.key,
                                          child: Text(e.value),
                                        ),
                                    ],
                                    onChanged: (v) =>
                                        setLocal(() => method = v ?? 'cash'),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 24),
                    SizedBox(
                      width: 260,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          InfoLabel(
                            label: 'Discount (₱)',
                            child: TextBox(
                              controller: discount,
                              placeholder: '0.00',
                              inputFormatters: [
                                FilteringTextInputFormatter.allow(
                                  RegExp(r'[0-9.]'),
                                ),
                              ],
                              onChanged: (_) => setLocal(() {}),
                            ),
                          ),
                          const SizedBox(height: 12),
                          _sumRow('Subtotal', peso.format(subtotal)),
                          if (disc > 0)
                            _sumRow('Discount', '-${peso.format(disc)}'),
                          if (vat > 0)
                            _sumRow(
                              'incl. VAT ${Session.vatRate.toStringAsFixed(0)}%',
                              peso.format(vat),
                            ),
                          const SizedBox(height: 4),
                          _sumRow('Total', peso.format(total), big: true),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            Button(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(onPressed: save, child: const Text('Create invoice')),
          ],
        );
      },
    ),
  );
}

Widget _sumRow(String l, String r, {bool big = false}) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 2),
  child: Row(
    children: [
      Text(l, style: TextStyle(color: big ? null : kMuted)),
      const Spacer(),
      Text(
        r,
        style: TextStyle(
          fontSize: big ? 20 : 14,
          fontWeight: big ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
    ],
  ),
);

Future<Customer?> showCustomerDialog(
  BuildContext context, {
  Customer? existing,
}) async {
  final c = existing;
  final f = {
    'name': TextEditingController(text: c?.name),
    'phone': TextEditingController(text: c?.phone),
    'email': TextEditingController(text: c?.email),
    'address': TextEditingController(text: c?.address),
    'tin': TextEditingController(text: c?.tin),
  };
  String? opt(String k) => f[k]!.text.trim().isEmpty ? null : f[k]!.text.trim();

  return showDialog<Customer>(
    context: context,
    builder: (ctx) => ContentDialog(
      title: Text(c == null ? 'New customer' : 'Edit customer'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final e in const {
            'name': 'Name / company',
            'phone': 'Phone',
            'email': 'Email',
            'address': 'Address',
            'tin': 'TIN',
          }.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: InfoLabel(
                label: e.value,
                child: TextBox(
                  controller: f[e.key],
                  autofocus: e.key == 'name',
                ),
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
          child: const Text('Save'),
          onPressed: () async {
            if (opt('name') == null) return;
            final data = CustomersCompanion(
              name: Value(opt('name')!),
              phone: Value(opt('phone')),
              email: Value(opt('email')),
              address: Value(opt('address')),
              tin: Value(opt('tin')),
            );
            int id;
            if (c == null) {
              id = await db.into(db.customers).insert(data);
            } else {
              id = c.id;
              await (db.update(
                db.customers,
              )..where((t) => t.id.equals(id))).write(data);
            }
            final saved = await (db.select(
              db.customers,
            )..where((t) => t.id.equals(id))).getSingle();
            if (ctx.mounted) Navigator.pop(ctx, saved);
          },
        ),
      ],
    ),
  );
}

/// Keeps one text controller per line field so typing doesn't reset the cursor.
final _ctrls = Expando<Map<String, TextEditingController>>();
TextEditingController _ctrl(DraftLine l, String field, String initial) =>
    (_ctrls[l] ??= {})[field] ??= TextEditingController(text: initial);
