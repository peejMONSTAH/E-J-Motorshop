import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../data/database.dart';
import 'esc_pos.dart';
import 'session.dart';

// The built-in PDF font has no peso sign, so printed documents use "PHP".
String _php(double v) => NumberFormat('#,##0.00').format(v);
final _date = DateFormat('MMM d, yyyy');

/// VAT-inclusive breakdown: returns (vatable sales, VAT amount).
(double, double) vatSplit(double total, double rate) {
  if (rate <= 0) return (total, 0);
  final vatable = total / (1 + rate / 100);
  return (vatable, total - vatable);
}

const _methodNames = {
  'cash': 'Cash',
  'gcash': 'GCash',
  'card': 'Card',
  'account': 'Charged to account',
  'split': 'Split',
};
String methodName(String m) => _methodNames[m] ?? m;

pw.Page _roll80(
  List<pw.Widget> Function(pw.TextStyle small, pw.TextStyle bold) body,
) {
  const small = pw.TextStyle(fontSize: 8);
  final bold = pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold);
  return pw.Page(
    pageFormat: PdfPageFormat.roll80.copyWith(
      marginLeft: 8,
      marginRight: 8,
      marginTop: 8,
      marginBottom: 8,
    ),
    build: (_) => pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Center(
          child: pw.Text(
            Session.shopName,
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
          ),
        ),
        if (Session.shopAddress.isNotEmpty)
          pw.Center(
            child: pw.Text(
              Session.shopAddress,
              style: small,
              textAlign: pw.TextAlign.center,
            ),
          ),
        if (Session.shopPhone.isNotEmpty)
          pw.Center(child: pw.Text(Session.shopPhone, style: small)),
        if (Session.shopTin.isNotEmpty)
          pw.Center(child: pw.Text('TIN ${Session.shopTin}', style: small)),
        pw.SizedBox(height: 6),
        ...body(small, bold),
      ],
    ),
  );
}

pw.Widget _line(String l, String r, pw.TextStyle style) => pw.Row(
  children: [
    pw.Expanded(child: pw.Text(l, style: style)),
    pw.Text(r, style: style),
  ],
);

/// Sends a document to the chosen receipt printer when [direct] is set and a
/// printer is configured; otherwise opens the normal print dialog.
Future<void> _output(
  pw.Document doc,
  String name, {
  bool direct = false,
}) async {
  final printerName = Session.receiptPrinter;
  if (direct && printerName.isNotEmpty) {
    final printers = await Printing.listPrinters();
    final printer = printers.where((p) => p.name == printerName).firstOrNull;
    if (printer != null) {
      final ok = await Printing.directPrintPdf(
        printer: printer,
        onLayout: (_) => doc.save(),
        name: name,
      );
      if (ok) return;
    }
  }
  await Printing.layoutPdf(onLayout: (_) => doc.save(), name: name);
}

