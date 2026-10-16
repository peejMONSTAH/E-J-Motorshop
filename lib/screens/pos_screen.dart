import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';

import '../data/database.dart';
import '../main.dart';
import '../services/labels.dart';
import '../services/receipt.dart';
import '../services/session.dart';
import 'ui.dart';

class PosScreen extends StatefulWidget {
  const PosScreen({super.key});

  @override
  State<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends State<PosScreen> {
  static const _methods = {'cash': 'Cash', 'gcash': 'GCash', 'card': 'Card'};

  final _scan = TextEditingController();
  final _scanFocus = FocusNode();
  final _discount = TextEditingController();
  final _paid = TextEditingController();
  final _customer = TextEditingController();
  late final StreamSubscription<List<Product>> _sub;

  List<Product> _products = const [];
  final List<CartLine> _cart = [];
  String _method = 'cash';
  bool _busy = false;

  double get _subtotal => _cart.fold(0, (s, l) => s + l.total);
  double get _discountValue =>
      (double.tryParse(_discount.text) ?? 0).clamp(0, _subtotal).toDouble();
  double get _total => _subtotal - _discountValue;
  double get _paidValue =>
      _method == 'cash' ? (double.tryParse(_paid.text) ?? 0) : _total;
  double get _change => _paidValue - _total;
  bool get _canCharge => _cart.isNotEmpty && !_busy && _paidValue >= _total;

  @override
  void initState() {
    super.initState();
    _sub = db.watchProducts().listen((p) => setState(() => _products = p));
  }

  @override
  void dispose() {
    _sub.cancel();
    for (final c in [_scan, _discount, _paid, _customer]) {
      c.dispose();
    }
    _scanFocus.dispose();
    super.dispose();
  }

  void _add(Product p) {
    final line = _cart.where((l) => l.product.id == p.id).firstOrNull;
    final inCart = line?.qty ?? 0;
    if (inCart + 1 > p.quantity) {
      showToast(
        context,
        'Only ${p.quantity} ${p.unit} of ${p.name} in stock',
        severity: InfoBarSeverity.warning,
      );
      return;
    }
    setState(() {
      if (line != null) {
        line.qty++;
        _cart.remove(line);
        _cart.insert(0, line);
      } else {
        _cart.insert(0, CartLine(p, 1));
      }
    });
  }

  void _setQty(CartLine l, int qty) {
    setState(() {
      if (qty <= 0) {
        _cart.remove(l);
      } else {
        l.qty = qty.clamp(1, l.product.quantity);
      }
    });
  }

  Future<void> _onScan(String code) async {
    final c = code.trim();
    _scan.clear();
    _scanFocus.requestFocus();
    if (c.isEmpty) return;
    final p = _products
        .where((x) => x.barcode == c || x.sku.toLowerCase() == c.toLowerCase())
        .firstOrNull;
    if (p == null) {
      showToast(context, 'No product "$c"', severity: InfoBarSeverity.error);
      return;
    }
    _add(p);
  }

  void _clear() => setState(() {
    _cart.clear();
    _discount.clear();
    _paid.clear();
    _customer.clear();
    _method = 'cash';
  });

  Future<void> _charge() async {
    if (!_canCharge) return;
    setState(() => _busy = true);
    try {
      final sale = await db.checkout(
        cart: _cart,
        discount: _discountValue,
        paymentMethod: _method,
        amountPaid: _paidValue,
        customerName: _customer.text.trim().isEmpty
            ? null
            : _customer.text.trim(),
        cashier: Session.user?.name,
      );
      if (!mounted) return;
      _clear();
      await _showDone(sale);
    } catch (e) {
      if (mounted)
        showToast(context, 'Sale failed: $e', severity: InfoBarSeverity.error);
    } finally {
      if (mounted) setState(() => _busy = false);
      _scanFocus.requestFocus();
    }
  }

  Future<void> _showDone(Sale sale) async {
    await showDialog(
      context: context,
      builder: (ctx) => ContentDialog(
        title: const Text('Sale complete'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Receipt #${sale.receiptNo}',
              style: const TextStyle(color: kMuted),
            ),
            const SizedBox(height: 12),
            if (sale.paymentMethod == 'cash') ...[
              const Text('Change'),
              Text(
                peso.format(sale.changeGiven),
                style: const TextStyle(
                  fontSize: 36,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ] else
              Text(
                '${peso.format(sale.total)} paid by ${_methods[sale.paymentMethod]}',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
          ],
        ),
        actions: [
          Button(
            child: const Text('Print receipt'),
            onPressed: () async =>
                printReceipt(sale, await db.itemsOf(sale.id)),
          ),
          Button(
            child: const Text('Make invoice'),
            onPressed: () async {
              final inv = await db.invoiceFromSale(sale);
              final c = await (db.select(
                db.customers,
              )..where((t) => t.id.equals(inv.customerId))).getSingle();
              await printInvoice(inv, c, await db.invoiceItemsOf(inv.id));
            },
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(ctx),
            child: const Text('New sale'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f9): _charge,
        const SingleActivator(LogicalKeyboardKey.f4): _scanFocus.requestFocus,
      },
      child: ScaffoldPage(
        header: PageHeader(
          title: const Text('Point of Sale'),
          commandBar: StreamBuilder<List<Sale>>(
            stream: db.watchTodaySales(),
            builder: (_, snap) {
              final s = snap.data ?? const <Sale>[];
              final total = s.fold<double>(0, (a, b) => a + b.total);
              return Text(
                'Today: ${s.length} sales · ${peso.format(total)}',
                style: const TextStyle(color: kMuted),
              );
            },
          ),
        ),
        content: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _cartPanel()),
              const SizedBox(width: 16),
              SizedBox(width: 360, child: _paymentPanel()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _cartPanel() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              flex: 3,
              child: TextBox(
                controller: _scan,
                focusNode: _scanFocus,
                autofocus: true,
                placeholder: 'Scan barcode or type SKU  (F4)',
                prefix: const Padding(
                  padding: EdgeInsets.only(left: 10),
                  child: Icon(FluentIcons.q_r_code, size: 14),
                ),
                onSubmitted: _onScan,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: AutoSuggestBox<Product>(
                placeholder: 'Search by name...',
                clearButtonEnabled: true,
                items: [
                  for (final p in _products.where((p) => p.quantity > 0))
                    AutoSuggestBoxItem<Product>(
                      value: p,
                      label: '${p.name} ${p.sku} ${p.compatibility ?? ''}',
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              p.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                            peso.format(p.sellPrice),
                            style: const TextStyle(color: kMuted),
                          ),
                        ],
                      ),
                    ),
                ],
                onSelected: (item) {
                  if (item.value != null) _add(item.value!);
                  _scanFocus.requestFocus();
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: Panel(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 12, 16, 10),
                  child: Row(
                    children: [
                      Expanded(flex: 5, child: SectionLabel('Item')),
                      SizedBox(width: 110, child: SectionLabel('Price')),
                      SizedBox(
                        width: 130,
                        child: Center(child: SectionLabel('Qty')),
                      ),
                      SizedBox(
                        width: 110,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: SectionLabel('Total'),
                        ),
                      ),
                      SizedBox(width: 40),
                    ],
                  ),
                ),
                const Divider(),
                Expanded(
                  child: _cart.isEmpty
                      ? const Center(
                          child: Text(
                            'Scan an item to start a sale.',
                            style: TextStyle(color: kMuted),
                          ),
                        )
                      : ListView.separated(
                          itemCount: _cart.length,
                          separatorBuilder: (_, _) => const Divider(),
                          itemBuilder: (_, i) => _cartRow(_cart[i]),
                        ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _cartRow(CartLine l) {
    final p = l.product;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Expanded(
            flex: 5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  p.name,
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
                Text(
                  '${p.sku} · ${p.quantity} in stock',
                  style: const TextStyle(fontSize: 12, color: kMuted),
                ),
              ],
            ),
          ),
          SizedBox(width: 110, child: Text(peso.format(p.sellPrice))),
          SizedBox(
            width: 130,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  icon: const Icon(FluentIcons.remove, size: 12),
                  onPressed: () => _setQty(l, l.qty - 1),
                ),
                SizedBox(
                  width: 36,
                  child: Text(
                    '${l.qty}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                IconButton(
                  icon: const Icon(FluentIcons.add, size: 12),
                  onPressed: l.qty < p.quantity
                      ? () => _setQty(l, l.qty + 1)
                      : null,
                ),
              ],
            ),
          ),
          SizedBox(
            width: 110,
            child: Text(
              peso.format(l.total),
              textAlign: TextAlign.right,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          SizedBox(
            width: 40,
            child: IconButton(
              icon: const Icon(FluentIcons.delete, size: 14),
              onPressed: () => _setQty(l, 0),
            ),
          ),
        ],
      ),
    );
  }

  Widget _paymentPanel() {
    Widget row(String l, String r, {bool big = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Text(
            l,
            style: TextStyle(
              color: big ? null : kMuted,
              fontSize: big ? 16 : 14,
            ),
          ),
          const Spacer(),
          Text(
            r,
            style: TextStyle(
              fontSize: big ? 28 : 14,
              fontWeight: big ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );

    // Inputs scroll if the screen is short; total, change and Charge stay pinned.
    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SectionLabel('Summary'),
                  const SizedBox(height: 8),
                  row('Items', '${_cart.fold<int>(0, (s, l) => s + l.qty)}'),
                  row('Subtotal', peso.format(_subtotal)),
                  row('Discount', '-${peso.format(_discountValue)}'),
                  const SizedBox(height: 4),
                  const Divider(),
                  const SizedBox(height: 4),
                  const SizedBox(height: 12),
                  InfoLabel(
                    label: 'Discount (₱)',
                    child: TextBox(
                      controller: _discount,
                      placeholder: '0.00',
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                      ],
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(height: 12),
                  InfoLabel(
                    label: 'Customer (optional)',
                    child: TextBox(
                      controller: _customer,
                      placeholder: 'Walk-in',
                    ),
                  ),
                  const SizedBox(height: 16),
                  const SectionLabel('Payment'),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      for (final e in _methods.entries)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ToggleButton(
                              checked: _method == e.key,
                              onChanged: (_) => setState(() => _method = e.key),
                              child: Text(e.value),
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (_method == 'cash') ...[
                    const SizedBox(height: 12),
                    InfoLabel(
                      label: 'Cash received (₱)',
                      child: TextBox(
                        controller: _paid,
                        placeholder: peso.format(_total),
                        style: const TextStyle(fontSize: 18),
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                        ],
                        onChanged: (_) => setState(() {}),
                        onSubmitted: (_) => _charge(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final amt in [100, 200, 500, 1000])
                          Button(
                            child: Text('₱$amt'),
                            onPressed: () =>
                                setState(() => _paid.text = '$amt'),
                          ),
                        Button(
                          child: const Text('Exact'),
                          onPressed: () => setState(
                            () => _paid.text = _total.toStringAsFixed(2),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                row('Total', peso.format(_total), big: true),
                if (_method == 'cash')
                  row(
                    'Change',
                    _paidValue >= _total && _cart.isNotEmpty
                        ? peso.format(_change)
                        : '—',
                  ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 48,
                  child: FilledButton(
                    onPressed: _canCharge ? _charge : null,
                    child: Text(
                      _cart.isEmpty
                          ? 'Charge  (F9)'
                          : 'Charge ${peso.format(_total)}  (F9)',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Button(
                  onPressed: _cart.isEmpty ? null : _clear,
                  child: const Text('Cancel sale'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
