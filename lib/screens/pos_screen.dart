import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../data/database.dart';
import '../main.dart';
import '../services/labels.dart';
import '../services/receipt.dart';
import '../services/session.dart';
import 'pos_dialogs.dart';
import 'receipts_dialog.dart';
import 'ui.dart';

/// Counter flow: (open shift) -> scan / click products -> adjust -> Pay -> receipt.
class PosScreen extends StatefulWidget {
  const PosScreen({super.key});

  @override
  State<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends State<PosScreen> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final List<StreamSubscription> _subs = [];

  List<Product> _products = const [];
  List<Category> _categories = const [];
  List<int> _top = const [];
  Shift? _shift;
  bool _shiftLoaded = false;
  int _heldCount = 0;

  final List<CartLine> _cart = [];
  double _saleDiscount = 0;
  Customer? _customer;
  String _query = '';
  String _filter = 'all'; // all | top | cat:<id>
  int _pendingQty = 1; // from typing "5*"
  bool _busy = false;

  double get _subtotal => money(_cart.fold<double>(0, (s, l) => s + l.total));
  double get _lineDiscounts =>
      money(_cart.fold<double>(0, (s, l) => s + l.lineDiscount));
  double get _total => money(_subtotal - _saleDiscount.clamp(0, _subtotal));
  int get _itemCount => _cart.fold(0, (s, l) => s + l.qty);
  String? get _me => Session.user?.name;

  @override
  void initState() {
    super.initState();
    _subs.add(
      db.watchProducts().listen((items) {
        setState(() {
          _products = items;
          final byId = {for (final p in items) p.id: p};
          _cart.removeWhere((l) => !byId.containsKey(l.product.id));
          for (final l in _cart) {
            l.product = byId[l.product.id]!; // fresh stock numbers
          }
        });
      }),
    );
    _subs.add(
      db.watchCategories().listen((c) => setState(() => _categories = c)),
    );
    _subs.add(
      db.watchOpenShift().listen(
        (s) => setState(() {
          _shift = s;
          _shiftLoaded = true;
        }),
      ),
    );
    _subs.add(
      db.watchHeldSales().listen((h) => setState(() => _heldCount = h.length)),
    );
    _loadTop();
  }

  Future<void> _loadTop() async {
    final ids = await db.topSellerIds();
    if (mounted) setState(() => _top = ids);
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _focusSearch() => _searchFocus.requestFocus();

  // ------------------------------------------------------------ products

  List<Product> get _filtered {
    Iterable<Product> list = _products;
    if (_filter == 'top') {
      final order = {for (var i = 0; i < _top.length; i++) _top[i]: i};
      list = list.where((p) => order.containsKey(p.id)).toList()
        ..sort((a, b) => order[a.id]!.compareTo(order[b.id]!));
    } else if (_filter.startsWith('cat:')) {
      final id = int.parse(_filter.substring(4));
      list = list.where((p) => p.categoryId == id);
    }
    final q = _query.toLowerCase();
    if (q.isNotEmpty) {
      // Every word must match somewhere: "brake click" finds brake pads that fit a Click.
      final words = q.split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
      list = list.where((p) {
        final hay = [
          p.name,
          p.sku,
          p.barcode,
          p.brand,
          p.compatibility,
          p.location,
        ].whereType<String>().join(' ').toLowerCase();
        return words.every(hay.contains);
      });
    }
    return list.toList();
  }

  int _inCart(Product p) =>
      _cart.where((l) => l.product.id == p.id).fold(0, (s, l) => s + l.qty);

  void _add(Product p, [int? qty]) {
    final n = qty ?? _pendingQty;
    final have = _inCart(p);
    if (have + n > p.quantity) {
      showToast(
        context,
        p.quantity <= 0
            ? '${p.name} is out of stock'
            : 'Only ${p.quantity} ${p.unit} of ${p.name} in stock${have > 0 ? ' ($have already in the sale)' : ''}',
        severity: InfoBarSeverity.warning,
      );
      return;
    }
    setState(() {
      final line = _cart
          .where(
            (l) =>
                l.product.id == p.id && !l.priceChanged && l.lineDiscount == 0,
          )
          .firstOrNull;
      if (line != null) {
        line.qty += n;
        _cart
          ..remove(line)
          ..insert(0, line); // most recent on top
      } else {
        _cart.insert(0, CartLine(p, n));
      }
      _pendingQty = 1;
    });
  }

  /// Enter: "5*" sets the next quantity, "5*CODE" adds 5, an exact barcode/SKU
  /// adds one, otherwise a single search match is added.
  void _onEnter(String text) {
    var t = text.trim();
    var qty = _pendingQty;
    final m = RegExp(r'^(\d{1,4})\s*[*xX]\s*(.*)$').firstMatch(t);
    if (m != null) {
      qty = int.parse(m.group(1)!).clamp(1, 9999);
      t = m.group(2)!.trim();
      if (t.isEmpty) {
        setState(() {
          _pendingQty = qty;
          _search.clear();
          _query = '';
        });
        return _focusSearch();
      }
    }
    if (t.isEmpty) return;
    final c = t.toLowerCase();
    final exact = _products
        .where((p) => p.barcode.toLowerCase() == c || p.sku.toLowerCase() == c)
        .firstOrNull;
    final hits = _filtered;
    final pick = exact ?? (hits.length == 1 ? hits.first : null);
    if (pick != null) {
      _add(pick, qty);
      _search.clear();
      setState(() => _query = '');
    } else if (hits.isEmpty) {
      showToast(
        context,
        'Nothing matches "$t"',
        severity: InfoBarSeverity.error,
      );
      _search.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _search.text.length,
      );
    }
    _focusSearch();
  }

