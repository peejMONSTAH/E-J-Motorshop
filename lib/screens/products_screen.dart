import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/material.dart' as m;
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart';
import 'package:file_selector/file_selector.dart';
import 'package:intl/intl.dart';
import 'package:trina_grid/trina_grid.dart';

import '../data/database.dart';
import '../main.dart';
import '../services/labels.dart';
import '../services/images.dart';
import '../services/session.dart';
import '../services/product_import.dart';
import '../services/product_import_reader.dart';
import 'product_import_dialog.dart';
import 'ui.dart';

class ProductsScreen extends StatefulWidget {
  const ProductsScreen({super.key});

  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends State<ProductsScreen> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  late final StreamSubscription<List<Product>> _sub;

  List<Product> _all = const [];
  String _query = '';
  bool _lowOnly = false;
  int? _selectedId;
  bool _importing = false;

  Product? get _selected => _selectedId == null
      ? null
      : _all.where((p) => p.id == _selectedId).firstOrNull;

  @override
  void initState() {
    super.initState();
    _sub = db.watchProducts().listen((items) {
      setState(() => _all = items);
    });
  }

  @override
  void dispose() {
    _sub.cancel();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  List<Product> get _visible {
    final q = _query.toLowerCase();
    return _all.where((p) {
      if (_lowOnly && statusOf(p) == StockStatus.ok) return false;
      if (q.isEmpty) return true;
      return [
        p.name,
        p.sku,
        p.barcode,
        p.brand,
        p.compatibility,
        p.location,
      ].any((f) => f != null && f.toLowerCase().contains(q));
    }).toList();
  }

  List<TrinaRow> _rowsFor(List<Product> items) => [
    for (final p in items)
      TrinaRow(
        cells: {
          'id': TrinaCell(value: p.id),
          'img': TrinaCell(value: p.imagePath ?? ''),
          'sku': TrinaCell(value: p.sku),
          'name': TrinaCell(value: p.name),
          'brand': TrinaCell(value: p.brand ?? ''),
          'fits': TrinaCell(value: p.compatibility ?? ''),
          'location': TrinaCell(value: p.location ?? ''),
          'qty': TrinaCell(value: p.quantity),
          'cost': TrinaCell(value: p.costPrice),
          'price': TrinaCell(value: p.sellPrice),
          'retail': TrinaCell(value: p.retailPrice),
        },
      ),
  ];

  /// A USB scanner types the code then presses Enter.
  Future<void> _onSubmitted(String code) async {
    final p = await db.findByBarcode(code.trim());
    if (!mounted) return;
    if (p == null) {
      final c = code.trim();
      if (c.isEmpty || _visible.isNotEmpty) return;
      if (!Session.isAdmin) {
        showToast(
          context,
          'No product with barcode "$c"',
          severity: InfoBarSeverity.warning,
        );
        return;
      }
      final create = await confirm(
        context,
        'New barcode',
        'No product has barcode "$c". Create a new product with it?',
        action: 'Create product',
      );
      if (!create || !mounted) return;
      _search.clear();
      setState(() => _query = '');
      final id = await showProductDialog(context, barcode: c);
      if (id != null) setState(() => _selectedId = id);
      return;
    }
    _search.clear();
    setState(() {
      _query = '';
      _selectedId = p.id;
    });
  }

  List<TrinaColumn> get _columns {
    TrinaColumn money(String title, String field) => TrinaColumn(
      title: title,
      field: field,
      width: 130,
      type: TrinaColumnType.number(),
      textAlign: TrinaColumnTextAlign.right,
      titleTextAlign: TrinaColumnTextAlign.right,
      enableContextMenu: false,
      // Never wrap: shrink the text a little instead if the column is narrow.
      renderer: (c) => FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerRight,
        child: Text(peso.format(c.cell.value as num), maxLines: 1),
      ),
    );
    // Fits and Location are hidden while the detail panel is open, to give the rest room.
    final compact = _selectedId != null;
    TrinaColumn text(
      String title,
      String field,
      double width, {
      bool hide = false,
    }) => TrinaColumn(
      title: title,
      field: field,
      width: width,
      hide: hide,
      type: TrinaColumnType.text(),
      enableContextMenu: false,
    );
    return [
      TrinaColumn(
        title: 'id',
        field: 'id',
        type: TrinaColumnType.number(),
        hide: true,
      ),
      TrinaColumn(
        title: '',
        field: 'img',
        width: 56,
        type: TrinaColumnType.text(),
        enableSorting: false,
        enableContextMenu: false,
        enableDropToResize: false,
        renderer: (c) {
          final path = c.cell.value as String;
          return ProductImage(
            path: path.isEmpty ? null : path,
            width: 32,
            height: 32,
            radius: 4,
          );
        },
      ),
      text('SKU', 'sku', 110),
      text('Name', 'name', 230),
      text('Brand', 'brand', 100),
      text('Fits', 'fits', 170, hide: compact),
      text('Location', 'location', 90, hide: compact),
      TrinaColumn(
        title: 'Qty',
        field: 'qty',
        width: 150,
        type: TrinaColumnType.number(),
        enableContextMenu: false,
        renderer: (c) {
          final p = _all
              .where((x) => x.id == c.row.cells['id']!.value)
              .firstOrNull;
          return FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 36,
                  child: Text(
                    '${c.cell.value}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                if (p != null) StatusBadge(statusOf(p)),
              ],
            ),
          );
        },
      ),
      money('Cost', 'cost'),
      money('Selling', 'price'),
      money('Retail', 'retail'),
    ];
  }

  Future<void> _newProduct() async {
    final id = await showProductDialog(context);
    if (id != null) setState(() => _selectedId = id);
  }

  Future<void> _importProducts() async {
    if (!Session.isAdmin || _importing) return;
    setState(() => _importing = true);
    try {
      final picked = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'Products (CSV or Excel .xlsx)',
            extensions: ['csv', 'xlsx'],
          ),
        ],
      );
      if (picked == null || !mounted) return;
      if (await picked.length() > 10 * 1024 * 1024) {
        throw const FormatException('Choose a file smaller than 10 MB.');
      }
      final parsed = await compute(
        readProductImportFile,
        ImportReadRequest(
          bytes: await picked.readAsBytes(),
          filename: picked.name,
        ),
      );
      if (!mounted) return;
      final count = await showProductImportDialog(
        context,
        file: parsed,
        filename: picked.name,
        importer: ProductImporter(db),
      );
      if (count != null && mounted) {
        showToast(
          context,
          'Imported $count reviewed product${count == 1 ? '' : 's'}.',
        );
      }
    } on FormatException catch (error) {
      if (mounted)
        showToast(
          context,
          error.message.toString(),
          severity: InfoBarSeverity.error,
        );
    } catch (_) {
      if (mounted)
        showToast(
          context,
          'Could not read this file. Close it in Excel and choose a valid CSV or .xlsx workbook.',
          severity: InfoBarSeverity.error,
        );
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    final selected = _selected;

    return CallbackShortcuts(
      bindings: {
        if (Session.isAdmin)
          const SingleActivator(LogicalKeyboardKey.f2): _newProduct,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _searchFocus.requestFocus,
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            setState(() => _selectedId = null),
      },
      child: ScaffoldPage(
        header: PageHeader(
          title: const Text('Stock'),
          commandBar: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ToggleSwitch(
                checked: _lowOnly,
                content: const Text('Low stock only'),
                onChanged: (v) {
                  setState(() => _lowOnly = v);
                },
              ),
              const SizedBox(width: 16),
              if (Session.isAdmin) ...[
                Button(
                  onPressed: _importing ? null : _importProducts,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_importing)
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: ProgressRing(strokeWidth: 2),
                        )
                      else
                        const Icon(FluentIcons.upload, size: 14),
                      const SizedBox(width: 8),
                      Text(_importing ? 'Reading file…' : 'Import products'),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
              ],
              if (Session.isAdmin)
                FilledButton(
                  onPressed: _newProduct,
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(FluentIcons.add, size: 12),
                      SizedBox(width: 8),
                      Text('New product  (F2)'),
                    ],
                  ),
                ),
            ],
          ),
        ),
        content: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextBox(
                      controller: _search,
                      focusNode: _searchFocus,
                      autofocus: true,
                      placeholder:
                          'Scan a barcode or search name, SKU, brand, model...  (Ctrl+F)',
                      prefix: const Padding(
                        padding: EdgeInsets.only(left: 10),
                        child: Icon(FluentIcons.search, size: 14),
                      ),
                      onChanged: (v) {
                        setState(() => _query = v.trim());
                      },
                      onSubmitted: _onSubmitted,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Text(
                    '${visible.length} of ${_all.length} products',
                    style: const TextStyle(color: kMuted),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Panel(
                        padding: EdgeInsets.zero,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: m.Material(
                            color: Colors.white,
                            child: TrinaGrid(
                              // A new key whenever the visible data changes rebuilds the grid
                              // with fresh rows; the grid keeps its own row state otherwise.
                              key: ValueKey(
                                Object.hash(
                                  Object.hashAll(visible),
                                  selected != null,
                                ),
                              ),
                              columns: _columns,
                              rows: _rowsFor(visible),
                              mode: TrinaGridMode.selectWithOneTap,
                              onSelected: (e) {
                                final id = e.row?.cells['id']?.value as int?;
                                if (id != null)
                                  setState(() => _selectedId = id);
                              },
                              noRowsWidget: const Center(
                                child: Text(
                                  'No products. Press F2 to add one.',
                                  style: TextStyle(color: kMuted),
                                ),
                              ),
                              configuration: TrinaGridConfiguration(
                                // Stretch/shrink columns so they always fill the panel exactly.
                                columnSize: const TrinaGridColumnSizeConfig(
                                  autoSizeMode: TrinaAutoSizeMode.scale,
                                ),
                                style: TrinaGridStyleConfig(
                                  gridBorderColor: Colors.transparent,
                                  borderColor: kBorder,
                                  gridBackgroundColor: Colors.white,
                                  rowColor: Colors.white,
                                  activatedColor: const Color(0xFFE7E8E4),
                                  activatedBorderColor: Colors.transparent,
                                  inactivatedBorderColor: Colors.transparent,
                                  enableCellBorderVertical: false,
                                  enableColumnBorderVertical: false,
                                  enableRowHoverColor: true,
                                  rowHoveredColor: const Color(0xFFF2F3F0),
                                  rowHeight: 46,
                                  columnHeight: 44,
                                  // Thin divider instead of the default "< >" resize glyph.
                                  columnResizeWidget: Container(
                                    width: 1,
                                    height: 16,
                                    color: kBorder,
                                  ),
                                  iconColor: kMuted,
                                  columnTextStyle: const TextStyle(
                                    fontFamily: 'Geist',
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: kMuted,
                                  ),
                                  cellTextStyle: const TextStyle(
                                    fontFamily: 'Geist',
                                    fontSize: 14,
                                    color: Color(0xFF18181B),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (selected != null) ...[
                      const SizedBox(width: 16),
                      SizedBox(
                        width: 380,
                        child: _DetailPanel(
                          key: ValueKey(selected.id),
                          product: selected,
                          onClose: () => setState(() => _selectedId = null),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DetailPanel extends StatefulWidget {
  const _DetailPanel({super.key, required this.product, required this.onClose});
  final Product product;
  final VoidCallback onClose;

  @override
  State<_DetailPanel> createState() => _DetailPanelState();
}

class _DetailPanelState extends State<_DetailPanel> {
  static const _types = {
    'in': 'Stock in',
    'adjust': 'Adjust',
    'return': 'Return',
  };
  String _type = 'in';
  final _qty = TextEditingController();
  late final _cost = TextEditingController(
    text: widget.product.costPrice.toStringAsFixed(2),
  );
  final _note = TextEditingController();
  final _dateFmt = DateFormat('MMM d, yyyy · h:mm a');

  Future<void> _record() async {
    var n = int.tryParse(_qty.text.trim()) ?? 0;
    if (n == 0) return;
    if (_type != 'adjust') n = n.abs();
    await db.moveStock(
      widget.product.id,
      _type,
      n,
      unitCost: _type == 'in' ? double.tryParse(_cost.text) : null,
      note: _note.text.trim().isEmpty ? null : _note.text.trim(),
    );
    _qty.clear();
    _note.clear();
    if (mounted) showToast(context, 'Stock updated');
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.product;
    Widget fact(String label, String value) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 12, color: kMuted)),
          const SizedBox(height: 2),
          Text(
            value.isEmpty ? '—' : value,
            style: const TextStyle(fontWeight: FontWeight.w500),
          ),
        ],
      ),
    );

    // Whole panel scrolls, so it never overflows on short screens.
    return Panel(
      padding: EdgeInsets.zero,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 12),
        children: [
          if (p.imagePath != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: ProductImage(path: p.imagePath, height: 180),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p.name,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${p.sku}  ·  ${p.barcode}',
                        style: const TextStyle(color: kMuted),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(FluentIcons.cancel, size: 12),
                  onPressed: widget.onClose,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Text(
                  '${p.quantity}',
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 6),
                Text(p.unit, style: const TextStyle(color: kMuted)),
                const SizedBox(width: 12),
                StatusBadge(statusOf(p)),
                const Spacer(),
                if (Session.isAdmin) ...[
                  Button(
                    child: const Icon(FluentIcons.edit, size: 14),
                    onPressed: () => showProductDialog(context, existing: p),
                  ),
                  const SizedBox(width: 8),
                ],
                Button(
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(FluentIcons.print, size: 14),
                      SizedBox(width: 6),
                      Text('Labels'),
                    ],
                  ),
                  onPressed: () => askLabelCopies(context, p),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                Row(
                  children: [
                    fact('Cost', peso.format(p.costPrice)),
                    fact('Selling', peso.format(p.sellPrice)),
                    fact('Retail', peso.format(p.retailPrice)),
                    fact('Reorder at', '${p.reorderLevel}'),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    fact('Brand', p.brand ?? ''),
                    fact('Location', p.location ?? ''),
                  ],
                ),
                const SizedBox(height: 12),
                Row(children: [fact('Fits', p.compatibility ?? '')]),
              ],
            ),
          ),
          const SizedBox(height: 16),
          const Divider(),
          if (Session.isAdmin)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SectionLabel('Record movement'),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      for (final e in _types.entries)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ToggleButton(
                            checked: _type == e.key,
                            onChanged: (_) => setState(() => _type = e.key),
                            child: Text(e.value),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextBox(
                          controller: _qty,
                          placeholder: _type == 'adjust'
                              ? '± qty, e.g. -2'
                              : 'Qty',
                          onSubmitted: (_) => _record(),
                        ),
                      ),
                      if (_type == 'in') ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextBox(
                            controller: _cost,
                            prefix: const Text('  ₱'),
                            placeholder: 'Cost',
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextBox(
                    controller: _note,
                    placeholder: _type == 'adjust'
                        ? 'Reason (damaged, count...)'
                        : 'Note / supplier',
                    onSubmitted: (_) => _record(),
                  ),
                  const SizedBox(height: 10),
                  FilledButton(
                    onPressed: _record,
                    child: const Text('Save movement'),
                  ),
                ],
              ),
            ),
          const Divider(),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 14, 16, 4),
            child: SectionLabel('History'),
          ),
          StreamBuilder<List<StockMovement>>(
            stream: db.watchMovements(p.id),
            builder: (_, snap) {
              final moves = snap.data ?? const <StockMovement>[];
              if (moves.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'No movements yet.',
                    style: TextStyle(color: kMuted),
                  ),
                );
              }
              return Column(
                children: [
                  for (final mv in moves.take(50))
                    () {
                      final up = mv.change > 0;
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 7,
                        ),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 44,
                              child: Text(
                                up ? '+${mv.change}' : '${mv.change}',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: up
                                      ? const Color(0xFF15803D)
                                      : const Color(0xFFB91C1C),
                                ),
                              ),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _types[mv.type] ?? mv.type,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  if (mv.note != null)
                                    Text(
                                      mv.note!,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: kMuted,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            Text(
                              _dateFmt.format(mv.createdAt),
                              style: const TextStyle(
                                fontSize: 12,
                                color: kMuted,
                              ),
                            ),
                          ],
                        ),
                      );
                    }(),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

