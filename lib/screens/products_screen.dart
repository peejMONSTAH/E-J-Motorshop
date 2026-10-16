import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../data/database.dart';
import '../main.dart';
import '../services/labels.dart';

class ProductsScreen extends StatefulWidget {
  const ProductsScreen({super.key});

  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends State<ProductsScreen> {
  final _search = TextEditingController();
  String _query = '';
  bool _lowOnly = false;

  /// A USB scanner types the code and presses Enter.
  Future<void> _onSubmitted(String code) async {
    final p = await db.findByBarcode(code.trim());
    if (!mounted) return;
    if (p != null) {
      _search.clear();
      setState(() => _query = '');
      showStockDialog(context, p);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Text('Stock', style: Theme.of(context).textTheme.headlineSmall),
          const Spacer(),
          FilterChip(
            label: const Text('Low stock only'),
            selected: _lowOnly,
            onSelected: (v) => setState(() => _lowOnly = v),
          ),
          const SizedBox(width: 12),
          FilledButton.icon(
            onPressed: () => showProductDialog(context),
            icon: const Icon(Icons.add),
            label: const Text('New product'),
          ),
        ]),
        const SizedBox(height: 12),
        TextField(
          controller: _search,
          autofocus: true,
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.qr_code_scanner),
            hintText: 'Scan barcode, or search name / SKU / brand / fits...',
            border: OutlineInputBorder(),
          ),
          onChanged: (v) => setState(() => _query = v.trim()),
          onSubmitted: _onSubmitted,
        ),
        const SizedBox(height: 12),
        Expanded(
          child: StreamBuilder<List<Product>>(
            stream: db.watchProducts(query: _query, lowStockOnly: _lowOnly),
            builder: (context, snap) {
              final items = snap.data ?? [];
              if (items.isEmpty) {
                return const Center(child: Text('No products yet.'));
              }
              final value = items.fold<double>(0, (s, p) => s + p.costPrice * p.quantity);
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('${items.length} products · stock value at cost ${peso.format(value)}'),
                const SizedBox(height: 8),
                Expanded(
                  child: SingleChildScrollView(
                    child: DataTable(
                      showCheckboxColumn: false,
                      columns: const [
                        DataColumn(label: Text('SKU')),
                        DataColumn(label: Text('Name')),
                        DataColumn(label: Text('Brand')),
                        DataColumn(label: Text('Fits')),
                        DataColumn(label: Text('Cost'), numeric: true),
                        DataColumn(label: Text('Price'), numeric: true),
                        DataColumn(label: Text('Qty'), numeric: true),
                        DataColumn(label: Text('Location')),
                        DataColumn(label: Text('')),
                      ],
                      rows: [
                        for (final p in items)
                          DataRow(
                            onSelectChanged: (_) => showStockDialog(context, p),
                            cells: [
                              DataCell(Text(p.sku)),
                              DataCell(Text(p.name)),
                              DataCell(Text(p.brand ?? '')),
                              DataCell(Text(p.compatibility ?? '')),
                              DataCell(Text(peso.format(p.costPrice))),
                              DataCell(Text(peso.format(p.sellPrice))),
                              DataCell(Text('${p.quantity}',
                                  style: TextStyle(
                                    color: p.quantity <= p.reorderLevel ? Colors.red : null,
                                    fontWeight: FontWeight.bold,
                                  ))),
                              DataCell(Text(p.location ?? '')),
                              DataCell(Row(mainAxisSize: MainAxisSize.min, children: [
                                IconButton(
                                  tooltip: 'Edit',
                                  icon: const Icon(Icons.edit),
                                  onPressed: () => showProductDialog(context, existing: p),
                                ),
                                IconButton(
                                  tooltip: 'Print labels',
                                  icon: const Icon(Icons.print),
                                  onPressed: () => _askLabelCopies(context, p),
                                ),
                              ])),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              ]);
            },
          ),
        ),
      ]),
    );
  }
}

Future<void> _askLabelCopies(BuildContext context, Product p) async {
  final ctrl = TextEditingController(text: '${p.quantity > 0 ? p.quantity : 1}');
  final copies = await showDialog<int>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Print labels — ${p.name}'),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: const InputDecoration(labelText: 'Number of labels'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, int.tryParse(ctrl.text) ?? 0),
          child: const Text('Print'),
        ),
      ],
    ),
  );
  if (copies != null && copies > 0) await printLabels([(p, copies)]);
}