/// 80mm thermal receipt. Loads items, payments and refunds itself so a reprint
/// always shows the sale as it is now (voided, partly returned...).
Future<void> printReceipt(
  AppDatabase db,
  Sale sale, {
  bool direct = false,
  bool reprint = false,
}) async {
  final items = await db.itemsOf(sale.id);
  final pays = await db.paymentsOf(sale.id);
  final refunds = await db.refundsOf(sale.id);

  if (Session.isEscPosPrinter && Session.printerIp.isNotEmpty) {
    final raw = EscPosBuilder.buildReceipt(
      sale: sale,
      items: items,
      payments: pays,
      refunds: refunds,
      columns: Session.printerColumns,
      kickDrawer: Session.kickDrawerOnSale && !reprint,
    );
    final printed = await EscPosPrinter.printToNetwork(
      host: Session.printerIp,
      port: Session.printerPort,
      bytes: raw,
    );
    if (printed) {
      return;
    }
  }
  final (vatable, vat) = vatSplit(sale.total, Session.vatRate);
  final doc = pw.Document();
  doc.addPage(
    _roll80(
      (small, bold) => [
        if (sale.status == 'void')
          pw.Center(
            child: pw.Text(
              '*** VOID ***',
              style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
            ),
          ),
        if (reprint) pw.Center(child: pw.Text('REPRINT', style: bold)),
        _line(
          'Receipt #${sale.receiptNo}',
          DateFormat('yyyy-MM-dd HH:mm').format(sale.createdAt),
          small,
        ),
        if (sale.cashier != null) _line('Cashier: ${sale.cashier}', '', small),
        if (sale.customerName != null)
          _line('Customer: ${sale.customerName}', '', small),
        pw.Divider(borderStyle: pw.BorderStyle.dashed),
        for (final i in items) ...[
          pw.Text(i.name, style: small),
          _line(
            '  ${i.qty} x ${_php(i.unitPrice)}',
            _php(i.qty * i.unitPrice),
            small,
          ),
          if (i.lineDiscount > 0)
            _line('    less discount', '-${_php(i.lineDiscount)}', small),
          if (i.returnedQty > 0)
            _line('    returned: ${i.returnedQty}', '', small),
        ],
        pw.Divider(borderStyle: pw.BorderStyle.dashed),
        _line('Subtotal', _php(sale.subtotal), small),
        if (sale.discount > 0)
          _line('Discount', '-${_php(sale.discount)}', small),
        _line('TOTAL (PHP)', _php(sale.total), bold),
        pw.SizedBox(height: 4),
        for (final p in pays)
          _line(
            '${methodName(p.method)}${p.reference == null ? '' : ' (${p.reference})'}',
            _php(p.method == 'cash' ? p.amount + sale.changeGiven : p.amount),
            small,
          ),
        if (sale.changeGiven > 0)
          _line('Change', _php(sale.changeGiven), small),
        if (refunds.isNotEmpty) ...[
          pw.SizedBox(height: 4),
          for (final r in refunds)
            _line('Refund ${r.refundNo}', '-${_php(r.amount)}', small),
        ],
        if (vat > 0) ...[
          pw.SizedBox(height: 4),
          _line('VATable sales', _php(vatable), small),
          _line(
            'VAT (${Session.vatRate.toStringAsFixed(0)}%)',
            _php(vat),
            small,
          ),
        ],
        if (sale.status == 'void' && sale.voidReason != null) ...[
          pw.SizedBox(height: 4),
          pw.Text('Voided: ${sale.voidReason}', style: small),
        ],
        pw.SizedBox(height: 10),
        pw.Center(child: pw.Text(Session.receiptFooter, style: small)),
      ],
    ),
  );
  await _output(doc, 'receipt-${sale.receiptNo}', direct: direct);
}

/// Slip for the customer (and the drawer) when items are returned.
Future<void> printRefundSlip(
  AppDatabase db,
  Refund refund,
  Sale sale, {
  bool direct = false,
}) async {
  final lines = await db.refundItemsOf(refund.id);
  final names = {for (final i in await db.itemsOf(sale.id)) i.id: i.name};
  final doc = pw.Document();
  doc.addPage(
    _roll80(
      (small, bold) => [
        pw.Center(
          child: pw.Text(
            'REFUND',
            style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
          ),
        ),
        _line(
          'Refund #${refund.refundNo}',
          DateFormat('yyyy-MM-dd HH:mm').format(refund.createdAt),
          small,
        ),
        _line('Original receipt', sale.receiptNo, small),
        if (refund.byUser != null) _line('By: ${refund.byUser}', '', small),
        pw.Divider(borderStyle: pw.BorderStyle.dashed),
        for (final l in lines)
          _line(
            '${l.qty} x ${names[l.saleItemId] ?? 'Item'}',
            _php(l.amount),
            small,
          ),
        pw.Divider(borderStyle: pw.BorderStyle.dashed),
        _line(
          'REFUNDED (${methodName(refund.method)})',
          _php(refund.amount),
          bold,
        ),
        if (refund.reason != null) ...[
          pw.SizedBox(height: 4),
          pw.Text('Reason: ${refund.reason}', style: small),
        ],
        pw.SizedBox(height: 16),
        pw.Text('Customer signature: ____________________', style: small),
      ],
    ),
  );
  await _output(doc, 'refund-${refund.refundNo}', direct: direct);
}

