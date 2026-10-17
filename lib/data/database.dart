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
}

class SaleItems extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get saleId => integer().references(Sales, #id)();
  IntColumn get productId => integer().references(Products, #id)();
  TextColumn get name => text()(); // copied so old receipts stay correct
  IntColumn get qty => integer()();
  RealColumn get unitPrice => real()();
  RealColumn get unitCost => real()();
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

class CartLine {
  CartLine(this.product, this.qty);
  final Product product;
  int qty;
  double get total => product.sellPrice * qty;
}

class DraftLine {
  DraftLine({
    this.product,
    required this.description,
    required this.qty,
    required this.unitPrice,
  });
  Product? product;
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
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor])
    : super(executor ?? driftDatabase(name: 'motorshop'));

  @override
  int get schemaVersion => 4;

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
        await m.addColumn(sales, sales.cashier);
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
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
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

  /// Saves the sale, its items and lowers stock in one transaction.
  Future<Sale> checkout({
    required List<CartLine> cart,
    required double discount,
    required String paymentMethod,
    required double amountPaid,
    String? customerName,
    String? cashier,
  }) {
    return transaction(() async {
      final subtotal = cart.fold<double>(0, (s, l) => s + l.total);
      final total = subtotal - discount;
      final receiptNo = await _nextDailyNo(sales, sales.createdAt, '');

      final saleId = await into(sales).insert(
        SalesCompanion.insert(
          receiptNo: receiptNo,
          customerName: Value(customerName),
          subtotal: subtotal,
          discount: Value(discount),
          total: total,
          paymentMethod: paymentMethod,
          amountPaid: amountPaid,
          changeGiven: Value(paymentMethod == 'cash' ? amountPaid - total : 0),
          cashier: Value(cashier),
        ),
      );

      for (final l in cart) {
        await into(saleItems).insert(
          SaleItemsCompanion.insert(
            saleId: saleId,
            productId: l.product.id,
            name: l.product.name,
            qty: l.qty,
            unitPrice: l.product.sellPrice,
            unitCost: l.product.costPrice,
          ),
        );
        await moveStock(
          l.product.id,
          'sale',
          -l.qty,
          note: 'Receipt $receiptNo',
        );
      }
      return (select(sales)..where((s) => s.id.equals(saleId))).getSingle();
    });
  }

  Future<List<SaleItem>> itemsOf(int saleId) =>
      (select(saleItems)..where((i) => i.saleId.equals(saleId))).get();

  Stream<List<Sale>> watchTodaySales() {
    final now = DateTime.now();
    return (select(sales)
          ..where(
            (s) => s.createdAt.isBiggerOrEqualValue(
              DateTime(now.year, now.month, now.day),
            ),
          )
          ..orderBy([(s) => OrderingTerm.desc(s.createdAt)]))
        .watch();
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
  }) {
    return transaction(() async {
      final subtotal = lines.fold<double>(0, (s, l) => s + l.total);
      final total = subtotal - discount;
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
      if (amountPaid > 0)
        await addInvoicePayment(id, amountPaid, paymentMethod);
      return (select(invoices)..where((i) => i.id.equals(id))).getSingle();
    });
  }

  Future<Invoice> invoiceFromSale(Sale sale) async {
    final items = await itemsOf(sale.id);
    final customerId = await findOrCreateCustomer(
      sale.customerName ?? 'Walk-in customer',
    );
    final vat = double.tryParse((await allSettings())['vatRate'] ?? '') ?? 0;
    final productsById = {for (final p in await allProducts()) p.id: p};
    return createInvoice(
      customerId: customerId,
      lines: [
        for (final i in items)
          DraftLine(
            product: productsById[i.productId],
            description: i.name,
            qty: i.qty,
            unitPrice: i.unitPrice,
          ),
      ],
      discount: sale.discount,
      vatRate: vat,
      dueDate: sale.createdAt,
      amountPaid: sale.total,
      paymentMethod: sale.paymentMethod,
      fromSale: sale.id,
      notes: 'From receipt ${sale.receiptNo}',
    );
  }

  Future<void> addInvoicePayment(
    int invoiceId,
    double amount,
    String method, {
    String? reference,
  }) {
    return transaction(() async {
      await into(invoicePayments).insert(
        InvoicePaymentsCompanion.insert(
          invoiceId: invoiceId,
          amount: amount,
          method: method,
          reference: Value(reference),
        ),
      );
      final inv = await (select(
        invoices,
      )..where((i) => i.id.equals(invoiceId))).getSingle();
      final paid = inv.amountPaid + amount;
      await (update(invoices)..where((i) => i.id.equals(invoiceId))).write(
        InvoicesCompanion(
          amountPaid: Value(paid),
          status: Value(paid + 0.005 >= inv.total ? 'paid' : 'partial'),
        ),
      );
    });
  }

  /// Voids an invoice and puts its stock back (unless it came from a POS sale).
  Future<void> voidInvoice(Invoice inv) {
    return transaction(() async {
      if (inv.saleId == null) {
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
      for (final (item, _) in await poItemsOf(po.id)) {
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
      await (update(purchaseOrders)..where((p) => p.id.equals(po.id))).write(
        PurchaseOrdersCompanion(
          status: const Value('received'),
          receivedAt: Value(DateTime.now()),
        ),
      );
    });
  }

  // ---------- reports ----------

  /// All sold lines (POS + non-POS invoices) within [from, to).
  Future<List<SoldLine>> soldLines(DateTime from, DateTime to) async {
    final rows = await customSelect(
      '''
      SELECT si.product_id AS pid, si.name AS name, si.qty AS qty, si.unit_price AS price,
             si.unit_cost AS cost, s.created_at AS at
        FROM sale_items si JOIN sales s ON s.id = si.sale_id
       WHERE s.created_at >= ? AND s.created_at < ?
      UNION ALL
      SELECT ii.product_id, ii.description, ii.qty, ii.unit_price, ii.unit_cost, i.issue_date
        FROM invoice_items ii JOIN invoices i ON i.id = ii.invoice_id
       WHERE i.sale_id IS NULL AND i.status != 'void' AND i.issue_date >= ? AND i.issue_date < ?
    ''',
      variables: [
        Variable.withDateTime(from),
        Variable.withDateTime(to),
        Variable.withDateTime(from),
        Variable.withDateTime(to),
      ],
      readsFrom: {sales, saleItems, invoices, invoiceItems},
    ).get();
    return [
      for (final r in rows)
        SoldLine(
          productId: r.read<int?>('pid'),
          name: r.read<String>('name'),
          qty: r.read<int>('qty'),
          price: r.read<double>('price'),
          cost: r.read<double>('cost'),
          at: r.read<DateTime>('at'),
        ),
    ];
  }

  Future<List<Sale>> salesBetween(DateTime from, DateTime to) =>
      (select(sales)..where(
            (s) =>
                s.createdAt.isBiggerOrEqualValue(from) &
                s.createdAt.isSmallerThanValue(to),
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
    required this.at,
  });
  final int? productId;
  final String name;
  final int qty;
  final double price;
  final double cost;
  final DateTime at;
  double get revenue => qty * price;
  double get profit => qty * (price - cost);
}
