import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:motorshop/data/database.dart';
import 'package:motorshop/main.dart';
import 'package:motorshop/screens/pos_screen.dart';

void main() {
  setUpAll(() async {
    db = AppDatabase(NativeDatabase.memory());
    for (final (sku, name, qty) in [('BP-01', 'Brake pad front', 5), ('OIL-1L', 'Engine oil 1L', 3)]) {
      final id = await db.into(db.products).insert(ProductsCompanion.insert(
          sku: sku, barcode: 'BC-$sku', name: name, sellPrice: const Value(250)));
      await db.moveStock(id, 'in', qty);
    }
  });

  // pumpAndSettle never finishes here (the text cursor keeps blinking), so pump a fixed second.
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpPos(WidgetTester t) async {
    t.view.physicalSize = const Size(1600, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const FluentApp(home: PosScreen()));
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
    await settle(t);
  }

  // Drift closes its stream queries on a short timer; let it fire before the test ends.
  Future<void> unmount(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  }

  Finder searchBox() => find.byType(TextBox).first;

  testWidgets('shows products, scanning a barcode adds it to the cart', (t) async {
    await pumpPos(t);
    expect(find.text('Brake pad front'), findsOneWidget);
    expect(find.text('Engine oil 1L'), findsOneWidget);

    await t.enterText(searchBox(), 'BC-BP-01');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);

    expect(find.text('1 item'), findsOneWidget);
    expect(find.text('×1'), findsOneWidget);
    await unmount(t);
  });

  testWidgets('typing filters, Enter adds the single match, clicking a tile adds too', (t) async {
    await pumpPos(t);
    await t.enterText(searchBox(), 'oil');
    await t.pump();
    expect(find.text('Brake pad front'), findsNothing);

    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
    expect(find.text('1 item'), findsOneWidget);

    await t.tap(find.text('Brake pad front'));
    await settle(t);
    expect(find.text('2 items'), findsOneWidget);
    await unmount(t);
  });

  testWidgets('Pay opens the payment dialog; cash amount enables Complete sale', (t) async {
    await pumpPos(t);
    await t.tap(find.text('Brake pad front'));
    await settle(t);
    await t.tap(find.text('Pay  (F9)'));
    await settle(t);
    expect(find.text('Amount due'), findsOneWidget);

    FilledButton complete() =>
        t.widget<FilledButton>(find.ancestor(of: find.text('Complete sale'), matching: find.byType(FilledButton)));
    expect(complete().onPressed, isNull, reason: 'no cash entered yet');

    await t.tap(find.text('₱500'));
    await settle(t);
    expect(complete().onPressed, isNotNull);
    expect(find.text('₱250.00'), findsWidgets); // change for ₱500 on a ₱250 sale

    await t.tap(find.text('Back'));
    await settle(t);
    await unmount(t);
  });
}
