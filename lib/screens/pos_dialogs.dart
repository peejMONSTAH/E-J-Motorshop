import 'dart:convert';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../data/database.dart';
import '../main.dart';
import '../services/approval.dart';
import '../services/labels.dart';
import '../services/receipt.dart';
import '../services/session.dart';
import 'invoices_screen.dart' show showCustomerDialog;
import 'ui.dart';

final _digits = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))];
double _num(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0;
final _time = DateFormat('h:mm a');

/// True when [discount] off [base] goes past what a cashier may give alone.
bool overCashierLimit(double discount, double base) =>
    base > 0 && discount / base * 100 > Session.maxCashierDiscountPct + 0.001;

/// Review the price tier for every item before taking payment.
Future<bool?> chooseCheckoutPrices(
  BuildContext context,
  List<CartLine> cart, {
  double discount = 0,
}) {
  final tiers = [for (final line in cart) line.priceTier];
  double lineTotal(int i) {
    final line = cart[i];
    return (line.product.priceFor(tiers[i]) * line.qty - line.lineDiscount)
        .clamp(0, double.infinity)
        .toDouble();
  }

  return showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => ContentDialog(
        constraints: const BoxConstraints(maxWidth: 620),
        title: const Text('Choose selling or retail'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Choose a price for each item. Prices are automatic.'),
            const SizedBox(height: 16),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    for (var i = 0; i < cart.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${cart[i].product.name} ×${cart[i].qty}',
                              ),
                            ),
                            const SizedBox(width: 12),
                            ComboBox<PriceTier>(
                              key: ValueKey('checkout-price-$i'),
                              value: tiers[i],
                              items: [
                                for (final tier in [
                                  PriceTier.retail,
                                  PriceTier.selling,
                                ])
                                  ComboBoxItem(
                                    value: tier,
                                    child: Text(
                                      '${tier == PriceTier.retail ? 'Retail (+30%)' : 'Selling (+25%)'} ${peso.format(cart[i].product.priceFor(tier))}',
                                    ),
                                  ),
                              ],
                              onChanged: (tier) {
                                if (tier != null) {
                                  setLocal(() => tiers[i] = tier);
                                }
                              },
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Amount due ${peso.format(money((List.generate(cart.length, lineTotal).fold<double>(0, (a, b) => a + b) - discount).clamp(0, double.infinity).toDouble()))}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ],
        ),
        actions: [
          Button(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Back'),
          ),
          FilledButton(
            onPressed: () {
              for (var i = 0; i < cart.length; i++) {
                cart[i].selectPrice(tiers[i]);
              }
              Navigator.pop(ctx, true);
            },
            child: const Text('Continue to payment'),
          ),
        ],
      ),
    ),
  );
}

// ---------------------------------------------------------------- payment

class PaymentResult {
  PaymentResult(this.payments, this.cashTendered, this.customer);
  final List<PaymentLine> payments;
  final double cashTendered;
  final Customer? customer; // set when anything is charged to an account
}

class _SplitRow {
  _SplitRow(this.method, [double? amount])
    : amount = TextEditingController(text: amount?.toStringAsFixed(2) ?? '');
  String method;
  final TextEditingController amount;
  final TextEditingController reference = TextEditingController();
}

const payMethods = {
  'cash': 'Cash',
  'gcash': 'GCash',
  'card': 'Card',
  'account': 'Account',
};

class PaymentDialog extends StatefulWidget {
  const PaymentDialog({
    super.key,
    required this.total,
    required this.items,
    this.customer,
  });
  final double total;
  final int items;
  final Customer? customer;

