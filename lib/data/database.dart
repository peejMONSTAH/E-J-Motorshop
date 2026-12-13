import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'database.g.dart';

class Categories extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().unique()();
}

class Suppliers extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  TextColumn get contactPerson => text().nullable()();
  TextColumn get phone => text().nullable()();
  TextColumn get email => text().nullable()();
  TextColumn get address => text().nullable()();
  TextColumn get notes => text().nullable()();
}

class Products extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get sku => text().unique()();
  TextColumn get barcode => text().unique()();
  TextColumn get name => text()();
  TextColumn get brand => text().nullable()();
  TextColumn get compatibility =>
      text().nullable()(); // e.g. "Honda Click 125, Mio i 125"
  IntColumn get categoryId =>
      integer().nullable().references(Categories, #id)();
  IntColumn get supplierId => integer().nullable().references(Suppliers, #id)();
  TextColumn get unit => text().withDefault(const Constant('pc'))();
  RealColumn get costPrice => real().withDefault(const Constant(0))();
  RealColumn get sellPrice => real().withDefault(const Constant(0))();
  IntColumn get quantity => integer().withDefault(const Constant(0))();
  IntColumn get reorderLevel => integer().withDefault(const Constant(5))();
  TextColumn get location => text().nullable()(); // shelf / bin
  TextColumn get imagePath =>
      text().nullable()(); // file in Documents\Motorshop Images
  BoolColumn get active => boolean().withDefault(const Constant(true))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// Every change to stock is logged here: stock-in, sale, return, adjustment.
class StockMovements extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get productId => integer().references(Products, #id)();
  TextColumn get type => text()(); // in | sale | return | adjust | invoice
  IntColumn get change => integer()(); // +/- quantity
  RealColumn get unitCost => real().nullable()();
  TextColumn get note => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

class Sales extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get receiptNo => text().unique()();
  TextColumn get customerName => text().nullable()();
  RealColumn get subtotal => real()();
  RealColumn get discount => real().withDefault(const Constant(0))();
  RealColumn get total => real()();
  TextColumn get paymentMethod => text()(); // cash | card | gcash
  RealColumn get amountPaid => real()();
  RealColumn get changeGiven => real().withDefault(const Constant(0))();
  TextColumn get cashier => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  // v5
  TextColumn get status =>
      text().withDefault(const Constant('completed'))(); // completed | void
  IntColumn get shiftId => integer().nullable()();
  TextColumn get voidReason => text().nullable()();
  TextColumn get voidedBy => text().nullable()();
  DateTimeColumn get voidedAt => dateTime().nullable()();
}

class SaleItems extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get saleId => integer().references(Sales, #id)();
  IntColumn get productId => integer().references(Products, #id)();
  TextColumn get name => text()(); // copied so old receipts stay correct
  IntColumn get qty => integer()();
  RealColumn get unitPrice =>
      real()(); // price actually charged (after overrides)
  RealColumn get unitCost => real()();
  // v5
  RealColumn get lineDiscount =>
      real().withDefault(const Constant(0))(); // peso amount off this line
  IntColumn get returnedQty => integer().withDefault(const Constant(0))();
}

/// How a sale was paid. Several rows = split payment. Cash rows hold the
/// amount applied to the sale (tendered minus change).
class SalePayments extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get saleId => integer().references(Sales, #id)();
  TextColumn get method => text()(); // cash | gcash | card | account
  RealColumn get amount => real()();
  TextColumn get reference => text().nullable()();
}

/// Parked carts, stored as JSON so they survive a restart.
class HeldSales extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get label => text()();
  TextColumn get data => text()();
  TextColumn get cashier => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

class Refunds extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get refundNo => text().unique()();
  IntColumn get saleId => integer().references(Sales, #id)();
  RealColumn get amount => real()();
  TextColumn get method => text()(); // cash | gcash | card
  TextColumn get reason => text().nullable()();
  TextColumn get byUser => text().nullable()();
  IntColumn get shiftId => integer().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

class RefundItems extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get refundId => integer().references(Refunds, #id)();
  IntColumn get saleItemId => integer().references(SaleItems, #id)();
  IntColumn get productId => integer().references(Products, #id)();
  IntColumn get qty => integer()();
  RealColumn get amount => real()();
}

/// A cashier shift: the cash drawer from opening count to closing count.
class Shifts extends Table {
  IntColumn get id => integer().autoIncrement()();
  DateTimeColumn get openedAt => dateTime().withDefault(currentDateAndTime)();
  TextColumn get openedBy => text().nullable()();
  RealColumn get openingCash => real()();
  DateTimeColumn get closedAt => dateTime().nullable()();
  TextColumn get closedBy => text().nullable()();
  RealColumn get expectedCash => real().nullable()();
  RealColumn get countedCash => real().nullable()();
  TextColumn get notes => text().nullable()();
}

/// Every change to the cash in the drawer during a shift (signed amounts).
class CashMovements extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get shiftId => integer().references(Shifts, #id)();
  TextColumn get type => text()(); // sale | refund | void | in | out
  RealColumn get amount => real()();
  TextColumn get note => text().nullable()();
  TextColumn get byUser => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

class AuditLogs extends Table {
  IntColumn get id => integer().autoIncrement()();
  DateTimeColumn get at => dateTime().withDefault(currentDateAndTime)();
  TextColumn get byUser => text().nullable()();
  TextColumn get action => text()();
  TextColumn get details => text().nullable()();
}

class Customers extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  TextColumn get phone => text().nullable()();
  TextColumn get email => text().nullable()();
  TextColumn get address => text().nullable()();
  TextColumn get tin => text().nullable()();
}

class Invoices extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get invoiceNo => text().unique()();
  IntColumn get customerId => integer().references(Customers, #id)();
  IntColumn get saleId => integer().nullable().references(Sales, #id)();
  DateTimeColumn get issueDate => dateTime()();
  DateTimeColumn get dueDate => dateTime()();
  RealColumn get subtotal => real()();
  RealColumn get discount => real().withDefault(const Constant(0))();
  RealColumn get total => real()(); // VAT inclusive
  RealColumn get vatRate => real().withDefault(const Constant(0))();
  RealColumn get amountPaid => real().withDefault(const Constant(0))();
  TextColumn get status => text()(); // unpaid | partial | paid | void
  TextColumn get notes => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

class InvoiceItems extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get invoiceId => integer().references(Invoices, #id)();
  IntColumn get productId => integer().nullable().references(Products, #id)();
  TextColumn get description => text()();
  IntColumn get qty => integer()();
  RealColumn get unitPrice => real()();
  RealColumn get unitCost => real().withDefault(const Constant(0))();
}

class InvoicePayments extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get invoiceId => integer().references(Invoices, #id)();
  RealColumn get amount => real()();
  TextColumn get method => text()();
  TextColumn get reference => text().nullable()();
  DateTimeColumn get paidAt => dateTime().withDefault(currentDateAndTime)();
}

class PurchaseOrders extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get poNo => text().unique()();
  IntColumn get supplierId => integer().references(Suppliers, #id)();
  TextColumn get status => text()(); // draft | ordered | received | cancelled
  TextColumn get notes => text().nullable()();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get receivedAt => dateTime().nullable()();
}

class PurchaseOrderItems extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get poId => integer().references(PurchaseOrders, #id)();
  IntColumn get productId => integer().references(Products, #id)();
  IntColumn get qty => integer()();
  RealColumn get unitCost => real()();
  IntColumn get receivedQty => integer().withDefault(const Constant(0))();
}

class Users extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().unique()();
  TextColumn get pinHash => text()();
  TextColumn get role => text()(); // admin | cashier
  BoolColumn get active => boolean().withDefault(const Constant(true))();
}

class Settings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();
  @override
  Set<Column> get primaryKey => {key};
}

enum PriceTier { selling, retail }

extension ProductPricing on Product {
  double get retailPrice => money(costPrice * 1.30);
  double priceFor(PriceTier tier) =>
      tier == PriceTier.retail ? retailPrice : sellPrice;
}

class CartLine {
  CartLine(
    this.product,
    this.qty, {
    double? unitPrice,
    this.priceTier = PriceTier.selling,
    this.lineDiscount = 0,
  }) : unitPrice = unitPrice ?? product.priceFor(priceTier);
  Product product;
  int qty;
  double unitPrice;
  PriceTier priceTier;
  void selectPrice(PriceTier tier) {
    priceTier = tier;
    unitPrice = product.priceFor(tier);
    lineDiscount = lineDiscount.clamp(0, gross).toDouble();
  }

  double lineDiscount; // pesos off the whole line
  double get gross => unitPrice * qty;
  double get total => (gross - lineDiscount).clamp(0, double.infinity);
  bool get priceChanged =>
      (unitPrice - product.priceFor(priceTier)).abs() > 0.004;

  Map<String, dynamic> toJson() => {
    'productId': product.id,
    'qty': qty,
    'unitPrice': unitPrice,
    'priceTier': priceTier.name,
    'lineDiscount': lineDiscount,
  };
}

class PaymentLine {
  PaymentLine(this.method, this.amount, {this.reference});
  final String method; // cash | gcash | card | account
  final double amount; // applied to the sale (cash: excludes change)
  final String? reference;
}

/// Totals for one shift, used on screen and on the Z-report.
class ShiftSummary {
  ShiftSummary({
    required this.shift,
    required this.byType,
    required this.byMethod,
    required this.salesCount,
    required this.salesTotal,
    required this.voidCount,
    required this.refundCount,
    required this.refundTotal,
  });
  final Shift shift;
  final Map<String, double>
  byType; // cash movement totals: sale/refund/void/in/out
  final Map<String, double> byMethod; // sale payments: cash/gcash/card/account
  final int salesCount;
  final double salesTotal;
  final int voidCount;
  final int refundCount;
  final double refundTotal;
  double get expectedCash =>
      shift.openingCash + byType.values.fold<double>(0, (a, b) => a + b);
}

/// Rounds to centavos so totals never show 0.30000000004.
double money(double v) => (v * 100).roundToDouble() / 100;

double combinedDiscountPct(List<CartLine> cart, double saleDiscount) {
  final gross = money(cart.fold<double>(0, (s, l) => s + l.gross));
  if (gross <= 0) return 0;
  final net = money(cart.fold<double>(0, (s, l) => s + l.total));
  return (gross - net + saleDiscount.clamp(0, net)) / gross * 100;
}

class DraftLine {
  DraftLine({
    this.product,
    this.priceTier = PriceTier.selling,
    required this.description,
    required this.qty,
    required this.unitPrice,
  });
  Product? product;
  PriceTier priceTier;
  String description;
  int qty;
  double unitPrice;
  double get total => qty * unitPrice;
}

String hashPin(String pin) =>
    sha256.convert(utf8.encode('motorshop:$pin')).toString();

@DriftDatabase(
  tables: [
    Categories,
    Suppliers,
    Products,
    StockMovements,
    Sales,
    SaleItems,
    Customers,
    Invoices,
    InvoiceItems,
    InvoicePayments,
    PurchaseOrders,
    PurchaseOrderItems,
    Users,
    Settings,
    SalePayments,
    HeldSales,
    Refunds,
    RefundItems,
    Shifts,
    CashMovements,
    AuditLogs,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor])
    : super(executor ?? driftDatabase(name: 'motorshop'));

  @override
  int get schemaVersion => 5;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.createTable(sales);
        await m.createTable(saleItems);
      }
      if (from < 4) {
        await m.addColumn(products, products.imagePath);
      }
      if (from < 3) {
        await m.addColumn(suppliers, suppliers.contactPerson);
        await m.addColumn(suppliers, suppliers.email);
        await m.addColumn(suppliers, suppliers.notes);
        // sales was created with all its columns if it didn't exist before v2.
        if (from >= 2) await m.addColumn(sales, sales.cashier);
        for (final t in <TableInfo>[
          customers,
          invoices,
          invoiceItems,
          invoicePayments,
          purchaseOrders,
          purchaseOrderItems,
          users,
          settings,
        ]) {
          await m.createTable(t);
        }
      }
      if (from < 5) {
        if (from >= 2) {
          await m.addColumn(sales, sales.status);
          await m.addColumn(sales, sales.shiftId);
          await m.addColumn(sales, sales.voidReason);
          await m.addColumn(sales, sales.voidedBy);
          await m.addColumn(sales, sales.voidedAt);
          await m.addColumn(saleItems, saleItems.lineDiscount);
          await m.addColumn(saleItems, saleItems.returnedQty);
        }
        for (final t in <TableInfo>[
          salePayments,
          heldSales,
          refunds,
          refundItems,
          shifts,
          cashMovements,
          auditLogs,
        ]) {
          await m.createTable(t);
        }
        // Older sales had one method each; give them a matching payment row.
        await customStatement(
          'INSERT INTO sale_payments (sale_id, method, amount) '
          'SELECT id, payment_method, total FROM sales',
        );
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      // Enforce the fixed markup for every product write, including stock receipts.
      await customStatement(
        '''CREATE TRIGGER IF NOT EXISTS products_fixed_price_insert
        AFTER INSERT ON products BEGIN
          UPDATE products SET sell_price = ROUND(NEW.cost_price * 1.25, 2)
          WHERE id = NEW.id;
        END''',
      );
      await customStatement(
        '''CREATE TRIGGER IF NOT EXISTS products_fixed_price_update
        AFTER UPDATE OF cost_price, sell_price ON products
        WHEN NEW.sell_price != ROUND(NEW.cost_price * 1.25, 2) BEGIN
          UPDATE products SET sell_price = ROUND(NEW.cost_price * 1.25, 2)
          WHERE id = NEW.id;
        END''',
      );
      await customStatement(
        'UPDATE products SET sell_price = ROUND(cost_price * 1.25, 2) '
        'WHERE sell_price != ROUND(cost_price * 1.25, 2)',
      );
      // Recover older partially delivered orders that were incorrectly closed.
      await customStatement('''UPDATE purchase_orders SET
        status = CASE WHEN EXISTS (SELECT 1 FROM purchase_order_items i
          WHERE i.po_id = purchase_orders.id AND i.received_qty > 0)
          THEN 'partially_received' ELSE 'ordered' END,
        received_at = NULL
        WHERE status = 'received' AND EXISTS (
          SELECT 1 FROM purchase_order_items i WHERE i.po_id = purchase_orders.id
          AND i.received_qty < i.qty)''');
      final count = await users.count().getSingle();
      if (count == 0) {
        await into(users).insert(
          UsersCompanion.insert(
            name: 'Admin',
            pinHash: hashPin('1234'),
            role: 'admin',
          ),
        );
      }
    },
  );

  // ---------- settings ----------

  Future<Map<String, String>> allSettings() async => {
    for (final s in await select(settings).get()) s.key: s.value,
  };

  Future<void> saveSettings(Map<String, String> values) => batch((b) {
    for (final e in values.entries) {
      b.insert(
        settings,
        SettingsCompanion.insert(key: e.key, value: e.value),
        mode: InsertMode.insertOrReplace,
      );
    }
  });

  // ---------- users ----------

  Stream<List<User>> watchUsers() => (select(
    users,
  )..orderBy([(u) => OrderingTerm(expression: u.name)])).watch();

  Future<User?> login(int userId, String pin) =>
      (select(users)..where(
            (u) =>
                u.id.equals(userId) &
                u.pinHash.equals(hashPin(pin)) &
                u.active.equals(true),
          ))
          .getSingleOrNull();

  // ---------- products & stock ----------

  Stream<List<Product>> watchProducts({
    String query = '',
    bool lowStockOnly = false,
  }) {
    final q = select(products)..where((p) => p.active.equals(true));
    if (query.isNotEmpty) {
      final like = '%$query%';
      q.where(
        (p) =>
            p.name.like(like) |
            p.sku.like(like) |
            p.barcode.like(like) |
            p.brand.like(like) |
            p.compatibility.like(like),
      );
    }
    if (lowStockOnly) {
      q.where((p) => p.quantity.isSmallerOrEqual(p.reorderLevel));
    }
    q.orderBy([(p) => OrderingTerm(expression: p.name)]);
    return q.watch();
  }

  Future<List<Product>> allProducts() =>
      (select(products)..where((p) => p.active.equals(true))).get();

  Future<Product?> findByBarcode(String code) => (select(
    products,
  )..where((p) => p.barcode.equals(code))).getSingleOrNull();

  Stream<List<Category>> watchCategories() => (select(
    categories,
  )..orderBy([(c) => OrderingTerm(expression: c.name)])).watch();

  Stream<List<StockMovement>> watchMovements(int productId) =>
      (select(stockMovements)
            ..where((m) => m.productId.equals(productId))
            ..orderBy([(m) => OrderingTerm.desc(m.createdAt)]))
          .watch();

  /// Changes stock and logs the movement in one transaction.
  Future<void> moveStock(
    int productId,
    String type,
    int change, {
    double? unitCost,
    String? note,
  }) {
    return transaction(() async {
      await into(stockMovements).insert(
        StockMovementsCompanion.insert(
          productId: productId,
          type: type,
          change: change,
          unitCost: Value(unitCost),
          note: Value(note),
        ),
      );
      await customUpdate(
        'UPDATE products SET quantity = quantity + ? WHERE id = ?',
        variables: [Variable.withInt(change), Variable.withInt(productId)],
        updates: {products},
      );
      if (type == 'in' && unitCost != null) {
        await (update(products)..where((p) => p.id.equals(productId))).write(
          ProductsCompanion(costPrice: Value(unitCost)),
        );
      }
    });
  }

  /// Next internal barcode, e.g. 200000000001 (prefix 2 = in-store code).
  Future<String> nextBarcode() async {
    final row = await customSelect(
      'SELECT MAX(id) AS m FROM products',
    ).getSingle();
    final next = (row.read<int?>('m') ?? 0) + 1;
    return '2${next.toString().padLeft(11, '0')}';
  }

  // ---------- POS ----------

  /// Saves a sale in one transaction: items, payments, stock, cash drawer and
  /// (if part is charged to an account) an unpaid invoice for the customer.
  ///
  /// [payments] must add up to the total. A cash payment's amount is what goes
  /// into the drawer; [cashTendered] is what the customer handed over.
  Future<Sale> checkout({
    required List<CartLine> cart,
    required double discount,
    required List<PaymentLine> payments,
    double cashTendered = 0,
    String? customerName,
    int? customerId,
    String? cashier,
    int? shiftId,
    double? maxDiscountPct,
    bool discountApproved = false,
  }) {
    return transaction(() async {
      if (cart.isEmpty) throw StateError('The cart is empty.');
      if (!discount.isFinite || discount < 0) {
        throw StateError('Enter a valid discount.');
      }
      // A product may appear at both price tiers. Check its combined quantity.
      final requested = <int, int>{};
      for (final l in cart) {
        if (l.qty <= 0 ||
            !l.unitPrice.isFinite ||
            l.unitPrice < 0 ||
            !l.lineDiscount.isFinite ||
            l.lineDiscount < 0 ||
            l.lineDiscount > l.gross + 0.001) {
          throw StateError(
            'Invalid quantity, price or discount for ${l.product.name}.',
          );
        }
        requested.update(l.product.id, (q) => q + l.qty, ifAbsent: () => l.qty);
      }
      final freshProducts = <int, Product>{};
      for (final entry in requested.entries) {
        final p = await (select(
          products,
        )..where((p) => p.id.equals(entry.key))).getSingle();
        if (!p.active || p.quantity < entry.value) {
          throw StateError('Only ${p.quantity} of ${p.name} left in stock.');
        }
        freshProducts[p.id] = p;
      }
      for (final l in cart) {
        final p = freshProducts[l.product.id]!;
        if ((l.unitPrice - p.priceFor(l.priceTier)).abs() > 0.004) {
          throw StateError(
            'The price of ${p.name} changed. Select its selling or retail price again.',
          );
        }
      }
      if (maxDiscountPct != null &&
          !discountApproved &&
          combinedDiscountPct(cart, discount) > maxDiscountPct + 0.001) {
        throw StateError('The combined discount requires admin approval.');
      }
      final subtotal = money(cart.fold<double>(0, (s, l) => s + l.total));
      final disc = money(discount.clamp(0, subtotal).toDouble());
      final total = money(subtotal - disc);
      final paid = money(payments.fold<double>(0, (s, p) => s + p.amount));
      if (payments.any(
        (p) =>
            !p.amount.isFinite ||
            p.amount < 0 ||
            !['cash', 'gcash', 'card', 'account'].contains(p.method),
      )) {
        throw StateError('Invalid payment amount or method.');
      }
      if ((paid - total).abs() > 0.009) {
        throw StateError(
          'Payments (${paid.toStringAsFixed(2)}) do not match the total (${total.toStringAsFixed(2)}).',
        );
      }
      final onAccount = money(
        payments
            .where((p) => p.method == 'account')
            .fold<double>(0, (s, p) => s + p.amount),
      );
      if (onAccount > 0 && customerId == null) {
        throw StateError('Choose a customer to charge to an account.');
      }
      final cashApplied = money(
        payments
            .where((p) => p.method == 'cash')
            .fold<double>(0, (s, p) => s + p.amount),
      );
      if (cashApplied > 0 && cashTendered + 0.009 < cashApplied) {
        throw StateError('Cash received is less than the cash amount due.');
      }
      if (shiftId != null) await _requireOpenShift(shiftId);

      final methods = payments.map((p) => p.method).toSet();
      final receiptNo = await _nextDailyNo(sales, sales.createdAt, '');
      final change = cashApplied > 0 ? money(cashTendered - cashApplied) : 0.0;
      final saleId = await into(sales).insert(
        SalesCompanion.insert(
          receiptNo: receiptNo,
          customerName: Value(customerName),
          subtotal: subtotal,
          discount: Value(disc),
          total: total,
          paymentMethod: methods.length == 1 ? methods.first : 'split',
          amountPaid: money(total - onAccount + change),
          changeGiven: Value(change),
          cashier: Value(cashier),
          shiftId: Value(shiftId),
        ),
      );

      for (final l in cart) {
        await into(saleItems).insert(
          SaleItemsCompanion.insert(
            saleId: saleId,
            productId: l.product.id,
            name: l.product.name,
            qty: l.qty,
            unitPrice: money(l.unitPrice),
            unitCost: freshProducts[l.product.id]!.costPrice,
            lineDiscount: Value(
              money(l.lineDiscount.clamp(0, l.gross).toDouble()),
            ),
          ),
        );
        await moveStock(
          l.product.id,
          'sale',
          -l.qty,
          note: 'Receipt $receiptNo',
        );
      }
      for (final p in payments.where((p) => p.amount > 0)) {
        await into(salePayments).insert(
          SalePaymentsCompanion.insert(
            saleId: saleId,
            method: p.method,
            amount: money(p.amount),
            reference: Value(p.reference),
          ),
        );
      }
      if (cashApplied > 0 && shiftId != null) {
        await _cash(
          shiftId,
          'sale',
          cashApplied,
          'Receipt $receiptNo',
          cashier,
        );
      }

      final sale = await (select(
        sales,
      )..where((s) => s.id.equals(saleId))).getSingle();
      if (onAccount > 0) {
        await _invoiceForSale(
          sale,
          customerId!,
          amountPaid: money(total - onAccount),
          note: 'Charged to account from receipt $receiptNo',
        );
      }
      return sale;
    });
  }

  Future<List<SaleItem>> itemsOf(int saleId) =>
      (select(saleItems)
            ..where((i) => i.saleId.equals(saleId))
            ..orderBy([(i) => OrderingTerm(expression: i.id)]))
          .get();

  Future<List<SalePayment>> paymentsOf(int saleId) =>
      (select(salePayments)..where((p) => p.saleId.equals(saleId))).get();

  Future<List<Refund>> refundsOf(int saleId) =>
      (select(refunds)
            ..where((r) => r.saleId.equals(saleId))
            ..orderBy([(r) => OrderingTerm(expression: r.createdAt)]))
          .get();

  Future<Invoice?> invoiceOfSale(int saleId) =>
      (select(invoices)..where(
            (i) => i.saleId.equals(saleId) & i.status.equals('void').not(),
          ))
          .getSingleOrNull();

  Future<Sale?> saleByReceipt(String receiptNo) => (select(
    sales,
  )..where((s) => s.receiptNo.equals(receiptNo.trim()))).getSingleOrNull();

  /// Completed (not voided) sales made today.
  Stream<List<Sale>> watchTodaySales() {
    final now = DateTime.now();
    return (select(sales)
          ..where(
            (s) =>
                s.createdAt.isBiggerOrEqualValue(
                  DateTime(now.year, now.month, now.day),
                ) &
                s.status.equals('completed'),
          )
          ..orderBy([(s) => OrderingTerm.desc(s.createdAt)]))
        .watch();
  }

  /// All sales (including voided) in a date range, newest first, for the receipts list.
  Stream<List<Sale>> watchSales(DateTime from, DateTime to) =>
      (select(sales)
            ..where(
              (s) =>
                  s.createdAt.isBiggerOrEqualValue(from) &
                  s.createdAt.isSmallerThanValue(to),
            )
            ..orderBy([(s) => OrderingTerm.desc(s.createdAt)]))
          .watch();

  /// What one unit of a sale line actually brought in, after its line
  /// discount and its share of the whole-sale discount.
  static double netUnit(Sale sale, SaleItem i) {
    final lineNet = i.unitPrice * i.qty - i.lineDiscount;
    final orderFactor = sale.subtotal > 0
        ? (1 - sale.discount / sale.subtotal)
        : 1.0;
    return i.qty == 0 ? 0 : lineNet / i.qty * orderFactor;
  }

  /// Allocate centavos cumulatively, including across lines and partial returns.
  static double refundAmount(
    Sale sale,
    List<SaleItem> items,
    SaleItem item,
    int qty,
    double alreadyRefunded,
  ) {
    if (qty <= 0) return 0;
    var before = 0.0;
    for (final i in items.where((i) => i.id < item.id)) {
      before += netUnit(sale, i) * i.qty;
    }
    final entitlement =
        money(before + netUnit(sale, item) * item.qty) - money(before);
    final cumulative = money(entitlement * (item.returnedQty + qty) / item.qty);
    return money(
      (cumulative - alreadyRefunded)
          .clamp(0, (entitlement - alreadyRefunded).clamp(0, double.infinity))
          .toDouble(),
    );
  }

  Future<Map<int, double>> refundedByItem(int saleId) async {
    final totals = <int, double>{};
    for (final refund in await refundsOf(saleId)) {
      for (final item in await refundItemsOf(refund.id)) {
        totals[item.saleItemId] = money(
          (totals[item.saleItemId] ?? 0) + item.amount,
        );
      }
    }
    return totals;
  }

  /// Voids a whole sale: stock goes back, cash leaves the drawer, any account
  /// invoice is voided. Not allowed once part of the sale was refunded.
  Future<void> voidSale(
    Sale sale, {
    required String reason,
    String? by,
    int? shiftId,
  }) {
    return transaction(() async {
      final fresh = await (select(
        sales,
      )..where((s) => s.id.equals(sale.id))).getSingle();
      if (fresh.status == 'void')
        throw StateError('This sale is already void.');
      final items = await itemsOf(sale.id);
      if (items.any((i) => i.returnedQty > 0)) {
        throw StateError(
          'Part of this sale was already returned. Refund the remaining items instead.',
        );
      }
      final cashPaid = money(
        (await paymentsOf(sale.id))
            .where((p) => p.method == 'cash')
            .fold<double>(0, (s, p) => s + p.amount),
      );
      final linkedInvoice = await invoiceOfSale(sale.id);
      final originalPaid = (await paymentsOf(sale.id))
          .where((p) => p.method != 'account')
          .fold<double>(0, (s, p) => s + p.amount);
      if (linkedInvoice != null &&
          linkedInvoice.amountPaid > originalPaid + 0.005) {
        throw StateError(
          'This account sale has later invoice collections. Reverse those payments before voiding it.',
        );
      }
      if (cashPaid > 0 && shiftId == null) {
        throw StateError(
          'Open a shift first: the cash for this sale has to come out of the drawer.',
        );
      }
      for (final i in items) {
        await moveStock(
          i.productId,
          'return',
          i.qty,
          note: 'Void receipt ${sale.receiptNo}',
        );
      }
      await (update(sales)..where((s) => s.id.equals(sale.id))).write(
        SalesCompanion(
          status: const Value('void'),
          voidReason: Value(reason),
          voidedBy: Value(by),
          voidedAt: Value(DateTime.now()),
        ),
      );
      if (cashPaid > 0) {
        await _cash(
          shiftId!,
          'void',
          -cashPaid,
          'Void receipt ${sale.receiptNo}',
          by,
        );
      }
      final inv = linkedInvoice;
      if (inv != null) {
        await (update(invoices)..where((i) => i.id.equals(inv.id))).write(
          const InvoicesCompanion(status: Value('void')),
        );
      }
      await audit(
        by,
        'Void sale',
        'Receipt ${sale.receiptNo} · ${sale.total.toStringAsFixed(2)} · $reason',
      );
    });
  }

  /// Returns items from a sale. [qtyBySaleItem] maps sale item id -> qty returned.
  /// Stock goes back; the refund is paid out by [method].
  Future<Refund> returnItems(
    Sale sale,
    Map<int, int> qtyBySaleItem, {
    required String method,
    String? reason,
    String? by,
    int? shiftId,
  }) {
    return transaction(() async {
      final fresh = await (select(
        sales,
      )..where((s) => s.id.equals(sale.id))).getSingle();
      if (fresh.status == 'void') throw StateError('This sale is void.');
      final linkedInvoice = await invoiceOfSale(sale.id);
      if ((await paymentsOf(
        sale.id,
      )).any((p) => p.method == 'account' && p.amount > 0)) {
        throw StateError(
          'This sale was charged to an account. Adjust or void its invoice in Invoices instead.',
        );
      }
      if (method == 'cash' && shiftId == null) {
        throw StateError(
          'Open a shift first: the cash refund comes out of the drawer.',
        );
      }
      if (!['cash', 'gcash', 'card'].contains(method)) {
        throw StateError('Choose a valid refund method.');
      }
      final allItems = await itemsOf(sale.id);
      final items = {for (final i in allItems) i.id: i};
      final refunded = await refundedByItem(sale.id);
      var balance = money(
        fresh.total - refunded.values.fold<double>(0, (a, b) => a + b),
      );
      var total = 0.0;
      final lines = <(SaleItem, int, double)>[];
      for (final e in qtyBySaleItem.entries) {
        if (e.value <= 0) continue;
        final i = items[e.key];
        if (i == null) throw StateError('Item is not part of this sale.');
        if (e.value > i.qty - i.returnedQty) {
          throw StateError(
            'Only ${i.qty - i.returnedQty} of ${i.name} can still be returned.',
          );
        }
        final amount = refundAmount(
          fresh,
          allItems,
          i,
          e.value,
          refunded[i.id] ?? 0,
        ).clamp(0, balance.clamp(0, double.infinity)).toDouble();
        balance = money(balance - amount);
        total += amount;
        lines.add((i, e.value, amount));
      }
      if (lines.isEmpty)
        throw StateError('Choose at least one item to return.');
      total = money(total);

      final no = await _nextDailyNo(refunds, refunds.createdAt, 'R-');
      final refundId = await into(refunds).insert(
        RefundsCompanion.insert(
          refundNo: no,
          saleId: sale.id,
          amount: total,
          method: method,
          reason: Value(reason),
          byUser: Value(by),
          shiftId: Value(shiftId),
        ),
      );
      for (final (i, q, amount) in lines) {
        await into(refundItems).insert(
          RefundItemsCompanion.insert(
            refundId: refundId,
            saleItemId: i.id,
            productId: i.productId,
            qty: q,
            amount: amount,
          ),
        );
        await (update(saleItems)..where((x) => x.id.equals(i.id))).write(
          SaleItemsCompanion(returnedQty: Value(i.returnedQty + q)),
        );
        await moveStock(
          i.productId,
          'return',
          q,
          note: 'Refund $no (receipt ${sale.receiptNo})',
        );
      }
      if (method == 'cash') {
        await _cash(shiftId!, 'refund', -total, 'Refund $no', by);
      }
      if (linkedInvoice != null) {
        final remaining = await itemsOf(sale.id);
        final subtotal = money(
          remaining.fold<double>(
            0,
            (s, i) => s + i.unitPrice * (i.qty - i.returnedQty),
          ),
        );
        final net = money(balance);
        await (delete(
          invoiceItems,
        )..where((i) => i.invoiceId.equals(linkedInvoice.id))).go();
        for (final i in remaining.where((i) => i.qty > i.returnedQty)) {
          await into(invoiceItems).insert(
            InvoiceItemsCompanion.insert(
              invoiceId: linkedInvoice.id,
              productId: Value(i.productId),
              description: i.name,
              qty: i.qty - i.returnedQty,
              unitPrice: i.unitPrice,
              unitCost: Value(i.unitCost),
            ),
          );
        }
        await (update(
          invoices,
        )..where((i) => i.id.equals(linkedInvoice.id))).write(
          InvoicesCompanion(
            subtotal: Value(subtotal),
            discount: Value(money(subtotal - net)),
            total: Value(net),
            amountPaid: Value(net),
            status: const Value('paid'),
          ),
        );
        if (total > 0)
          await into(invoicePayments).insert(
            InvoicePaymentsCompanion.insert(
              invoiceId: linkedInvoice.id,
              amount: -total,
              method: method,
              reference: Value('Refund $no'),
            ),
          );
      }
      await audit(
        by,
        'Refund',
        '$no for receipt ${sale.receiptNo} · ${total.toStringAsFixed(2)} by $method${reason == null ? '' : ' · $reason'}',
      );
      return (select(refunds)..where((r) => r.id.equals(refundId))).getSingle();
    });
  }

  Future<List<RefundItem>> refundItemsOf(int refundId) =>
      (select(refundItems)..where((r) => r.refundId.equals(refundId))).get();

  // ---------- held sales ----------

  Stream<List<HeldSale>> watchHeldSales() => (select(
    heldSales,
  )..orderBy([(h) => OrderingTerm(expression: h.createdAt)])).watch();

  Future<int> holdSale(
    String label,
    List<CartLine> cart, {
    String? cashier,
    String? customer,
    double discount = 0,
  }) => into(heldSales).insert(
    HeldSalesCompanion.insert(
      label: label,
      data: jsonEncode({
        'customer': customer,
        'discount': money(
          discount
              .clamp(0, cart.fold<double>(0, (s, l) => s + l.total))
              .toDouble(),
        ),
        'lines': [for (final l in cart) l.toJson()],
      }),
      cashier: Value(cashier),
    ),
  );

  Future<int> holdSaleRaw(
    String label,
    String data, {
    String? cashier,
  }) => into(heldSales).insert(
    HeldSalesCompanion.insert(
      label: label,
      data: data,
      cashier: Value(cashier),
    ),
  );

  Future<void> deleteHeldSale(int id) =>
      (delete(heldSales)..where((h) => h.id.equals(id))).go();

  // ---------- shifts & cash drawer ----------

  Stream<Shift?> watchOpenShift() =>
      (select(shifts)
            ..where((s) => s.closedAt.isNull())
            ..orderBy([(s) => OrderingTerm.desc(s.openedAt)])
            ..limit(1))
          .watchSingleOrNull();

  Future<Shift?> openShift() =>
      (select(shifts)
            ..where((s) => s.closedAt.isNull())
            ..orderBy([(s) => OrderingTerm.desc(s.openedAt)])
            ..limit(1))
          .getSingleOrNull();

  Future<Shift> _requireOpenShift(int? shiftId) async {
    final shift = shiftId == null
        ? await openShift()
        : await (select(
            shifts,
          )..where((s) => s.id.equals(shiftId))).getSingleOrNull();
    if (shift == null || shift.closedAt != null) {
      throw StateError('Open a POS shift first to record this cash movement.');
    }
    return shift;
  }

  Future<Shift> startShift(double openingCash, {String? by}) =>
      transaction(() async {
        if (await openShift() != null)
          throw StateError('A shift is already open.');
        final id = await into(shifts).insert(
          ShiftsCompanion.insert(
            openingCash: money(openingCash),
            openedBy: Value(by),
          ),
        );
        await audit(
          by,
          'Open shift',
          'Opening cash ${openingCash.toStringAsFixed(2)}',
        );
        return (select(shifts)..where((s) => s.id.equals(id))).getSingle();
      });

  Future<void> _cash(
    int shiftId,
    String type,
    double amount,
    String? note,
    String? by,
  ) async {
    await _requireOpenShift(shiftId);
    await into(cashMovements).insert(
      CashMovementsCompanion.insert(
        shiftId: shiftId,
        type: type,
        amount: money(amount),
        note: Value(note),
        byUser: Value(by),
      ),
    );
  }

  /// Cash put into (positive) or taken out of (negative) the drawer by hand.
  Future<void> cashInOut(
    int shiftId,
    double amount,
    String note, {
    String? by,
  }) async {
    await _cash(shiftId, amount >= 0 ? 'in' : 'out', amount, note, by);
    await audit(
      by,
      amount >= 0 ? 'Cash in' : 'Cash out',
      '${amount.abs().toStringAsFixed(2)} · $note',
    );
  }

  Future<List<CashMovement>> cashMovementsOf(int shiftId) =>
      (select(cashMovements)
            ..where((c) => c.shiftId.equals(shiftId))
            ..orderBy([(c) => OrderingTerm(expression: c.createdAt)]))
          .get();

  Future<ShiftSummary> shiftSummary(Shift shift) async {
    final byType = <String, double>{};
    for (final c in await cashMovementsOf(shift.id)) {
      byType[c.type] = money((byType[c.type] ?? 0) + c.amount);
    }
    final shiftSales = await (select(
      sales,
    )..where((s) => s.shiftId.equals(shift.id))).get();
    final done = shiftSales.where((s) => s.status == 'completed').toList();
    final byMethod = <String, double>{};
    for (final s in done) {
      for (final p in await paymentsOf(s.id)) {
        byMethod[p.method] = money((byMethod[p.method] ?? 0) + p.amount);
      }
    }
    final shiftRefunds = await (select(
      refunds,
    )..where((r) => r.shiftId.equals(shift.id))).get();
    return ShiftSummary(
      shift: shift,
      byType: byType,
      byMethod: byMethod,
      salesCount: done.length,
      salesTotal: money(done.fold<double>(0, (a, s) => a + s.total)),
      voidCount: shiftSales.length - done.length,
      refundCount: shiftRefunds.length,
      refundTotal: money(shiftRefunds.fold<double>(0, (a, r) => a + r.amount)),
    );
  }

  Future<Shift> closeShift(
    Shift shift,
    double counted, {
    String? notes,
    String? by,
  }) => transaction(() async {
    final s = await shiftSummary(shift);
    await (update(shifts)..where((x) => x.id.equals(shift.id))).write(
      ShiftsCompanion(
        closedAt: Value(DateTime.now()),
        closedBy: Value(by),
        expectedCash: Value(money(s.expectedCash)),
        countedCash: Value(money(counted)),
        notes: Value(notes),
      ),
    );
    final diff = money(counted - s.expectedCash);
    await audit(
      by,
      'Close shift',
      'Expected ${s.expectedCash.toStringAsFixed(2)}, counted ${counted.toStringAsFixed(2)}, difference ${diff.toStringAsFixed(2)}',
    );
    return (select(shifts)..where((x) => x.id.equals(shift.id))).getSingle();
  });

  Future<List<Shift>> recentShifts({int limit = 30}) =>
      (select(shifts)
            ..orderBy([(s) => OrderingTerm.desc(s.openedAt)])
            ..limit(limit))
          .get();

  // ---------- audit, admin approval, quick picks ----------

  Future<void> audit(String? by, String action, [String? details]) =>
      into(auditLogs).insert(
        AuditLogsCompanion.insert(
          action: action,
          byUser: Value(by),
          details: Value(details),
        ),
      );

  Stream<List<AuditLog>> watchAudit({int limit = 300}) =>
      (select(auditLogs)
            ..orderBy([(a) => OrderingTerm.desc(a.at)])
            ..limit(limit))
          .watch();

  /// The active admin with this PIN, if any (for manager approval at the counter).
  Future<User?> adminWithPin(String pin) =>
      (select(users)
            ..where(
              (u) =>
                  u.role.equals('admin') &
                  u.active.equals(true) &
                  u.pinHash.equals(hashPin(pin)),
            )
            ..limit(1))
          .getSingleOrNull();

  /// Product ids by units sold in the last [days] days, best first.
  Future<List<int>> topSellerIds({int days = 30, int limit = 12}) async {
    final rows = await customSelect(
      'SELECT si.product_id AS pid, SUM(si.qty - si.returned_qty) AS n '
      'FROM sale_items si JOIN sales s ON s.id = si.sale_id '
      "WHERE s.status = 'completed' AND s.created_at >= ? "
      'GROUP BY si.product_id HAVING n > 0 ORDER BY n DESC LIMIT ?',
      variables: [
        Variable.withDateTime(DateTime.now().subtract(Duration(days: days))),
        Variable.withInt(limit),
      ],
      readsFrom: {sales, saleItems},
    ).get();
    return [for (final r in rows) r.read<int>('pid')];
  }

  Future<int> ensureCategory(String name) async {
    final n = name.trim();
    final existing = await (select(
      categories,
    )..where((c) => c.name.equals(n))).getSingleOrNull();
    return existing?.id ??
        into(categories).insert(CategoriesCompanion.insert(name: n));
  }

  /// e.g. 261017-0003 (or INV-261017-0003 with a prefix), counting per day.
  Future<String> _nextDailyNo(
    TableInfo table,
    GeneratedColumn<DateTime> dateCol,
    String prefix,
  ) async {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day);
    final row = await customSelect(
      'SELECT COUNT(*) AS c FROM ${table.actualTableName} WHERE ${dateCol.name} >= ?',
      variables: [Variable.withDateTime(start)],
    ).getSingle();
    final n = row.read<int>('c') + 1;
    return '$prefix${now.year % 100}${_two(now.month)}${_two(now.day)}-${n.toString().padLeft(4, '0')}';
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  // ---------- customers ----------

  Stream<List<Customer>> watchCustomers() => (select(
    customers,
  )..orderBy([(c) => OrderingTerm(expression: c.name)])).watch();

  Future<int> findOrCreateCustomer(String name) async {
    final existing = await (select(
      customers,
    )..where((c) => c.name.equals(name))).getSingleOrNull();
    return existing?.id ??
        into(customers).insert(CustomersCompanion.insert(name: name));
  }

  // ---------- invoices ----------

  Stream<List<(Invoice, Customer)>> watchInvoices() {
    final q = select(invoices).join([
      innerJoin(customers, customers.id.equalsExp(invoices.customerId)),
    ])..orderBy([OrderingTerm.desc(invoices.createdAt)]);
    return q.watch().map(
      (rows) => [
        for (final r in rows) (r.readTable(invoices), r.readTable(customers)),
      ],
    );
  }

  Future<List<InvoiceItem>> invoiceItemsOf(int invoiceId) =>
      (select(invoiceItems)..where((i) => i.invoiceId.equals(invoiceId))).get();

  Stream<List<InvoicePayment>> watchInvoicePayments(int invoiceId) =>
      (select(invoicePayments)
            ..where((p) => p.invoiceId.equals(invoiceId))
            ..orderBy([(p) => OrderingTerm.desc(p.paidAt)]))
          .watch();

  /// Creates an invoice. Product lines lower stock unless [fromSale] is given
  /// (the POS sale already did).
  Future<Invoice> createInvoice({
    required int customerId,
    required List<DraftLine> lines,
    required double discount,
    required double vatRate,
    required DateTime dueDate,
    double amountPaid = 0,
    String paymentMethod = 'cash',
    int? fromSale,
    String? notes,
    int? shiftId,
    String? cashier,
    double? maxDiscountPct,
    bool discountApproved = false,
  }) {
    return transaction(() async {
      if (lines.isEmpty ||
          !discount.isFinite ||
          discount < 0 ||
          !amountPaid.isFinite ||
          amountPaid < 0 ||
          !vatRate.isFinite ||
          vatRate < 0) {
        throw StateError('Enter valid invoice items, amounts and discount.');
      }
      final requested = <int, int>{};
      for (final l in lines) {
        if (l.qty <= 0 || !l.unitPrice.isFinite || l.unitPrice < 0) {
          throw StateError('Enter a valid invoice quantity and price.');
        }
        if (l.product != null) {
          requested.update(
            l.product!.id,
            (q) => q + l.qty,
            ifAbsent: () => l.qty,
          );
        }
      }
      if (fromSale == null) {
        for (final entry in requested.entries) {
          final p = await (select(
            products,
          )..where((p) => p.id.equals(entry.key))).getSingle();
          if (!p.active || p.quantity < entry.value) {
            throw StateError('Only ${p.quantity} of ${p.name} left in stock.');
          }
          for (final l in lines.where((l) => l.product?.id == p.id)) {
            if ((l.unitPrice - p.priceFor(l.priceTier)).abs() > 0.004) {
              throw StateError(
                'Select the current selling or retail price for ${p.name}.',
              );
            }
            l.product = p;
          }
        }
      }
      final subtotal = money(lines.fold<double>(0, (s, l) => s + l.total));
      if (discount > subtotal + 0.001)
        throw StateError('Discount exceeds the invoice total.');
      final total = money(subtotal - discount);
      if (amountPaid > total + 0.001)
        throw StateError('Payment exceeds the invoice balance.');
      if (maxDiscountPct != null &&
          !discountApproved &&
          subtotal > 0 &&
          discount / subtotal * 100 > maxDiscountPct + 0.001) {
        throw StateError('The invoice discount requires admin approval.');
      }
      final no = await _nextDailyNo(invoices, invoices.createdAt, 'INV-');
      final id = await into(invoices).insert(
        InvoicesCompanion.insert(
          invoiceNo: no,
          customerId: customerId,
          saleId: Value(fromSale),
          issueDate: DateTime.now(),
          dueDate: dueDate,
          subtotal: subtotal,
          discount: Value(discount),
          total: total,
          vatRate: Value(vatRate),
          amountPaid: Value(0),
          status: 'unpaid',
          notes: Value(notes),
        ),
      );
      for (final l in lines) {
        await into(invoiceItems).insert(
          InvoiceItemsCompanion.insert(
            invoiceId: id,
            productId: Value(l.product?.id),
            description: l.description,
            qty: l.qty,
            unitPrice: l.unitPrice,
            unitCost: Value(l.product?.costPrice ?? 0),
          ),
        );
        if (l.product != null && fromSale == null) {
          await moveStock(
            l.product!.id,
            'invoice',
            -l.qty,
            note: 'Invoice $no',
          );
        }
      }
      if (amountPaid > 0) {
        await _recordInvoicePayment(
          id,
          amountPaid,
          paymentMethod,
          shiftId: shiftId,
          cashier: cashier,
          recordCash: fromSale == null,
        );
      }
      return (select(invoices)..where((i) => i.id.equals(id))).getSingle();
    });
  }

  /// A paid invoice for a finished POS sale (the "Make invoice" button).
  /// Returns the existing one if this sale already has an invoice.
  Future<Invoice> invoiceFromSale(Sale sale) async {
    sale = await (select(
      sales,
    )..where((s) => s.id.equals(sale.id))).getSingle();
    if (sale.status == 'void')
      throw StateError('Cannot invoice a voided sale.');
    final existing = await invoiceOfSale(sale.id);
    if (existing != null) return existing;
    final customerId = await findOrCreateCustomer(
      sale.customerName ?? 'Walk-in customer',
    );
    return _invoiceForSale(
      sale,
      customerId,
      amountPaid: sale.total,
      note: 'From receipt ${sale.receiptNo}',
    );
  }

  Future<Invoice> _invoiceForSale(
    Sale sale,
    int customerId, {
    required double amountPaid,
    String? note,
  }) async {
    final items = await itemsOf(sale.id);
    final vat = double.tryParse((await allSettings())['vatRate'] ?? '') ?? 0;
    final productsById = {for (final p in await allProducts()) p.id: p};
    final refundTotal = (await refundsOf(
      sale.id,
    )).fold<double>(0, (s, r) => s + r.amount);
    final netTotal = money(sale.total - refundTotal);
    final subtotal = money(
      items.fold<double>(
        0,
        (s, i) => s + i.unitPrice * (i.qty - i.returnedQty),
      ),
    );
    final pays = await paymentsOf(sale.id);
    final nonAccount = pays.where((p) => p.method != 'account');
    return createInvoice(
      customerId: customerId,
      lines: [
        for (final i in items.where((i) => i.qty > i.returnedQty))
          DraftLine(
            product: productsById[i.productId],
            description: i.name,
            qty: i.qty - i.returnedQty,
            unitPrice: i.unitPrice,
          ),
      ],
      discount: money(subtotal - netTotal),
      vatRate: vat,
      dueDate: amountPaid + 0.005 >= sale.total
          ? sale.createdAt
          : sale.createdAt.add(
              Duration(
                days:
                    int.tryParse((await allSettings())['termsDays'] ?? '') ??
                    30,
              ),
            ),
      amountPaid: amountPaid.clamp(0, netTotal).toDouble(),
      paymentMethod: nonAccount.isEmpty
          ? 'cash'
          : (nonAccount.map((p) => p.method).toSet().length == 1
                ? nonAccount.first.method
                : 'split'),
      fromSale: sale.id,
      notes: note,
    );
  }

  Future<void> addInvoicePayment(
    int invoiceId,
    double amount,
    String method, {
    String? reference,
    int? shiftId,
    String? cashier,
  }) => _recordInvoicePayment(
    invoiceId,
    amount,
    method,
    reference: reference,
    shiftId: shiftId,
    cashier: cashier,
  );

  Future<void> _recordInvoicePayment(
    int invoiceId,
    double amount,
    String method, {
    String? reference,
    int? shiftId,
    String? cashier,
    bool recordCash = true,
  }) {
    return transaction(() async {
      final inv = await (select(
        invoices,
      )..where((i) => i.id.equals(invoiceId))).getSingle();
      if (inv.status == 'void' ||
          !amount.isFinite ||
          amount <= 0 ||
          amount > money(inv.total - inv.amountPaid) + 0.001 ||
          ![
            'cash',
            'gcash',
            'card',
            'bank',
            'check',
            if (!recordCash) 'split',
          ].contains(method)) {
        throw StateError(
          'Enter a valid payment within the outstanding invoice balance.',
        );
      }
      final shift = method == 'cash' && recordCash
          ? await _requireOpenShift(shiftId)
          : null;
      await into(invoicePayments).insert(
        InvoicePaymentsCompanion.insert(
          invoiceId: invoiceId,
          amount: amount,
          method: method,
          reference: Value(reference),
        ),
      );
      final paid = money(inv.amountPaid + amount);
      await (update(invoices)..where((i) => i.id.equals(invoiceId))).write(
        InvoicesCompanion(
          amountPaid: Value(paid),
          status: Value(paid + 0.005 >= inv.total ? 'paid' : 'partial'),
        ),
      );
      if (shift != null) {
        await _cash(
          shift.id,
          'invoice_payment',
          amount,
          'Invoice ${inv.invoiceNo}',
          cashier,
        );
      }
      if (recordCash)
        await audit(
          cashier,
          'Invoice payment',
          '${inv.invoiceNo} · ${money(amount)} by $method',
        );
    });
  }

  /// Voids an invoice and puts its stock back (unless it came from a POS sale).
  Future<void> voidInvoice(Invoice inv) {
    return transaction(() async {
      final fresh = await (select(
        invoices,
      )..where((i) => i.id.equals(inv.id))).getSingle();
      if (fresh.status == 'void') return;
      if (fresh.saleId != null) {
        throw StateError(
          'Void the receipt in POS to reverse stock and payments.',
        );
      }
      if (fresh.amountPaid > 0.005) {
        throw StateError(
          'Refund recorded payments before voiding this invoice.',
        );
      }
      if (fresh.saleId == null) {
        for (final i in await invoiceItemsOf(inv.id)) {
          if (i.productId != null) {
            await moveStock(
              i.productId!,
              'return',
              i.qty,
              note: 'Void ${inv.invoiceNo}',
            );
          }
        }
      }
      await (update(invoices)..where((i) => i.id.equals(inv.id))).write(
        const InvoicesCompanion(status: Value('void')),
      );
    });
  }

  // ---------- suppliers & purchasing ----------

  Stream<List<Supplier>> watchSuppliers() => (select(
    suppliers,
  )..orderBy([(s) => OrderingTerm(expression: s.name)])).watch();

  Stream<List<(PurchaseOrder, Supplier)>> watchPurchaseOrders() {
    final q = select(purchaseOrders).join([
      innerJoin(suppliers, suppliers.id.equalsExp(purchaseOrders.supplierId)),
    ])..orderBy([OrderingTerm.desc(purchaseOrders.createdAt)]);
    return q.watch().map(
      (rows) => [
        for (final r in rows)
          (r.readTable(purchaseOrders), r.readTable(suppliers)),
      ],
    );
  }

  Future<List<(PurchaseOrderItem, Product)>> poItemsOf(int poId) async {
    final q = select(purchaseOrderItems).join([
      innerJoin(products, products.id.equalsExp(purchaseOrderItems.productId)),
    ])..where(purchaseOrderItems.poId.equals(poId));
    return [
      for (final r in await q.get())
        (r.readTable(purchaseOrderItems), r.readTable(products)),
    ];
  }

  Future<int> savePurchaseOrder({
    int? poId,
    required int supplierId,
    required List<(Product, int, double)> lines,
    String status = 'draft',
    String? notes,
  }) {
    return transaction(() async {
      var id = poId;
      if (id == null) {
        final no = await _nextDailyNo(
          purchaseOrders,
          purchaseOrders.createdAt,
          'PO-',
        );
        id = await into(purchaseOrders).insert(
          PurchaseOrdersCompanion.insert(
            poNo: no,
            supplierId: supplierId,
            status: status,
            notes: Value(notes),
          ),
        );
      } else {
        await (update(purchaseOrders)..where((p) => p.id.equals(id!))).write(
          PurchaseOrdersCompanion(
            supplierId: Value(supplierId),
            status: Value(status),
            notes: Value(notes),
          ),
        );
        await (delete(
          purchaseOrderItems,
        )..where((i) => i.poId.equals(id!))).go();
      }
      for (final (p, qty, cost) in lines) {
        await into(purchaseOrderItems).insert(
          PurchaseOrderItemsCompanion.insert(
            poId: id,
            productId: p.id,
            qty: qty,
            unitCost: cost,
          ),
        );
      }
      return id;
    });
  }

  Future<void> setPoStatus(int poId, String status) =>
      (update(purchaseOrders)..where((p) => p.id.equals(poId))).write(
        PurchaseOrdersCompanion(status: Value(status)),
      );

  /// Adds received quantities to stock at the PO's unit cost.
  Future<void> receivePurchaseOrder(
    PurchaseOrder po,
    Map<int, int> receivedByItemId,
  ) {
    return transaction(() async {
      final fresh = await (select(
        purchaseOrders,
      )..where((p) => p.id.equals(po.id))).getSingle();
      if (!['draft', 'ordered', 'partially_received'].contains(fresh.status)) {
        throw StateError('This purchase order is not open for receiving.');
      }
      final items = await poItemsOf(po.id);
      if (receivedByItemId.entries.any(
            (e) => e.value < 0 || !items.any((i) => i.$1.id == e.key),
          ) ||
          !receivedByItemId.values.any((q) => q > 0)) {
        throw StateError('Enter at least one valid received quantity.');
      }
      for (final (item, _) in items) {
        if ((receivedByItemId[item.id] ?? 0) > item.qty - item.receivedQty) {
          throw StateError('Received quantity exceeds the outstanding order.');
        }
      }
      for (final (item, _) in items) {
        final got = receivedByItemId[item.id] ?? 0;
        if (got <= 0) continue;
        await moveStock(
          item.productId,
          'in',
          got,
          unitCost: item.unitCost,
          note: po.poNo,
        );
        await (update(
          purchaseOrderItems,
        )..where((i) => i.id.equals(item.id))).write(
          PurchaseOrderItemsCompanion(
            receivedQty: Value(item.receivedQty + got),
          ),
        );
      }
      final complete = items.every(
        (i) => i.$1.receivedQty + (receivedByItemId[i.$1.id] ?? 0) == i.$1.qty,
      );
      await (update(purchaseOrders)..where((p) => p.id.equals(po.id))).write(
        PurchaseOrdersCompanion(
          status: Value(complete ? 'received' : 'partially_received'),
          receivedAt: Value(complete ? DateTime.now() : null),
        ),
      );
    });
  }

  // ---------- reports ----------

  /// Sales and refund activity in [from, to). Refunds are negative lines on
  /// their refund date so later returns never rewrite a prior sales period.
  Future<List<SoldLine>> soldLines(DateTime from, DateTime to) async {
    final out = <SoldLine>[];
    for (final s in await salesBetween(from, to)) {
      var cumulative = 0.0;
      var allocated = 0.0;
      for (final i in await itemsOf(s.id)) {
        final q = i.qty;
        cumulative += netUnit(s, i) * q;
        final net = money(cumulative) - allocated;
        allocated = money(cumulative);
        out.add(
          SoldLine(
            productId: i.productId,
            name: i.name,
            qty: q,
            price: i.unitPrice,
            cost: i.unitCost,
            net: money(net),
            at: s.createdAt,
          ),
        );
      }
    }
    for (final refund in await refundsBetween(from, to)) {
      for (final returned in await refundItemsOf(refund.id)) {
        final item = await (select(
          saleItems,
        )..where((i) => i.id.equals(returned.saleItemId))).getSingle();
        out.add(
          SoldLine(
            productId: item.productId,
            name: item.name,
            qty: -returned.qty,
            price: item.unitPrice,
            cost: item.unitCost,
            net: -returned.amount,
            at: refund.createdAt,
          ),
        );
      }
    }
    final invs =
        await (select(invoices)..where(
              (i) =>
                  i.saleId.isNull() &
                  i.status.equals('void').not() &
                  i.issueDate.isBiggerOrEqualValue(from) &
                  i.issueDate.isSmallerThanValue(to),
            ))
            .get();
    for (final inv in invs) {
      final factor = inv.subtotal > 0 ? 1 - inv.discount / inv.subtotal : 1.0;
      var cumulative = 0.0;
      var allocated = 0.0;
      for (final i in await invoiceItemsOf(inv.id)) {
        cumulative += i.qty * i.unitPrice * factor;
        final net = money(cumulative) - allocated;
        allocated = money(cumulative);
        out.add(
          SoldLine(
            productId: i.productId,
            name: i.description,
            qty: i.qty,
            price: i.unitPrice,
            cost: i.unitCost,
            net: money(net),
            at: inv.issueDate,
          ),
        );
      }
    }
    return out;
  }

  /// Completed (not voided) sales in [from, to).
  Future<List<Sale>> salesBetween(DateTime from, DateTime to) =>
      (select(sales)..where(
            (s) =>
                s.createdAt.isBiggerOrEqualValue(from) &
                s.createdAt.isSmallerThanValue(to) &
                s.status.equals('completed'),
          ))
          .get();

  /// POS payment totals by method for completed sales in [from, to).
  Future<Map<String, double>> paymentTotals(DateTime from, DateTime to) async {
    final out = <String, double>{};
    for (final s in await salesBetween(from, to)) {
      for (final p in await paymentsOf(s.id)) {
        out[p.method] = money((out[p.method] ?? 0) + p.amount);
      }
    }
    return out;
  }

  Future<List<Refund>> refundsBetween(DateTime from, DateTime to) =>
      (select(refunds)..where(
            (r) =>
                r.createdAt.isBiggerOrEqualValue(from) &
                r.createdAt.isSmallerThanValue(to),
          ))
          .get();

  Future<List<Invoice>> openInvoices() => (select(
    invoices,
  )..where((i) => i.status.isIn(['unpaid', 'partial']))).get();

  // ---------- backup ----------

  /// Consistent copy of the live database, safe while the app runs.
  Future<void> backupTo(String path) =>
      customStatement('VACUUM INTO ?', [path.replaceAll('\\', '/')]);
}

class SoldLine {
  SoldLine({
    this.productId,
    required this.name,
    required this.qty,
    required this.price,
    required this.cost,
    required this.net,
    required this.at,
  });
  final int? productId;
  final String name;
  final int qty;
  final double price; // list price per unit as charged
  final double cost;
  final double net; // what was actually earned for these units
  final DateTime at;
  double get gross => qty * price;
  double get revenue => net;
  double get profit => net - qty * cost;
}