  void _onSearchChanged(String v) {
    // "5*" typed on its own becomes the pending quantity straight away.
    final m = RegExp(r'^(\d{1,4})\s*[*xX]$').firstMatch(v.trim());
    if (m != null) {
      setState(() {
        _pendingQty = int.parse(m.group(1)!).clamp(1, 9999);
        _search.clear();
        _query = '';
      });
      return;
    }
    setState(() => _query = v.trim());
  }

  // ------------------------------------------------------------ cart actions

  Future<void> _editLine(CartLine l) async {
    final r = await editCartLine(context, l);
    if (r == false) setState(() => _cart.remove(l));
    if (r == true) setState(() {});
    _clampSaleDiscount();
    _focusSearch();
  }

  void _clampSaleDiscount() {
    if (_saleDiscount > _subtotal) setState(() => _saleDiscount = _subtotal);
  }

  void _setQty(CartLine l, int q) {
    setState(() {
      if (q <= 0) {
        _cart.remove(l);
      } else if (q <= l.product.quantity) {
        l.qty = q;
        if (l.lineDiscount > l.gross) l.lineDiscount = l.gross;
      }
    });
    _clampSaleDiscount();
  }

  Future<void> _discount() async {
    if (_cart.isEmpty) return;
    final d = await askSaleDiscount(context, _subtotal, _saleDiscount);
    if (d != null) setState(() => _saleDiscount = d);
    _focusSearch();
  }

  Future<void> _chooseCustomer() async {
    final c = await pickCustomer(context, current: _customer);
    if (c != null) setState(() => _customer = c);
    _focusSearch();
  }

  void _clearSale() => setState(() {
    _cart.clear();
    _saleDiscount = 0;
    _customer = null;
    _pendingQty = 1;
  });

  Future<void> _hold() async {
    if (_cart.isEmpty) return;
    final label = await askHoldLabel(
      context,
      _customer?.name ?? 'Sale ${DateFormat('h:mm a').format(DateTime.now())}',
    );
    if (label == null) return;
    await db.holdSale(label, _cart, cashier: _me, customer: _customer?.name);
    _clearSale();
    if (mounted) showToast(context, 'Sale held as "$label"');
    _focusSearch();
  }