  @override
  State<PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<PaymentDialog> {
  String _mode = 'cash'; // cash | gcash | card | account | split
  final _cash = TextEditingController();
  final _reference = TextEditingController();
  late Customer? _customer = widget.customer;
  final List<_SplitRow> _rows = [];
  String? _error;

  double get _total => widget.total;

  @override
  void initState() {
    super.initState();
    _rows.addAll([_SplitRow('cash'), _SplitRow('gcash')]);
  }

  // --- split helpers
  double get _splitSum =>
      money(_rows.fold<double>(0, (s, r) => s + _num(r.amount)));
  double get _splitCash => money(
    _rows
        .where((r) => r.method == 'cash')
        .fold<double>(0, (s, r) => s + _num(r.amount)),
  );
  bool get _splitHasAccount =>
      _rows.any((r) => r.method == 'account' && _num(r.amount) > 0);

  double get _tendered {
    if (_mode == 'cash') return _num(_cash);
    if (_mode == 'split')
      return _cash.text.trim().isEmpty ? _splitCash : _num(_cash);
    return 0;
  }

  double get _cashDue =>
      _mode == 'cash' ? _total : (_mode == 'split' ? _splitCash : 0);
  double get _change => money(_tendered - _cashDue);

  String? get _problem {
    switch (_mode) {
      case 'cash':
        if (_cash.text.trim().isEmpty) return null;
        return _tendered + 0.009 < _total
            ? 'Short by ${peso.format(_total - _tendered)}'
            : null;
      case 'account':
        return _customer == null ? 'Choose the customer to charge.' : null;
      case 'split':
        final diff = money(_total - _splitSum);
        if (diff.abs() > 0.009) {
          return diff > 0
              ? '${peso.format(diff)} still to assign'
              : 'Over by ${peso.format(-diff)}';
        }
        if (_splitHasAccount && _customer == null)
          return 'Choose the customer for the account part.';
        if (_splitCash > 0 && _tendered + 0.009 < _splitCash)
          return 'Cash received is less than the cash part.';
        if (_rows.where((r) => _num(r.amount) > 0).length < 2)
          return 'Use at least two methods, or pick one method above.';
        return null;
      default:
        return null;
    }
  }

  bool get _ready {
    if (_problem != null) return false;
    if (_mode == 'cash')
      return _cash.text.trim().isNotEmpty || true; // empty = exact
    return true;
  }

  void _complete() {
    if (!_ready) {
      setState(() => _error = _problem);
      return;
    }
    late List<PaymentLine> pays;
    var tendered = 0.0;
    final ref = _reference.text.trim().isEmpty ? null : _reference.text.trim();
    switch (_mode) {
      case 'cash':
        tendered = _cash.text.trim().isEmpty ? _total : _tendered;
        pays = [PaymentLine('cash', _total)];
      case 'split':
        tendered = _tendered;
        pays = [
          for (final r in _rows)
            if (_num(r.amount) > 0)
              PaymentLine(
                r.method,
                money(_num(r.amount)),
                reference: r.reference.text.trim().isEmpty
                    ? null
                    : r.reference.text.trim(),
              ),
        ];
      default:
        pays = [PaymentLine(_mode, _total, reference: ref)];
    }
    final needsCustomer = pays.any((p) => p.method == 'account');
    Navigator.pop(
      context,
      PaymentResult(
        pays,
        tendered,
        needsCustomer ? _customer : widget.customer,
      ),
    );
  }

  Future<void> _pickCustomer() async {
    final c = await pickCustomer(context, current: _customer);
    if (c != null) setState(() => _customer = c);
  }

  @override
  Widget build(BuildContext context) {
    final problem = _problem;
    return ContentDialog(
      constraints: const BoxConstraints(maxWidth: 600, maxHeight: 760),
      title: Text(
        'Payment · ${widget.items} item${widget.items == 1 ? '' : 's'}',
      ),
      content: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.f9): _complete},
        child: SingleChildScrollView(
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
              const SizedBox(height: 14),
              Row(
                children: [
                  for (final e in {...payMethods, 'split': 'Split'}.entries)
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(
                          right: e.key == 'split' ? 0 : 6,
                        ),
                        child: SizedBox(
                          height: 42,
                          child: ToggleButton(
                            checked: _mode == e.key,
                            onChanged: (_) => setState(() {
                              _mode = e.key;
                              _error = null;
                              _cash.clear();
                            }),
                            child: Text(e.value),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              ..._body(),
              if (_mode == 'account' ||
                  (_mode == 'split' && _splitHasAccount)) ...[
                const SizedBox(height: 12),
                _customerRow(),
              ],
              if ((_error ?? problem) != null &&
                  (_mode != 'cash' || _cash.text.trim().isNotEmpty)) ...[
                const SizedBox(height: 12),
                InfoBar(
                  title: Text(_error ?? problem!),
                  severity: InfoBarSeverity.warning,
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        Button(
          onPressed: () => Navigator.pop(context),
          child: const Text('Back'),
        ),
        FilledButton(
          onPressed: problem == null ? _complete : null,
          child: Text(switch (_mode) {
            'account' => 'Charge to account  (F9)',
            _ => 'Complete sale  (F9)',
          }),
        ),
      ],
    );
  }

  List<Widget> _body() {
    switch (_mode) {
      case 'cash':
        return [
          InfoLabel(
            label: 'Cash received (₱) — leave empty for exact',
            child: TextBox(
              controller: _cash,
              autofocus: true,
              placeholder: _total.toStringAsFixed(2),
              style: const TextStyle(fontSize: 22),
              inputFormatters: _digits,
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _complete(),
            ),
          ),
          const SizedBox(height: 8),
          _quickCash(),
          const SizedBox(height: 12),
          _changeBox(),
        ];
      case 'gcash':
      case 'card':
        return [
          InfoLabel(
            label: '${payMethods[_mode]} reference no. (optional)',
            child: TextBox(
              controller: _reference,
              autofocus: true,
              onSubmitted: (_) => _complete(),
            ),
          ),
        ];
      case 'account':
        return [
          const Text(
            'The full amount is added to the customer\'s balance as an unpaid invoice.',
            style: TextStyle(color: kMuted),
          ),
        ];
      default:
        return _splitBody();
    }
  }

  Widget _quickCash() {
    final suggestions = <double>{
      for (final note in [20, 50, 100, 200, 500, 1000])
        if (note >= _total) note.toDouble(),
      ((_total / 100).ceil() * 100).toDouble(),
      ((_total / 500).ceil() * 500).toDouble(),
      ((_total / 1000).ceil() * 1000).toDouble(),
    }.where((v) => v >= _total).toList()..sort();
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        Button(
          child: const Text('Exact'),
          onPressed: () =>
              setState(() => _cash.text = _total.toStringAsFixed(2)),
        ),
        for (final v in suggestions.take(5))
          Button(
            child: Text(peso.format(v).replaceAll('.00', '')),
            onPressed: () => setState(() => _cash.text = v.toStringAsFixed(0)),
          ),
      ],
    );
  }

  Widget _changeBox() {
    final has = _cash.text.trim().isNotEmpty || _mode == 'split';
    final ok = _change >= -0.009;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: !has
            ? const Color(0xFFF4F4F5)
            : ok
            ? const Color(0xFFDCFCE7)
            : const Color(0xFFFEE2E2),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Text(
            !has || ok ? 'Change' : 'Short by',
            style: const TextStyle(fontSize: 16),
          ),
          const Spacer(),
          Text(
            !has ? peso.format(0) : peso.format(_change.abs()),
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  List<Widget> _splitBody() {
    final remaining = money(_total - _splitSum);
    return [
      for (final r in _rows)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              SizedBox(
                width: 130,
                child: ComboBox<String>(
                  value: r.method,
                  isExpanded: true,
                  items: [
                    for (final e in payMethods.entries)
                      ComboBoxItem(value: e.key, child: Text(e.value)),
                  ],
                  onChanged: (v) => setState(() => r.method = v ?? r.method),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextBox(
                  controller: r.amount,
                  prefix: const Text('  ₱'),
                  placeholder: '0.00',
                  inputFormatters: _digits,
                  onChanged: (_) => setState(() => _error = null),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextBox(
                  controller: r.reference,
                  placeholder: r.method == 'cash' ? '—' : 'Ref. no.',
                  enabled: r.method != 'cash',
                ),
              ),
              Tooltip(
                message: 'Fill with the remaining amount',
                child: IconButton(
                  icon: const Icon(FluentIcons.download, size: 13),
                  onPressed: remaining > 0
                      ? () => setState(
                          () => r.amount.text = money(
                            _num(r.amount) + remaining,
                          ).toStringAsFixed(2),
                        )
                      : null,
                ),
              ),
              IconButton(
                icon: const Icon(FluentIcons.delete, size: 13),
                onPressed: _rows.length > 1
                    ? () => setState(() => _rows.remove(r))
                    : null,
              ),
            ],
          ),
        ),
      Row(
        children: [
          HyperlinkButton(
            child: const Text('+ Add method'),
            onPressed: () => setState(() => _rows.add(_SplitRow('card'))),
          ),
          const Spacer(),
          Text(
            remaining.abs() < 0.01
                ? 'Fully assigned'
                : 'Remaining ${peso.format(remaining)}',
            style: TextStyle(
              fontWeight: FontWeight.w600,
              color: remaining.abs() < 0.01 ? const Color(0xFF15803D) : null,
            ),
          ),
        ],
      ),
      if (_splitCash > 0) ...[
        const SizedBox(height: 12),
        InfoLabel(
          label: 'Cash received for the cash part (₱)',
          child: TextBox(
            controller: _cash,
            placeholder: _splitCash.toStringAsFixed(2),
            inputFormatters: _digits,
            onChanged: (_) => setState(() => _error = null),
          ),
        ),
        const SizedBox(height: 8),
        _changeBox(),
      ],
    ];
  }

  Widget _customerRow() => Row(
    children: [
      const Icon(FluentIcons.contact, size: 14),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          _customer?.name ?? 'No customer chosen',
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: _customer == null ? const Color(0xFFB91C1C) : null,
          ),
        ),
      ),
      Button(
        onPressed: _pickCustomer,
        child: Text(_customer == null ? 'Choose customer' : 'Change'),
      ),
    ],
  );
}

// ---------------------------------------------------------------- customer

/// Pick an existing customer, or create one. Returns null if cancelled.
Future<Customer?> pickCustomer(
  BuildContext context, {
  Customer? current,
}) async {
  final all = await db.watchCustomers().first;
  if (!context.mounted) return null;
  final search = TextEditingController();
  return showDialog<Customer>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        final q = search.text.trim().toLowerCase();
        final hits = all
            .where(
              (c) =>
                  q.isEmpty ||
                  c.name.toLowerCase().contains(q) ||
                  (c.phone ?? '').contains(q),
            )
            .take(50)
            .toList();
        return ContentDialog(
          constraints: const BoxConstraints(maxWidth: 480, maxHeight: 600),
          title: const Text('Customer'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextBox(
                controller: search,
                autofocus: true,
                placeholder: 'Search name or phone',
                onChanged: (_) => setLocal(() {}),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 300,
                child: hits.isEmpty
                    ? const Center(
                        child: Text(
                          'No customers found.',
                          style: TextStyle(color: kMuted),
                        ),
                      )
                    : ListView(
                        children: [
                          for (final c in hits)
                            ListRow(
                              selected: c.id == current?.id,
                              onTap: () => Navigator.pop(ctx, c),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      c.name,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    c.phone ?? '',
                                    style: const TextStyle(color: kMuted),
                                  ),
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
              child: const Text('New customer'),
              onPressed: () async {
                final c = await showCustomerDialog(ctx);
                if (c != null && ctx.mounted) Navigator.pop(ctx, c);
              },
            ),
          ],
        );
      },
    ),
  );
}

