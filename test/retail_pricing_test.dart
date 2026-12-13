import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:motorshop/data/database.dart';
import 'package:motorshop/main.dart' as app;
import 'package:motorshop/screens/pos_dialogs.dart';
import 'package:motorshop/screens/products_screen.dart';

void main() {
  late AppDatabase db;
  late Product product;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    app.db = db;
    final id = await db
        .into(db.products)
        .insert(
          ProductsCompanion.insert(
            sku: 'PART',
            barcode: 'PART',
            name: 'Test part',
            costPrice: const Value(100),
            quantity: const Value(10),
          ),
        );
    product = await (db.select(
      db.products,
    )..where((p) => p.id.equals(id))).getSingle();
  });
  tearDown(() => db.close());

  test(
    'retail derives from cost, rounds cents and follows cost changes',
    () async {
      expect(product.sellPrice, 125);
      expect(product.retailPrice, 130);
      await (db.update(db.products)..where((p) => p.id.equals(product.id)))
          .write(const ProductsCompanion(costPrice: Value(99.99)));
      product = await (db.select(
        db.products,
      )..where((p) => p.id.equals(product.id))).getSingle();
      expect(product.sellPrice, 124.99);
      expect(product.retailPrice, 129.99);
    },
  );

  test(
    'mixed selling and retail prices reach payment and saved receipt',
    () async {
      final selling = CartLine(product, 1);
      final retail = CartLine(product, 2)..selectPrice(PriceTier.retail);
      expect(retail.priceChanged, isFalse);
      expect(retail.total, 260);
      final sale = await db.checkout(
        cart: [selling, retail],
        discount: 0,
        payments: [PaymentLine('cash', 385)],
        cashTendered: 400,
      );
      expect(sale.total, 385);
      expect(sale.changeGiven, 15);
      final items = await (db.select(
        db.saleItems,
      )..where((i) => i.saleId.equals(sale.id))).get();
      expect(items.map((i) => i.unitPrice), [125, 130]);
    },
  );

  test(
    'held carts preserve retail; older held carts default to selling',
    () async {
      final line = CartLine(
        product,
        2,
        priceTier: PriceTier.retail,
        lineDiscount: 10,
      );
      await db.holdSale('Retail sale', [line]);
      final held = (await db.watchHeldSales().first).single;
      final (cart, _, _) = restoreHeld(held, [product]);
      expect(cart.single.priceTier, PriceTier.retail);
      expect(cart.single.unitPrice, 130);
      expect(cart.single.total, 250);
      final legacy = held.copyWith(
        data: jsonEncode({
          'lines': [
            {
              'productId': product.id,
              'qty': 1,
              'unitPrice': 999,
              'lineDiscount': 0,
            },
          ],
        }),
      );
      expect(restoreHeld(legacy, [product]).$1.single.unitPrice, 125);
    },
  );

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> mount(
    WidgetTester t,
    VoidCallback Function(BuildContext) action,
  ) async {
    t.view.physicalSize = const Size(1400, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      FluentApp(
        home: Builder(
          builder: (ctx) => ScaffoldPage(
            content: Button(onPressed: action(ctx), child: const Text('Open')),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open'));
    await settle(t);
  }

  Future<void> unmount(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  }

  testWidgets(
    'checkout choice updates amount due and commits the selected tier',
    (t) async {
      final cart = [CartLine(product, 2)];
      await mount(
        t,
        (ctx) => () {
          chooseCheckoutPrices(ctx, cart);
        },
      );
      expect(find.text('Amount due ₱250.00'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('checkout-price-0')));
      await settle(t);
      await t.tap(find.text('Retail (+30%) ₱130.00').last);
      await settle(t);
      expect(find.text('Amount due ₱260.00'), findsOneWidget);
      expect(cart.single.priceTier, PriceTier.selling);
      await t.tap(find.text('Continue to payment'));
      await settle(t);
      expect(cart.single.priceTier, PriceTier.retail);
      expect(cart.single.unitPrice, 130);
      await unmount(t);
    },
  );

  testWidgets('back from price selection leaves the cart unchanged', (t) async {
    final cart = [CartLine(product, 1)];
    await mount(
      t,
      (ctx) => () {
        chooseCheckoutPrices(ctx, cart);
      },
    );
    await t.tap(find.byKey(const ValueKey('checkout-price-0')));
    await settle(t);
    await t.tap(find.text('Retail (+30%) ₱130.00').last);
    await settle(t);
    await t.tap(find.text('Back'));
    await settle(t);
    expect(cart.single.priceTier, PriceTier.selling);
    expect(cart.single.unitPrice, 125);
    await unmount(t);
  });

  testWidgets('add product shows both automatic read-only prices', (t) async {
    await mount(
      t,
      (ctx) => () {
        showProductDialog(ctx);
      },
    );
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
    await settle(t);
    Finder field(String label) => find.descendant(
      of: find.widgetWithText(InfoLabel, label),
      matching: find.byType(TextBox),
    );
    await t.enterText(field('Cost price (₱)'), '200');
    await settle(t);
    final selling = t.widget<TextBox>(field('Selling price (+25%)'));
    final retail = t.widget<TextBox>(field('Retail price (+30%)'));
    expect(selling.readOnly, isTrue);
    expect(retail.readOnly, isTrue);
    expect(selling.controller!.text, '250.00');
    expect(retail.controller!.text, '260.00');
    await unmount(t);
  });
}
