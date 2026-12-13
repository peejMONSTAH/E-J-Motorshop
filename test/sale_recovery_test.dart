import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:motorshop/data/database.dart';
import 'package:motorshop/main.dart' as app;
import 'package:motorshop/screens/pos_screen.dart';
import 'package:motorshop/screens/ui.dart';
import 'package:motorshop/services/sale_draft.dart';
import 'package:motorshop/services/session.dart';

void main() {
  late AppDatabase db;
  late Product product;
  late SaleDraftStore store;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    app.db = db;
    Session.user = await db.select(db.users).getSingle();
    Session.settings = {};
    await db
        .into(db.products)
        .insert(
          ProductsCompanion.insert(
            sku: 'OIL',
            barcode: '00123',
            name: 'Engine oil',
            costPrice: const Value(100),
            quantity: const Value(10),
          ),
        );
    product = await db.select(db.products).getSingle();
    store = SaleDraftStore(
      db,
      userId: Session.user!.id,
      station: Session.stationName,
    );
  });
  tearDown(() async {
    await store.flush();
    Session.user = null;
    Session.settings = {};
    await db.close();
  });
  SaleDraft snapshot(int qty) => store.snapshot([
    CartLine(product, qty, priceTier: PriceTier.retail, lineDiscount: 5),
  ], discount: 10)!;

  test(
    'ordered frozen snapshots preserve latest quantities, tiers and discounts',
    () async {
      store.save(snapshot(1));
      store.save(snapshot(2));
      await store.flush();
      final restored = await SaleDraftStore(
        db,
        userId: Session.user!.id,
        station: Session.stationName,
      ).load();
      final line = (restored!.data['lines'] as List).single;
      expect(line['qty'], 2);
      expect(line['priceTier'], 'retail');
      expect(line['lineDiscount'], 5);
      expect(restored.data['discount'], 10);
    },
  );
  test('drafts stay isolated by cashier and station', () async {
    store.save(snapshot(2));
    await store.flush();
    expect(
      await SaleDraftStore(
        db,
        userId: 999,
        station: Session.stationName,
      ).load(),
      isNull,
    );
    expect(
      await SaleDraftStore(
        db,
        userId: Session.user!.id,
        station: 'Other counter',
      ).load(),
      isNull,
    );
    expect(await store.load(), isNotNull);
  });
  test('invalid saved data is rejected without deleting it', () async {
    await db.saveSettings({store.key: '{broken'});
    await expectLater(store.load(), throwsA(anything));
    expect((await db.allSettings())[store.key], '{broken');
  });
  test('atomic checkout clears draft only when sale commits', () async {
    store.save(snapshot(1));
    await store.flush();
    await db.startShift(0);
    await expectLater(
      db.transaction(() async {
        await store.writeInTransaction(null);
        throw StateError('interrupted');
      }),
      throwsStateError,
    );
    expect(await store.load(), isNotNull);
    await db.transaction(() async {
      await db.checkout(
        cart: [CartLine(product, 1, priceTier: PriceTier.retail)],
        discount: 0,
        payments: [PaymentLine('cash', 130)],
        cashTendered: 130,
      );
      await store.writeInTransaction(null);
    });
    store.acceptCommitted(null);
    expect(await store.load(), isNull);
    expect((await db.select(db.sales).get()).length, 1);
    expect((await db.select(db.products).getSingle()).quantity, 9);
  });
  test(
    'failed held-sale transfer retains draft and rolls back held entry',
    () async {
      store.save(snapshot(2));
      await store.flush();
      await expectLater(
        db.transaction(() async {
          await db.holdSale('Held', [CartLine(product, 2)]);
          await store.writeInTransaction(null);
          throw StateError('interrupted');
        }),
        throwsStateError,
      );
      expect(await store.load(), isNotNull);
      expect(await db.select(db.heldSales).get(), isEmpty);
    },
  );

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await t.pump();
  }

  Future<GlobalKey<PosScreenState>> mount(WidgetTester t) async {
    t.view.physicalSize = const Size(1400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final key = GlobalKey<PosScreenState>();
    await t.pumpWidget(
      FluentApp(
        theme: workshopTheme(),
        home: PosScreen(key: key),
      ),
    );
    await settle(t);
    return key;
  }

  Future<void> unmount(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await settle(t);
  }

  testWidgets('autosaved sale is offered and restored after reopening POS', (
    t,
  ) async {
    await mount(t);
    await t.tap(find.text('Engine oil'));
    await settle(t);
    await unmount(t);
    expect(await store.load(), isNotNull);
    await mount(t);
    expect(find.text('Recover unfinished sale?'), findsOneWidget);
    await t.tap(find.text('Restore sale'));
    await settle(t);
    expect(find.text('Retail ₱130.00 each'), findsOneWidget);
    expect(t.takeException(), isNull);
    await unmount(t);
  });
  testWidgets('close/signout guard keeps editing or flushes the saved draft', (
    t,
  ) async {
    final key = await mount(t);
    await t.tap(find.text('Engine oil'));
    await settle(t);
    final cancelled = key.currentState!.confirmLeave('close');
    await settle(t);
    await t.tap(find.text('Keep editing'));
    await settle(t);
    expect(await cancelled, isFalse);
    final accepted = key.currentState!.confirmLeave('sign out');
    await settle(t);
    await t.tap(find.text('Save draft and sign out'));
    await settle(t);
    expect(await accepted, isTrue);
    expect(await store.load(), isNotNull);
    expect(t.takeException(), isNull);
    await unmount(t);
  });
}