/// End-of-shift (Z) report: sales by method, cash drawer reconciliation.
Future<void> printZReport(ShiftSummary s) async {
  final sh = s.shift;
  final dt = DateFormat('yyyy-MM-dd HH:mm');
  final diff = sh.countedCash == null ? null : sh.countedCash! - s.expectedCash;
  final doc = pw.Document();
  doc.addPage(
    _roll80(
      (small, bold) => [
        pw.Center(
          child: pw.Text(
            sh.closedAt == null ? 'SHIFT REPORT (X)' : 'END OF SHIFT (Z)',
            style: bold,
          ),
        ),
        _line('Shift #${sh.id}', '', small),
        _line(
          'Opened',
          '${dt.format(sh.openedAt)} ${sh.openedBy ?? ''}',
          small,
        ),
        if (sh.closedAt != null)
          _line(
            'Closed',
            '${dt.format(sh.closedAt!)} ${sh.closedBy ?? ''}',
            small,
          ),
        pw.Divider(borderStyle: pw.BorderStyle.dashed),
        _line('Sales', '${s.salesCount}', small),
        _line('Sales total', _php(s.salesTotal), bold),
        for (final e in s.byMethod.entries)
          _line('  ${methodName(e.key)}', _php(e.value), small),
        _line('Refunds (${s.refundCount})', '-${_php(s.refundTotal)}', small),
        _line('Voided sales', '${s.voidCount}', small),
        pw.Divider(borderStyle: pw.BorderStyle.dashed),
        pw.Text('CASH DRAWER', style: bold),
        _line('Opening cash', _php(sh.openingCash), small),
        _line('Cash sales', _php(s.byType['sale'] ?? 0), small),
        _line(
          'Invoice collections',
          _php(s.byType['invoice_payment'] ?? 0),
          small,
        ),
        _line('Cash refunds', _php(s.byType['refund'] ?? 0), small),
        _line('Voids', _php(s.byType['void'] ?? 0), small),
        _line('Cash in', _php(s.byType['in'] ?? 0), small),
        _line('Cash out', _php(s.byType['out'] ?? 0), small),
        _line('EXPECTED', _php(s.expectedCash), bold),
        if (sh.countedCash != null) ...[
          _line('COUNTED', _php(sh.countedCash!), bold),
          _line(diff! >= 0 ? 'OVER' : 'SHORT', _php(diff.abs()), bold),
        ],
        if (sh.notes != null) ...[
          pw.SizedBox(height: 4),
          pw.Text('Notes: ${sh.notes}', style: small),
        ],
        pw.SizedBox(height: 16),
        pw.Text('Signature: ____________________', style: small),
      ],
    ),
  );
  await _output(doc, 'shift-${sh.id}');
}

pw.Widget _shopHeader(String docTitle, String docNo) {
  return pw.Row(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Expanded(
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              Session.shopName,
              style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
            ),
            if (Session.shopAddress.isNotEmpty) pw.Text(Session.shopAddress),
            if (Session.shopPhone.isNotEmpty) pw.Text(Session.shopPhone),
            if (Session.shopTin.isNotEmpty) pw.Text('TIN ${Session.shopTin}'),
          ],
        ),
      ),
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.end,
        children: [
          pw.Text(
            docTitle,
            style: pw.TextStyle(
              fontSize: 22,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.red800,
            ),
          ),
          pw.Text(docNo, style: const pw.TextStyle(fontSize: 11)),
        ],
      ),
    ],
  );
}

pw.Widget _table(List<String> headers, List<List<String>> rows) =>
    pw.TableHelper.fromTextArray(
      headers: headers,
      data: rows,
      border: null,
      headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10),
      headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
      cellStyle: const pw.TextStyle(fontSize: 10),
      rowDecoration: const pw.BoxDecoration(
        border: pw.Border(
          bottom: pw.BorderSide(color: PdfColors.grey300, width: .5),
        ),
      ),
      cellAlignments: {
        for (var i = 1; i < headers.length; i++) i: pw.Alignment.centerRight,
      },
    );

