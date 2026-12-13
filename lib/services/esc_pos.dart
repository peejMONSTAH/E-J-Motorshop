import 'dart:convert';
import 'dart:io';

import '../data/database.dart';
import '../services/session.dart';

/// ESC/POS Thermal Command Generator & Network Printer.
/// Supports 80mm (48 columns) and 58mm (32 columns) thermal receipt printers,
/// direct TCP network socket printing, cash drawer kick pulses, and paper cut.
class EscPosBuilder {
  EscPosBuilder({this.columns = 48});

  final int columns;
  final List<int> _bytes = [];

  List<int> get bytes => List.unmodifiable(_bytes);

  // Command constants
  static const _esc = 0x1B;
  static const _gs = 0x1D;

  void init() {
    _bytes.addAll([_esc, 0x40]); // ESC @ (Initialize printer)
    _bytes.addAll([_esc, 0x74, 0x00]); // ESC t 0 (Standard code table CP437)
  }

  void lineFeed([int lines = 1]) {
    for (var i = 0; i < lines; i++) {
      _bytes.add(0x0A);
    }
  }

  void alignLeft() => _bytes.addAll([_esc, 0x61, 0]);
  void alignCenter() => _bytes.addAll([_esc, 0x61, 1]);
  void alignRight() => _bytes.addAll([_esc, 0x61, 2]);

  void setBold(bool bold) => _bytes.addAll([_esc, 0x45, bold ? 1 : 0]);

  void setSize({bool doubleWidth = false, bool doubleHeight = false}) {
    var n = 0;
    if (doubleWidth) n |= 0x20;
    if (doubleHeight) n |= 0x01;
    _bytes.addAll([_gs, 0x21, n]);
  }

  void text(String s) {
    // Replace non-ASCII currency signs like ₱ with PHP for thermal code pages
    final clean = s.replaceAll('₱', 'PHP ');
    _bytes.addAll(latin1.encode(clean));
  }

  void textLine(String s) {
    text(s);
    lineFeed();
  }

  void divider([String char = '-']) {
    textLine(char * columns);
  }

  /// Two columns (Left text and Right text, padded to total width)
  void row(String left, String right, {bool bold = false}) {
    if (bold) setBold(true);
    final cleanLeft = left.replaceAll('₱', 'PHP ');
    final cleanRight = right.replaceAll('₱', 'PHP ');

    final space = columns - cleanLeft.length - cleanRight.length;
    if (space > 0) {
      textLine('$cleanLeft${' ' * space}$cleanRight');
    } else {
      textLine(cleanLeft);
      alignRight();
      textLine(cleanRight);
      alignLeft();
    }
    if (bold) setBold(false);
  }

  /// 3-column table row for items: [Qty x Name], [Total]
  void itemRow(int qty, String name, double unitPrice, double total, {double discount = 0}) {
    final qtyCol = '${qty}x ';
    final totalCol = 'PHP ${total.toStringAsFixed(2)}';
    final maxNameLen = columns - qtyCol.length - totalCol.length - 2;

    var displayName = name;
    if (displayName.length > maxNameLen && maxNameLen > 3) {
      displayName = displayName.substring(0, maxNameLen - 1) + '.';
    }

    final lineLeft = '$qtyCol$displayName';
    final space = columns - lineLeft.length - totalCol.length;
    final padding = space > 0 ? ' ' * space : ' ';

    textLine('$lineLeft$padding$totalCol');

    // Sub-line showing unit price and discount if applicable
    if (qty > 1 || discount > 0) {
      final sub = '   @ PHP ${unitPrice.toStringAsFixed(2)}${discount > 0 ? ' (-PHP ${discount.toStringAsFixed(2)})' : ''}';
      textLine(sub);
    }
  }

  /// Pulse to kick cash drawer (Standard Pin 2 connector)
  void kickDrawer() {
    _bytes.addAll([_esc, 0x70, 0x00, 0x19, 0xFA]);
  }

  /// Feed paper and execute partial cut
  void cut() {
    lineFeed(4);
    _bytes.addAll([_gs, 0x56, 0x42, 0x00]); // GS V 66 0
  }

