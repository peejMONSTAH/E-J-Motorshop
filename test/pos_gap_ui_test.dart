import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:motorshop/data/database.dart';
import 'package:motorshop/screens/pos_dialogs.dart';

void main() {
  late AppDatabase db;
  late Product product;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    final id = await db
        .into(db.products)
        .insert(
          ProductsCompanion.insert(
            sku: 'HELD',
            barcode: 'HELD',
            name: 'Held part',
            costPrice: const Value(100),
            quantity: const Value(3),
          ),
        );
    product = await (db.select(
      db.products,
    )..where((p) => p.id.equals(id))).getSingle();
  });
  tearDown(() => db.close());

  test(
    'held discounts survive resumption and clamp to remaining subtotal',
    () async {
      await db.holdSale('Discounted', [CartLine(product, 2)], discount: 30);
      final held = (await db.watchHeldSales().first).single;
      expect(heldSaleDiscount(held, 250), 30);
      expect(heldSaleDiscount(held, 20), 20);
      final legacy = held.copyWith(data: jsonEncode({'lines': []}));
      expect(heldSaleDiscount(legacy, 250), 0);
    },
  );

  test(
    'held mixed price lines share stock and reduced lines clamp discounts',
    () async {
      await db.holdSale('Mixed', [
        CartLine(product, 2, priceTier: PriceTier.retail),
        CartLine(product, 2, lineDiscount: 200),
      ]);
      final held = (await db.watchHeldSales().first).single;
      final (cart, _, notes) = restoreHeld(held, [product]);
      expect(cart.map((line) => line.qty), [2, 1]);
      expect(cart.last.lineDiscount, 125);
      expect(cart.last.total, 0);
      expect(notes, isNotEmpty);
    },
  );
}
