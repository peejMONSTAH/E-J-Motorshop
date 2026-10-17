import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';

import '../data/database.dart';
import '../main.dart';
import '../services/labels.dart';
import '../services/receipt.dart';
import '../services/session.dart';
import 'ui.dart';

const _methods = {'cash': 'Cash', 'gcash': 'GCash', 'card': 'Card'};

/// Counter flow: scan or click products -> review cart -> Pay -> receipt.
class PosScreen extends StatefulWidget {
  const PosScreen({super.key});

  @override
  State<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends State<PosScreen> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  late final StreamSubscription<List<Product>> _sub;

  List<Product> _products = const [];
  final List<CartLine> _cart = [];
  String _query = '';
  bool _busy = false;

  double get _subtotal => _cart.fold(0, (s, l) => s + l.total);
  int get _itemCount => _cart.fold(0, (s, l) => s + l.qty);

  @override
  void initState() {
    super.initState();
    _sub = db.watchProducts().listen((items) {
      setState(() {
        _products = items;
        // Keep cart lines pointing at fresh product data (stock levels change).
        final byId = {for (final p in items) p.id: p};
        for (var i = 0; i < _cart.length; i++) {
          final fresh = byId[_cart[i].product.id];
          if (fresh != null) _cart[i] = CartLine(fresh, _cart[i].qty);
        }
      });
    });
  }

  @override
  void dispose() {
    _sub.cancel();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  List<Product> get _filtered {
    final q = _query.toLowerCase();
    if (q.isEmpty) return _products;
    return _products
        .where(
          (p) => [
            p.name,
            p.sku,
            p.barcode,
            p.brand,
            p.compatibility,
          ].any((f) => f != null && f.toLowerCase().contains(q)),
        )
        .toList();
  }

  int _inCart(Product p) =>
      _cart.where((l) => l.product.id == p.id).firstOrNull?.qty ?? 0;

  void _add(Product p) {
    if (_inCart(p) + 1 > p.quantity) {
      showToast(
        context,
        p.quantity <= 0
            ? '${p.name} is out of stock'
            : 'Only ${p.quantity} ${p.unit} of ${p.name} in stock',
        severity: InfoBarSeverity.warning,
      );
      return;
    }
    setState(() {
      final line = _cart.where((l) => l.product.id == p.id).firstOrNull;
      if (line != null) {
        line.qty++;
      } else {
        _cart.add(CartLine(p, 1));
      }
    });
  }

  void _setQty(CartLine l, int qty) => setState(() {
    if (qty <= 0) {
      _cart.remove(l);
    } else {
      l.qty = qty.clamp(1, l.product.quantity);
    }
  });

  /// Enter in the search box: exact barcode/SKU wins (scanner), else a single match.
  void _onEnter(String text) {
    final c = text.trim().toLowerCase();
    if (c.isEmpty) return;
    final exact = _products
        .where((p) => p.barcode.toLowerCase() == c || p.sku.toLowerCase() == c)
        .firstOrNull;
    final hits = _filtered;
    final pick = exact ?? (hits.length == 1 ? hits.first : null);
    if (pick != null) {
      _add(pick);
      _search.clear();
      setState(() => _query = '');
    } else if (hits.isEmpty) {
      showToast(
        context,
        'Nothing matches "$text"',
        severity: InfoBarSeverity.error,
      );
      _search.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _search.text.length,
      );
    }
    _searchFocus.requestFocus();
  }

  Future<void> _pay() async {
    if (_cart.isEmpty || _busy) return;
    final result = await showDialog<_Payment>(
      context: context,
      builder: (_) => _PaymentDialog(subtotal: _subtotal, items: _itemCount),
    );
    if (result == null || !mounted) {
      _searchFocus.requestFocus();
      return;
    }
    setState(() => _busy = true);
    try {
      final sale = await db.checkout(
        cart: _cart,
        discount: result.discount,
        paymentMethod: result.method,
        amountPaid: result.paid,
        customerName: result.customer,
        cashier: Session.user?.name,
      );
      if (!mounted) return;
      setState(() => _cart.clear());
      await _showDone(sale);
    } catch (e) {
      if (mounted)
        showToast(context, 'Sale failed: $e', severity: InfoBarSeverity.error);
    } finally {
      if (mounted) setState(() => _busy = false);
      _searchFocus.requestFocus();
    }
  }