  Future<void> _resume() async {
    final h = await showHeldSales(context, _products);
    if (h == null || !mounted) return;
    if (_cart.isNotEmpty) {
      final swap = await confirm(
        context,
        'Hold the current sale first?',
        'The sale on screen will be put on hold so you can resume "${h.label}".',
        action: 'Hold and resume',
      );
      if (!swap || !mounted) return;
      await db.holdSale(
        _customer?.name ??
            'Sale ${DateFormat('h:mm a').format(DateTime.now())}',
        _cart,
        cashier: _me,
        customer: _customer?.name,
      );
    }
    final (cart, customerName, notes) = restoreHeld(h, _products);
    Customer? customer;
    if (customerName != null) {
      customer = (await db.watchCustomers().first)
          .where((c) => c.name == customerName)
          .firstOrNull;
    }
    await db.deleteHeldSale(h.id);
    setState(() {
      _cart
        ..clear()
        ..addAll(cart);
      _saleDiscount = 0;
      _customer = customer;
    });
    if (mounted && notes.isNotEmpty)
      showToast(context, notes.join(' '), severity: InfoBarSeverity.warning);
    _focusSearch();
  }

  // ------------------------------------------------------------ shift & pay

  Future<Shift?> _ensureShift() async {
    if (_shift != null) return _shift;
    final s = await askOpenShift(context);
    if (s != null) setState(() => _shift = s);
    return s;
  }

  Future<void> _shiftButton() async {
    if (_shift == null) {
      await _ensureShift();
    } else {
      await showShiftPanel(context, _shift!);
    }
    _focusSearch();
  }

