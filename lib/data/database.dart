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

@DriftDatabase(tables: [Categories, Suppliers, Products, StockMovements])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(driftDatabase(name: 'motorshop'));

  @override
  int get schemaVersion => 1;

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