/// A4 sales invoice.
Future<void> printInvoice(
  Invoice inv,
  Customer c,
  List<InvoiceItem> items,
) async {
  final doc = pw.Document();
  final (vatable, vat) = vatSplit(inv.total, inv.vatRate);
  pw.Widget total(String l, String r, {bool strong = false}) => pw.Container(
    width: 220,
    padding: const pw.EdgeInsets.symmetric(vertical: 2),
    child: pw.Row(
      children: [
        pw.Expanded(
          child: pw.Text(
            l,
            style: strong
                ? pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 12)
                : null,
          ),
        ),
        pw.Text(
          r,
          style: strong
              ? pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 12)
              : null,
        ),
      ],
    ),
  );

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(36),
      build: (_) => [
        _shopHeader(
          inv.status == 'void' ? 'INVOICE (VOID)' : 'INVOICE',
          inv.invoiceNo,
        ),
        pw.SizedBox(height: 24),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'BILL TO',
                    style: const pw.TextStyle(
                      fontSize: 9,
                      color: PdfColors.grey700,
                    ),
                  ),
                  pw.Text(
                    c.name,
                    style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                  ),
                  if (c.address != null) pw.Text(c.address!),
                  if (c.phone != null) pw.Text(c.phone!),
                  if (c.tin != null) pw.Text('TIN ${c.tin}'),
                ],
              ),
            ),
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Text('Date: ${_date.format(inv.issueDate)}'),
                pw.Text('Due: ${_date.format(inv.dueDate)}'),
                pw.Text('Status: ${inv.status.toUpperCase()}'),
              ],
            ),
          ],
        ),
        pw.SizedBox(height: 20),
        _table(
          ['Description', 'Qty', 'Unit price', 'Amount'],
          [
            for (final i in items)
              [
                i.description,
                '${i.qty}',
                _php(i.unitPrice),
                _php(i.qty * i.unitPrice),
              ],
          ],
        ),
        pw.SizedBox(height: 12),
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Column(
            children: [
              total('Subtotal', _php(inv.subtotal)),
              if (inv.discount > 0) total('Discount', '-${_php(inv.discount)}'),
              if (vat > 0) ...[
                total('VATable sales', _php(vatable)),
                total('VAT (${inv.vatRate.toStringAsFixed(0)}%)', _php(vat)),
              ],
              pw.Divider(),
              total('TOTAL (PHP)', _php(inv.total), strong: true),
              total('Paid', _php(inv.amountPaid)),
              total(
                'Balance due',
                _php(inv.total - inv.amountPaid),
                strong: true,
              ),
            ],
          ),
        ),
        if (inv.notes != null) ...[
          pw.SizedBox(height: 20),
          pw.Text('Notes', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          pw.Text(inv.notes!),
        ],
        pw.SizedBox(height: 48),
        pw.Row(
          children: [
            pw.Expanded(
              child: pw.Column(
                children: [pw.Divider(), pw.Text('Prepared by')],
              ),
            ),
            pw.SizedBox(width: 60),
            pw.Expanded(
              child: pw.Column(
                children: [pw.Divider(), pw.Text('Received by')],
              ),
            ),
          ],
        ),
      ],
    ),
  );
  await Printing.layoutPdf(onLayout: (_) => doc.save(), name: inv.invoiceNo);
}

/// A4 purchase order to send to a supplier.
Future<void> printPurchaseOrder(
  PurchaseOrder po,
  Supplier s,
  List<(PurchaseOrderItem, Product)> items,
) async {
  final doc = pw.Document();
  final total = items.fold<double>(0, (a, e) => a + e.$1.qty * e.$1.unitCost);
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(36),
      build: (_) => [
        _shopHeader('PURCHASE ORDER', po.poNo),
        pw.SizedBox(height: 24),
        pw.Text(
          'SUPPLIER',
          style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
        ),
        pw.Text(s.name, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
        if (s.contactPerson != null) pw.Text('Attn: ${s.contactPerson}'),
        if (s.address != null) pw.Text(s.address!),
        if (s.phone != null) pw.Text(s.phone!),
        pw.SizedBox(height: 8),
        pw.Text('Date: ${_date.format(po.createdAt)}'),
        pw.SizedBox(height: 20),
        _table(
          ['Item', 'SKU', 'Qty', 'Unit cost', 'Amount'],
          [
            for (final (i, p) in items)
              [
                p.name,
                p.sku,
                '${i.qty}',
                _php(i.unitCost),
                _php(i.qty * i.unitCost),
              ],
          ],
        ),
        pw.SizedBox(height: 12),
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'TOTAL (PHP) ${_php(total)}',
            style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 12),
          ),
        ),
        if (po.notes != null) ...[pw.SizedBox(height: 16), pw.Text(po.notes!)],
      ],
    ),
  );
  await Printing.layoutPdf(onLayout: (_) => doc.save(), name: po.poNo);
}
