import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:motorshop/data/database.dart';
import 'package:motorshop/services/product_import.dart';
import 'package:motorshop/services/session.dart';

void main() {
  late AppDatabase db;
  late ProductImporter importer;
  late Product product;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    importer = ProductImporter(db);
    Session.user = await db.select(db.users).getSingle();
    await db
        .into(db.products)
        .insert(
          ProductsCompanion.insert(
            sku: 'OIL',
            barcode: '00123',
            name: 'Existing oil',
            quantity: const Value(5),
            costPrice: const Value(100),
          ),
        );
    product = await db.select(db.products).getSingle();
  });
  tearDown(() async {
    Session.user = null;
    await db.close();
  });
  ProductImportDraft row(ImportAction action) => ProductImportDraft(
    sourceRow: 2,
    values: {
      ImportField.name: 'New oil name',
      ImportField.sku: 'OIL',
      ImportField.barcode: '00123',
      ImportField.cost: '200',
      ImportField.quantity: '3',
      ImportField.unit: 'pc',
      ImportField.reorder: '5',
    },
  )..action = action;

  test(
    'reviewed details update keeps existing stock and derives prices',
    () async {
      final r = row(ImportAction.update)..values[ImportField.quantity] = '999';
      r.markReviewed(await importer.loadCatalog());
      await importer.commit([r], filename: 'update.csv');
      final p = await db.select(db.products).getSingle();
      expect(p.id, product.id);
      expect(p.quantity, 5);
      expect(p.name, 'New oil name');
      expect(p.costPrice, 200);
      expect(p.sellPrice, 250);
      expect(p.retailPrice, 260);
      expect(await db.select(db.stockMovements).get(), isEmpty);
      expect(await db.select(db.auditLogs).get(), isNotEmpty);
    },
  );
  test(
    'reviewed restock adds stock and cost without overwriting product details',
    () async {
      final r = row(ImportAction.restock);
      r.markReviewed(await importer.loadCatalog());
      await importer.commit([r], filename: 'restock.csv');
      final p = await db.select(db.products).getSingle();
      expect(p.quantity, 8);
      expect(p.name, 'Existing oil');
      expect(p.costPrice, 200);
      expect((await db.select(db.stockMovements).getSingle()).change, 3);
    },
  );
  test(
    'changed inventory after review blocks updates and revokes approval',
    () async {
      final r = row(ImportAction.update);
      r.markReviewed(await importer.loadCatalog());
      await db.moveStock(product.id, 'in', 1);
      await expectLater(
        importer.commit([r], filename: 'update.csv'),
        throwsStateError,
      );
      expect(r.reviewed, isFalse);
      expect((await db.select(db.products).getSingle()).name, 'Existing oil');
    },
  );
  test(
    'conflicting identifiers and repeated targets block the whole batch',
    () async {
      await db
          .into(db.products)
          .insert(
            ProductsCompanion.insert(
              sku: 'SECOND',
              barcode: '999',
              name: 'Second',
            ),
          );
      final crossed = row(ImportAction.update)
        ..values[ImportField.barcode] = '999';
      crossed.markReviewed(await importer.loadCatalog());
      await expectLater(
        importer.commit([crossed], filename: 'update.csv'),
        throwsStateError,
      );
      final a = row(ImportAction.update);
      final b = row(ImportAction.restock);
      final catalog = await importer.loadCatalog();
      a.markReviewed(catalog);
      b.markReviewed(catalog);
      await expectLater(
        importer.commit([a, b], filename: 'update.csv'),
        throwsStateError,
      );
      expect(await db.select(db.stockMovements).get(), isEmpty);
    },
  );
  test('zero restock and unreviewed action changes are blocked', () async {
    final r = row(ImportAction.restock)..values[ImportField.quantity] = '0';
    r.markReviewed(await importer.loadCatalog());
    await expectLater(
      importer.commit([r], filename: 'restock.csv'),
      throwsStateError,
    );
    r.edit(ImportField.quantity, '3');
    r.markReviewed(await importer.loadCatalog());
    r.action = ImportAction.update;
    expect(r.reviewed, isFalse);
    await expectLater(
      importer.commit([r], filename: 'update.csv'),
      throwsStateError,
    );
  });
  test(
    'mapping profiles round-trip only with compatible ordered headers',
    () async {
      final headers = ['Item code', 'Description', 'Unit cost'];
      final mapping = suggestImportMapping(headers);
      await importer.saveMapping('Supplier A', headers, mapping);
      final saved = (await importer.loadMappings()).single;
      expect(saved.mapping[ImportField.cost], 2);
      expect(
        saved.compatible(['Item Code', 'description', 'Unit Cost']),
        isTrue,
      );
      expect(
        saved.compatible(['Description', 'Item code', 'Unit cost']),
        isFalse,
      );
      expect((await db.select(db.products).getSingle()).quantity, 5);
    },
  );
}
