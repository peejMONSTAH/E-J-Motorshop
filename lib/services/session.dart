import 'package:flutter/foundation.dart';

import '../data/database.dart';
import '../main.dart';

/// Logged-in user and shop settings, loaded once and shared by all screens.
class Session {
  static User? user;
  static Map<String, String> settings = {};

  static bool get isAdmin => user?.role == 'admin';

  static String get shopName => _s('shopName', 'MOTORSHOP');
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
