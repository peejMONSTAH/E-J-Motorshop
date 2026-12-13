import 'dart:async';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../data/database.dart';
import '../main.dart';
import '../services/approval.dart';
import '../services/barcode_listener.dart';
import '../services/esc_pos.dart';
import '../services/labels.dart';
import '../services/receipt.dart';
import '../services/session.dart';
import '../services/sale_draft.dart';
import 'pos_dialogs.dart';
import 'receipts_dialog.dart';
import 'ui.dart';

/// Counter flow: (open shift) -> scan / click products -> adjust -> Pay -> receipt.
class PosScreen extends StatefulWidget {
  const PosScreen({super.key});

  @override
  PosScreenState createState() => PosScreenState();
}

class PosScreenState extends State<PosScreen> {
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
  bool _cartActionPending = false;
  SaleDraftStore? _draftStore;
  bool _draftReady = false;
  bool _draftStarted = false;
  bool _draftErrorShown = false;

  bool get hasUnfinishedSale => _cart.isNotEmpty || !_draftReady;
  bool get saleBusy => _busy || _cartActionPending;

  SaleDraft? _snapshot() => _draftStore?.snapshot(
    _cart,
    customer: _customer,
    discount: _saleDiscount,
  );

  void _saveDraft() {
    if (!mounted || !_draftReady || _draftStore == null) return;
    _draftStore!.save(_snapshot());
    unawaited(
      _draftStore!.flush().catchError((Object e) {
        if (mounted && !_draftErrorShown) {
          _draftErrorShown = true;
          showToast(
            context,
            '$e. Keep the POS open and try again.',
            severity: InfoBarSeverity.error,
          );
        }
      }),
    );
  }

  Future<bool> confirmLeave(String action) async {
    if (saleBusy) {
      showToast(
        context,
        'Finish or cancel the current sale action first.',
        severity: InfoBarSeverity.warning,
      );
      return false;
    }
    // An unreadable saved draft remains untouched if the user exits.
    if (!_draftReady) return true;
    _cartActionPending = true;
    try {
      if (_cart.isNotEmpty) {
        final leave = await showDialog<bool>(
          context: context,
          builder: (ctx) => ContentDialog(
            title: const Text('Unfinished sale'),
            content: const Text(
              'Save this sale as a recovery draft before leaving? It will be offered when you next sign in at this station.',
            ),
            actions: [
              Button(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Keep editing'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text('Save draft and $action'),
              ),
            ],
          ),
        );
        if (leave != true || !mounted) return false;
      }
      _saveDraft();
      await _draftStore?.flush();
      return true;
    } catch (e) {
      if (mounted)
        showToast(
          context,
          'Cannot $action until the draft is saved: $e',
          severity: InfoBarSeverity.error,
        );
      return false;
    } finally {
      _cartActionPending = false;
    }
  }