Future<void> askLabelCopies(BuildContext context, Product p) async {
  final ctrl = TextEditingController(
    text: '${p.quantity > 0 ? p.quantity : 1}',
  );
  final copies = await showDialog<int>(
    context: context,
    builder: (ctx) => ContentDialog(
      title: const Text('Print labels'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(p.name),
          const SizedBox(height: 12),
          InfoLabel(
            label: 'Number of labels',
            child: TextBox(
              controller: ctrl,
              autofocus: true,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onSubmitted: (_) => Navigator.pop(ctx, int.tryParse(ctrl.text)),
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
          onPressed: () => Navigator.pop(ctx, int.tryParse(ctrl.text)),
          child: const Text('Print'),
        ),
      ],
    ),
  );
  if (copies != null && copies > 0) await printLabels([(p, copies)]);
}

/// Returns the product id on save.
Future<int?> showProductDialog(
  BuildContext context, {
  Product? existing,
  String? barcode,
}) async {
  final p = existing;
  final generated = p == null ? (barcode ?? await db.nextBarcode()) : null;
  final categories = await db.watchCategories().first;
  final c = {
    'category': TextEditingController(
      text: categories.where((x) => x.id == p?.categoryId).firstOrNull?.name,
    ),
    'name': TextEditingController(text: p?.name),
    'sku': TextEditingController(text: p?.sku),
    'barcode': TextEditingController(text: p?.barcode ?? generated),
    'brand': TextEditingController(text: p?.brand),
    'fits': TextEditingController(text: p?.compatibility),
    'unit': TextEditingController(text: p?.unit ?? 'pc'),
    'cost': TextEditingController(text: p?.costPrice.toStringAsFixed(2)),
    'price': TextEditingController(
      text: ((p?.costPrice ?? 0) * 1.25).toStringAsFixed(2),
    ),
    'retail': TextEditingController(
      text: (p?.retailPrice ?? 0).toStringAsFixed(2),
    ),
    'reorder': TextEditingController(text: '${p?.reorderLevel ?? 5}'),
    'location': TextEditingController(text: p?.location),
    'opening': TextEditingController(text: '0'),
  };
  if (!context.mounted) return null;

  String? error;
  String? image = p?.imagePath;
  return showDialog<int>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        Widget field(
          String key,
          String label, {
          String? hint,
          double width = 280,
        }) => SizedBox(
          width: width,
          child: InfoLabel(
            label: label,
            child: TextBox(
              controller: c[key],
              placeholder: hint,
              readOnly: key == 'price' || key == 'retail',
              onChanged: key == 'cost'
                  ? (value) {
                      c['price']!.text = ((double.tryParse(value) ?? 0) * 1.25)
                          .toStringAsFixed(2);
                      c['retail']!.text = money(
                        (double.tryParse(value) ?? 0) * 1.30,
                      ).toStringAsFixed(2);
                    }
                  : null,
            ),
          ),
        );

        Future<void> save() async {
          String? opt(String k) =>
              c[k]!.text.trim().isEmpty ? null : c[k]!.text.trim();
          if (opt('name') == null ||
              opt('sku') == null ||
              opt('barcode') == null) {
            setLocal(() => error = 'Name, SKU and barcode are required.');
            return;
          }
          final data = ProductsCompanion(
            name: Value(opt('name')!),
            sku: Value(opt('sku')!),
            barcode: Value(opt('barcode')!),
            brand: Value(opt('brand')),
            compatibility: Value(opt('fits')),
            unit: Value(opt('unit') ?? 'pc'),
            costPrice: Value(double.tryParse(c['cost']!.text) ?? 0),
            sellPrice: Value(
              double.parse(
                ((double.tryParse(c['cost']!.text) ?? 0) * 1.25)
                    .toStringAsFixed(2),
              ),
            ),
            reorderLevel: Value(int.tryParse(c['reorder']!.text) ?? 5),
            location: Value(opt('location')),
            imagePath: Value(image),
            categoryId: Value(
              opt('category') == null
                  ? null
                  : await db.ensureCategory(opt('category')!),
            ),
          );
          try {
            int id;
            if (p == null) {
              id = await db.into(db.products).insert(data);
              final qty = int.tryParse(c['opening']!.text) ?? 0;
              if (qty != 0) {
                await db.moveStock(
                  id,
                  'in',
                  qty,
                  unitCost: double.tryParse(c['cost']!.text),
                  note: 'Opening stock',
                );
              }
            } else {
              id = p.id;
              await (db.update(
                db.products,
              )..where((t) => t.id.equals(id))).write(data);
            }
            if (ctx.mounted) Navigator.pop(ctx, id);
          } catch (_) {
            setLocal(
              () => error =
                  'That SKU or barcode is already used by another product.',
            );
          }
        }

        return ContentDialog(
          constraints: const BoxConstraints(maxWidth: 660),
          title: Text(p == null ? 'New product' : 'Edit product'),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (error != null) ...[
                  InfoBar(title: Text(error!), severity: InfoBarSeverity.error),
                  const SizedBox(height: 12),
                ],
                Row(
                  children: [
                    ProductImage(path: image, width: 96, height: 96),
                    const SizedBox(width: 16),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Photo (optional)'),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Button(
                              child: Text(
                                image == null
                                    ? 'Choose photo…'
                                    : 'Change photo…',
                              ),
                              onPressed: () async {
                                final picked = await ProductImages.pick();
                                if (picked != null)
                                  setLocal(() => image = picked);
                              },
                            ),
                            if (image != null) ...[
                              const SizedBox(width: 8),
                              HyperlinkButton(
                                child: const Text('Remove'),
                                onPressed: () => setLocal(() => image = null),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 16,
                  runSpacing: 12,
                  children: [
                    field(
                      'name',
                      'Name',
                      hint: 'e.g. Brake pad, front',
                      width: 576,
                    ),
                    field('sku', 'SKU', hint: 'e.g. BP-CLK125-F'),
                    field(
                      'barcode',
                      'Barcode',
                      hint: 'Scan supplier code or keep generated',
                    ),
                    field('brand', 'Brand'),
                    field('fits', 'Fits models', hint: 'Click 125, Mio i 125'),
                    field('cost', 'Cost price (₱)', width: 132),
                    field('price', 'Selling price (+25%)', width: 150),
                    field('retail', 'Retail price (+30%)', width: 150),
                    field('unit', 'Unit', hint: 'pc, set, L', width: 132),
                    field('reorder', 'Reorder at', width: 132),
                    field('location', 'Location', hint: 'Shelf / bin'),
                    field(
                      'category',
                      'Category',
                      hint: categories.isEmpty
                          ? 'e.g. Oil, Brakes, Tires'
                          : categories.take(3).map((x) => x.name).join(', '),
                    ),
                    if (p == null) field('opening', 'Opening stock'),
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
            FilledButton(onPressed: save, child: const Text('Save')),
          ],
        );
      },
    ),
  );
}
