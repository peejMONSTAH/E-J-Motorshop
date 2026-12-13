import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:motorshop/data/database.dart';
import 'package:motorshop/main.dart' as app;
import 'package:motorshop/screens/login_screen.dart';
import 'package:motorshop/screens/shop_logo.dart';
import 'package:motorshop/screens/ui.dart';
import 'package:motorshop/services/branding.dart';
import 'package:motorshop/services/session.dart';

void main() {
  late AppDatabase db;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    app.db = db;
    Session.user = await db.select(db.users).getSingle();
    Session.settings = {'shopName': ShopBrand.name};
    for (final (name, sku, cost, stock, brand, fits) in [
      ('Engine oil 1L', 'OIL-1040', 200.0, 24, 'Motul', '10W-40'),
      ('Front brake pads', 'BP-CLK125', 100.0, 12, 'Bendix', 'Honda Click 125'),
      ('Spark plug', 'SP-NGK', 80.0, 18, 'NGK', 'Mio / Click'),
      ('Drive belt', 'BELT-MIO', 480.0, 6, 'Yamaha', 'Mio i 125'),
    ]) {
      await db
          .into(db.products)
          .insert(
            ProductsCompanion.insert(
              sku: sku,
              barcode: sku,
              name: name,
              costPrice: Value(cost),
              quantity: Value(stock),
              brand: Value(brand),
              compatibility: Value(fits),
            ),
          );
    }
    await db.startShift(1000, by: 'Jairus');
    final product = (await db.select(db.products).get()).first;
    await db.checkout(
      cart: [CartLine(product, 1)],
      discount: 0,
      payments: [PaymentLine('cash', product.sellPrice)],
      cashTendered: product.sellPrice,
      cashier: 'Jairus',
    );
  });
  tearDown(() async {
    Session.user = null;
    Session.settings = {};
    await db.close();
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await t.pump();
  }

  Future<void> mount(
    WidgetTester t,
    Size size,
    Widget home, {
    bool reducedMotion = false,
  }) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      final loader = FontLoader('Geist')
        ..addFont(rootBundle.load('assets/fonts/Geist.ttf'));
      await loader.load();
      for (final font in ['FluentIcons', 'SegoeIcons']) {
        final icons = FontLoader('packages/fluent_ui/$font')
          ..addFont(rootBundle.load('packages/fluent_ui/fonts/$font.ttf'));
        await icons.load();
      }
    });
    await t.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('preview'),
        child: FluentApp(
          debugShowCheckedModeBanner: false,
          theme: workshopTheme(),
          home: home,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(disableAnimations: reducedMotion),
            child: UiScaler(mode: 'auto', child: child!),
          ),
        ),
      ),
    );
    await settle(t);
  }

  Future<void> capture(WidgetTester t, String name) async {
    final boundary = t.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('preview')),
    );
    await t.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final folder = Directory('build/ui-previews')
        ..createSync(recursive: true);
      await File(
        '${folder.path}/$name.png',
      ).writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  Future<void> unmount(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  }

  for (final size in [const Size(1100, 700), const Size(1920, 1080)]) {
    testWidgets('Reference design and checkout fit ${size.width.toInt()}px', (
      t,
    ) async {
      await mount(t, size, const app.HomeShell());
      expect(find.byType(ShopLogo), findsOneWidget);
      final logo = t.getRect(find.byType(ShopLogo));
      final firstNavigationItem = t.getRect(find.text('Dashboard').first);
      expect(
        logo.overlaps(firstNavigationItem),
        isFalse,
        reason: 'Logo must never overlap navigation items.',
      );
      await capture(t, 'clinic-dashboard-${size.width.toInt()}');
      expect(t.takeException(), isNull);

      final indicator = find.byKey(const ValueKey('navigation-indicator'));
      final before = t.getRect(indicator).left;
      await t.tap(find.text('Point of Sale').first);
      await t.pump();
      await t.pump(const Duration(milliseconds: 90));
      final page = find.byKey(const ValueKey('page-2'));
      final fade = t.widget<FadeTransition>(
        find.descendant(of: page, matching: find.byType(FadeTransition)).first,
      );
      expect(fade.opacity.value, greaterThan(0));
      expect(
        fade.opacity.value,
        lessThan(1),
        reason: 'Pages should visibly animate during a screen change.',
      );
      final during = t.getRect(indicator).left;
      expect(during, greaterThan(before));
      await settle(t);
      expect(t.getRect(indicator).left, greaterThan(during));
      expect(t.takeException(), isNull);
      await t.tap(find.text('Engine oil 1L'));
      await settle(t);
      await t.tap(find.text('Front brake pads'));
      await settle(t);
      expect(find.text('Retail ₱260.00 each'), findsOneWidget);
      expect(find.text('Retail ₱130.00 each'), findsOneWidget);
      expect(find.text('₱390.00'), findsWidgets);
      final pay = t.getRect(find.widgetWithText(FilledButton, 'Pay  (F9)'));
      expect(pay.bottom, lessThanOrEqualTo(size.height));
      expect(pay.right, lessThanOrEqualTo(size.width));
      expect(t.takeException(), isNull);
      await capture(t, 'clinic-pos-${size.width.toInt()}');
      await t.tap(find.text('Dashboard').first);
      await settle(t);
      await t.tap(find.text('Point of Sale').first);
      await settle(t);
      expect(
        find.text('Retail ₱260.00 each'),
        findsOneWidget,
        reason: 'Switching tabs must retain the current sale.',
      );
      // Interrupt transitions in both directions; the cached sale must survive.
      await t.tap(find.text('Dashboard').first);
      await t.pump(const Duration(milliseconds: 40));
      await t.tap(find.text('Stock').first);
      await t.pump(const Duration(milliseconds: 40));
      await t.tap(find.text('Point of Sale').first);
      await settle(t);
      expect(find.text('Retail ₱260.00 each'), findsOneWidget);
      await t.tap(find.text('Reports').first);
      await settle(t);
      expect(t.takeException(), isNull);
      expect(find.text('Net sales'), findsOneWidget);
      await capture(t, 'clinic-reports-${size.width.toInt()}');
      await unmount(t);
    });
  }

  testWidgets('reduced motion switches screens without a transition', (
    t,
  ) async {
    await mount(
      t,
      const Size(1100, 700),
      const app.HomeShell(),
      reducedMotion: true,
    );
    await t.tap(find.text('Point of Sale').first);
    await t.pump();
    final page = find.byKey(const ValueKey('page-2'));
    final fade = t.widget<FadeTransition>(
      find.descendant(of: page, matching: find.byType(FadeTransition)).first,
    );
    expect(fade.opacity.value, 1);
    expect(
      t
          .widget<Offstage>(
            find
                .descendant(
                  of: find.byKey(const ValueKey('page-0')),
                  matching: find.byType(Offstage),
                )
                .first,
          )
          .offstage,
      isTrue,
    );
    expect(t.takeException(), isNull);
    await settle(t);
    await unmount(t);
  });

  testWidgets('branded sign-in fits a laptop and decodes the supplied logo', (
    t,
  ) async {
    await mount(t, const Size(1100, 700), const LoginScreen());
    await settle(t);
    expect(find.text(ShopBrand.name), findsOneWidget);
    expect(find.byType(ShopLogo), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Sign in'), findsOneWidget);
    expect(t.takeException(), isNull);
    await capture(t, 'clinic-login');
    await unmount(t);
  });
}
