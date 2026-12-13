import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:drift/drift.dart' show Value;
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:motorshop/data/database.dart';
import 'package:motorshop/screens/product_import_dialog.dart';
import 'package:motorshop/screens/ui.dart';
import 'package:motorshop/services/product_import.dart';
import 'package:motorshop/services/product_import_reader.dart';
import 'package:motorshop/services/session.dart';

const fixture = ProductImportFile(
  sheets: [
    ProductImportSheet(
      name: 'Products',
      rows: [
        [
          'Product Name',
          'SKU',
          'Barcode',
          'Cost Price',
          'Qty',
          'Brand',
          'Category',
        ],
        ['Engine oil', 'OIL', '00123', '250', '4', 'Motul', 'Oil'],
      ],
    ),
  ],
);

void main() {
  late AppDatabase db;
  int? result;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    Session.user = await db.select(db.users).getSingle();
    result = null;
  });
  tearDown(() async {
    Session.user = null;
    await db.close();
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await t.pump();
  }

  Future<void> open(WidgetTester t, {ProductImportFile file = fixture}) async {
    t.view.physicalSize = const Size(1100, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      final font = FontLoader('Geist')
        ..addFont(rootBundle.load('assets/fonts/Geist.ttf'));
      await font.load();
      for (final name in ['FluentIcons', 'SegoeIcons']) {
        await (FontLoader('packages/fluent_ui/$name')
              ..addFont(rootBundle.load('packages/fluent_ui/fonts/$name.ttf')))
            .load();
      }
    });
    await t.pumpWidget(
      RepaintBoundary(
        key: const Key('import-preview'),
        child: FluentApp(
          debugShowCheckedModeBanner: false,
          theme: workshopTheme(),
          home: Builder(
            builder: (context) => ScaffoldPage(
              content: Center(
                child: Button(
                  child: const Text('Open import'),
                  onPressed: () async {
                    result = await showProductImportDialog(
                      context,
                      file: file,
                      filename: 'products.xlsx',
                      importer: ProductImporter(db),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open import'));
    await settle(t);
    expect(t.takeException(), isNull);
  }

  Future<void> prepare(WidgetTester t) async {
    await t.tap(find.byKey(const Key('import-prepare')));
    await settle(t);
    expect(find.text('Review products before importing'), findsOneWidget);
    expect(t.takeException(), isNull);
  }

  Future<void> markReviewed(WidgetTester t) async {
    final button = find.byKey(const Key('import-mark-reviewed'));
    await t.scrollUntilVisible(
      button,
      220,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('import-detail-0')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await t.pump();
    await t.tap(button);
    await settle(t);
  }

  bool canCommit(WidgetTester t) =>
      t
          .widget<FilledButton>(find.byKey(const Key('import-commit')))
          .onPressed !=
      null;
  Future<void> unmount(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await settle(t);
  }

  testWidgets('mapping and cancel leave all stock data unchanged', (t) async {
    await open(t);
    expect(t.widget<ComboBox<int>>(find.byKey(const Key('map-cost'))).value, 3);
    expect(await db.select(db.products).get(), isEmpty);
    await t.tap(find.byKey(const Key('import-cancel')));
    await settle(t);
    expect(result, isNull);
    expect(await db.select(db.categories).get(), isEmpty);
    expect(await db.select(db.stockMovements).get(), isEmpty);
    await unmount(t);
  });

  testWidgets('preview blocks saving until reviewed and edits revoke review', (
    t,
  ) async {
    await open(t);
    await prepare(t);
    expect(canCommit(t), isFalse);
    expect(
      t.widget<TextBox>(find.byKey(const Key('edit-barcode'))).controller!.text,
      '00123',
    );
    expect(find.byKey(const Key('edit-selling')), findsNothing);
    expect(await db.select(db.products).get(), isEmpty);
    await markReviewed(t);
    expect(canCommit(t), isTrue);
    final cost = find.byKey(const Key('edit-cost'));
    await t.scrollUntilVisible(
      cost,
      -180,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('import-detail-0')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await t.enterText(cost, '300');
    await settle(t);
    expect(canCommit(t), isFalse);
    await t.scrollUntilVisible(
      find.byKey(const Key('import-retail')),
      180,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('import-detail-0')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Retail (+30%): ₱390.00'), findsOneWidget);
    expect(find.text('Selling (+25%): ₱375.00'), findsOneWidget);
    await t.tap(find.byKey(const Key('import-cancel')));
    await settle(t);
    expect(await db.select(db.products).get(), isEmpty);
    await unmount(t);
  });

  testWidgets(
    'explicit final import adds only reviewed products and closes preview',
    (t) async {
      await open(t);
      await prepare(t);
      await markReviewed(t);
      final boundary = t.renderObject<RenderRepaintBoundary>(
        find.byKey(const Key('import-preview')),
      );
      await t.runAsync(() async {
        final image = await boundary.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        Directory('build/ui-previews').createSync(recursive: true);
        await File(
          'build/ui-previews/product-import-review.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
      await t.tap(find.byKey(const Key('import-commit')));
      await settle(t);
      expect(result, 1);
      expect(find.byKey(const Key('import-commit')), findsNothing);
      final p = await db.select(db.products).getSingle();
      expect(p.quantity, 4);
      expect(p.sellPrice, 312.5);
      expect(p.retailPrice, 325);
      expect(p.barcode, '00123');
      expect(t.takeException(), isNull);
      await unmount(t);
    },
  );

  testWidgets('invalid rows can be excluded without adding them', (t) async {
    await open(
      t,
      file: const ProductImportFile(
        sheets: [
          ProductImportSheet(
            name: 'Products',
            rows: [
              ['Name', 'SKU', 'Barcode', 'Cost', 'Qty'],
              ['Engine oil', 'OIL', '00123', '250', '4'],
              ['Broken row', '', '', 'invalid', '-2'],
            ],
          ),
        ],
      ),
    );
    await prepare(t);
    expect(canCommit(t), isFalse);
    await t.tap(find.byKey(const Key('include-1')));
    await settle(t);
    await markReviewed(t);
    expect(canCommit(t), isTrue);
    await t.tap(find.byKey(const Key('import-commit')));
    await settle(t);
    expect(result, 1);
    expect((await db.select(db.products).getSingle()).name, 'Engine oil');
    expect(t.takeException(), isNull);
    await unmount(t);
  });
  testWidgets(
    'review and next advances; issues filter keeps stable row exclusions',
    (t) async {
      await open(
        t,
        file: const ProductImportFile(
          sheets: [
            ProductImportSheet(
              name: 'Products',
              rows: [
                ['Name', 'SKU', 'Barcode', 'Cost', 'Qty'],
                ['Oil', 'OIL', '001', '100', '2'],
                ['Broken', 'BAD', '002', 'invalid', '2'],
              ],
            ),
          ],
        ),
      );
      await prepare(t);
      final next = find.byKey(const Key('import-review-next'));
      await t.scrollUntilVisible(
        next,
        220,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('import-detail-0')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await t.tap(next);
      await settle(t);
      expect(find.text('Source row 3'), findsOneWidget);
      expect(
        t.widget<TextBox>(find.byKey(const Key('edit-sku'))).controller!.text,
        'BAD',
      );
      await t.tap(find.byKey(const Key('import-issues-only')));
      await settle(t);
      expect(find.byKey(const Key('include-0')), findsNothing);
      expect(find.byKey(const Key('include-1')), findsOneWidget);
      await t.tap(find.byKey(const Key('include-1')));
      await settle(t);
      expect(canCommit(t), isTrue);
      await t.tap(find.byKey(const Key('import-commit')));
      await settle(t);
      expect((await db.select(db.products).getSingle()).name, 'Oil');
      expect(t.takeException(), isNull);
      await unmount(t);
    },
  );
  testWidgets('saving a mapping creates no products and can be reused', (
    t,
  ) async {
    await open(t);
    await t.enterText(
      find.byKey(const Key('import-mapping-name')),
      'Supplier layout',
    );
    await t.tap(find.byKey(const Key('import-save-mapping')));
    await settle(t);
    expect(
      (await ProductImporter(db).loadMappings()).single.name,
      'Supplier layout',
    );
    expect(await db.select(db.products).get(), isEmpty);
    await t.tap(find.byKey(const Key('import-cancel')));
    await settle(t);
    await t.tap(find.text('Open import'));
    await settle(t);
    final profiles = t.widget<ComboBox<String>>(
      find.byKey(const Key('import-saved-mapping')),
    );
    expect(profiles.items!.single.value, 'Supplier layout');
    await t.tap(find.byKey(const Key('import-saved-mapping')));
    await settle(t);
    await t.tap(find.text('Supplier layout').last);
    await settle(t);
    expect(
      t
          .widget<ComboBox<String>>(
            find.byKey(const Key('import-saved-mapping')),
          )
          .value,
      'Supplier layout',
    );
    expect(t.takeException(), isNull);
    await unmount(t);
  });
  testWidgets('existing product can be explicitly reviewed as a restock', (
    t,
  ) async {
    await db
        .into(db.products)
        .insert(
          ProductsCompanion.insert(
            sku: 'OIL',
            barcode: '00123',
            name: 'Original oil',
            quantity: const Value(5),
            costPrice: const Value(100),
          ),
        );
    await open(t);
    await prepare(t);
    expect(canCommit(t), isFalse);
    await t.tap(find.byKey(const Key('import-action')));
    await settle(t);
    await t.tap(find.text('Restock existing product').last);
    await settle(t);
    await markReviewed(t);
    expect(canCommit(t), isTrue);
    await t.tap(find.byKey(const Key('import-commit')));
    await settle(t);
    final p = await db.select(db.products).getSingle();
    expect(p.quantity, 9);
    expect(p.name, 'Original oil');
    expect(p.costPrice, 250);
    expect(t.takeException(), isNull);
    await unmount(t);
  });
}
