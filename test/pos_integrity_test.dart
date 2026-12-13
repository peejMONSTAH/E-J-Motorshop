import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:motorshop/data/database.dart';

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<Product> part({
    double cost = 100,
    int stock = 10,
    String sku = 'A',
  }) async {
    final id = await db
        .into(db.products)
        .insert(
          ProductsCompanion.insert(
            sku: sku,
            barcode: sku,
            name: sku,
            costPrice: Value(cost),
            quantity: Value(stock),
          ),
        );
    return (db.select(db.products)..where((p) => p.id.equals(id))).getSingle();
  }

  Future<int> stock(Product p) async => (await (db.select(
    db.products,
  )..where((t) => t.id.equals(p.id))).getSingle()).quantity;
  Future<Sale> sell(
    List<CartLine> cart, {
    double discount = 0,
    double? limit,
    bool approved = false,
  }) {
    final amount = money(
      cart.fold<double>(0, (s, l) => s + l.total) - discount,
    );
    return db.checkout(
      cart: cart,
      discount: discount,
      payments: [PaymentLine('gcash', amount)],
      maxDiscountPct: limit,
      discountApproved: approved,
    );
  }

  Future<Invoice> invoice(Product p, {double paid = 0}) async {
    final customer = await db.findOrCreateCustomer('Customer');
    return db.createInvoice(
      customerId: customer,
      lines: [
        DraftLine(
          product: p,
          description: p.name,
          qty: 1,
          unitPrice: p.sellPrice,
        ),
      ],
      discount: 0,
      vatRate: 0,
      dueDate: DateTime.now(),
      amountPaid: paid,
    );
  }

  test('retail plus selling lines cannot oversell the same product', () async {
    final p = await part(stock: 5);
    await expectLater(
      sell([CartLine(p, 5), CartLine(p, 5, priceTier: PriceTier.retail)]),
      throwsStateError,
    );
    expect(await stock(p), 5);
    expect(await db.select(db.sales).get(), isEmpty);
    await sell([CartLine(p, 2), CartLine(p, 3, priceTier: PriceTier.retail)]);
    expect(await stock(p), 0);
  });

  test(
    'fixed tier prices cannot be bypassed in checkout or invoices',
    () async {
      final p = await part();
      await expectLater(sell([CartLine(p, 1, unitPrice: 1)]), throwsStateError);
      final customer = await db.findOrCreateCustomer('Shop');
      await expectLater(
        db.createInvoice(
          customerId: customer,
          lines: [
            DraftLine(product: p, description: p.name, qty: 1, unitPrice: 1),
          ],
          discount: 0,
          vatRate: 0,
          dueDate: DateTime.now(),
        ),
        throwsStateError,
      );
      expect(await stock(p), 10);
      expect(await db.select(db.invoices).get(), isEmpty);
    },
  );

  test(
    'combined discounts require approval even when each discount is within limit',
    () async {
      final p = await part();
      final cart = [CartLine(p, 1, lineDiscount: 12.5)];
      expect(combinedDiscountPct(cart, 11.25), closeTo(19, 0.001));
      await expectLater(
        sell(cart, discount: 11.25, limit: 10),
        throwsStateError,
      );
      expect(await stock(p), 10);
      final sale = await sell(cart, discount: 11.25, limit: 10, approved: true);
      expect(sale.total, 101.25);
    },
  );

  test('invoice discounts also require approval', () async {
    final p = await part();
    final customer = await db.findOrCreateCustomer('Shop');
    Future<Invoice> create(bool approved) => db.createInvoice(
      customerId: customer,
      lines: [
        DraftLine(
          product: p,
          description: p.name,
          qty: 1,
          unitPrice: p.sellPrice,
        ),
      ],
      discount: 25,
      vatRate: 0,
      dueDate: DateTime.now(),
      maxDiscountPct: 10,
      discountApproved: approved,
    );
    await expectLater(create(false), throwsStateError);
    expect((await create(true)).total, 100);
  });

  test(
    'invoice cash collections require an open shift and reconcile exactly once',
    () async {
      final p = await part();
      final inv = await invoice(p);
      await expectLater(
        db.addInvoicePayment(inv.id, 50, 'cash'),
        throwsStateError,
      );
      expect(await db.watchInvoicePayments(inv.id).first, isEmpty);
      final shift = await db.startShift(100);
      await db.addInvoicePayment(inv.id, 50, 'cash', shiftId: shift.id);
      expect((await db.shiftSummary(shift)).expectedCash, 150);
      await db.addInvoicePayment(inv.id, 75, 'gcash');
      expect((await db.shiftSummary(shift)).expectedCash, 150);
      await expectLater(
        db.addInvoicePayment(inv.id, 1, 'cash', shiftId: shift.id),
        throwsStateError,
      );
    },
  );

  test(
    'initial invoice cash payment records a collection and rejects closed shift',
    () async {
      final p = await part();
      await expectLater(invoice(p, paid: 50), throwsStateError);
      expect(await stock(p), 10);
      final shift = await db.startShift(0);
      await invoice(p, paid: 50);
      expect((await db.shiftSummary(shift)).expectedCash, 50);
      await db.closeShift(shift, 50);
      final inv = (await db.select(db.invoices).get()).single;
      await expectLater(
        db.addInvoicePayment(inv.id, 10, 'cash', shiftId: shift.id),
        throwsStateError,
      );
    },
  );

  test(
    'making a paid sale invoice does not count cash twice or block returns',
    () async {
      final p = await part();
      final shift = await db.startShift(0);
      final sale = await db.checkout(
        cart: [CartLine(p, 2)],
        discount: 0,
        payments: [PaymentLine('cash', 250)],
        cashTendered: 250,
        shiftId: shift.id,
      );
      final inv = await db.invoiceFromSale(sale);
      expect((await db.shiftSummary(shift)).expectedCash, 250);
      final item = (await db.itemsOf(sale.id)).single;
      final refund = await db.returnItems(
        sale,
        {item.id: 1},
        method: 'cash',
        shiftId: shift.id,
      );
      expect(refund.amount, 125);
      expect((await db.shiftSummary(shift)).expectedCash, 125);
      expect(await stock(p), 9);
      final current = await (db.select(
        db.invoices,
      )..where((i) => i.id.equals(inv.id))).getSingle();
      expect(current.total, 125);
      expect(current.amountPaid, 125);
      expect((await db.invoiceItemsOf(inv.id)).single.qty, 1);
      expect(
        (await db.watchInvoicePayments(inv.id).first).fold<double>(
          0,
          (s, p) => s + p.amount,
        ),
        125,
      );
    },
  );

  test('successive partial refunds cannot exceed paid cents', () async {
    final p = await part(cost: 0.8);
    final sale = await sell([CartLine(p, 3)], discount: 0.01);
    expect(sale.total, 2.99);
    final item = (await db.itemsOf(sale.id)).single;
    final amounts = <double>[];
    for (var i = 0; i < 3; i++) {
      amounts.add(
        (await db.returnItems(sale, {item.id: 1}, method: 'gcash')).amount,
      );
    }
    expect(amounts, [1, 0.99, 1]);
    expect(money(amounts.fold<double>(0, (a, b) => a + b)), 2.99);
    await expectLater(
      db.returnItems(sale, {item.id: 1}, method: 'gcash'),
      throwsStateError,
    );
  });

  test(
    'line rounding across a whole refund is capped at the amount paid',
    () async {
      final p = await part(cost: 0.8);
      final sale = await sell([CartLine(p, 1), CartLine(p, 1)], discount: 0.01);
      final items = await db.itemsOf(sale.id);
      final refund = await db.returnItems(sale, {
        for (final i in items) i.id: 1,
      }, method: 'gcash');
      expect(refund.amount, 1.99);
    },
  );

  test(
    'returns appear on refund date and preserve the original sales period',
    () async {
      final p = await part();
      final sale = await sell([CartLine(p, 1)]);
      final oldDay = DateTime(2025, 1, 10);
      await (db.update(db.sales)..where((s) => s.id.equals(sale.id))).write(
        SalesCompanion(createdAt: Value(oldDay)),
      );
      final item = (await db.itemsOf(sale.id)).single;
      await db.returnItems(sale, {item.id: 1}, method: 'gcash');
      final old = await db.soldLines(
        oldDay,
        oldDay.add(const Duration(days: 1)),
      );
      expect(old.single.net, 125);
      expect(old.single.qty, 1);
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final returned = await db.soldLines(
        today,
        today.add(const Duration(days: 1)),
      );
      expect(returned.single.net, -125);
      expect(returned.single.qty, -1);
      expect(returned.single.profit, -25);
    },
  );

  test(
    'partial deliveries stay open and cannot over-receive or receive zero',
    () async {
      final p = await part(stock: 0);
      final supplier = await db
          .into(db.suppliers)
          .insert(SuppliersCompanion.insert(name: 'Supplier'));
      final id = await db.savePurchaseOrder(
        supplierId: supplier,
        lines: [(p, 10, 100.0)],
        status: 'ordered',
      );
      Future<PurchaseOrder> read() => (db.select(
        db.purchaseOrders,
      )..where((p) => p.id.equals(id))).getSingle();
      final po = await read();
      final line = (await db.poItemsOf(id)).single.$1;
      await expectLater(
        db.receivePurchaseOrder(po, {line.id: 0}),
        throwsStateError,
      );
      await db.receivePurchaseOrder(po, {line.id: 4});
      expect((await read()).status, 'partially_received');
      expect((await read()).receivedAt, isNull);
      expect(await stock(p), 4);
      await expectLater(
        db.receivePurchaseOrder(po, {line.id: 7}),
        throwsStateError,
      );
      await db.receivePurchaseOrder(po, {
        line.id: 6,
      }); // stale order object must use fresh quantities.
      expect((await read()).status, 'received');
      expect(await stock(p), 10);
      await expectLater(
        db.receivePurchaseOrder(po, {line.id: 1}),
        throwsStateError,
      );
    },
  );

  test(
    'bank and check invoice collections stay supported without moving cash',
    () async {
      final p = await part();
      final inv = await invoice(p);
      final shift = await db.startShift(100);
      await db.addInvoicePayment(inv.id, 50, 'bank');
      await db.addInvoicePayment(inv.id, 75, 'check');
      expect((await db.shiftSummary(shift)).expectedCash, 100);
      expect(
        (await db.watchInvoicePayments(inv.id).first).map((p) => p.method),
        unorderedEquals(['check', 'bank']),
      );
    },
  );

  test(
    'report rounding agrees with sale and refund cents across multiple lines',
    () async {
      final p = await part();
      final sale = await sell([
        CartLine(p, 1),
        CartLine(p, 1),
      ], discount: 249.99);
      final now = DateTime.now();
      final start = DateTime(now.year, now.month, now.day);
      final end = start.add(const Duration(days: 1));
      final before = await db.soldLines(start, end);
      expect(money(before.fold<double>(0, (s, l) => s + l.net)), sale.total);
      final items = await db.itemsOf(sale.id);
      final refund = await db.returnItems(sale, {
        for (final i in items) i.id: 1,
      }, method: 'gcash');
      expect(refund.amount, sale.total);
      final after = await db.soldLines(start, end);
      expect(money(after.fold<double>(0, (s, l) => s + l.net)), 0);
    },
  );

  test(
    'unpaid invoice void is idempotent; paid and POS-linked voids are blocked',
    () async {
      final p = await part();
      final unpaid = await invoice(p);
      await db.voidInvoice(unpaid);
      await db.voidInvoice(unpaid);
      expect(await stock(p), 10);
      final sale = await sell([CartLine(p, 1)]);
      final linked = await db.invoiceFromSale(sale);
      await expectLater(db.voidInvoice(linked), throwsStateError);
      expect(await stock(p), 9);
    },
  );
}
