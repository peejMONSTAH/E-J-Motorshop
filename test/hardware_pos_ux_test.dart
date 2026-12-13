import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:motorshop/data/database.dart';
import 'package:motorshop/main.dart' as app;
import 'package:motorshop/screens/pos_screen.dart';
import 'package:motorshop/screens/ui.dart';
import 'package:motorshop/services/barcode_listener.dart';
import 'package:motorshop/services/esc_pos.dart';
import 'package:motorshop/services/lan_sync.dart';
import 'package:motorshop/services/session.dart';

void main() {
  group('ESC/POS Builder & Command Generator', () {
    test('Cash drawer kick command emits standard ESC p 0 pulse', () {
      final builder = EscPosBuilder();
      builder.kickDrawer();
      expect(builder.bytes, equals([0x1B, 0x70, 0x00, 0x19, 0xFA]));
    });

    test('Paper cut command emits paper feed and GS V partial cut', () {
      final builder = EscPosBuilder();
      builder.cut();
      expect(builder.bytes.contains(0x1D), isTrue);
      expect(builder.bytes.contains(0x56), isTrue);
    });

    test('Row formatting pads columns accurately', () {
      final builder = EscPosBuilder(columns: 42);
      builder.row('Subtotal', 'PHP 1,250.00');
      final text = latin1.decode(builder.bytes).trim();
      expect(text.startsWith('Subtotal'), isTrue);
      expect(text.endsWith('PHP 1,250.00'), isTrue);
      expect(text.length, equals(42));
    });

    test('buildReceipt generates valid payload with drawer kick and items', () {
      final sale = Sale(
        id: 1,
        receiptNo: 'REC-1001',
        createdAt: DateTime(2026, 10, 25, 14, 30),
        cashier: 'Cashier 1',
        customerName: 'Juan Dela Cruz',
        shiftId: 1,
        subtotal: 500.0,
        discount: 50.0,
        total: 450.0,
        paymentMethod: 'cash',
        amountPaid: 500.0,
        changeGiven: 50.0,
        status: 'completed',
      );

      final items = [
        const SaleItem(
          id: 1,
          saleId: 1,
          productId: 10,
          name: 'Engine Oil 10W-40 1L',
          unitPrice: 250.0,
          unitCost: 200.0,
          qty: 2,
          lineDiscount: 0.0,
          returnedQty: 0,
        ),
      ];

      final payments = [
        const SalePayment(
          id: 1,
          saleId: 1,
          method: 'cash',
          amount: 500.0,
        ),
      ];

      final bytes = EscPosBuilder.buildReceipt(
        sale: sale,
        items: items,
        payments: payments,
        refunds: const [],
        columns: 42,
        kickDrawer: true,
      );

      expect(bytes.isNotEmpty, isTrue);
      // Contains ESC @ init
      expect(bytes[0], equals(0x1B));
      expect(bytes[1], equals(0x40));

      final text = latin1.decode(bytes, allowInvalid: true);
      expect(text.contains('REC-1001'), isTrue);
      expect(text.contains('Engine Oil 10W-40 1L'), isTrue);
      expect(text.contains('Subtotal'), isTrue);
    });
  });

  group('Barcode Burst Keystroke Listener', () {
    test('Identifies rapid keystroke bursts (<45ms) as scanner and filters slow input', () async {
      final service = BarcodeScannerService(maxInterKeyMs: 45);
      String? scannedBarcode;
      service.onBarcodeScanned = (code) => scannedBarcode = code;

      // Simulate slow human typing: 60ms gap between keystrokes
      service.handleKeyEvent(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.digit1,
          logicalKey: LogicalKeyboardKey.digit1,
          character: '1',
          timeStamp: Duration.zero,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));
      service.handleKeyEvent(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.digit2,
          logicalKey: LogicalKeyboardKey.digit2,
          character: '2',
          timeStamp: Duration.zero,
        ),
      );
      final swallowedHuman = service.handleKeyEvent(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.enter,
          logicalKey: LogicalKeyboardKey.enter,
          character: '\n',
          timeStamp: Duration.zero,
        ),
      );
      expect(swallowedHuman, isFalse);
      expect(scannedBarcode, isNull);

      // Simulate rapid scanner burst with no delay between keystrokes
      const code = '4801234567890';
      for (var i = 0; i < code.length; i++) {
        service.handleKeyEvent(
          KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.keyA,
            logicalKey: LogicalKeyboardKey.keyA,
            character: code[i],
            timeStamp: Duration.zero,
          ),
        );
      }
      final swallowedScanner = service.handleKeyEvent(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.enter,
          logicalKey: LogicalKeyboardKey.enter,
          character: '\n',
          timeStamp: Duration.zero,
        ),
      );

      expect(swallowedScanner, isTrue);
      expect(scannedBarcode, equals('4801234567890'));
    });
  });

  group('LAN Station Sync Service & Client', () {
    late AppDatabase db;
    HttpOverrides? prevOverrides;

    setUp(() async {
      prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      db = AppDatabase(NativeDatabase.memory());
      app.db = db;
      Session.settings = {
        'shopName': 'Test Motorshop',
        'stationName': 'Main Counter',
      };
      await LanSyncService.startServer(port: 8089);
    });

    tearDown(() async {
      await LanSyncService.stopServer();
      HttpOverrides.global = prevOverrides;
      Session.settings = {};
      await db.close();
    });

    test('Host starts server and responds to client ping', () async {
      expect(LanSyncService.isRunning, isTrue);

      final client = LanClient(host: '127.0.0.1', port: 8089);
      final info = await client.ping();
      expect(info, isNotNull);
      expect(info!['shopName'], equals('Test Motorshop'));
      expect(info['station'], equals('Main Counter'));
      expect(info['status'], equals('online'));
    });

    test('Client can park a cart on the host station via LAN API', () async {
      final client = LanClient(host: '127.0.0.1', port: 8089);
      final ok = await client.parkCartOnHost(
        label: 'Remote Bay 2',
        cartDataJson: jsonEncode({
          'customer': 'Juan',
          'discount': 10.0,
          'lines': [],
        }),
      );
      expect(ok, isTrue);

      final held = await db.watchHeldSales().first;
      expect(held.length, equals(1));
      expect(held.first.label, equals('Remote Bay 2'));
      final data = jsonDecode(held.first.data) as Map<String, dynamic>;
      expect(data['customer'], equals('Juan'));
      expect(data['discount'], equals(10.0));
    });
  });

  group('POS Hardware & Shortcuts Integration UI', () {
    late AppDatabase db;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      app.db = db;
      Session.user = await db.select(db.users).getSingle();
      Session.settings = {
        'shopName': 'Test Workshop',
        'printerType': 'esc_pos',
        'printerIp': '192.168.1.200',
        'kickDrawerOnSale': 'true',
      };
      await db.startShift(1000, by: 'Admin');
    });

    tearDown(() async {
      Session.user = null;
      Session.settings = {};
      await db.close();
    });

    testWidgets('POS displays shortcuts helper toolbar and barcode listener scope', (t) async {
      t.view.physicalSize = const Size(1200, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);

      await t.pumpWidget(
        FluentApp(
          theme: workshopTheme(),
          home: const PosScreen(),
          builder: (context, child) => UiScaler(mode: 'auto', child: child!),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 200));

      // Shortcuts toolbar is rendered
      expect(find.text('F1'), findsWidgets);
      expect(find.text('Search'), findsOneWidget);
      expect(find.text('F2'), findsWidgets);
      expect(find.text('Customer'), findsOneWidget);
      expect(find.text('F3'), findsWidgets);
      expect(find.text('Discount'), findsOneWidget);
      expect(find.text('F4'), findsWidgets);
      expect(find.text('Clear'), findsOneWidget);
      expect(find.text('F7'), findsWidgets);
      expect(find.text('Hold'), findsOneWidget);
      expect(find.text('F8'), findsWidgets);
      expect(find.text('Resume'), findsOneWidget);
      expect(find.text('F9'), findsWidgets);
      expect(find.text('Pay'), findsWidgets);
      expect(find.text('F10'), findsWidgets);
      expect(find.text('Shift'), findsOneWidget);
      expect(find.text('F12'), findsWidgets);
      expect(find.text('Receipts'), findsWidgets);
      expect(find.text('Esc'), findsOneWidget);
      expect(find.text('Reset'), findsOneWidget);

      // BarcodeScannerScope is present
      expect(find.byType(BarcodeScannerScope), findsOneWidget);

      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });
  });
}