  Future<void> _showDone(Sale sale) async {
    await showDialog(
      context: context,
      builder: (ctx) => ContentDialog(
        constraints: const BoxConstraints(maxWidth: 560),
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
                  fontSize: 40,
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
            child: const Text('Next customer'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f9): _pay,
        const SingleActivator(LogicalKeyboardKey.f4): _searchFocus.requestFocus,
        const SingleActivator(LogicalKeyboardKey.escape): () {
          _search.clear();
          setState(() => _query = '');
          _searchFocus.requestFocus();
        },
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
              Expanded(child: _productsPanel()),
              const SizedBox(width: 16),
              SizedBox(width: 400, child: _cartPanel()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _productsPanel() {
    final items = _filtered;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextBox(
          controller: _search,
          focusNode: _searchFocus,
          autofocus: true,
          placeholder: 'Scan barcode, or type to find a product  (F4)',
          style: const TextStyle(fontSize: 16),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          prefix: const Padding(
            padding: EdgeInsets.only(left: 12),
            child: Icon(FluentIcons.search, size: 16),
          ),
          suffix: _query.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(FluentIcons.clear, size: 12),
                  onPressed: () {
                    _search.clear();
                    setState(() => _query = '');
                    _searchFocus.requestFocus();
                  },
                ),
          onChanged: (v) => setState(() => _query = v.trim()),
          onSubmitted: _onEnter,
        ),
        const SizedBox(height: 8),
        Text(
          _query.isEmpty
              ? 'Click a product to add it to the sale'
              : '${items.length} match${items.length == 1 ? '' : 'es'} · press Enter to add${items.length == 1 ? '' : ' an exact barcode/SKU'}',
          style: const TextStyle(color: kMuted, fontSize: 12),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: _products.isEmpty
              ? const Center(
                  child: Text(
                    'No products yet. Add them in Stock.',
                    style: TextStyle(color: kMuted),
                  ),
                )
              : items.isEmpty
              ? const Center(
                  child: Text(
                    'No products match.',
                    style: TextStyle(color: kMuted),
                  ),
                )
              : GridView.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 230,
                    mainAxisExtent: 118,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10,
                  ),
                  itemCount: items.length,
                  itemBuilder: (_, i) => _ProductTile(
                    product: items[i],
                    inCart: _inCart(items[i]),
                    onTap: () {
                      _add(items[i]);
                      _searchFocus.requestFocus();
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _cartPanel() {
    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    'Current sale',
                    overflow: TextOverflow.ellipsis,
                    style: FluentTheme.of(
                      context,
                    ).typography.subtitle?.copyWith(fontSize: 17),
                  ),
                ),
                const SizedBox(width: 8),
                if (_itemCount > 0)
                  Pill(
                    '$_itemCount item${_itemCount == 1 ? '' : 's'}',
                    Tone.neutral,
                  ),
                const Spacer(),
                if (_cart.isNotEmpty)
                  HyperlinkButton(
                    child: const Text('Clear'),
                    onPressed: () async {
                      if (await confirm(
                        context,
                        'Clear this sale?',
                        'All items will be removed.',
                        action: 'Clear',
                      )) {
                        setState(() => _cart.clear());
                      }
                    },
                  ),
              ],
            ),
          ),
          const Divider(),
          Expanded(
            child: _cart.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Scan an item or click a product\non the left to start.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: kMuted),
                      ),
                    ),
                  )
                : ListView.separated(
                    itemCount: _cart.length,
                    separatorBuilder: (_, _) => const Divider(),
                    itemBuilder: (_, i) => _cartRow(_cart[i]),
                  ),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Text('Total', style: TextStyle(fontSize: 16)),
                    const Spacer(),
                    Text(
                      peso.format(_subtotal),
                      style: const TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 52,
                  child: FilledButton(
                    onPressed: _cart.isEmpty || _busy ? null : _pay,
                    child: const Text(
                      'Pay  (F9)',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _cartRow(CartLine l) {
    final p = l.product;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  p.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                peso.format(l.total),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Text(
                '${peso.format(p.sellPrice)} each',
                style: const TextStyle(fontSize: 12, color: kMuted),
              ),
              const Spacer(),
              IconButton(
                icon: const Icon(FluentIcons.remove, size: 12),
                onPressed: () => _setQty(l, l.qty - 1),
              ),
              SizedBox(
                width: 32,
                child: Text(
                  '${l.qty}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                icon: const Icon(FluentIcons.add, size: 12),
                onPressed: l.qty < p.quantity
                    ? () => _setQty(l, l.qty + 1)
                    : null,
              ),
              const SizedBox(width: 4),
              IconButton(
                icon: const Icon(FluentIcons.delete, size: 13),
                onPressed: () => _setQty(l, 0),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ProductTile extends StatelessWidget {
  const _ProductTile({
    required this.product,
    required this.inCart,
    required this.onTap,
  });
  final Product product;
  final int inCart;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = product;
    final left = p.quantity - inCart;
    final disabled = left <= 0;
    return HoverButton(
      onPressed: disabled ? null : onTap,
      builder: (context, states) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: disabled ? const Color(0xFFF4F4F5) : Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: inCart > 0
                ? FluentTheme.of(context).accentColor
                : states.isHovered && !disabled
                ? const Color(0xFFA1A1AA)
                : kBorder,
            width: inCart > 0 ? 1.5 : 1,
          ),
        ),
        child: Opacity(
          opacity: disabled && inCart == 0 ? 0.5 : 1,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ProductImage(path: p.imagePath, width: 44, height: 44),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [p.brand, p.sku].whereType<String>().join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11, color: kMuted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const Spacer(),
              Row(
                children: [
                  Text(
                    peso.format(p.sellPrice),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  if (inCart > 0)
                    Pill('×$inCart', Tone.info)
                  else
                    Text(
                      p.quantity <= 0 ? 'Out' : '${p.quantity} left',
                      style: TextStyle(
                        fontSize: 11,
                        color: p.quantity <= 0
                            ? const Color(0xFFB91C1C)
                            : p.quantity <= p.reorderLevel
                            ? const Color(0xFFB45309)
                            : kMuted,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Payment {
  _Payment(this.method, this.paid, this.discount, this.customer);
  final String method;
  final double paid;
  final double discount;
  final String? customer;
}

class _PaymentDialog extends StatefulWidget {
  const _PaymentDialog({required this.subtotal, required this.items});
  final double subtotal;
  final int items;

  @override
  State<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<_PaymentDialog> {
  String _method = 'cash';
  final _cash = TextEditingController();
  final _discount = TextEditingController();
  final _customer = TextEditingController();

  double get _disc => (double.tryParse(_discount.text) ?? 0)
      .clamp(0, widget.subtotal)
      .toDouble();
  double get _total => widget.subtotal - _disc;
  double get _paid =>
      _method == 'cash' ? (double.tryParse(_cash.text) ?? 0) : _total;
  bool get _ok => _paid + 0.001 >= _total;

  void _complete() {
    if (!_ok) return;
    Navigator.pop(
      context,
      _Payment(
        _method,
        _paid,
        _disc,
        _customer.text.trim().isEmpty ? null : _customer.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final digits = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))];
    return ContentDialog(
      constraints: const BoxConstraints(maxWidth: 520),
      title: Text(
        'Payment · ${widget.items} item${widget.items == 1 ? '' : 's'}',
      ),
      content: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.f9): _complete},
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Text(
                  'Amount due',
                  style: TextStyle(fontSize: 16, color: kMuted),
                ),
                const Spacer(),
                Text(
                  peso.format(_total),
                  style: const TextStyle(
                    fontSize: 34,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            if (_disc > 0)
              Align(
                alignment: Alignment.centerRight,
                child: Text(
                  '${peso.format(widget.subtotal)} − ${peso.format(_disc)} discount',
                  style: const TextStyle(color: kMuted, fontSize: 12),
                ),
              ),
            const SizedBox(height: 16),
            Row(
              children: [
                for (final e in _methods.entries)
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(right: e.key == 'card' ? 0 : 8),
                      child: SizedBox(
                        height: 44,
                        child: ToggleButton(
                          checked: _method == e.key,
                          onChanged: (_) => setState(() => _method = e.key),
                          child: Text(
                            e.value,
                            style: const TextStyle(fontSize: 15),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            if (_method == 'cash') ...[
              const SizedBox(height: 16),
              InfoLabel(
                label: 'Cash received (₱)',
                child: TextBox(
                  controller: _cash,
                  autofocus: true,
                  placeholder: _total.toStringAsFixed(2),
                  style: const TextStyle(fontSize: 22),
                  inputFormatters: digits,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _complete(),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (final amt in [100, 200, 500, 1000])
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Button(
                          child: Text('₱$amt'),
                          onPressed: () => setState(() => _cash.text = '$amt'),
                        ),
                      ),
                    ),
                  Expanded(
                    child: Button(
                      child: const Text('Exact'),
                      onPressed: () => setState(
                        () => _cash.text = _total.toStringAsFixed(2),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: _cash.text.isEmpty
                      ? const Color(0xFFF4F4F5)
                      : _ok
                      ? const Color(0xFFDCFCE7)
                      : const Color(0xFFFEE2E2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Text(
                      _cash.text.isEmpty || _ok ? 'Change' : 'Short by',
                      style: const TextStyle(fontSize: 16),
                    ),
                    const Spacer(),
                    Text(
                      _cash.text.isEmpty
                          ? '—'
                          : peso.format((_paid - _total).abs()),
                      style: const TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            Expander(
              header: const Text('Discount & customer (optional)'),
              content: Column(
                children: [
                  InfoLabel(
                    label: 'Discount (₱)',
                    child: TextBox(
                      controller: _discount,
                      placeholder: '0.00',
                      inputFormatters: digits,
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(height: 10),
                  InfoLabel(
                    label: 'Customer name',
                    child: TextBox(
                      controller: _customer,
                      placeholder: 'Walk-in',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        Button(
          onPressed: () => Navigator.pop(context),
          child: const Text('Back'),
        ),
        FilledButton(
          onPressed: _ok ? _complete : null,
          child: Text(
            'Complete sale${_method == 'cash' ? '' : ' (${_methods[_method]})'}',
          ),
        ),
      ],
    );
  }
}
