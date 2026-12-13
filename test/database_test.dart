import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:motorshop/data/database.dart';

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<Product> product(String sku, {int qty = 10, double cost = 100}) async {
    final id = await db
        .into(db.products)
        .insert(
          ProductsCompanion.insert(
            sku: sku,
            barcode: 'BC-$sku',
            name: 'Part $sku',
            costPrice: Value(cost),
          ),
        );
    if (qty != 0) await db.moveStock(id, 'in', qty, unitCost: cost);
    return (db.select(db.products)..where((p) => p.id.equals(id))).getSingle();
  }

  Future<int> qtyOf(int id) async => (await (db.select(
    db.products,
  )..where((p) => p.id.equals(id))).getSingle()).quantity;

  /// Simple one-method sale. For cash, [tendered] defaults to the exact total.
  Future<Sale> sell(
    List<CartLine> cart, {
    double discount = 0,
    String method = 'cash',
    double? tendered,
    int? shiftId,
  }) {
    final total = money(cart.fold<double>(0, (s, l) => s + l.total) - discount);
    return db.checkout(
      cart: cart,
      discount: discount,
      payments: [PaymentLine(method, total)],
      cashTendered: method == 'cash' ? (tendered ?? total) : 0,
      cashier: 'Admin',
      shiftId: shiftId,
    );
  }

  test('default admin exists with PIN 1234 and can approve', () async {
    final users = await db.select(db.users).get();
    expect(users.single.role, 'admin');
    expect(await db.login(users.single.id, '1234'), isNotNull);
    expect(await db.login(users.single.id, '0000'), isNull);
    expect(await db.adminWithPin('1234'), isNotNull);
    expect(await db.adminWithPin('9999'), isNull);
  });

  test(
    'POS checkout lowers stock, gives change and numbers receipts',
    () async {
      final p = await product('A');
      final s1 = await sell([CartLine(p, 3)], discount: 50, tendered: 500);
      expect(s1.total, 325);
      expect(s1.changeGiven, 175);
      expect(await qtyOf(p.id), 7);
      final s2 = await sell([CartLine(p, 1)], method: 'gcash');
      expect(s1.receiptNo.endsWith('-0001'), isTrue);
      expect(s2.receiptNo.endsWith('-0002'), isTrue);
      expect(s2.paymentMethod, 'gcash');
    },
  );

  test(
    'checkout rejects mismatched payments, short cash and overselling',
    () async {
      final p = await product('A2', qty: 2);
      await expectLater(
        db.checkout(
          cart: [CartLine(p, 1)],
          discount: 0,
          payments: [PaymentLine('cash', 100)],
          cashTendered: 100,
        ),
        throwsStateError,
      );
      await expectLater(
        db.checkout(
          cart: [CartLine(p, 1)],
          discount: 0,
          payments: [PaymentLine('cash', 150)],
          cashTendered: 100,
        ),
        throwsStateError,
      );
      await expectLater(sell([CartLine(p, 3)]), throwsStateError);
      expect(await qtyOf(p.id), 2, reason: 'failed sales must not touch stock');
      expect(await db.select(db.sales).get(), isEmpty);
    },
  );

  test(
    'manual price overrides are rejected; fixed tier discounts are charged',
    () async {
      final p = await product('PO');
      await expectLater(
        sell([CartLine(p, 2, unitPrice: 120)]),
        throwsStateError,
      );
      final line = CartLine(p, 2, lineDiscount: 40);
      final sale = await sell([line]);
      expect(sale.total, 210);
      final item = (await db.itemsOf(sale.id)).single;
      expect(item.unitPrice, 125);
      expect(item.lineDiscount, 40);
    },
  );

  test('split payment records each method; cash goes to the drawer', () async {
    final p = await product('SP', cost: 800);
    final shift = await db.startShift(500, by: 'Admin');
    final s = await db.checkout(
      cart: [CartLine(p, 1)],
      discount: 0,
      payments: [
        PaymentLine('cash', 400),
        PaymentLine('gcash', 600, reference: 'GC123'),
      ],
      cashTendered: 500,
      shiftId: shift.id,
    );
    expect(s.paymentMethod, 'split');
    expect(s.changeGiven, 100);
    final pays = await db.paymentsOf(s.id);
    expect(
      {for (final x in pays) x.method: x.amount},
      {'cash': 400, 'gcash': 600},
    );
    final sum = await db.shiftSummary(shift);
    expect(sum.expectedCash, 900); // 500 opening + 400 cash
    expect(sum.byMethod, {'cash': 400, 'gcash': 600});
  });

  test(
    'charge to account creates an unpaid invoice without lowering stock twice',
    () async {
      final p = await product('AC', cost: 400);
      final c = await db.findOrCreateCustomer('Kuya Ben Repair');
      final s = await db.checkout(
        cart: [CartLine(p, 2)],
        discount: 0,
        payments: [PaymentLine('cash', 200), PaymentLine('account', 800)],
        cashTendered: 200,
        customerId: c,
        customerName: 'Kuya Ben Repair',
      );
      expect(await qtyOf(p.id), 8);
      final inv = await db.invoiceOfSale(s.id);
      expect(inv, isNotNull);
      expect(inv!.total, 1000);
      expect(inv.amountPaid, 200);
      expect(inv.status, 'partial');

      await expectLater(
        db.checkout(
          cart: [CartLine(p, 1)],
          discount: 0,
          payments: [PaymentLine('account', 500)],
        ),
        throwsStateError,
        reason: 'account needs a customer',
      );
    },
  );

  test(
    'void puts stock back, takes cash out of the drawer and is excluded from reports',
    () async {
      final p = await product('V', cost: 240);
      final shift = await db.startShift(1000);
      final s = await sell([CartLine(p, 2)], shiftId: shift.id);
      expect(await qtyOf(p.id), 8);
      await db.voidSale(
        s,
        reason: 'Wrong item',
        by: 'Admin',
        shiftId: shift.id,
      );
      expect(await qtyOf(p.id), 10);
      final sum = await db.shiftSummary(shift);
      expect(sum.expectedCash, 1000);
      expect(sum.voidCount, 1);
      expect(sum.salesCount, 0);
      final day = DateTime.now().subtract(const Duration(days: 1));
      expect(
        await db.soldLines(day, DateTime.now().add(const Duration(days: 1))),
        isEmpty,
      );
      await expectLater(
        db.voidSale(s, reason: 'again', shiftId: shift.id),
        throwsStateError,
      );
      final log = await db.watchAudit().first;
      expect(log.any((a) => a.action == 'Void sale'), isTrue);
    },
  );

  test(
    'partial return refunds the discounted amount and returns stock',
    () async {
      final p = await product('R', cost: 80);
      final shift = await db.startShift(0);
      // 4 x 100 = 400, line discount 40 -> 360, whole-sale discount 36 -> 324 (81 per unit)
      final s = await sell(
        [CartLine(p, 4, lineDiscount: 40)],
        discount: 36,
        shiftId: shift.id,
      );
      expect(s.total, 324);
      final item = (await db.itemsOf(s.id)).single;

      final r = await db.returnItems(
        s,
        {item.id: 1},
        method: 'cash',
        reason: 'Wrong size',
        shiftId: shift.id,
      );
      expect(r.amount, 81);
      expect(r.refundNo.startsWith('R-'), isTrue);
      expect(await qtyOf(p.id), 7);

      await expectLater(
        db.returnItems(s, {item.id: 4}, method: 'cash', shiftId: shift.id),
        throwsStateError,
      );
      await expectLater(
        db.voidSale(s, reason: 'x', shiftId: shift.id),
        throwsStateError,
        reason: 'no void after a partial return',
      );

      final sum = await db.shiftSummary(shift);
      expect(sum.expectedCash, 243); // 324 in, 81 out
      expect(sum.refundTotal, 81);

      final day = DateTime.now().subtract(const Duration(days: 1));
      final lines = await db.soldLines(
        day,
        DateTime.now().add(const Duration(days: 1)),
      );
      expect(lines.fold<int>(0, (s, l) => s + l.qty), 3);
      expect(lines.fold<double>(0, (s, l) => s + l.net), 243);
      expect(lines.fold<double>(0, (s, l) => s + l.profit), 243 - 240);
    },
  );

  test('cash refunds and voids need an open shift', () async {
    final p = await product('NS');
    final s = await sell([CartLine(p, 1)]);
    final item = (await db.itemsOf(s.id)).single;
    await expectLater(
      db.returnItems(s, {item.id: 1}, method: 'cash'),
      throwsStateError,
    );
    await expectLater(db.voidSale(s, reason: 'x'), throwsStateError);
    // A GCash refund doesn't touch the drawer, so it's fine without a shift.
    final r = await db.returnItems(s, {item.id: 1}, method: 'gcash');
    expect(r.amount, 125);
  });

  test(
    'shift: one at a time, cash in/out, close records the difference',
    () async {
      final shift = await db.startShift(1000, by: 'Ana');
      await expectLater(db.startShift(0), throwsStateError);
      final p = await product('SH', cost: 200);
      await sell([CartLine(p, 2)], shiftId: shift.id, tendered: 1000);
      await db.cashInOut(shift.id, -150, 'Merienda', by: 'Ana');
      await db.cashInOut(shift.id, 200, 'Change fund', by: 'Ana');
      final sum = await db.shiftSummary(shift);
      expect(sum.expectedCash, 1550); // 1000 + 500 - 150 + 200
      final closed = await db.closeShift(shift, 1540, by: 'Ana');
      expect(closed.closedAt, isNotNull);
      expect(closed.expectedCash, 1550);
      expect(closed.countedCash, 1540);
      expect(await db.openShift(), isNull);
    },
  );

  test('held sales keep lines, prices and discounts', () async {
    final p = await product('H');
    final id = await db.holdSale(
      'Customer with red Click',
      [CartLine(p, 2, unitPrice: 140, lineDiscount: 10)],
      cashier: 'Ana',
      customer: 'Jun',
    );
    final held = await db.watchHeldSales().first;
    expect(held.single.label, 'Customer with red Click');
    expect(held.single.data, contains('"unitPrice":140'));
    await db.deleteHeldSale(id);
    expect(await db.watchHeldSales().first, isEmpty);
  });

  test('top sellers rank by units sold, ignoring voided sales', () async {
    final a = await product('TA');
    final b = await product('TB');
    final shift = await db.startShift(0);
    await sell([CartLine(a, 1)], shiftId: shift.id);
    final big = await sell([CartLine(b, 5)], shiftId: shift.id);
    await sell([CartLine(b, 2)], shiftId: shift.id);
    expect(await db.topSellerIds(), [b.id, a.id]);
    await db.voidSale(big, reason: 'test', shiftId: shift.id);
    expect(await db.topSellerIds(), [b.id, a.id]); // 2 vs 1
  });

  test(
    'invoice payments update status; unpaid void restores stock only once',
    () async {
      final p = await product('B');
      final c = await db.findOrCreateCustomer('ACME Riders');
      final inv = await db.createInvoice(
        customerId: c,
        lines: [
          DraftLine(
            product: p,
            description: p.name,
            qty: 4,
            unitPrice: p.sellPrice,
          ),
          DraftLine(description: 'Delivery', qty: 1, unitPrice: 100),
        ],
        discount: 0,
        vatRate: 12,
        dueDate: DateTime.now().add(const Duration(days: 30)),
      );
      expect(inv.total, 600);
      expect(await qtyOf(p.id), 6);
      await db.startShift(0);
      await db.addInvoicePayment(inv.id, 200, 'cash');
      var now = await (db.select(
        db.invoices,
      )..where((i) => i.id.equals(inv.id))).getSingle();
      expect(now.status, 'partial');
      await db.addInvoicePayment(inv.id, 400, 'gcash');
      now = await (db.select(
        db.invoices,
      )..where((i) => i.id.equals(inv.id))).getSingle();
      expect(now.status, 'paid');
      await expectLater(db.voidInvoice(now), throwsStateError);
      expect(await qtyOf(p.id), 6);
      final unpaid = await db.createInvoice(
        customerId: c,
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
      );
      expect(await qtyOf(p.id), 5);
      await db.voidInvoice(unpaid);
      await db.voidInvoice(unpaid); // stale UI must never put stock back twice.
      expect(await qtyOf(p.id), 6);
    },
  );

  test('make invoice from a sale: paid, no double stock, only once', () async {
    final p = await product('C');
    final sale = await sell([CartLine(p, 2, lineDiscount: 20)]);
    expect(await qtyOf(p.id), 8);
    final inv = await db.invoiceFromSale(sale);
    expect(inv.status, 'paid');
    expect(inv.total, 230);
    expect(await qtyOf(p.id), 8);
    expect((await db.invoiceFromSale(sale)).id, inv.id);
  });

  test('receiving a purchase order adds stock and updates cost', () async {
    final p = await product('D', qty: 2, cost: 100);
    final sup = await db
        .into(db.suppliers)
        .insert(SuppliersCompanion.insert(name: 'Motor Parts Inc'));
    final poId = await db.savePurchaseOrder(
      supplierId: sup,
      lines: [(p, 20, 90.0)],
      status: 'ordered',
    );
    final po = await (db.select(
      db.purchaseOrders,
    )..where((x) => x.id.equals(poId))).getSingle();
    final items = await db.poItemsOf(poId);
    await db.receivePurchaseOrder(po, {items.single.$1.id: 18});
    final after = await (db.select(
      db.products,
    )..where((x) => x.id.equals(p.id))).getSingle();
    expect(after.quantity, 20);
    expect(after.costPrice, 90);
  });

  test(
    'report lines include POS sales and invoices, not invoices from sales',
    () async {
      final p = await product('E', cost: 100);
      final sale = await sell([CartLine(p, 2)]);
      await db.invoiceFromSale(sale);
      final c = await db.findOrCreateCustomer('Shop B');
      await db.createInvoice(
        customerId: c,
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
      );
      final from = DateTime.now().subtract(const Duration(days: 1));
      final lines = await db.soldLines(
        from,
        DateTime.now().add(const Duration(days: 1)),
      );
      expect(lines.fold<int>(0, (s, l) => s + l.qty), 3);
      expect(lines.fold<double>(0, (s, l) => s + l.profit), 75);
    },
  );

  test('settings round-trip and backup file is created', () async {
    await db.saveSettings({'shopName': 'JR Motorshop', 'vatRate': '12'});
    expect((await db.allSettings())['shopName'], 'JR Motorshop');
    final dir = await Directory.systemTemp.createTemp('ms');
    final path = '${dir.path}${Platform.pathSeparator}b.sqlite';
    await db.backupTo(path);
    expect(File(path).lengthSync(), greaterThan(0));
    await dir.delete(recursive: true);
  });
}