Future<void> showProductDialog(BuildContext context, {Product? existing}) async {
  final p = existing;
  final barcode = TextEditingController(text: p?.barcode ?? await db.nextBarcode());
  final sku = TextEditingController(text: p?.sku ?? '');
  final name = TextEditingController(text: p?.name ?? '');
  final brand = TextEditingController(text: p?.brand ?? '');
  final fits = TextEditingController(text: p?.compatibility ?? '');
  final unit = TextEditingController(text: p?.unit ?? 'pc');
  final cost = TextEditingController(text: p?.costPrice.toString() ?? '');
  final price = TextEditingController(text: p?.sellPrice.toString() ?? '');
  final reorder = TextEditingController(text: '${p?.reorderLevel ?? 5}');
  final location = TextEditingController(text: p?.location ?? '');
  final initialQty = TextEditingController(text: '0');
  final formKey = GlobalKey<FormState>();
  if (!context.mounted) return;

  String? required(String? v) => (v == null || v.trim().isEmpty) ? 'Required' : null;
  Widget field(TextEditingController c, String label,
          {String? Function(String?)? validator, bool number = false}) =>
      SizedBox(
        width: 260,
        child: TextFormField(
          controller: c,
          validator: validator,
          keyboardType: number ? TextInputType.number : null,
          decoration: InputDecoration(labelText: label),
        ),
      );

  await showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(p == null ? 'New product' : 'Edit product'),
      content: Form(
        key: formKey,
        child: SizedBox(
          width: 560,
          child: Wrap(spacing: 16, runSpacing: 8, children: [
            field(name, 'Name *', validator: required),
            field(sku, 'SKU *', validator: required),
            field(barcode, 'Barcode * (scan supplier code or keep generated)', validator: required),
            field(brand, 'Brand'),
            field(fits, 'Fits (models)'),
            field(unit, 'Unit (pc, set, L)'),
            field(cost, 'Cost price', number: true),
            field(price, 'Selling price', number: true),
            field(reorder, 'Reorder level', number: true),
            field(location, 'Location (shelf/bin)'),
            if (p == null) field(initialQty, 'Opening stock', number: true),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(
          onPressed: () async {
            if (!formKey.currentState!.validate()) return;
            String? opt(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
            final data = ProductsCompanion(
              sku: Value(sku.text.trim()),
              barcode: Value(barcode.text.trim()),
              name: Value(name.text.trim()),
              brand: Value(opt(brand)),
              compatibility: Value(opt(fits)),
              unit: Value(unit.text.trim().isEmpty ? 'pc' : unit.text.trim()),
              costPrice: Value(double.tryParse(cost.text) ?? 0),
              sellPrice: Value(double.tryParse(price.text) ?? 0),
              reorderLevel: Value(int.tryParse(reorder.text) ?? 5),
              location: Value(opt(location)),
            );
            try {
              if (p == null) {
                final id = await db.into(db.products).insert(data);
                final qty = int.tryParse(initialQty.text) ?? 0;
                if (qty != 0) {
                  await db.moveStock(id, 'in', qty,
                      unitCost: double.tryParse(cost.text), note: 'Opening stock');
                }
              } else {
                await (db.update(db.products)..where((t) => t.id.equals(p.id))).write(data);
              }
              if (ctx.mounted) Navigator.pop(ctx);
            } catch (e) {
              if (ctx.mounted) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(content: Text('SKU or barcode already exists.')));
              }
            }
          },
          child: const Text('Save'),
        ),
      ],
    ),
  );
}

/// Stock-in / adjustment plus movement history for one product.
Future<void> showStockDialog(BuildContext context, Product p) async {
  final qty = TextEditingController();
  final cost = TextEditingController(text: p.costPrice.toString());
  final note = TextEditingController();
  String type = 'in';
  final dateFmt = DateFormat('yyyy-MM-dd HH:mm');

  await showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: Text('${p.name}  ·  ${p.barcode}'),
        content: SizedBox(
          width: 600,
          height: 460,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'in', label: Text('Stock in'), icon: Icon(Icons.add_box)),
                ButtonSegment(value: 'adjust', label: Text('Adjust (+/-)'), icon: Icon(Icons.tune)),
                ButtonSegment(value: 'return', label: Text('Customer return'), icon: Icon(Icons.undo)),
              ],
              selected: {type},
              onSelectionChanged: (s) => setLocal(() => type = s.first),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: qty,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                      labelText: type == 'adjust' ? 'Change (e.g. -2 for damaged)' : 'Quantity'),
                ),
              ),
              const SizedBox(width: 12),
              if (type == 'in')
                Expanded(
                  child: TextField(
                    controller: cost,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Unit cost'),
                  ),
                ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: note,
                  decoration: const InputDecoration(labelText: 'Note (supplier, reason...)'),
                ),
              ),
            ]),
            const SizedBox(height: 16),
            const Text('History', style: TextStyle(fontWeight: FontWeight.bold)),
            Expanded(
              child: StreamBuilder<List<StockMovement>>(
                stream: db.watchMovements(p.id),
                builder: (_, snap) => ListView(children: [
                  for (final m in snap.data ?? <StockMovement>[])
                    ListTile(
                      dense: true,
                      leading: Text(m.change > 0 ? '+${m.change}' : '${m.change}',
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: m.change > 0 ? Colors.green : Colors.red)),
                      title: Text('${m.type}${m.note != null ? ' — ${m.note}' : ''}'),
                      trailing: Text(dateFmt.format(m.createdAt)),
                    ),
                ]),
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          FilledButton(
            onPressed: () async {
              var n = int.tryParse(qty.text.trim()) ?? 0;
              if (n == 0) return;
              if (type != 'adjust') n = n.abs();
              await db.moveStock(p.id, type, n,
                  unitCost: type == 'in' ? double.tryParse(cost.text) : null,
                  note: note.text.trim().isEmpty ? null : note.text.trim());
              qty.clear();
              note.clear();
            },
            child: const Text('Save movement'),
          ),
        ],
      ),
    ),
  );
}
