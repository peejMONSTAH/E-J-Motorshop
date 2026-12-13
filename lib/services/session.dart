import 'package:flutter/foundation.dart';

import '../data/database.dart';
import '../main.dart';
import 'branding.dart';

/// Logged-in user and shop settings, loaded once and shared by all screens.
class Session {
  static User? user;
  static Map<String, String> settings = {};

  static bool get isAdmin => user?.role == 'admin';

  static String get shopName {
    final name = _s('shopName', ShopBrand.name);
    return name.toUpperCase() == 'MOTORSHOP' ? ShopBrand.name : name;
  }

  static String get shopAddress => _s('shopAddress', '');
  static String get shopPhone => _s('shopPhone', '');
  static String get shopTin => _s('shopTin', '');
  static String get receiptFooter =>
      _s('receiptFooter', 'Thank you! Ride safe.');
  static double get vatRate => double.tryParse(_s('vatRate', '0')) ?? 0;
  static int get invoiceTermsDays => int.tryParse(_s('termsDays', '30')) ?? 30;

  /// Windows printer name for receipts; empty = always show the print dialog.
  static String get receiptPrinter => _s('receiptPrinter', '');
  static bool get autoPrintReceipt => _s('autoPrintReceipt', 'false') == 'true';

  /// Thermal printer type: 'pdf' (Windows driver) or 'escpos' (Direct Network/Thermal)
  static String get printerType => _s('printerType', 'pdf');
  static bool get isEscPosPrinter => printerType == 'escpos';
  static String get printerIp => _s('printerIp', '');
  static int get printerPort => int.tryParse(_s('printerPort', '9100')) ?? 9100;
  static String get printerWidth => _s('printerWidth', '80mm');
  static int get printerColumns => printerWidth == '58mm' ? 32 : 48;
  static bool get kickDrawerOnSale => _s('kickDrawerOnSale', 'false') == 'true';

  /// LAN Station / Multi-Terminal Sync configuration
  static String get lanSyncMode => _s('lanSyncMode', 'standalone'); // standalone | host | client
  static bool get isLanHost => lanSyncMode == 'host';
  static bool get isLanClient => lanSyncMode == 'client';
  static String get lanHostIp => _s('lanHostIp', '127.0.0.1');
  static int get lanHostPort => int.tryParse(_s('lanHostPort', '8089')) ?? 8089;
  static String get stationName => _s('stationName', 'Main Counter');

  /// Discounts above this % of the sale need an admin's PIN when a cashier is signed in.
  static double get maxCashierDiscountPct =>
      double.tryParse(_s('maxCashierDiscountPct', '10')) ?? 10;

  static String _s(String k, String fallback) {
    final v = settings[k]?.trim();
    return v == null || v.isEmpty ? fallback : v;
  }

  /// 'auto' or a fixed factor like '1.25'. Listened to by the app to rescale live.
  static final uiScale = ValueNotifier<String>('auto');

  static Future<void> reload() async {
    settings = await db.allSettings();
    uiScale.value = _s('uiScale', 'auto');
  }
}
