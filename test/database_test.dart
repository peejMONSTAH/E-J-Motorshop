import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:motorshop/data/database.dart';

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<Product> product(String sku, {int qty = 10, double cost = 100, double price = 150}) async {
    final id = await db.into(db.products).insert(ProductsCompanion.insert(
          sku: sku,
          barcode: 'BC-$sku',
          name: 'Part $sku',
          costPrice: Value(cost),
          sellPrice: Value(price),
        ));
    if (qty != 0) await db.moveStock(id, 'in', qty, unitCost: cost);
    return (db.select(db.products)..where((p) => p.id.equals(id))).getSingle();
  }

  Future<int> qtyOf(int id) async =>
      (await (db.select(db.products)..where((p) => p.id.equals(id))).getSingle()).quantity;

  test('default admin exists with PIN 1234', () async {
    final users = await db.select(db.users).get();
    expect(users.single.role, 'admin');
    expect(await db.login(users.single.id, '1234'), isNotNull);
    expect(await db.login(users.single.id, '0000'), isNull);
  });

  test('POS checkout lowers stock and numbers receipts', () async {
    final p = await product('A');
    final s1 = await db.checkout(
        cart: [CartLine(p, 3)], discount: 50, paymentMethod: 'cash', amountPaid: 500, cashier: 'Admin');
    expect(s1.total, 400);
    expect(s1.changeGiven, 100);
    expect(await qtyOf(p.id), 7);
    final s2 = await db.checkout(cart: [CartLine(p, 1)], discount: 0, paymentMethod: 'gcash', amountPaid: 150);
    expect(s1.receiptNo.endsWith('-0001'), isTrue);
    expect(s2.receiptNo.endsWith('-0002'), isTrue);
  });

  test('invoice lowers stock, payments update status, void restores stock', () async {
    final p = await product('B');
    final c = await db.findOrCreateCustomer('ACME Riders');
    final inv = await db.createInvoice(
      customerId: c,
      lines: [
        DraftLine(product: p, description: p.name, qty: 4, unitPrice: 150),
        DraftLine(description: 'Delivery', qty: 1, unitPrice: 100),
      ],
      discount: 0,
      vatRate: 12,
      dueDate: DateTime.now().add(const Duration(days: 30)),
    );
    expect(inv.total, 700);
    expect(inv.invoiceNo.startsWith('INV-'), isTrue);
    expect(await qtyOf(p.id), 6);

    await db.addInvoicePayment(inv.id, 200, 'cash');
    var now = await (db.select(db.invoices)..where((i) => i.id.equals(inv.id))).getSingle();
    expect(now.status, 'partial');
    await db.addInvoicePayment(inv.id, 500, 'gcash');
    now = await (db.select(db.invoices)..where((i) => i.id.equals(inv.id))).getSingle();
    expect(now.status, 'paid');

    await db.voidInvoice(now);
    expect(await qtyOf(p.id), 10);
  });

  test('invoice from a POS sale does not lower stock twice', () async {
    final p = await product('C');
    final sale = await db.checkout(cart: [CartLine(p, 2)], discount: 0, paymentMethod: 'cash', amountPaid: 300);
    expect(await qtyOf(p.id), 8);
    final inv = await db.invoiceFromSale(sale);
    expect(inv.status, 'paid');
    expect(await qtyOf(p.id), 8);
  });

  test('receiving a purchase order adds stock and updates cost', () async {
    final p = await product('D', qty: 2, cost: 100);
    final sup = await db.into(db.suppliers).insert(SuppliersCompanion.insert(name: 'Motor Parts Inc'));
    final poId = await db.savePurchaseOrder(supplierId: sup, lines: [(p, 20, 90.0)], status: 'ordered');
    final po = await (db.select(db.purchaseOrders)..where((x) => x.id.equals(poId))).getSingle();
    final items = await db.poItemsOf(poId);
    await db.receivePurchaseOrder(po, {items.single.$1.id: 18});
    final after = await (db.select(db.products)..where((x) => x.id.equals(p.id))).getSingle();
    expect(after.quantity, 20);
    expect(after.costPrice, 90);
    final done = await (db.select(db.purchaseOrders)..where((x) => x.id.equals(poId))).getSingle();
    expect(done.status, 'received');
  });

  test('report lines include POS sales and invoices, not invoices from sales', () async {
    final p = await product('E', cost: 100, price: 150);
    final sale = await db.checkout(cart: [CartLine(p, 2)], discount: 0, paymentMethod: 'cash', amountPaid: 300);
    await db.invoiceFromSale(sale);
    final c = await db.findOrCreateCustomer('Shop B');
    await db.createInvoice(
        customerId: c,
        lines: [DraftLine(product: p, description: p.name, qty: 1, unitPrice: 150)],
        discount: 0,
        vatRate: 0,
        dueDate: DateTime.now());
    final from = DateTime.now().subtract(const Duration(days: 1));
    final lines = await db.soldLines(from, DateTime.now().add(const Duration(days: 1)));
    expect(lines.fold<int>(0, (s, l) => s + l.qty), 3);
    expect(lines.fold<double>(0, (s, l) => s + l.profit), 150);
  });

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
