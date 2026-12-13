import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:motorshop/data/database.dart';
import 'package:motorshop/services/backup.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory documents;
  late AppDatabase database;
  setUp(() async {
    documents = await Directory.systemTemp.createTemp('motorshop_backup_test_');
    database = AppDatabase(
      NativeDatabase(File(p.join(documents.path, 'motorshop.sqlite'))),
    );
    await database.customSelect('SELECT 1').get();
  });
  tearDown(() async {
    await database.close();
    await documents.delete(recursive: true);
  });

  test('corrupt backup leaves the live database open and unchanged', () async {
    final corrupt = File(p.join(documents.path, 'corrupt.sqlite'));
    await corrupt.writeAsString('not a SQLite database');
    await expectLater(
      Backups.restore(corrupt, database: database, documents: documents),
      throwsA(anything),
    );
    expect(await database.select(database.products).get(), isEmpty);
    expect(
      await File(p.join(documents.path, 'motorshop.sqlite')).exists(),
      isTrue,
    );
  });

  test(
    'incomplete SQLite schema is rejected before replacing live data',
    () async {
      final file = File(p.join(documents.path, 'incomplete.sqlite'));
      final raw = sqlite3.open(file.path);
      raw.execute('PRAGMA user_version = 5');
      raw.execute('CREATE TABLE products (id INTEGER)');
      raw.execute('CREATE TABLE sales (id INTEGER)');
      raw.execute('CREATE TABLE sale_items (id INTEGER)');
      raw.close();
      await expectLater(
        Backups.restore(file, database: database, documents: documents),
        throwsA(anything),
      );
      expect(await database.select(database.products).get(), isEmpty);
    },
  );

  test(
    'single file backup restores embedded photos with paths on this PC',
    () async {
      final photo = File(p.join(documents.path, 'original.png'));
      await photo.writeAsBytes([1, 2, 3, 4]);
      await database
          .into(database.products)
          .insert(
            ProductsCompanion.insert(
              sku: 'A',
              barcode: 'A',
              name: 'Part',
              imagePath: Value(photo.path),
            ),
          );
      final backup = await Backups.create(
        database: database,
        documents: documents,
      );
      await photo.delete();
      // The source photo no longer exists; recovery must use the backup's bytes.
      await Backups.restore(backup, database: database, documents: documents);
      final restored = AppDatabase(
        NativeDatabase(File(p.join(documents.path, 'motorshop.sqlite'))),
      );
      try {
        final product = await restored.select(restored.products).getSingle();
        expect(product.imagePath, isNot(photo.path));
        expect(
          p.isWithin(
            p.join(documents.path, 'Motorshop Images'),
            product.imagePath!,
          ),
          isTrue,
        );
        expect(await File(product.imagePath!).readAsBytes(), [1, 2, 3, 4]);
      } finally {
        await restored.close();
      }
    },
  );

  test('legacy plain SQLite backups remain restorable', () async {
    await database
        .into(database.products)
        .insert(
          ProductsCompanion.insert(sku: 'L', barcode: 'L', name: 'Legacy'),
        );
    final backup = File(p.join(documents.path, 'legacy.sqlite'));
    await database.backupTo(backup.path);
    await Backups.restore(backup, database: database, documents: documents);
    final restored = AppDatabase(
      NativeDatabase(File(p.join(documents.path, 'motorshop.sqlite'))),
    );
    try {
      expect(
        (await restored.select(restored.products).getSingle()).name,
        'Legacy',
      );
    } finally {
      await restored.close();
    }
  });

  test(
    'backup with dangling foreign keys is rejected without changing live data',
    () async {
      final backup = File(p.join(documents.path, 'dangling.sqlite'));
      await database.backupTo(backup.path);
      final raw = sqlite3.open(backup.path);
      try {
        raw.execute('PRAGMA foreign_keys = OFF');
        raw.execute(
          "INSERT INTO products (sku, barcode, name, category_id) VALUES ('X', 'X', 'Broken', 99999)",
        );
      } finally {
        raw.close();
      }
      await expectLater(
        Backups.restore(backup, database: database, documents: documents),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('broken record references'),
          ),
        ),
      );
      expect(await database.select(database.products).get(), isEmpty);
      expect(
        await File(p.join(documents.path, 'motorshop.sqlite')).exists(),
        isTrue,
      );
    },
  );

  test('version 1 backup without sale tables is migrated and restored', () async {
    await database
        .into(database.products)
        .insert(
          ProductsCompanion.insert(
            sku: 'V1',
            barcode: 'V1',
            name: 'Old product',
          ),
        );
    final backup = File(p.join(documents.path, 'version1.sqlite'));
    await database.backupTo(backup.path);
    final raw = sqlite3.open(backup.path);
    try {
      raw.execute('PRAGMA foreign_keys = OFF');
      // Version 1 predates sales, invoices, users, settings, and cash management.
      const original = {
        'categories',
        'suppliers',
        'products',
        'stock_movements',
      };
      for (final row in raw.select(
        "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'",
      )) {
        final name = row['name'] as String;
        if (!original.contains(name)) raw.execute('DROP TABLE "$name"');
      }
      raw.execute('ALTER TABLE products DROP COLUMN image_path');
      for (final name in ['contact_person', 'email', 'notes']) {
        raw.execute('ALTER TABLE suppliers DROP COLUMN $name');
      }
      raw.execute('PRAGMA user_version = 1');
    } finally {
      raw.close();
    }
    await Backups.restore(backup, database: database, documents: documents);
    final restored = AppDatabase(
      NativeDatabase(File(p.join(documents.path, 'motorshop.sqlite'))),
    );
    try {
      expect(
        (await restored.select(restored.products).getSingle()).name,
        'Old product',
      );
      expect(await restored.select(restored.sales).get(), isEmpty);
      expect(await restored.select(restored.users).get(), isNotEmpty);
    } finally {
      await restored.close();
    }
  });

  test(
    'startup recovers original database when interrupted between install renames',
    () async {
      await database
          .into(database.products)
          .insert(
            ProductsCompanion.insert(
              sku: 'SAFE',
              barcode: 'SAFE',
              name: 'Original inventory',
            ),
          );
      await database.close();
      final stage = await Directory(
        documents.path,
      ).createTemp('motorshop_restore_');
      final live = File(p.join(documents.path, 'motorshop.sqlite'));
      await File(
        p.join(documents.path, '.motorshop_restore.json'),
      ).writeAsString(
        jsonEncode({
          'stage': p.basename(stage.path),
          'suffixes': [''],
        }),
        flush: true,
      );
      await live.rename(p.join(stage.path, 'rollback.sqlite'));
      expect(await live.exists(), isFalse);
      await Backups.recoverInterruptedRestore(documents: documents);
      expect(await live.exists(), isTrue);
      expect(await stage.exists(), isFalse);
      expect(
        await File(p.join(documents.path, '.motorshop_restore.json')).exists(),
        isFalse,
      );
      final recovered = AppDatabase(NativeDatabase(live));
      try {
        expect(
          (await recovered.select(recovered.products).getSingle()).name,
          'Original inventory',
        );
      } finally {
        await recovered.close();
      }
      // Recovery is idempotent after its journal has been removed.
      await Backups.recoverInterruptedRestore(documents: documents);
    },
  );

  test(
    'startup refuses a restore journal escaping the documents directory',
    () async {
      await File(
        p.join(documents.path, '.motorshop_restore.json'),
      ).writeAsString(
        jsonEncode({
          'stage': '../motorshop_restore_outside',
          'suffixes': [''],
        }),
      );
      await expectLater(
        Backups.recoverInterruptedRestore(documents: documents),
        throwsA(isA<FormatException>()),
      );
      expect(await database.select(database.products).get(), isEmpty);
    },
  );
}
