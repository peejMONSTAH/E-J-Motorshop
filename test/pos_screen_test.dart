import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:motorshop/data/database.dart';
import 'package:motorshop/main.dart';
import 'package:motorshop/screens/pos_screen.dart';

void main() {
  setUpAll(() async {
    db = AppDatabase(NativeDatabase.memory());
    final brakes = await db.ensureCategory('Brakes');
    for (final (sku, name, qty, cat) in [
      ('BP-01', 'Brake pad front', 5, brakes),
      ('OIL-1L', 'Engine oil 1L', 3, null),
    ]) {
      final id = await db
          .into(db.products)
          .insert(
            ProductsCompanion.insert(
              sku: sku,
              barcode: 'BC-$sku',
              name: name,
              costPrice: const Value(200),
              sellPrice: const Value(250),
              categoryId: Value(cat),
            ),
          );
      await db.moveStock(id, 'in', qty);
    }
    await db.startShift(1000, by: 'Admin');
  });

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
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
    await settle(t);
  }

  Future<void> unmount(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  }

  Finder searchBox() => find.byType(TextBox).first;
  Future<void> enter(WidgetTester t, String text) async {
    await t.enterText(searchBox(), text);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
  }

  testWidgets('shows retail first; scanning adds a retail cart line', (
    t,
  ) async {
    await pumpPos(t);
    expect(find.text('Brake pad front'), findsOneWidget);
    expect(find.text('Engine oil 1L'), findsOneWidget);
    expect(find.text('₱260.00'), findsWidgets);
    expect(find.textContaining('Shift open'), findsOneWidget);
    await enter(t, 'BC-BP-01');
    expect(find.text('1 item'), findsOneWidget);
    expect(find.text('Retail ₱260.00 each'), findsOneWidget);
    expect(find.text('×1'), findsOneWidget);
    await enter(t, 'BC-BP-01');
    expect(find.text('2 items'), findsOneWidget);
    expect(find.text('Retail ₱260.00 each'), findsOneWidget);
    await unmount(t);
  });

  testWidgets(
    'typing filters, Enter adds the single match, clicking a tile adds too',
    (t) async {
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
    },
  );

  testWidgets('"3*" then a scan adds three; stock limit is enforced', (
    t,
  ) async {
    await pumpPos(t);
    await enter(t, '3*BC-BP-01');
    expect(find.text('3 items'), findsOneWidget);
    await enter(t, '3*BC-BP-01');
    expect(find.text('3 items'), findsOneWidget);
    await t.pump(const Duration(seconds: 15));
    await unmount(t);
  });

  testWidgets('category tab narrows the products', (t) async {
    await pumpPos(t);
    await t.tap(find.text('Brakes'));
    await settle(t);
    expect(find.text('Brake pad front'), findsOneWidget);
    expect(find.text('Engine oil 1L'), findsNothing);
    await unmount(t);
  });

  testWidgets('Pay defaults to retail; selling is still available', (t) async {
    await pumpPos(t);
    await t.tap(find.text('Brake pad front'));
    await settle(t);
    await t.tap(find.text('Pay  (F9)'));
    await settle(t);
    expect(find.text('Choose selling or retail'), findsOneWidget);
    expect(find.text('Amount due ₱260.00'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('checkout-price-0')));
    await settle(t);
    expect(find.text('Selling (+25%) ₱250.00'), findsWidgets);
    await t.tap(find.text('Selling (+25%) ₱250.00').last);
    await settle(t);
    expect(find.text('Amount due ₱250.00'), findsOneWidget);
    await t.tap(find.text('Continue to payment'));
    await settle(t);
    expect(find.text('Amount due'), findsOneWidget);
    await t.tap(find.text('₱500'));
    await settle(t);
    expect(find.text('₱250.00'), findsWidgets);
    await t.tap(find.widgetWithText(ToggleButton, 'Split'));
    await settle(t);
    expect(find.text('Remaining ₱250.00'), findsOneWidget);
    await t.tap(find.text('Back'));
    await settle(t);
    await unmount(t);
  });
}
