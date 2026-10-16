import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../data/database.dart';

const shopName = 'MOTORSHOP';
const shopAddress = 'Your address here';
const shopPhone = 'Tel: 0900 000 0000';

String _php(double v) => NumberFormat('#,##0.00').format(v);

/// 80mm thermal receipt.
Future<void> printReceipt(Sale sale, List<SaleItem> items) async {
  final doc = pw.Document();
  const small = pw.TextStyle(fontSize: 8);
  pw.Widget line(String l, String r, {bool bold = false}) => pw.Row(children: [
        pw.Expanded(child: pw.Text(l, style: bold ? pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold) : small)),
        pw.Text(r, style: bold ? pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold) : small),
      ]);

  doc.addPage(pw.Page(
    pageFormat: PdfPageFormat.roll80.copyWith(marginLeft: 8, marginRight: 8, marginTop: 8, marginBottom: 8),
    build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
      pw.Center(child: pw.Text(shopName, style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold))),
      pw.Center(child: pw.Text(shopAddress, style: small)),
      pw.Center(child: pw.Text(shopPhone, style: small)),
      pw.SizedBox(height: 6),
      line('Receipt #${sale.receiptNo}', DateFormat('yyyy-MM-dd HH:mm').format(sale.createdAt)),
      if (sale.customerName != null) line('Customer: ${sale.customerName}', ''),
      pw.Divider(borderStyle: pw.BorderStyle.dashed),
      for (final i in items) ...[
        pw.Text(i.name, style: small),
        line('  ${i.qty} x ${_php(i.unitPrice)}', _php(i.qty * i.unitPrice)),
      ],
      pw.Divider(borderStyle: pw.BorderStyle.dashed),
      line('Subtotal', _php(sale.subtotal)),
      if (sale.discount > 0) line('Discount', '-${_php(sale.discount)}'),
      line('TOTAL (PHP)', _php(sale.total), bold: true),
      pw.SizedBox(height: 4),
      line('Paid (${sale.paymentMethod.toUpperCase()})', _php(sale.amountPaid)),
      if (sale.changeGiven > 0) line('Change', _php(sale.changeGiven)),
      pw.SizedBox(height: 10),
      pw.Center(child: pw.Text('Thank you! Ride safe.', style: small)),
    ]),
  ));
  await Printing.layoutPdf(onLayout: (_) => doc.save(), name: 'receipt-${sale.receiptNo}');
}
