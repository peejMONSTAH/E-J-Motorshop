import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../data/database.dart';

final peso = NumberFormat.currency(symbol: '₱', decimalDigits: 2);

/// Prints barcode stickers sized for a 50x30mm thermal label roll.
Future<void> printLabels(List<(Product, int)> items) async {
  final doc = pw.Document();
  const format = PdfPageFormat(
    50 * PdfPageFormat.mm,
    30 * PdfPageFormat.mm,
    marginAll: 2 * PdfPageFormat.mm,
  );

  for (final (p, copies) in items) {
    for (var i = 0; i < copies; i++) {
      doc.addPage(
        pw.Page(
          pageFormat: format,
          build: (_) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Text(
                p.name,
                maxLines: 1,
                style: const pw.TextStyle(fontSize: 7),
              ),
              pw.SizedBox(height: 1),
              pw.Expanded(
                child: pw.BarcodeWidget(
                  barcode: pw.Barcode.code128(),
                  data: p.barcode,
                  textStyle: const pw.TextStyle(fontSize: 6),
                ),
              ),
              pw.SizedBox(height: 1),
              pw.Text(
                'PHP ${p.sellPrice.toStringAsFixed(2)}',
                style: pw.TextStyle(
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      );
    }
  }
  await Printing.layoutPdf(onLayout: (_) => doc.save(), name: 'labels');
}
