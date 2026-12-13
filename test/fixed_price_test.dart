import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:motorshop/data/database.dart';

void main() {
  test(
    'product prices use fixed markup on insert, cost change and override',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final id = await db
          .into(db.products)
          .insert(
            ProductsCompanion.insert(
              sku: 'MARKUP',
              barcode: 'MARKUP',
              name: 'Part',
              costPrice: const Value(100),
              sellPrice: const Value(999),
            ),
          );
      Future<Product> read() =>
          (db.select(db.products)..where((p) => p.id.equals(id))).getSingle();
      expect((await read()).sellPrice, 125);
      await (db.update(db.products)..where((p) => p.id.equals(id))).write(
        const ProductsCompanion(costPrice: Value(99.99)),
      );
      expect((await read()).sellPrice, 124.99);
      await (db.update(db.products)..where((p) => p.id.equals(id))).write(
        const ProductsCompanion(sellPrice: Value(1)),
      );
      expect((await read()).sellPrice, 124.99);
    },
  );
}