  Future<void> _pay() async {
    if (_cart.isEmpty || _busy) return;
    final shift = await _ensureShift();
    if (shift == null || !mounted) return;
    final result = await showDialog<PaymentResult>(
      context: context,
      builder: (_) =>
          PaymentDialog(total: _total, items: _itemCount, customer: _customer),
    );
    if (result == null || !mounted) return _focusSearch();
    setState(() => _busy = true);
    try {
      final customer = result.customer ?? _customer;
      final sale = await db.checkout(
        cart: _cart,
        discount: _saleDiscount,
        payments: result.payments,
        cashTendered: result.cashTendered,
        customerName: customer?.name,
        customerId: customer?.id,
        cashier: _me,
        shiftId: shift.id,
      );
      if (_lineDiscounts > 0 ||
          _saleDiscount > 0 ||
          _cart.any((l) => l.priceChanged)) {
        await db.audit(
          _me,
          'Discounted sale',
          'Receipt ${sale.receiptNo}: line discounts ${_lineDiscounts.toStringAsFixed(2)}, sale discount ${_saleDiscount.toStringAsFixed(2)}',
        );
      }
      if (!mounted) return;
      _clearSale();
      _loadTop();
      if (Session.autoPrintReceipt)
        unawaited(printReceipt(db, sale, direct: true));
      await _showDone(sale);
    } catch (e) {
      if (mounted) {
        showToast(
          context,
          e is StateError ? e.message : 'Sale failed: $e',
          severity: InfoBarSeverity.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
      _focusSearch();
    }
  }

  Future<void> _showDone(Sale sale) async {
    final pays = await db.paymentsOf(sale.id);
    if (!mounted) return;
    final account = pays
        .where((p) => p.method == 'account')
        .fold<double>(0, (s, p) => s + p.amount);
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
              'Receipt #${sale.receiptNo} · ${peso.format(sale.total)}',
              style: const TextStyle(color: kMuted),
            ),
            const SizedBox(height: 12),
            if (sale.changeGiven > 0 ||
                pays.any((p) => p.method == 'cash')) ...[
              const Text('Change'),
              Text(
                peso.format(sale.changeGiven),
                style: const TextStyle(
                  fontSize: 44,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ] else
              Text(
                'Paid by ${methodName(sale.paymentMethod)}',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
            if (account > 0)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '${peso.format(account)} added to ${sale.customerName}\'s account (see Invoices).',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            if (Session.autoPrintReceipt)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'Receipt sent to the printer.',
                  style: TextStyle(color: kMuted),
                ),
              ),
          ],
        ),
        actions: [
          Button(
            child: Text(
              Session.autoPrintReceipt ? 'Print again' : 'Print receipt',
            ),
            onPressed: () => printReceipt(db, sale),
          ),
          if (account == 0)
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

  // ------------------------------------------------------------ layout

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f9): _pay,
        const SingleActivator(LogicalKeyboardKey.f4): _focusSearch,
        const SingleActivator(LogicalKeyboardKey.f6): _discount,
        const SingleActivator(LogicalKeyboardKey.f7): _hold,
        const SingleActivator(LogicalKeyboardKey.f8): _resume,
        const SingleActivator(LogicalKeyboardKey.escape): () {
          _search.clear();
          setState(() {
            _query = '';
            _pendingQty = 1;
          });
          _focusSearch();
        },
      },
      child: ScaffoldPage(
        header: PageHeader(
          title: const Text('Point of Sale'),
          commandBar: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _shiftChip(),
              const SizedBox(width: 8),
              Button(
                onPressed: _resume,
                child: Text(
                  _heldCount == 0 ? 'Held  (F8)' : 'Held ($_heldCount)  (F8)',
                ),
              ),
              const SizedBox(width: 8),
              Button(
                onPressed: () async {
                  await showReceipts(context, shift: _shift);
                  _focusSearch();
                },
                child: const Text('Receipts'),
              ),
            ],
          ),
        ),
        content: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _productsPanel()),
              const SizedBox(width: 16),
              SizedBox(width: 410, child: _cartPanel()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _shiftChip() {
    if (!_shiftLoaded) return const SizedBox.shrink();
    final open = _shift != null;
    return Button(
      onPressed: _shiftButton,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: open ? const Color(0xFF16A34A) : const Color(0xFFDC2626),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            open
                ? 'Shift open · ${_shift!.openedBy ?? ''} ${DateFormat('h:mm a').format(_shift!.openedAt)}'
                : 'No shift open',
          ),
        ],
      ),
    );
  }

  Widget _productsPanel() {
    final items = _filtered;
    final chips = <(String, String)>[
      ('all', 'All'),
      if (_top.isNotEmpty) ('top', '★ Top sellers'),
      for (final c in _categories)
        if (_products.any((p) => p.categoryId == c.id)) ('cat:${c.id}', c.name),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextBox(
          controller: _search,
          focusNode: _searchFocus,
          autofocus: true,
          placeholder:
              'Scan barcode, or type name / SKU / model  ·  type 5* to set quantity  (F4)',
          style: const TextStyle(fontSize: 16),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          prefix: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.only(left: 12),
                child: Icon(FluentIcons.search, size: 16),
              ),
              if (_pendingQty > 1)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: GestureDetector(
                    onTap: () => setState(() => _pendingQty = 1),
                    child: Pill('×$_pendingQty next', Tone.info),
                  ),
                ),
            ],
          ),
          suffix: _query.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(FluentIcons.clear, size: 12),
                  onPressed: () {
                    _search.clear();
                    setState(() => _query = '');
                    _focusSearch();
                  },
                ),
          onChanged: _onSearchChanged,
          onSubmitted: _onEnter,
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 32,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final (key, label) in chips)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ToggleButton(
                    checked: _filter == key,
                    onChanged: (_) => setState(() => _filter = key),
                    child: Text(label),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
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
                    maxCrossAxisExtent: 240,
                    mainAxisExtent: 124,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10,
                  ),
                  itemCount: items.length,
                  itemBuilder: (_, i) => _ProductTile(
                    product: items[i],
                    inCart: _inCart(items[i]),
                    onTap: () {
                      _add(items[i]);
                      _focusSearch();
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
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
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
                Tooltip(
                  message: 'Hold this sale (F7)',
                  child: IconButton(
                    icon: const Icon(FluentIcons.pause, size: 14),
                    onPressed: _cart.isEmpty ? null : _hold,
                  ),
                ),
                Tooltip(
                  message: 'Clear sale',
                  child: IconButton(
                    icon: const Icon(FluentIcons.delete, size: 14),
                    onPressed: _cart.isEmpty
                        ? null
                        : () async {
                            if (await confirm(
                              context,
                              'Clear this sale?',
                              'All items will be removed.',
                              action: 'Clear',
                            )) {
                              _clearSale();
                            }
                            _focusSearch();
                          },
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: HoverButton(
              onPressed: _chooseCustomer,
              builder: (_, states) => Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: states.isHovered
                      ? const Color(0xFFF4F4F5)
                      : const Color(0xFFFAFAFA),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: kBorder),
                ),
                child: Row(
                  children: [
                    const Icon(FluentIcons.contact, size: 13, color: kMuted),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _customer?.name ?? 'Walk-in customer',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (_customer != null)
                      GestureDetector(
                        onTap: () => setState(() => _customer = null),
                        child: const Icon(
                          FluentIcons.cancel,
                          size: 10,
                          color: kMuted,
                        ),
                      )
                    else
                      const Text(
                        'Choose',
                        style: TextStyle(fontSize: 12, color: kMuted),
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (_shiftLoaded && _shift == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: InfoBar(
                title: const Text('No shift open'),
                content: const Text(
                  'You\'ll be asked for the opening cash at the first sale.',
                ),
                severity: InfoBarSeverity.warning,
                action: Button(
                  onPressed: _shiftButton,
                  child: const Text('Open now'),
                ),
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
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _sumRow('Subtotal', peso.format(_subtotal)),
                Row(
                  children: [
                    const Text(
                      'Sale discount',
                      style: TextStyle(color: kMuted),
                    ),
                    const SizedBox(width: 6),
                    HyperlinkButton(
                      onPressed: _cart.isEmpty ? null : _discount,
                      child: Text(
                        _saleDiscount > 0 ? 'Change (F6)' : 'Add (F6)',
                      ),
                    ),
                    const Spacer(),
                    Text(
                      _saleDiscount > 0
                          ? '−${peso.format(_saleDiscount)}'
                          : '—',
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    const Text('Total', style: TextStyle(fontSize: 16)),
                    const Spacer(),
                    Text(
                      peso.format(_total),
                      style: const TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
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

  Widget _sumRow(String l, String r) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Text(l, style: const TextStyle(color: kMuted)),
        const Spacer(),
        Text(r),
      ],
    ),
  );

  Widget _cartRow(CartLine l) {
    final p = l.product;
    final notes = [
      if (l.priceChanged)
        'price ${peso.format(l.unitPrice)} (list ${peso.format(p.sellPrice)})'
      else
        '${peso.format(l.unitPrice)} each',
      if (l.lineDiscount > 0) '−${peso.format(l.lineDiscount)}',
    ].join(' · ');
    return HoverButton(
      onPressed: () => _editLine(l),
      builder: (_, states) => Container(
        color: states.isHovered ? const Color(0xFFFAFAFA) : null,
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
            const SizedBox(height: 2),
            Row(
              children: [
                Expanded(
                  child: Text(
                    notes,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: l.priceChanged || l.lineDiscount > 0
                          ? const Color(0xFFB45309)
                          : kMuted,
                    ),
                  ),
                ),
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
                  onPressed: _inCart(p) < p.quantity
                      ? () => _setQty(l, l.qty + 1)
                      : null,
                ),
                Tooltip(
                  message: 'Edit price, quantity or discount',
                  child: IconButton(
                    icon: const Icon(FluentIcons.edit, size: 13),
                    onPressed: () => _editLine(l),
                  ),
                ),
              ],
            ),
          ],
        ),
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
          color: disabled && inCart == 0
              ? const Color(0xFFF4F4F5)
              : Colors.white,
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
                          [
                            p.brand,
                            p.compatibility ?? p.sku,
                          ].whereType<String>().join(' · '),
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
