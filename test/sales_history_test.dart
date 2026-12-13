import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:motorshop/data/database.dart';
import 'package:motorshop/main.dart' as app;
import 'package:motorshop/screens/dashboard_screen.dart';
import 'package:motorshop/screens/sales_history_screen.dart';
import 'package:motorshop/services/session.dart';

void main() {
  late AppDatabase db;
  late Product oil;
  late Product pads;
  late Sale sale1;
  late Sale sale2;
  late Shift shift;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    app.db = db;
    Session.user = await db.select(db.users).getSingle();
    Session.settings = {'shopName': 'Test Motorshop'};

    final oilId = await db.into(db.products).insert(
          ProductsCompanion.insert(
            sku: 'OIL-1040',
            barcode: 'BC-OIL',
            name: 'Engine oil 1L',
            costPrice: const Value(180),
            quantity: const Value(20),
          ),
        );
    final padsId = await db.into(db.products).insert(
          ProductsCompanion.insert(
            sku: 'BP-CLK',
            barcode: 'BC-BP',
            name: 'Brake pads',
            costPrice: const Value(100),
            quantity: const Value(15),
          ),
        );

    oil = await (db.select(db.products)..where((p) => p.id.equals(oilId)))
        .getSingle();
    pads = await (db.select(db.products)..where((p) => p.id.equals(padsId)))
        .getSingle();

    shift = await db.startShift(1000, by: 'Cashier');

    // Sale 1: completed, cash, customer "Juan Dela Cruz"
    final sale1Total = oil.sellPrice * 2;
    sale1 = await db.checkout(
      cart: [CartLine(oil, 2)],
      discount: 0,
      payments: [PaymentLine('cash', sale1Total)],
      cashTendered: sale1Total,
      customerName: 'Juan Dela Cruz',
      cashier: 'Cashier',
    );

    // Sale 2: completed, gcash, customer "Maria Santos"
    final sale2Total = pads.sellPrice;
    sale2 = await db.checkout(
      cart: [CartLine(pads, 1)],
      discount: 0,
      payments: [PaymentLine('gcash', sale2Total, reference: 'GC123456')],
      cashTendered: 0,
      customerName: 'Maria Santos',
      cashier: 'Cashier',
    );
  });

  tearDown(() async {
    Session.user = null;
    Session.settings = {};
    await db.close();
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpScreen(WidgetTester t, Widget screen) async {
    t.view.physicalSize = const Size(1400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(FluentApp(home: screen));
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
    await settle(t);
  }

  Future<void> unmount(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  }

  testWidgets('displays sales in list and shows total summary', (t) async {
    await pumpScreen(t, const SalesHistoryScreen());

    expect(find.text('#${sale1.receiptNo}'), findsOneWidget);
    expect(find.text('#${sale2.receiptNo}'), findsOneWidget);
    expect(find.text('Juan Dela Cruz · Cashier'), findsOneWidget);
    expect(find.text('Maria Santos · Cashier'), findsOneWidget);
    expect(find.text('₱575.00'), findsWidgets); // 450 + 125

    await unmount(t);
  });

  testWidgets('searching by customer or receipt filters the sales list', (t) async {
    await pumpScreen(t, const SalesHistoryScreen());

    final searchBox = find.byType(TextBox).first;
    await t.enterText(searchBox, 'Juan');
    await settle(t);

    expect(find.text('#${sale1.receiptNo}'), findsOneWidget);
    expect(find.text('#${sale2.receiptNo}'), findsNothing);

    await t.enterText(searchBox, sale2.receiptNo);
    await settle(t);

    expect(find.text('#${sale1.receiptNo}'), findsNothing);
    expect(find.text('#${sale2.receiptNo}'), findsOneWidget);

    await unmount(t);
  });

  testWidgets('selecting a sale reveals the detail panel with items and payments', (
    t,
  ) async {
    await pumpScreen(t, const SalesHistoryScreen());

    expect(
      find.text('Select a sale to view items, payments, and actions.'),
      findsOneWidget,
    );

    await t.tap(find.text('#${sale1.receiptNo}'));
    await settle(t);

    expect(find.text('Receipt #${sale1.receiptNo}'), findsWidgets);
    expect(find.text('2 × Engine oil 1L'), findsOneWidget);
    expect(find.text('Reprint receipt'), findsOneWidget);
    expect(find.text('Return items…'), findsOneWidget);
    expect(find.text('Void sale…'), findsOneWidget);
    expect(find.text('Make invoice'), findsOneWidget);
    expect(find.text('Cash'), findsWidgets);

    await unmount(t);
  });

  testWidgets('status filter hides void sales when filtered to completed', (t) async {
    await db.voidSale(sale1, reason: 'Test void', by: 'Admin', shiftId: shift.id);

    await pumpScreen(t, const SalesHistoryScreen());

    expect(find.text('#${sale1.receiptNo}'), findsOneWidget);
    expect(find.text('#${sale2.receiptNo}'), findsOneWidget);
    expect(find.text('Void'), findsWidgets);

    await t.tap(find.widgetWithText(ToggleButton, 'Completed'));
    await settle(t);

    expect(find.text('#${sale1.receiptNo}'), findsNothing);
    expect(find.text('#${sale2.receiptNo}'), findsOneWidget);

    await t.tap(find.widgetWithText(ToggleButton, 'Void'));
    await settle(t);

    expect(find.text('#${sale1.receiptNo}'), findsOneWidget);
    expect(find.text('#${sale2.receiptNo}'), findsNothing);

    await unmount(t);
  });

  testWidgets('Dashboard displays recent sales and links to sales history', (t) async {
    var openedSalesHistory = false;

    await pumpScreen(
      t,
      DashboardScreen(
        onOpenStock: () {},
        onOpenSalesHistory: () => openedSalesHistory = true,
      ),
    );

    expect(find.text('Recent sales today'), findsOneWidget);
    expect(find.text('#${sale1.receiptNo}'), findsOneWidget);
    expect(find.text('#${sale2.receiptNo}'), findsOneWidget);

    await t.tap(find.text('View sales history'));
    await settle(t);

    expect(openedSalesHistory, isTrue);

    await unmount(t);
  });

  testWidgets('HomeShell includes Sales History navigation item', (t) async {
    await pumpScreen(t, const app.HomeShell());

    expect(find.text('Sales History'), findsOneWidget);

    await t.tap(find.text('Sales History'));
    await settle(t);

    expect(find.text('#${sale1.receiptNo}'), findsOneWidget);
    expect(find.text('#${sale2.receiptNo}'), findsOneWidget);

    await unmount(t);
  });
}
