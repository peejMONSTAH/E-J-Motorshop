import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:motorshop/data/database.dart';
import 'package:motorshop/services/product_import.dart';
import 'package:motorshop/services/product_import_reader.dart';
import 'package:motorshop/services/session.dart';

ProductImportDraft draft(String sku, {bool reviewed = true}) =>
    ProductImportDraft(
      sourceRow: 2,
      reviewed: reviewed,
      values: {
        ImportField.name: 'Engine oil',
        ImportField.sku: sku,
        ImportField.barcode: '00-$sku',
        ImportField.cost: '₱1,250.50',
        ImportField.quantity: '3',
        ImportField.reorder: '5',
        ImportField.unit: 'pc',
        ImportField.category: 'Oil',
      },
    );

void main() {
  late AppDatabase db;
  late ProductImporter importer;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    importer = ProductImporter(db);
    Session.user = await db.select(db.users).getSingle();
  });
  tearDown(() async {
    Session.user = null;
    await db.close();
  });

  test(
    'header discovery and mapping prepare editable drafts without writes',
    () async {
      const sheet = ProductImportSheet(
        name: 'Parts',
        rows: [
          ['Supplier stock list'],
          [
            'Item code',
            'Description',
            'Unit cost',
            'Qty',
            'EAN',
            'Selling price',
          ],
          ['0012', 'Oil', '200', '4', '000003', '9999'],
        ],
      );
      final header = guessImportHeader(sheet);
      expect(header, 1);
      final mapping = suggestImportMapping(sheet.rows[header]);
      final rows = prepareProductImport(sheet, header, mapping);
      expect(rows.single.sourceRow, 3);
      expect(rows.single.value(ImportField.sku), '0012');
      expect(rows.single.value(ImportField.barcode), '000003');
      expect(rows.single.sellingPrice, 250);
      expect(rows.single.retailPrice, 260);
      expect(rows.single.reviewed, isFalse);
      expect(await db.select(db.products).get(), isEmpty);
      expect(await db.select(db.categories).get(), isEmpty);
      expect(await db.select(db.stockMovements).get(), isEmpty);
    },
  );

  test(
    'requires manual review and invalidates it after any field edit',
    () async {
      final row = draft('OIL', reviewed: false);
      await expectLater(
        importer.commit([row], filename: 'parts.csv'),
        throwsStateError,
      );
      row.reviewed = true;
      row.edit(ImportField.cost, '200');
      expect(row.reviewed, isFalse);
      await expectLater(
        importer.commit([row], filename: 'parts.csv'),
        throwsStateError,
      );
      expect(await db.select(db.products).get(), isEmpty);
      expect(await db.select(db.categories).get(), isEmpty);
    },
  );

  test(
    'explicit reviewed commit saves fields, fixed prices and audited opening stock',
    () async {
      final supplierId = await db
          .into(db.suppliers)
          .insert(SuppliersCompanion.insert(name: 'Motul'));
      final row = draft('OIL')
        ..values.addAll({
          ImportField.supplier: 'motul',
          ImportField.brand: 'Motul',
          ImportField.fits: 'Click',
          ImportField.location: 'A2',
        });
      expect(await importer.commit([row], filename: 'parts.xlsx'), 1);
      final product = await db.select(db.products).getSingle();
      expect(product.quantity, 3);
      expect(product.costPrice, 1250.50);
      expect(product.sellPrice, 1563.13);
      expect(product.retailPrice, 1625.65);
      expect(product.sku, 'OIL');
      expect(product.barcode, '00-OIL');
      expect(product.supplierId, supplierId);
      expect(product.location, 'A2');
      final movement = await db.select(db.stockMovements).getSingle();
      expect(movement.change, 3);
      expect(movement.note, contains('parts.xlsx, row 2'));
    },
  );

  test('duplicate source rows block saving until one is excluded', () async {
    final first = draft('OIL');
    final second = draft('oil');
    final issues = validateProductImport([
      first,
      second,
    ], await importer.loadCatalog());
    expect(issues[first]!.any((e) => e.contains('repeated')), isTrue);
    await expectLater(
      importer.commit([first, second], filename: 'parts.csv'),
      throwsStateError,
    );
    expect(await db.select(db.products).get(), isEmpty);
    second.included = false;
    expect(await importer.commit([first, second], filename: 'parts.csv'), 1);
  });

  test(
    'refreshes duplicate checks at commit and never overwrites archived products',
    () async {
      final row = draft('OIL');
      expect(
        validateProductImport([row], await importer.loadCatalog())[row],
        isEmpty,
      );
      await db
          .into(db.products)
          .insert(
            ProductsCompanion.insert(
              sku: 'oil',
              barcode: 'existing',
              name: 'Existing',
              active: const Value(false),
            ),
          );
      await expectLater(
        importer.commit([row], filename: 'parts.csv'),
        throwsStateError,
      );
      expect((await db.select(db.products).getSingle()).name, 'Existing');
      expect(await db.select(db.categories).get(), isEmpty);
    },
  );

  test(
    'failure on a later row rolls back products, categories and stock movements',
    () async {
      await db.customStatement(
        "CREATE TRIGGER reject_import BEFORE INSERT ON products WHEN NEW.sku = 'FAIL' BEGIN SELECT RAISE(ABORT, 'test rejection'); END",
      );
      await expectLater(
        importer.commit([draft('OK'), draft('FAIL')], filename: 'parts.csv'),
        throwsA(anything),
      );
      expect(await db.select(db.products).get(), isEmpty);
      expect(await db.select(db.categories).get(), isEmpty);
      expect(await db.select(db.stockMovements).get(), isEmpty);
    },
  );

  test(
    'missing/invalid fields and Excel error values require correction',
    () async {
      final row = draft('')
        ..values.addAll({
          ImportField.cost: 'NaN',
          ImportField.quantity: '-1',
          ImportField.reorder: '1.5',
          ImportField.name: '#FORMULA!',
          ImportField.supplier: 'Unknown',
        });
      final issues = validateProductImport([
        row,
      ], await importer.loadCatalog())[row]!;
      expect(issues.any((e) => e.contains('SKU is required')), isTrue);
      expect(issues.any((e) => e.contains('cost price')), isTrue);
      expect(issues.any((e) => e.contains('Opening stock')), isTrue);
      expect(issues.any((e) => e.contains('Reorder level')), isTrue);
      expect(issues.any((e) => e.contains('uncached formula')), isTrue);
      expect(
        issues.any((e) => e.contains('Supplier is not registered')),
        isTrue,
      );
      await expectLater(
        importer.commit([row], filename: 'parts.csv'),
        throwsStateError,
      );
    },
  );

  test(
    'numeric parsing rejects ambiguous decimals and preserves zero cost',
    () {
      expect(parseImportCost('PHP 1,250.50'), 1250.5);
      expect(parseImportCost('0'), 0);
      for (final input in ['1,25', '-1', 'Infinity', 'NaN', '1.000,50', '']) {
        expect(parseImportCost(input), isNull, reason: input);
      }
      expect(parseImportCount('2.0'), 2);
      expect(parseImportCount('2.1'), isNull);
    },
  );

  test('cashier cannot commit an import even with reviewed drafts', () async {
    Session.user = Session.user!.copyWith(role: 'cashier');
    await expectLater(
      importer.commit([draft('OIL')], filename: 'parts.csv'),
      throwsStateError,
    );
    expect(await db.select(db.products).get(), isEmpty);
  });
}