// ---------------------------------------------------------------- line edit

/// Edit price type, quantity and discount of one cart line. Returns false if the
/// line should be removed, true if changed, null if cancelled.
Future<bool?> editCartLine(
  BuildContext context,
  CartLine line, {
  int? maxQuantity,
}) async {
  final p = line.product;
  final available = maxQuantity ?? p.quantity;
  final qty = TextEditingController(text: '${line.qty}');
  var tier = line.priceTier;
  final disc = TextEditingController(
    text: line.lineDiscount > 0 ? line.lineDiscount.toStringAsFixed(2) : '',
  );
  var percent = false;
  String? error;

  return showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        final q = int.tryParse(qty.text.trim()) ?? 0;
        final unit = p.priceFor(tier);
        final gross = unit * q;
        final d = percent ? gross * _num(disc) / 100 : _num(disc);
        final total = (gross - d).clamp(0, double.infinity);

        Future<void> save() async {
          if (q <= 0)
            return setLocal(() => error = 'Quantity must be at least 1.');
          if (q > available)
            return setLocal(
              () => error =
                  'Only $available available for this line (including other cart lines).',
            );
          if (unit <= 0) return setLocal(() => error = 'Enter a price.');
          if (d > gross + 0.001)
            return setLocal(
              () => error = 'Discount is more than the line total.',
            );
          if (overCashierLimit(d, unit * q)) {
            final ok = await requireAdmin(
              ctx,
              'Price/discount on ${p.name}: ${peso.format(unit * q)} → ${peso.format(gross - d)}',
            );
            if (ok == null) return;
          }
          line
            ..qty = q
            ..priceTier = tier
            ..unitPrice = money(unit)
            ..lineDiscount = money(d);
          if (ctx.mounted) Navigator.pop(ctx, true);
        }

        return ContentDialog(
          constraints: const BoxConstraints(maxWidth: 460),
          title: Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Retail price ${peso.format(p.retailPrice)} · ${p.quantity} in stock',
                style: const TextStyle(color: kMuted),
              ),
              const SizedBox(height: 12),
              if (error != null) ...[
                InfoBar(title: Text(error!), severity: InfoBarSeverity.error),
                const SizedBox(height: 10),
              ],
              Row(
                children: [
                  Expanded(
                    child: InfoLabel(
                      label: 'Quantity',
                      child: TextBox(
                        controller: qty,
                        autofocus: true,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        onChanged: (_) => setLocal(() => error = null),
                        onSubmitted: (_) => save(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: InfoLabel(
                      label: 'Price type',
                      child: ComboBox<PriceTier>(
                        value: tier,
                        items: [
                          for (final option in [
                            PriceTier.retail,
                            PriceTier.selling,
                          ])
                            ComboBoxItem(
                              value: option,
                              child: Text(
                                '${option == PriceTier.retail ? 'Retail' : 'Selling'} ${peso.format(p.priceFor(option))}',
                              ),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) setLocal(() => tier = value);
                        },
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: InfoLabel(
                      label: percent ? 'Discount (%)' : 'Discount (₱)',
                      child: TextBox(
                        controller: disc,
                        placeholder: '0',
                        inputFormatters: _digits,
                        onChanged: (_) => setLocal(() {}),
                        onSubmitted: (_) => save(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ToggleButton(
                    checked: !percent,
                    onChanged: (_) => setLocal(() => percent = false),
                    child: const Text('₱'),
                  ),
                  const SizedBox(width: 4),
                  ToggleButton(
                    checked: percent,
                    onChanged: (_) => setLocal(() => percent = true),
                    child: const Text('%'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  const Text('Line total', style: TextStyle(fontSize: 16)),
                  const Spacer(),
                  Text(
                    peso.format(total),
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              if (!Session.isAdmin)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Lower prices or discounts over ${Session.maxCashierDiscountPct.toStringAsFixed(0)}% need an admin PIN.',
                    style: const TextStyle(fontSize: 12, color: kMuted),
                  ),
                ),
            ],
          ),
          actions: [
            Button(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Remove item'),
            ),
            Button(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(onPressed: save, child: const Text('Apply')),
          ],
        );
      },
    ),
  );
}

// ---------------------------------------------------------------- sale discount

/// Whole-sale discount in pesos. Returns null if cancelled.
Future<double?> askSaleDiscount(
  BuildContext context,
  double subtotal,
  double current,
) async {
  final ctrl = TextEditingController(
    text: current > 0 ? current.toStringAsFixed(2) : '',
  );
  var percent = false;
  return showDialog<double>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        final raw = _num(ctrl);
        final amount = money(
          (percent ? subtotal * raw / 100 : raw).clamp(0, subtotal).toDouble(),
        );
        Future<void> apply() async {
          if (overCashierLimit(amount, subtotal)) {
            final ok = await requireAdmin(
              ctx,
              'Sale discount ${peso.format(amount)} on ${peso.format(subtotal)}',
            );
            if (ok == null) return;
          }
          if (ctx.mounted) Navigator.pop(ctx, amount);
        }

        return ContentDialog(
          constraints: const BoxConstraints(maxWidth: 420),
          title: const Text('Discount on whole sale'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: InfoLabel(
                      label: percent ? 'Percent off' : 'Pesos off',
                      child: TextBox(
                        controller: ctrl,
                        autofocus: true,
                        inputFormatters: _digits,
                        onChanged: (_) => setLocal(() {}),
                        onSubmitted: (_) => apply(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ToggleButton(
                    checked: !percent,
                    onChanged: (_) => setLocal(() => percent = false),
                    child: const Text('₱'),
                  ),
                  const SizedBox(width: 4),
                  ToggleButton(
                    checked: percent,
                    onChanged: (_) => setLocal(() => percent = true),
                    child: const Text('%'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                children: [
                  for (final pct in [5, 10, 15, 20])
                    Button(
                      child: Text('$pct%'),
                      onPressed: () => setLocal(() {
                        percent = true;
                        ctrl.text = '$pct';
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Discount ${peso.format(amount)} · new total ${peso.format(subtotal - amount)}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ],
          ),
          actions: [
            Button(
              onPressed: () => Navigator.pop(ctx, 0.0),
              child: const Text('No discount'),
            ),
            Button(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(onPressed: apply, child: const Text('Apply')),
          ],
        );
      },
    ),
  );
}

// ---------------------------------------------------------------- held sales

/// Old held sales have no sale discount. Clamp after rebuilding current stock.
double heldSaleDiscount(HeldSale h, double subtotal) {
  final data = jsonDecode(h.data) as Map<String, dynamic>;
  final value = (data['discount'] as num?)?.toDouble() ?? 0;
  return money(value.clamp(0, subtotal).toDouble());
}

Future<String?> askHoldLabel(BuildContext context, String suggestion) {
  final ctrl = TextEditingController(text: suggestion);
  return showDialog<String>(
    context: context,
    builder: (ctx) => ContentDialog(
      title: const Text('Hold this sale'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Give it a name you will recognise, e.g. the customer or their motorcycle.',
            style: TextStyle(color: kMuted),
          ),
          const SizedBox(height: 10),
          TextBox(
            controller: ctrl,
            autofocus: true,
            onSubmitted: (v) =>
                Navigator.pop(ctx, v.trim().isEmpty ? suggestion : v.trim()),
          ),
        ],
      ),
      actions: [
        Button(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(
            ctx,
            ctrl.text.trim().isEmpty ? suggestion : ctrl.text.trim(),
          ),
          child: const Text('Hold'),
        ),
      ],
    ),
  );
}

/// Lines of a held sale, rebuilt against current products and stock.
/// Returns the cart, the customer name and messages about anything that changed.
(List<CartLine>, String?, List<String>) restoreHeld(
  HeldSale h,
  List<Product> products,
) {
  final data = jsonDecode(h.data) as Map<String, dynamic>;
  final byId = {for (final p in products) p.id: p};
  final cart = <CartLine>[];
  final notes = <String>[];
  for (final raw in (data['lines'] as List).cast<Map<String, dynamic>>()) {
    final p = byId[raw['productId'] as int];
    if (p == null) {
      notes.add('An item is no longer sold and was left out.');
      continue;
    }
    var q = raw['qty'] as int;
    final used = cart
        .where((l) => l.product.id == p.id)
        .fold<int>(0, (sum, l) => sum + l.qty);
    final available = p.quantity > used ? p.quantity - used : 0;
    if (q > available) {
      notes.add('${p.name}: only $available left for this line (was $q).');
      q = available;
    }
    if (q <= 0) continue;
    final line = CartLine(
      p,
      q,
      priceTier: raw['priceTier'] == 'retail'
          ? PriceTier.retail
          : PriceTier.selling,
      lineDiscount: (raw['lineDiscount'] as num).toDouble(),
    );
    line.lineDiscount = money(
      line.lineDiscount.clamp(0, line.gross).toDouble(),
    );
    cart.add(line);
  }
  return (cart, data['customer'] as String?, notes);
}

Future<HeldSale?> showHeldSales(BuildContext context, List<Product> products) {
  return showDialog<HeldSale>(
    context: context,
    builder: (ctx) => ContentDialog(
      constraints: const BoxConstraints(maxWidth: 560, maxHeight: 620),
      title: const Text('Held sales'),
      content: StreamBuilder<List<HeldSale>>(
        stream: db.watchHeldSales(),
        builder: (_, snap) {
          final held = snap.data ?? const <HeldSale>[];
          if (held.isEmpty) {
            return const SizedBox(
              height: 120,
              child: Center(
                child: Text(
                  'Nothing on hold.',
                  style: TextStyle(color: kMuted),
                ),
              ),
            );
          }
          return SizedBox(
            height: 380,
            child: ListView(
              children: [
                for (final h in held)
                  () {
                    final (cart, customer, _) = restoreHeld(h, products);
                    final subtotal = money(
                      cart.fold<double>(0, (s, l) => s + l.total),
                    );
                    final total = money(
                      subtotal - heldSaleDiscount(h, subtotal),
                    );
                    final n = cart.fold<int>(0, (s, l) => s + l.qty);
                    return ListRow(
                      onTap: () => Navigator.pop(ctx, h),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  h.label,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  '$n item${n == 1 ? '' : 's'} · ${_time.format(h.createdAt)}${h.cashier == null ? '' : ' · ${h.cashier}'}${customer == null ? '' : ' · $customer'}',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: kMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            peso.format(total),
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            icon: const Icon(FluentIcons.delete, size: 14),
                            onPressed: () async {
                              if (await confirm(
                                ctx,
                                'Delete "${h.label}"?',
                                'The held sale is discarded. Stock is not affected.',
                                action: 'Delete',
                              )) {
                                await db.deleteHeldSale(h.id);
                              }
                            },
                          ),
                        ],
                      ),
                    );
                  }(),
              ],
            ),
          );
        },
      ),
      actions: [
        Button(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
      ],
    ),
  );
}

// ---------------------------------------------------------------- shift

Future<Shift?> askOpenShift(BuildContext context) async {
  final cash = TextEditingController();
  return showDialog<Shift>(
    context: context,
    builder: (ctx) => ContentDialog(
      constraints: const BoxConstraints(maxWidth: 420),
      title: const Text('Open shift'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Count the cash in the drawer before the first sale.',
            style: TextStyle(color: kMuted),
          ),
          const SizedBox(height: 12),
          InfoLabel(
            label: 'Opening cash (₱)',
            child: TextBox(
              controller: cash,
              autofocus: true,
              placeholder: '0.00',
              inputFormatters: _digits,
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
          child: const Text('Open shift'),
          onPressed: () async {
            try {
              final s = await db.startShift(_num(cash), by: Session.user?.name);
              if (ctx.mounted) Navigator.pop(ctx, s);
            } catch (e) {
              if (ctx.mounted)
                showToast(ctx, '$e', severity: InfoBarSeverity.error);
            }
          },
        ),
      ],
    ),
  );
}

/// Current shift: totals, cash in/out, X report, close with count (Z report).
Future<void> showShiftPanel(BuildContext context, Shift shift) async {
  final note = TextEditingController();
  final amount = TextEditingController();
  final counted = TextEditingController();
  final closeNotes = TextEditingController();
  var future = db.shiftSummary(shift);
  var closing = false;

  await showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        Future<void> move(bool isIn) async {
          final a = _num(amount);
          if (a <= 0 || note.text.trim().isEmpty) {
            showToast(
              ctx,
              'Enter an amount and a reason.',
              severity: InfoBarSeverity.warning,
            );
            return;
          }
          if (!isIn &&
              await requireAdmin(
                    ctx,
                    'Cash out ${peso.format(a)}: ${note.text.trim()}',
                  ) ==
                  null)
            return;
          await db.cashInOut(
            shift.id,
            isIn ? a : -a,
            note.text.trim(),
            by: Session.user?.name,
          );
          amount.clear();
          note.clear();
          setLocal(() => future = db.shiftSummary(shift));
        }

        return ContentDialog(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 780),
          title: Text('Shift #${shift.id}'),
          content: FutureBuilder<ShiftSummary>(
            future: future,
            builder: (_, snap) {
              final s = snap.data;
              if (s == null)
                return const SizedBox(
                  height: 200,
                  child: Center(child: ProgressRing()),
                );
              Widget kv(String k, double v, {bool strong = false}) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Text(
                      k,
                      style: TextStyle(
                        color: strong ? null : kMuted,
                        fontWeight: strong ? FontWeight.w700 : null,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      peso.format(v),
                      style: TextStyle(
                        fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              );
              final diff = money(_num(counted) - s.expectedCash);
              return SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Opened ${DateFormat('MMM d, h:mm a').format(shift.openedAt)} by ${shift.openedBy ?? '—'}',
                      style: const TextStyle(color: kMuted),
                    ),
                    const SizedBox(height: 12),
                    const SectionLabel('Sales this shift'),
                    const SizedBox(height: 4),
                    kv('${s.salesCount} sales', s.salesTotal, strong: true),
                    for (final e in s.byMethod.entries)
                      kv('  ${methodName(e.key)}', e.value),
                    kv('Refunds (${s.refundCount})', -s.refundTotal),
                    if (s.voidCount > 0)
                      Text(
                        '${s.voidCount} voided sale(s)',
                        style: const TextStyle(color: kMuted),
                      ),
                    const SizedBox(height: 12),
                    const SectionLabel('Cash drawer'),
                    const SizedBox(height: 4),
                    kv('Opening cash', shift.openingCash),
                    kv('Cash sales', s.byType['sale'] ?? 0),
                    kv('Invoice collections', s.byType['invoice_payment'] ?? 0),
                    if ((s.byType['refund'] ?? 0) != 0)
                      kv('Cash refunds', s.byType['refund']!),
                    if ((s.byType['void'] ?? 0) != 0)
                      kv('Voids', s.byType['void']!),
                    if ((s.byType['in'] ?? 0) != 0)
                      kv('Cash in', s.byType['in']!),
                    if ((s.byType['out'] ?? 0) != 0)
                      kv('Cash out', s.byType['out']!),
                    kv('Expected in drawer', s.expectedCash, strong: true),
                    const SizedBox(height: 14),
                    if (!closing) ...[
                      const SectionLabel('Cash in / out'),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          SizedBox(
                            width: 120,
                            child: TextBox(
                              controller: amount,
                              placeholder: '₱ amount',
                              inputFormatters: _digits,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextBox(
                              controller: note,
                              placeholder: 'Reason (change fund, merienda...)',
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Button(
                            onPressed: () => move(true),
                            child: const Text('Cash in'),
                          ),
                          const SizedBox(width: 6),
                          Button(
                            onPressed: () => move(false),
                            child: const Text('Cash out'),
                          ),
                        ],
                      ),
                    ] else ...[
                      const SectionLabel('Close shift'),
                      const SizedBox(height: 6),
                      InfoLabel(
                        label: 'Cash counted in the drawer (₱)',
                        child: TextBox(
                          controller: counted,
                          autofocus: true,
                          inputFormatters: _digits,
                          onChanged: (_) => setLocal(() {}),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (counted.text.trim().isNotEmpty)
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: diff.abs() < 0.01
                                ? const Color(0xFFDCFCE7)
                                : const Color(0xFFFEF3C7),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            diff.abs() < 0.01
                                ? 'Balanced'
                                : diff > 0
                                ? 'Over by ${peso.format(diff)}'
                                : 'Short by ${peso.format(-diff)}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      const SizedBox(height: 8),
                      TextBox(
                        controller: closeNotes,
                        placeholder: 'Notes (optional)',
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
          actions: [
            Button(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close window'),
            ),
            Button(
              child: const Text('Print X report'),
              onPressed: () async => printZReport(await db.shiftSummary(shift)),
            ),
            if (!closing)
              FilledButton(
                onPressed: () => setLocal(() => closing = true),
                child: const Text('End shift…'),
              )
            else
              FilledButton(
                child: const Text('Close shift & print'),
                onPressed: () async {
                  if (counted.text.trim().isEmpty) {
                    showToast(
                      ctx,
                      'Count the cash first.',
                      severity: InfoBarSeverity.warning,
                    );
                    return;
                  }
                  final closed = await db.closeShift(
                    shift,
                    _num(counted),
                    notes: closeNotes.text.trim().isEmpty
                        ? null
                        : closeNotes.text.trim(),
                    by: Session.user?.name,
                  );
                  if (ctx.mounted) Navigator.pop(ctx);
                  await printZReport(await db.shiftSummary(closed));
                },
              ),
          ],
        );
      },
    ),
  );
}
