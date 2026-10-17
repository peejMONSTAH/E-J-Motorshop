import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../data/database.dart';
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

/// 80mm thermal receipt.
Future<void> printReceipt(Sale sale, List<SaleItem> items) async {
  final doc = pw.Document();
  const small = pw.TextStyle(fontSize: 8);
  final bold = pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold);
  pw.Widget line(String l, String r, {bool strong = false}) => pw.Row(
    children: [
      pw.Expanded(child: pw.Text(l, style: strong ? bold : small)),
      pw.Text(r, style: strong ? bold : small),
    ],
  );
  final (vatable, vat) = vatSplit(sale.total, Session.vatRate);

  doc.addPage(
    pw.Page(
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
          line(
            'Receipt #${sale.receiptNo}',
            DateFormat('yyyy-MM-dd HH:mm').format(sale.createdAt),
          ),
          if (sale.cashier != null) line('Cashier: ${sale.cashier}', ''),
          if (sale.customerName != null)
            line('Customer: ${sale.customerName}', ''),
          pw.Divider(borderStyle: pw.BorderStyle.dashed),
          for (final i in items) ...[
            pw.Text(i.name, style: small),
            line(
              '  ${i.qty} x ${_php(i.unitPrice)}',
              _php(i.qty * i.unitPrice),
            ),
          ],
          pw.Divider(borderStyle: pw.BorderStyle.dashed),
          line('Subtotal', _php(sale.subtotal)),
          if (sale.discount > 0) line('Discount', '-${_php(sale.discount)}'),
          line('TOTAL (PHP)', _php(sale.total), strong: true),
          pw.SizedBox(height: 4),
          line(
            'Paid (${sale.paymentMethod.toUpperCase()})',
            _php(sale.amountPaid),
          ),
          if (sale.changeGiven > 0) line('Change', _php(sale.changeGiven)),
          if (vat > 0) ...[
            pw.SizedBox(height: 4),
            line('VATable sales', _php(vatable)),
            line('VAT (${Session.vatRate.toStringAsFixed(0)}%)', _php(vat)),
          ],
          pw.SizedBox(height: 10),
          pw.Center(child: pw.Text(Session.receiptFooter, style: small)),
        ],
      ),
    ),
  );
  await Printing.layoutPdf(
    onLayout: (_) => doc.save(),
    name: 'receipt-${sale.receiptNo}',
  );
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