  Future<void> _recoverDraft() async {
    if (_cartActionPending || _draftReady) return;
    _cartActionPending = true;
    try {
      final draft = await _draftStore?.load();
      if (!mounted) return;
      if (draft != null) {
        final restore = await showDialog<bool>(
          context: context,
          builder: (ctx) => ContentDialog(
            title: const Text('Recover unfinished sale?'),
            content: const Text(
              'An unfinished sale was saved for your account at this station. Stock and prices will be checked again.',
            ),
            actions: [
              Button(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Discard draft'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Restore sale'),
              ),
            ],
          ),
        );
        if (!mounted || restore == null) return;
        if (restore) {
          final held = draft.asHeldSale;
          final (cart, name, notes) = restoreHeld(held, _products);
          final savedLines = draft.data['lines'] as List;
          for (final line in cart) {
            final saved = savedLines
                .where(
                  (raw) =>
                      raw['productId'] == line.product.id &&
                      raw['priceTier'] == line.priceTier.name,
                )
                .firstOrNull;
            if (saved != null &&
                saved['unitPrice'] is num &&
                ((saved['unitPrice'] as num).toDouble() - line.unitPrice)
                        .abs() >
                    0.004) {
              notes.add(
                '${line.product.name}: updated to the current ${line.priceTier.name} price.',
              );
            }
          }
          final customers = await db.watchCustomers().first;
          if (!mounted) return;
          final customer = customers
              .where(
                (c) => draft.customerId != null
                    ? c.id == draft.customerId
                    : c.name == name,
              )
              .firstOrNull;
          setState(() {
            _cart.addAll(cart);
            _customer = customer;
            _saleDiscount = heldSaleDiscount(held, _subtotal);
            _draftReady = true;
          });
          _saveDraft();
          if (notes.isNotEmpty)
            showToast(
              context,
              notes.join(' '),
              severity: InfoBarSeverity.warning,
            );
        } else {
          _draftStore!.save(null);
          await _draftStore!.flush();
          if (mounted) setState(() => _draftReady = true);
        }
      } else {
        setState(() => _draftReady = true);
      }
    } catch (e) {
      if (!mounted) return;
      final discard = await confirm(
        context,
        'Saved sale could not be read',
        'Your saved sale has been preserved. Retry recovery, or explicitly discard it to start a new sale.\n$e',
        action: 'Discard saved draft',
      );
      if (discard && mounted) {
        try {
          _draftStore!.save(null);
          await _draftStore!.flush();
          if (mounted) setState(() => _draftReady = true);
        } catch (e) {
          if (mounted)
            showToast(
              context,
              'Could not discard draft: $e',
              severity: InfoBarSeverity.error,
            );
        }
      }
    } finally {
      _cartActionPending = false;
    }
  }

  double get _subtotal => money(_cart.fold<double>(0, (s, l) => s + l.total));
  double get _total => money(_subtotal - _saleDiscount.clamp(0, _subtotal));
  int get _itemCount => _cart.fold(0, (s, l) => s + l.qty);
  String? get _me => Session.user?.name;

  @override
  void initState() {
    super.initState();
    final userId = Session.user?.id;
    if (userId != null) {
      _draftStore = SaleDraftStore(
        db,
        userId: userId,
        station: Session.stationName,
      );
    } else {
      _draftReady = true;
    }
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
        if (!_draftStarted) {
          _draftStarted = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(_recoverDraft());
          });
        } else if (!_busy && !_cartActionPending) {
          _clampSaleDiscount();
          _saveDraft();
        }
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

  void _focusSearch() {
    if (mounted) _searchFocus.requestFocus();
  }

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
    if (_busy || _cartActionPending || !_draftReady) return;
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
                l.product.id == p.id &&
                l.priceTier == PriceTier.retail &&
                !l.priceChanged &&
                l.lineDiscount == 0,
          )
          .firstOrNull;
      if (line != null) {
        line.qty += n;
        _cart
          ..remove(line)
          ..insert(0, line); // most recent on top
      } else {
        _cart.insert(0, CartLine(p, n, priceTier: PriceTier.retail));
      }
      _pendingQty = 1;
    });
    _saveDraft();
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

  Future<void> _runCartAction(Future<void> Function() action) async {
    if (_busy || _cartActionPending || !_draftReady) return;
    _cartActionPending = true;
    try {
      await action();
    } finally {
      _cartActionPending = false;
      _saveDraft();
    }
  }

  Future<void> _editLine(CartLine l) => _runCartAction(() => _editCartLine(l));

  Future<void> _editCartLine(CartLine l) async {
    if (_busy) return;
    final r = await editCartLine(
      context,
      l,
      maxQuantity: l.product.quantity - (_inCart(l.product) - l.qty),
    );
    if (!mounted || _busy) return;
    if (r == false) setState(() => _cart.remove(l));
    if (r == true) setState(() {});
    _clampSaleDiscount();
    _focusSearch();
  }

  void _clampSaleDiscount() {
    if (_saleDiscount > _subtotal) setState(() => _saleDiscount = _subtotal);
  }

  void _setQty(CartLine l, int q) {
    if (_busy || _cartActionPending || !_draftReady) return;
    setState(() {
      if (q <= 0) {
        _cart.remove(l);
      } else if (q + _inCart(l.product) - l.qty <= l.product.quantity) {
        l.qty = q;
        if (l.lineDiscount > l.gross) l.lineDiscount = l.gross;
      }
    });
    _clampSaleDiscount();
    _saveDraft();
  }

  Future<void> _discount() => _runCartAction(_discountSale);

  Future<void> _discountSale() async {
    if (_cart.isEmpty || _busy) return;
    final d = await askSaleDiscount(context, _subtotal, _saleDiscount);
    if (d != null && mounted && !_busy) setState(() => _saleDiscount = d);
    _focusSearch();
  }

  Future<void> _chooseCustomer() => _runCartAction(_chooseSaleCustomer);

  Future<void> _chooseSaleCustomer() async {
    if (_busy) return;
    final c = await pickCustomer(context, current: _customer);
    if (c != null && mounted && !_busy) setState(() => _customer = c);
    _focusSearch();
  }

  void _clearSale({bool afterCheckout = false, bool persist = true}) {
    if (!mounted || (_busy && !afterCheckout)) return;
    setState(() {
      _cart.clear();
      _saleDiscount = 0;
      _customer = null;
      _pendingQty = 1;
    });
    if (persist) _saveDraft();
  }

  Future<void> _clearSaleShortcut() => _runCartAction(_clearSaleConfirmed);

  Future<void> _clearSaleConfirmed() async {
    if (_cart.isEmpty || _busy) return;
    final ok = await confirm(
      context,
      'Clear this sale?',
      'All items will be removed.',
      action: 'Clear',
    );
    if (ok && mounted) {
      _clearSale();
      _focusSearch();
    }
  }

  Future<void> _openReceiptsShortcut() async {
    await showReceipts(context, shift: _shift);
    _focusSearch();
  }

  void _onEscape() {
    _search.clear();
    setState(() {
      _query = '';
      _pendingQty = 1;
    });
    _focusSearch();
  }

  Future<void> _hold() => _runCartAction(_holdSale);

  Future<void> _holdSale() async {
    if (_cart.isEmpty || _busy) return;
    final label = await askHoldLabel(
      context,
      _customer?.name ?? 'Sale ${DateFormat('h:mm a').format(DateTime.now())}',
    );
    if (label == null || !mounted || _busy) return;
    _saveDraft();
    try {
      await _draftStore?.flush();
      await db.transaction(() async {
        await db.holdSale(
          label,
          _cart,
          cashier: _me,
          customer: _customer?.name,
          discount: _saleDiscount,
        );
        await _draftStore?.writeInTransaction(null);
      });
      _draftStore?.acceptCommitted(null);
    } catch (e) {
      if (mounted)
        showToast(
          context,
          'Could not hold sale: $e',
          severity: InfoBarSeverity.error,
        );
      return;
    }
    _clearSale(persist: false);
    if (mounted) showToast(context, 'Sale held as "$label"');
    _focusSearch();
  }

  Future<void> _resume() => _runCartAction(_resumeSale);

  Future<void> _resumeSale() async {
    if (_busy) return;
    final h = await showHeldSales(context, _products);
    if (h == null || !mounted || _busy) return;
    if (_cart.isNotEmpty) {
      final swap = await confirm(
        context,
        'Hold the current sale first?',
        'The sale on screen will be put on hold so you can resume "${h.label}".',
        action: 'Hold and resume',
      );
      if (!swap || !mounted || _busy) return;
    }
    final (cart, customerName, notes) = restoreHeld(h, _products);
    Customer? customer;
    if (customerName != null) {
      customer = (await db.watchCustomers().first)
          .where((c) => c.name == customerName)
          .firstOrNull;
    }
    final subtotal = money(cart.fold<double>(0, (s, l) => s + l.total));
    final discount = heldSaleDiscount(h, subtotal);
    final nextDraft = _draftStore?.snapshot(
      cart,
      customer: customer,
      discount: discount,
    );
    _saveDraft();
    try {
      await _draftStore?.flush();
      await db.transaction(() async {
        final current = await (db.select(
          db.heldSales,
        )..where((t) => t.id.equals(h.id))).getSingleOrNull();
        if (current == null)
          throw StateError('This held sale has already been resumed.');
        if (_cart.isNotEmpty) {
          await db.holdSale(
            _customer?.name ??
                'Sale ${DateFormat('h:mm a').format(DateTime.now())}',
            _cart,
            cashier: _me,
            customer: _customer?.name,
            discount: _saleDiscount,
          );
        }
        await db.deleteHeldSale(h.id);
        await _draftStore?.writeInTransaction(nextDraft);
      });
      _draftStore?.acceptCommitted(nextDraft);
    } catch (e) {
      if (mounted)
        showToast(
          context,
          'Could not resume sale: $e',
          severity: InfoBarSeverity.error,
        );
      return;
    }
    if (!mounted || _busy) return;
    setState(() {
      _cart
        ..clear()
        ..addAll(cart);
      _saleDiscount = discount;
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
    if (s != null && mounted) setState(() => _shift = s);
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
    if (_cart.isEmpty || _busy || _cartActionPending || !_draftReady) return;
    setState(() => _busy = true);
    try {
      await _takePayment();
    } finally {
      if (mounted) setState(() => _busy = false);
      _saveDraft();
      _focusSearch();
    }
  }

  Future<void> _takePayment() async {
    final pricesConfirmed = await chooseCheckoutPrices(
      context,
      _cart,
      discount: _saleDiscount,
    );
    if (pricesConfirmed != true || !mounted) return;
    setState(() {});
    _clampSaleDiscount();
    _saveDraft();
    // The product stream and cart use mutable lines. Freeze the approved sale
    // before awaiting approval, payment and the database transaction.
    final checkoutCart = [
      for (final line in _cart)
        CartLine(
          line.product,
          line.qty,
          unitPrice: line.unitPrice,
          priceTier: line.priceTier,
          lineDiscount: line.lineDiscount,
        ),
    ];
    final checkoutDiscount = _saleDiscount;
    final checkoutTotal = money(
      checkoutCart.fold<double>(0, (s, l) => s + l.total) - checkoutDiscount,
    );
    final checkoutItems = checkoutCart.fold<int>(0, (s, l) => s + l.qty);
    final lineDiscounts = money(
      checkoutCart.fold<double>(0, (s, l) => s + l.lineDiscount),
    );
    var discountApproved = Session.isAdmin;
    if (!discountApproved &&
        combinedDiscountPct(checkoutCart, checkoutDiscount) >
            Session.maxCashierDiscountPct + 0.001) {
      final approver = await requireAdmin(
        context,
        'Combined item and sale discounts '
        '${combinedDiscountPct(checkoutCart, checkoutDiscount).toStringAsFixed(2)}% '
        '(cashier limit ${Session.maxCashierDiscountPct.toStringAsFixed(2)}%)',
      );
      if (approver == null || !mounted) return;
      discountApproved = true;
    }
    final shift = await _ensureShift();
    if (shift == null || !mounted) return;
    final result = await showDialog<PaymentResult>(
      context: context,
      builder: (_) => PaymentDialog(
        total: checkoutTotal,
        items: checkoutItems,
        customer: _customer,
      ),
    );
    if (result == null || !mounted) return _focusSearch();
    try {
      final customer = result.customer ?? _customer;
      _saveDraft();
      await _draftStore?.flush();
      final sale = await db.transaction(() async {
        final committed = await db.checkout(
          cart: checkoutCart,
          discount: checkoutDiscount,
          payments: result.payments,
          cashTendered: result.cashTendered,
          customerName: customer?.name,
          customerId: customer?.id,
          cashier: _me,
          shiftId: shift.id,
          maxDiscountPct: Session.maxCashierDiscountPct,
          discountApproved: discountApproved,
        );
        await _draftStore?.writeInTransaction(null);
        return committed;
      });
      _draftStore?.acceptCommitted(null);
      // Clear immediately after commit, even if a later audit/print fails.
      _clearSale(afterCheckout: true, persist: false);
      if (lineDiscounts > 0 ||
          checkoutDiscount > 0 ||
          checkoutCart.any((l) => l.priceChanged)) {
        await db.audit(
          _me,
          'Discounted sale',
          'Receipt ${sale.receiptNo}: line discounts ${lineDiscounts.toStringAsFixed(2)}, sale discount ${checkoutDiscount.toStringAsFixed(2)}',
        );
      }
      if (!mounted) return;
      _loadTop();
      if (Session.autoPrintReceipt) {
        unawaited(printReceipt(db, sale, direct: true));
      } else if (Session.kickDrawerOnSale &&
          Session.isEscPosPrinter &&
          Session.printerIp.isNotEmpty) {
        unawaited(
          EscPosPrinter.kickCashDrawer(
            host: Session.printerIp,
            port: Session.printerPort,
          ),
        );
      }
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
    return BarcodeScannerScope(
      onScan: (code) {
        if (!_busy && !_cartActionPending) {
          _onEnter(code);
        }
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.f1): _focusSearch,
          const SingleActivator(LogicalKeyboardKey.f2): _chooseCustomer,
          const SingleActivator(LogicalKeyboardKey.f3): _discount,
          const SingleActivator(LogicalKeyboardKey.f4): _clearSaleShortcut,
          const SingleActivator(LogicalKeyboardKey.f6): _discount,
          const SingleActivator(LogicalKeyboardKey.f7): _hold,
          const SingleActivator(LogicalKeyboardKey.f8): _resume,
          const SingleActivator(LogicalKeyboardKey.f9): _pay,
          const SingleActivator(LogicalKeyboardKey.f10): _shiftButton,
          const SingleActivator(LogicalKeyboardKey.f12): _openReceiptsShortcut,
          const SingleActivator(LogicalKeyboardKey.escape): _onEscape,
        },
        child: ScaffoldPage(
          header: PageHeader(
            title: const Text(
              'Point of Sale',
              style: TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.w600,
                color: kInk,
                letterSpacing: -1,
              ),
            ),
            commandBar: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!_draftReady) ...[
                    Button(
                      onPressed: _recoverDraft,
                      child: const Text('Recover draft'),
                    ),
                    const SizedBox(width: 8),
                  ],
                  _shiftChip(),
                  const SizedBox(width: 8),
                  Button(
                    onPressed: _resume,
                    child: Text(
                      _heldCount == 0
                          ? 'Held  (F8)'
                          : 'Held ($_heldCount)  (F8)',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Button(
                    onPressed: _openReceiptsShortcut,
                    child: const Text('Receipts  (F12)'),
                  ),
                ],
              ),
            ),
          ),
          content: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final cartWidth = (constraints.maxWidth * 0.32).clamp(
                        350.0,
                        420.0,
                      );
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: _productsPanel()),
                          const SizedBox(width: 16),
                          SizedBox(width: cartWidth, child: _cartPanel()),
                        ],
                      );
                    },
                  ),
                ),
                const SizedBox(height: 8),
                _shortcutsHelperBar(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _shortcutsHelperBar() {
    Widget badge(String key, String label) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: const Color(0xFFE5E6E2),
          borderRadius: BorderRadius.circular(7),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              key,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: kInk,
              ),
            ),
            const SizedBox(width: 4),
            Text(label, style: const TextStyle(fontSize: 11, color: kMuted)),
          ],
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          badge('F1', 'Search'),
          const SizedBox(width: 6),
          badge('F2', 'Customer'),
          const SizedBox(width: 6),
          badge('F3', 'Discount'),
          const SizedBox(width: 6),
          badge('F4', 'Clear'),
          const SizedBox(width: 6),
          badge('F7', 'Hold'),
          const SizedBox(width: 6),
          badge('F8', 'Resume'),
          const SizedBox(width: 6),
          badge('F9', 'Pay'),
          const SizedBox(width: 6),
          badge('F10', 'Shift'),
          const SizedBox(width: 6),
          badge('F12', 'Receipts'),
          const SizedBox(width: 6),
          badge('Esc', 'Reset'),
        ],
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
              'Scan barcode, or type name / SKU / model  ·  type 5* to set quantity  (F1)',
          style: const TextStyle(fontSize: 16),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          decoration: WidgetStateProperty.resolveWith(
            (states) => BoxDecoration(
              color: kSurface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: states.isFocused ? kInk : const Color(0xFFDCDDDA),
              ),
            ),
          ),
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
                    child: Pill('×$_pendingQty next', Tone.neutral),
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
        const SizedBox(height: 14),
        SizedBox(
          height: 38,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final (key, label) in chips)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Button(
                    onPressed: () => setState(() => _filter = key),
                    style: ButtonStyle(
                      padding: const WidgetStatePropertyAll(
                        EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                      ),
                      backgroundColor: WidgetStateProperty.resolveWith(
                        (states) => _filter == key
                            ? kInk
                            : states.isHovered
                            ? const Color(0xFFDDDEDA)
                            : const Color(0xFFE5E6E2),
                      ),
                      foregroundColor: WidgetStatePropertyAll(
                        _filter == key ? Colors.white : kInk,
                      ),
                      shape: WidgetStatePropertyAll(
                        RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                      ),
                    ),
                    child: Semantics(
                      selected: _filter == key,
                      child: Text(label),
                    ),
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
                    maxCrossAxisExtent: 290,
                    mainAxisExtent: 184,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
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
            padding: const EdgeInsets.fromLTRB(20, 18, 12, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Current sale',
                    overflow: TextOverflow.ellipsis,
                    style: FluentTheme.of(context).typography.subtitle
                        ?.copyWith(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.4,
                        ),
                  ),
                ),
                const SizedBox(width: 8),
                if (_itemCount > 0)
                  Pill(
                    '$_itemCount item${_itemCount == 1 ? '' : 's'}',
                    Tone.neutral,
                  ),
                const SizedBox(width: 8),
                Tooltip(
                  message: 'Hold this sale (F7)',
                  child: IconButton(
                    icon: const Icon(FluentIcons.pause, size: 14),
                    onPressed: _cart.isEmpty ? null : _hold,
                  ),
                ),
                Tooltip(
                  message: 'Clear sale  (F4)',
                  child: IconButton(
                    icon: const Icon(FluentIcons.delete, size: 14),
                    onPressed: _cart.isEmpty ? null : _clearSaleShortcut,
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: HoverButton(
              onPressed: _chooseCustomer,
              builder: (_, states) => Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: states.isHovered
                      ? const Color(0xFFE4E5E1)
                      : const Color(0xFFF1F2EF),
                  borderRadius: BorderRadius.circular(14),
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
                        onTap: () {
                          if (_busy || _cartActionPending || !_draftReady)
                            return;
                          setState(() => _customer = null);
                          _saveDraft();
                        },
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
                    child: SingleChildScrollView(
                      padding: EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            FluentIcons.shopping_cart,
                            size: 38,
                            color: kMuted,
                          ),
                          SizedBox(height: 18),
                          Text(
                            'Ready for your next customer',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              color: kInk,
                            ),
                          ),
                          SizedBox(height: 8),
                          Text(
                            'Scan an item or click a product\non the left to start.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: kMuted, height: 1.5),
                          ),
                        ],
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
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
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
                    const SizedBox(width: 4),
                    HyperlinkButton(
                      style: const ButtonStyle(
                        padding: WidgetStatePropertyAll(
                          EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                        ),
                      ),
                      onPressed: _cart.isEmpty ? null : _discount,
                      child: Text(
                        _saleDiscount > 0 ? 'Change (F3)' : 'Add (F3)',
                        style: const TextStyle(fontSize: 12),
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
                        fontSize: 34,
                        fontWeight: FontWeight.w600,
                        color: kInk,
                        letterSpacing: -1,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 56,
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
        Text(
          r,
          style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
        ),
      ],
    ),
  );

  Widget _cartRow(CartLine l) {
    final p = l.product;
    final notes = [
      if (l.priceChanged)
        'price ${peso.format(l.unitPrice)} (list ${peso.format(p.sellPrice)})'
      else
        '${l.priceTier == PriceTier.retail ? 'Retail' : 'Selling'} ${peso.format(l.unitPrice)} each',
      if (l.lineDiscount > 0) '−${peso.format(l.lineDiscount)}',
    ].join(' · ');
    return HoverButton(
      onPressed: () => _editLine(l),
      builder: (_, states) => Container(
        color: states.isHovered ? const Color(0xFFF1F2EF) : null,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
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
                  message: 'Edit price type, quantity or discount',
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
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: disabled && inCart == 0
              ? const Color(0xFFE2E3DF)
              : states.isHovered
              ? const Color(0xFFF9FAF7)
              : kSurface,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: inCart > 0
                ? kInk
                : states.isHovered && !disabled
                ? const Color(0xFF91948E)
                : Colors.white,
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
                  ProductImage(path: p.imagePath, width: 60, height: 60),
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
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: kInk,
                            height: 1.25,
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
                          style: const TextStyle(fontSize: 12, color: kMuted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const Spacer(),
              const Text(
                'Retail',
                style: TextStyle(fontSize: 11, color: kMuted),
              ),
              const SizedBox(height: 3),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      peso.format(p.retailPrice),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 22,
                        color: kInk,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.6,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (inCart > 0)
                    Pill('×$inCart', Tone.neutral)
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: p.quantity <= 0
                            ? const Color(0xFFFDECEC)
                            : p.quantity <= p.reorderLevel
                            ? const Color(0xFFEEE9DF)
                            : const Color(0xFFF0F1ED),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        p.quantity <= 0 ? 'Out' : '${p.quantity} left',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: p.quantity <= 0
                              ? const Color(0xFFB91C1C)
                              : p.quantity <= p.reorderLevel
                              ? const Color(0xFF96500C)
                              : kMuted,
                        ),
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
