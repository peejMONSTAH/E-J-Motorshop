import 'package:drift/drift.dart' show Value;
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../data/database.dart';
import '../main.dart';
import '../services/labels.dart';
import '../services/receipt.dart';
import 'ui.dart';

final _date = DateFormat('MMM d, yyyy');

class SuppliersScreen extends StatefulWidget {
  const SuppliersScreen({super.key});

  @override
  State<SuppliersScreen> createState() => _SuppliersScreenState();
}

class _SuppliersScreenState extends State<SuppliersScreen> {
  bool _showSuppliers = false;
  int? _selectedPo;

  @override
  Widget build(BuildContext context) {
    return ScaffoldPage(
      header: PageHeader(
        title: const Text('Suppliers & Purchasing'),
        commandBar: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ToggleButton(
              checked: !_showSuppliers,
              onChanged: (_) => setState(() => _showSuppliers = false),
              child: const Text('Purchase orders'),
            ),
            const SizedBox(width: 6),
            ToggleButton(
              checked: _showSuppliers,
              onChanged: (_) => setState(() => _showSuppliers = true),
              child: const Text('Suppliers'),
            ),
            const SizedBox(width: 16),
            FilledButton(
              onPressed: () async {
                if (_showSuppliers) {
                  await showSupplierDialog(context);
                } else {
                  final id = await showPoEditor(context);
                  if (id != null) setState(() => _selectedPo = id);
                }
              },
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(FluentIcons.add, size: 12),
                  const SizedBox(width: 8),
                  Text(_showSuppliers ? 'New supplier' : 'New purchase order'),
                ],
              ),
            ),
          ],
        ),
      ),
      content: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: _showSuppliers ? const _SupplierList() : _poList(),
      ),
    );
  }

  Widget _poList() {
    return StreamBuilder<List<(PurchaseOrder, Supplier)>>(
      stream: db.watchPurchaseOrders(),
      builder: (context, snap) {
        final rows = snap.data ?? const <(PurchaseOrder, Supplier)>[];
        final selected = rows.where((r) => r.$1.id == _selectedPo).firstOrNull;
        return MasterDetail(
          detailWidth: 440,
          master: Panel(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 12, 16, 10),
                  child: Row(
                    children: [
                      SizedBox(width: 150, child: SectionLabel('PO')),
                      Expanded(child: SectionLabel('Supplier')),
                      SizedBox(width: 120, child: SectionLabel('Created')),
                      SizedBox(
                        width: 120,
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
                            'No purchase orders yet. Create one to restock from a supplier.',
                            style: TextStyle(color: kMuted),
                          ),
                        )
                      : ListView(
                          children: [
                            for (final (po, s) in rows)
                              ListRow(
                                selected: po.id == _selectedPo,
                                onTap: () =>
                                    setState(() => _selectedPo = po.id),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: 150,
                                      child: Text(
                                        po.poNo,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                    Expanded(child: Text(s.name)),
                                    SizedBox(
                                      width: 120,
                                      child: Text(_date.format(po.createdAt)),
                                    ),
                                    SizedBox(
                                      width: 120,
                                      child: Align(
                                        alignment: Alignment.centerRight,
                                        child: poStatusPill(po.status),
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
              : _PoDetail(
                  key: ValueKey('${selected.$1.id}-${selected.$1.status}'),
                  po: selected.$1,
                  supplier: selected.$2,
                  onClose: () => setState(() => _selectedPo = null),
                ),
        );
      },
    );
  }
}

class _PoDetail extends StatelessWidget {
  const _PoDetail({
    super.key,
    required this.po,
    required this.supplier,
    required this.onClose,
  });
  final PurchaseOrder po;
  final Supplier supplier;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Panel(
      padding: EdgeInsets.zero,
      child: FutureBuilder<List<(PurchaseOrderItem, Product)>>(
        future: db.poItemsOf(po.id),
        builder: (context, snap) {
          final items = snap.data ?? const <(PurchaseOrderItem, Product)>[];
          final total = items.fold<double>(
            0,
            (s, e) => s + e.$1.qty * e.$1.unitCost,
          );
          return Column(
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
                            po.poNo,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            supplier.name,
                            style: const TextStyle(color: kMuted),
                          ),
                        ],
                      ),
                    ),
                    poStatusPill(po.status),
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
                    if (po.status == 'draft')
                      FilledButton(
                        child: const Text('Mark as ordered'),
                        onPressed: () => db.setPoStatus(po.id, 'ordered'),
                      ),
                    if (po.status == 'draft' ||
                        po.status == 'ordered' ||
                        po.status == 'partially_received')
                      FilledButton(
                        child: const Text('Receive stock'),
                        onPressed: () => _receive(context, po, items),
                      ),
                    if (po.status == 'draft')
                      Button(
                        child: const Text('Edit'),
                        onPressed: () =>
                            showPoEditor(context, po: po, items: items),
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
                      onPressed: () => printPurchaseOrder(po, supplier, items),
                    ),
                    if (po.status == 'draft' || po.status == 'ordered')
                      Button(
                        child: const Text('Cancel PO'),
                        onPressed: () async {
                          if (await confirm(
                            context,
                            'Cancel ${po.poNo}?',
                            'Stock is not changed.',
                            action: 'Cancel PO',
                          )) {
                            await db.setPoStatus(po.id, 'cancelled');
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
                    Text(
                      'Created ${_date.format(po.createdAt)}'
                      '${po.receivedAt != null ? ' · Received ${_date.format(po.receivedAt!)}' : ''}',
                      style: const TextStyle(color: kMuted),
                    ),
                    const SizedBox(height: 12),
                    const SectionLabel('Items'),
                    const SizedBox(height: 6),
                    for (final (i, p) in items)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(p.name),
                                  Text(
                                    '${i.qty} × ${peso.format(i.unitCost)}'
                                    '${(po.status == 'received' || po.status == 'partially_received') ? ' · received ${i.receivedQty} of ${i.qty}' : ' · on hand ${p.quantity}'}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: kMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Text(peso.format(i.qty * i.unitCost)),
                          ],
                        ),
                      ),
                    const Divider(),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const Text(
                          'Total',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const Spacer(),
                        Text(
                          peso.format(total),
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    if (po.notes != null) ...[
                      const SizedBox(height: 16),
                      const SectionLabel('Notes'),
                      Text(po.notes!),
                    ],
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

Future<void> _receive(
  BuildContext context,
  PurchaseOrder po,
  List<(PurchaseOrderItem, Product)> items,
) async {
  final ctrls = {
    for (final (i, _) in items)
      i.id: TextEditingController(text: '${i.qty - i.receivedQty}'),
  };
  String? error;
  await showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => ContentDialog(
        constraints: const BoxConstraints(maxWidth: 560),
        title: Text('Receive ${po.poNo}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (error != null)
              InfoBar(title: Text(error!), severity: InfoBarSeverity.error),
            const Text(
              'Enter what actually arrived. Stock goes up and cost prices update.',
              style: TextStyle(color: kMuted),
            ),
            const SizedBox(height: 12),
            for (final (i, p) in items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${p.name}  (remaining ${i.qty - i.receivedQty})',
                      ),
                    ),
                    SizedBox(
                      width: 90,
                      child: TextBox(
                        controller: ctrls[i.id],
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                      ),
                    ),
                  ],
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
            child: const Text('Receive into stock'),
            onPressed: () async {
              final received = {
                for (final e in ctrls.entries)
                  e.key: int.tryParse(e.value.text) ?? 0,
              };
              for (final (item, product) in items) {
                final count = received[item.id]!;
                if (count < 0 || count > item.qty - item.receivedQty) {
                  return setLocal(
                    () => error =
                        'Quantity for ${product.name} exceeds the remaining order.',
                  );
                }
              }
              if (!received.values.any((qty) => qty > 0)) {
                return setLocal(
                  () => error = 'Enter at least one received item.',
                );
              }
              try {
                await db.receivePurchaseOrder(po, received);
                if (ctx.mounted) Navigator.pop(ctx);
                if (context.mounted) showToast(context, 'Stock received');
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

class _PoLine {
  _PoLine(this.product, int qty, double cost)
    : qty = TextEditingController(text: '$qty'),
      cost = TextEditingController(text: cost.toStringAsFixed(2));
  final Product product;
  final TextEditingController qty;
  final TextEditingController cost;
}

Future<int?> showPoEditor(
  BuildContext context, {
  PurchaseOrder? po,
  List<(PurchaseOrderItem, Product)>? items,
}) async {
  final suppliers = await db.watchSuppliers().first;
  final products = await db.allProducts();
  if (!context.mounted) return null;
  if (suppliers.isEmpty) {
    showToast(
      context,
      'Add a supplier first (Suppliers tab).',
      severity: InfoBarSeverity.warning,
    );
    return null;
  }

  int supplierId = po?.supplierId ?? suppliers.first.id;
  final lines = <_PoLine>[
    for (final (i, p) in items ?? const <(PurchaseOrderItem, Product)>[])
      _PoLine(p, i.qty, i.unitCost),
  ];
  final notes = TextEditingController(text: po?.notes);

  return showDialog<int>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        void add(Product p, [int? qty]) {
          if (lines.any((l) => l.product.id == p.id)) return;
          lines.add(_PoLine(p, qty ?? 1, p.costPrice));
        }

        double total() => lines.fold(
          0,
          (s, l) =>
              s +
              (int.tryParse(l.qty.text) ?? 0) *
                  (double.tryParse(l.cost.text) ?? 0),
        );

        Future<void> save(String status) async {
          final data = [
            for (final l in lines)
              if ((int.tryParse(l.qty.text) ?? 0) > 0)
                (
                  l.product,
                  int.parse(l.qty.text),
                  double.tryParse(l.cost.text) ?? 0,
                ),
          ];
          if (data.isEmpty) return;
          final id = await db.savePurchaseOrder(
            poId: po?.id,
            supplierId: supplierId,
            lines: data,
            status: status,
            notes: notes.text.trim().isEmpty ? null : notes.text.trim(),
          );
          if (ctx.mounted) Navigator.pop(ctx, id);
        }

        return ContentDialog(
          constraints: const BoxConstraints(maxWidth: 760, maxHeight: 740),
          title: Text(po == null ? 'New purchase order' : 'Edit ${po.poNo}'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InfoLabel(
                  label: 'Supplier',
                  child: ComboBox<int>(
                    value: supplierId,
                    isExpanded: true,
                    items: [
                      for (final s in suppliers)
                        ComboBoxItem(value: s.id, child: Text(s.name)),
                    ],
                    onChanged: (v) =>
                        setLocal(() => supplierId = v ?? supplierId),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: AutoSuggestBox<Product>(
                        placeholder: 'Add product...',
                        clearButtonEnabled: true,
                        items: [
                          for (final p in products)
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
                                    'on hand ${p.quantity}',
                                    style: const TextStyle(color: kMuted),
                                  ),
                                ],
                              ),
                            ),
                        ],
                        onSelected: (it) {
                          if (it.value != null) setLocal(() => add(it.value!));
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Button(
                      child: const Text('Add all low-stock items'),
                      onPressed: () => setLocal(() {
                        for (final p in products.where(
                          (p) => p.quantity <= p.reorderLevel,
                        )) {
                          // Order enough to get back to twice the reorder level.
                          add(
                            p,
                            (p.reorderLevel * 2 - p.quantity).clamp(1, 1 << 30),
                          );
                        }
                      }),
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
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(l.product.name),
                                    Text(
                                      '${l.product.sku} · on hand ${l.product.quantity}',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: kMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              SizedBox(
                                width: 80,
                                child: TextBox(
                                  controller: l.qty,
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly,
                                  ],
                                  onChanged: (_) => setLocal(() {}),
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 120,
                                child: TextBox(
                                  controller: l.cost,
                                  prefix: const Text('  ₱'),
                                  inputFormatters: [
                                    FilteringTextInputFormatter.allow(
                                      RegExp(r'[0-9.]'),
                                    ),
                                  ],
                                  onChanged: (_) => setLocal(() {}),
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
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Spacer(),
                    const Text('Total  ', style: TextStyle(color: kMuted)),
                    Text(
                      peso.format(total()),
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                InfoLabel(
                  label: 'Notes',
                  child: TextBox(controller: notes, maxLines: 2),
                ),
              ],
            ),
          ),
          actions: [
            Button(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            Button(
              onPressed: () => save('draft'),
              child: const Text('Save draft'),
            ),
            FilledButton(
              onPressed: () => save('ordered'),
              child: const Text('Save as ordered'),
            ),
          ],
        );
      },
    ),
  );
}

class _SupplierList extends StatelessWidget {
  const _SupplierList();

  @override
  Widget build(BuildContext context) {
    return Panel(
      padding: EdgeInsets.zero,
      child: StreamBuilder<List<Supplier>>(
        stream: db.watchSuppliers(),
        builder: (context, snap) {
          final rows = snap.data ?? const <Supplier>[];
          if (rows.isEmpty) {
            return const Center(
              child: Text('No suppliers yet.', style: TextStyle(color: kMuted)),
            );
          }
          return ListView(
            children: [
              for (final s in rows)
                ListRow(
                  onTap: () => showSupplierDialog(context, existing: s),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            if (s.contactPerson != null)
                              Text(
                                s.contactPerson!,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: kMuted,
                                ),
                              ),
                          ],
                        ),
                      ),
                      Expanded(child: Text(s.phone ?? '—')),
                      Expanded(child: Text(s.email ?? '—')),
                      Expanded(
                        flex: 2,
                        child: Text(
                          s.address ?? '—',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const Icon(FluentIcons.edit, size: 14, color: kMuted),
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

Future<void> showSupplierDialog(
  BuildContext context, {
  Supplier? existing,
}) async {
  final s = existing;
  final f = {
    'name': TextEditingController(text: s?.name),
    'contact': TextEditingController(text: s?.contactPerson),
    'phone': TextEditingController(text: s?.phone),
    'email': TextEditingController(text: s?.email),
    'address': TextEditingController(text: s?.address),
    'notes': TextEditingController(text: s?.notes),
  };
  String? opt(String k) => f[k]!.text.trim().isEmpty ? null : f[k]!.text.trim();

  await showDialog(
    context: context,
    builder: (ctx) => ContentDialog(
      title: Text(s == null ? 'New supplier' : 'Edit supplier'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final e in const {
            'name': 'Company name',
            'contact': 'Contact person',
            'phone': 'Phone',
            'email': 'Email',
            'address': 'Address',
            'notes': 'Notes (terms, delivery days...)',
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
            final data = SuppliersCompanion(
              name: Value(opt('name')!),
              contactPerson: Value(opt('contact')),
              phone: Value(opt('phone')),
              email: Value(opt('email')),
              address: Value(opt('address')),
              notes: Value(opt('notes')),
            );
            if (s == null) {
              await db.into(db.suppliers).insert(data);
            } else {
              await (db.update(
                db.suppliers,
              )..where((t) => t.id.equals(s.id))).write(data);
            }
            if (ctx.mounted) Navigator.pop(ctx);
          },
        ),
      ],
    ),
  );
}