  /// Formats an entire Sale into ESC/POS bytes
  static List<int> buildReceipt({
    required Sale sale,
    required List<SaleItem> items,
    required List<SalePayment> payments,
    List<Refund> refunds = const [],
    int columns = 48,
    bool kickDrawer = false,
  }) {
    final b = EscPosBuilder(columns: columns);
    b.init();

    if (kickDrawer) {
      b.kickDrawer();
    }

    // Header
    b.alignCenter();
    b.setSize(doubleWidth: true, doubleHeight: true);
    b.setBold(true);
    b.textLine(Session.shopName);
    b.setSize();
    b.setBold(false);

    if (Session.shopAddress.isNotEmpty) {
      b.textLine(Session.shopAddress);
    }
    if (Session.shopPhone.isNotEmpty) {
      b.textLine('Tel: ${Session.shopPhone}');
    }
    if (Session.shopTin.isNotEmpty) {
      b.textLine('TIN: ${Session.shopTin}');
    }

    b.lineFeed();
    b.divider('=');
    b.row('Receipt #: ${sale.receiptNo}', sale.createdAt.toString().substring(0, 16));
    b.row('Cashier: ${sale.cashier ?? '—'}', 'Status: ${sale.status.toUpperCase()}');
    if (sale.customerName != null && sale.customerName!.isNotEmpty) {
      b.row('Customer:', sale.customerName!);
    }
    b.divider('=');

    // Items
    b.alignLeft();
    for (final item in items) {
      final lineNet = item.qty * item.unitPrice - item.lineDiscount;
      b.itemRow(
        item.qty,
        item.name,
        item.unitPrice,
        lineNet,
        discount: item.lineDiscount,
      );
    }

    b.divider('-');

    // Totals
    b.row('Subtotal:', 'PHP ${sale.subtotal.toStringAsFixed(2)}');
    if (sale.discount > 0) {
      b.row('Order Discount:', '-PHP ${sale.discount.toStringAsFixed(2)}');
    }
    b.row(
      'TOTAL:',
      'PHP ${sale.total.toStringAsFixed(2)}',
      bold: true,
    );

    b.divider('-');

    // Payments
    for (final p in payments) {
      final ref = p.reference != null && p.reference!.isNotEmpty ? ' (${p.reference})' : '';
      b.row('Payment (${p.method.toUpperCase()}$ref):', 'PHP ${p.amount.toStringAsFixed(2)}');
    }
    if (sale.changeGiven > 0) {
      b.row('Change Given:', 'PHP ${sale.changeGiven.toStringAsFixed(2)}');
    }

    // Refunds if any
    if (refunds.isNotEmpty) {
      b.divider('-');
      b.setBold(true);
      b.textLine('REFUNDS / RETURNS:');
      b.setBold(false);
      for (final r in refunds) {
        b.row('${r.refundNo} (${r.method}):', '-PHP ${r.amount.toStringAsFixed(2)}');
      }
    }

    // Footer
    b.divider('=');
    b.alignCenter();
    if (Session.receiptFooter.isNotEmpty) {
      b.textLine(Session.receiptFooter);
    }
    b.textLine('Thank you for your business!');

    // Paper Cut
    b.cut();

    return b.bytes;
  }
}

/// Service to send raw ESC/POS bytes directly to a network/LAN thermal printer (TCP 9100)
class EscPosPrinter {
  /// Sends raw ESC/POS bytes to a network thermal printer at [host]:[port].
  static Future<bool> printToNetwork({
    required String host,
    int port = 9100,
    required List<int> bytes,
    Duration timeout = const Duration(seconds: 4),
  }) async {
    Socket? socket;
    try {
      socket = await Socket.connect(host, port, timeout: timeout);
      socket.add(bytes);
      await socket.flush();
      await socket.close();
      return true;
    } catch (_) {
      socket?.destroy();
      return false;
    }
  }

  /// Tests connectivity to a thermal printer at [host]:[port].
  static Future<bool> testConnection(
    String host, {
    int port = 9100,
    Duration timeout = const Duration(seconds: 2),
  }) async {
    try {
      final socket = await Socket.connect(host, port, timeout: timeout);
      socket.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Sends a cash drawer kick pulse to a network thermal printer.
  static Future<bool> kickCashDrawer({
    required String host,
    int port = 9100,
  }) async {
    final builder = EscPosBuilder();
    builder.kickDrawer();
    return printToNetwork(host: host, port: port, bytes: builder.bytes);
  }
}
