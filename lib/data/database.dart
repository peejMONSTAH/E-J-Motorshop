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
  TextColumn get phone => text().nullable()();
  TextColumn get address => text().nullable()();
}

class Products extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get sku => text().unique()();
  TextColumn get barcode => text().unique()();
  TextColumn get name => text()();
  TextColumn get brand => text().nullable()();
  TextColumn get compatibility => text().nullable()(); // e.g. "Honda Click 125, Mio i 125"
  IntColumn get categoryId => integer().nullable().references(Categories, #id)();
  IntColumn get supplierId => integer().nullable().references(Suppliers, #id)();
  TextColumn get unit => text().withDefault(const Constant('pc'))();
  RealColumn get costPrice => real().withDefault(const Constant(0))();
  RealColumn get sellPrice => real().withDefault(const Constant(0))();
  IntColumn get quantity => integer().withDefault(const Constant(0))();
  IntColumn get reorderLevel => integer().withDefault(const Constant(5))();
  TextColumn get location => text().nullable()(); // shelf / bin
  BoolColumn get active => boolean().withDefault(const Constant(true))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

/// Every change to stock is logged here: stock-in, sale, return, adjustment.
class StockMovements extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get productId => integer().references(Products, #id)();
  TextColumn get type => text()(); // in | sale | return | adjust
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

class CartLine {
  CartLine(this.product, this.qty);
  final Product product;
  int qty;
  double get total => product.sellPrice * qty;
}

@DriftDatabase(tables: [Categories, Suppliers, Products, StockMovements, Sales, SaleItems])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(driftDatabase(name: 'motorshop'));

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) => m.createAll(),
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await m.createTable(sales);
            await m.createTable(saleItems);
          }
        },
      );

  Future<List<Product>> allProducts() =>
      (select(products)..where((p) => p.active.equals(true))).get();

  /// Saves the sale, its items and lowers stock in one transaction.
  Future<Sale> checkout({
    required List<CartLine> cart,
    required double discount,
    required String paymentMethod,
    required double amountPaid,
    String? customerName,
  }) {
    return transaction(() async {
      final subtotal = cart.fold<double>(0, (s, l) => s + l.total);
      final total = subtotal - discount;
      final now = DateTime.now();
      final countToday = await (selectOnly(sales)
            ..addColumns([sales.id.count()])
            ..where(sales.createdAt.isBiggerOrEqualValue(DateTime(now.year, now.month, now.day))))
          .map((r) => r.read(sales.id.count()) ?? 0)
          .getSingle();
      final receiptNo =
          '${now.year % 100}${_two(now.month)}${_two(now.day)}-${(countToday + 1).toString().padLeft(4, '0')}';

      final saleId = await into(sales).insert(SalesCompanion.insert(
        receiptNo: receiptNo,
        customerName: Value(customerName),
        subtotal: subtotal,
        discount: Value(discount),
        total: total,
        paymentMethod: paymentMethod,
        amountPaid: amountPaid,
        changeGiven: Value(paymentMethod == 'cash' ? amountPaid - total : 0),
      ));

      for (final l in cart) {
        await into(saleItems).insert(SaleItemsCompanion.insert(
          saleId: saleId,
          productId: l.product.id,
          name: l.product.name,
          qty: l.qty,
          unitPrice: l.product.sellPrice,
          unitCost: l.product.costPrice,
        ));
        await moveStock(l.product.id, 'sale', -l.qty, note: 'Receipt $receiptNo');
      }
      return (select(sales)..where((s) => s.id.equals(saleId))).getSingle();
    });
  }

  Future<List<SaleItem>> itemsOf(int saleId) =>
      (select(saleItems)..where((i) => i.saleId.equals(saleId))).get();

  Stream<List<Sale>> watchTodaySales() {
    final now = DateTime.now();
    return (select(sales)
          ..where((s) => s.createdAt.isBiggerOrEqualValue(DateTime(now.year, now.month, now.day)))
          ..orderBy([(s) => OrderingTerm.desc(s.createdAt)]))
        .watch();
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  Stream<List<Product>> watchProducts({String query = '', bool lowStockOnly = false}) {
    final q = select(products)..where((p) => p.active.equals(true));
    if (query.isNotEmpty) {
      final like = '%$query%';
      q.where((p) =>
          p.name.like(like) | p.sku.like(like) | p.barcode.like(like) |
          p.brand.like(like) | p.compatibility.like(like));
    }
    if (lowStockOnly) {
      q.where((p) => p.quantity.isSmallerOrEqual(p.reorderLevel));
    }
    q.orderBy([(p) => OrderingTerm(expression: p.name)]);
    return q.watch();
  }

  Future<Product?> findByBarcode(String code) =>
      (select(products)..where((p) => p.barcode.equals(code))).getSingleOrNull();

  Stream<List<Category>> watchCategories() =>
      (select(categories)..orderBy([(c) => OrderingTerm(expression: c.name)])).watch();

  Stream<List<Supplier>> watchSuppliers() =>
      (select(suppliers)..orderBy([(s) => OrderingTerm(expression: s.name)])).watch();

  Stream<List<StockMovement>> watchMovements(int productId) =>
      (select(stockMovements)
            ..where((m) => m.productId.equals(productId))
            ..orderBy([(m) => OrderingTerm.desc(m.createdAt)]))
          .watch();

  /// Changes stock and logs the movement in one transaction.
  Future<void> moveStock(int productId, String type, int change,
      {double? unitCost, String? note}) {
    return transaction(() async {
      await into(stockMovements).insert(StockMovementsCompanion.insert(
        productId: productId,
        type: type,
        change: change,
        unitCost: Value(unitCost),
        note: Value(note),
      ));
      await customUpdate(
        'UPDATE products SET quantity = quantity + ? WHERE id = ?',
        variables: [Variable.withInt(change), Variable.withInt(productId)],
        updates: {products},
      );
      if (type == 'in' && unitCost != null) {
        await (update(products)..where((p) => p.id.equals(productId)))
            .write(ProductsCompanion(costPrice: Value(unitCost)));
      }
    });
  }

  /// Next internal barcode, e.g. 200000000001 (prefix 2 = in-store code).
  Future<String> nextBarcode() async {
    final row = await customSelect('SELECT MAX(id) AS m FROM products').getSingle();
    final next = (row.read<int?>('m') ?? 0) + 1;
    return '2${next.toString().padLeft(11, '0')}';
  }
}
