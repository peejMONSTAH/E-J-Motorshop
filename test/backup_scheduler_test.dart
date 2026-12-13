import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:motorshop/data/database.dart';
import 'package:motorshop/services/backup.dart';

void main() {
  late Directory docs;
  late AppDatabase db;
  late BackupScheduler scheduler;
  late DateTime now;
  setUp(() async {
    docs = await Directory.systemTemp.createTemp('moto_scheduler_');
    db = AppDatabase(NativeDatabase(File('${docs.path}/motorshop.sqlite')));
    await db.allSettings();
    now = DateTime.now();
    scheduler = BackupScheduler(
      documents: docs,
      now: () => now,
      tickInterval: const Duration(hours: 1),
    );
  });
  tearDown(() async {
    await scheduler.stop();
    await db.close();
    await docs.delete(recursive: true);
  });
  test(
    'startup creates a due backup and records successful completion',
    () async {
      await scheduler.start(db);
      await scheduler.checkDue();
      expect((await Backups.list(documents: docs)).length, 1);
      expect(scheduler.status.value.lastSuccessAt, isNotNull);
      expect(
        await File(scheduler.status.value.lastSuccessPath!).exists(),
        isTrue,
      );
      expect((await db.allSettings())['backupLastSuccessAt'], isNotEmpty);
      await scheduler.checkDue();
      expect((await Backups.list(documents: docs)).length, 1);
      now = scheduler.status.value.lastSuccessAt!.add(
        const Duration(hours: 4, minutes: 1),
      );
      await scheduler.checkDue();
      expect((await Backups.list(documents: docs)).length, 2);
    },
  );
  test(
    'schedule persists and stopped scheduler does not run new work',
    () async {
      await scheduler.start(db);
      await scheduler.checkDue();
      await scheduler.setIntervalHours(8);
      expect((await db.allSettings())['backupIntervalHours'], '8');
      await scheduler.stop();
      now = DateTime.now().add(const Duration(days: 2));
      await scheduler.checkDue();
      expect((await Backups.list(documents: docs)).length, 1);
      await scheduler.start(db);
      await scheduler.checkDue();
      expect(scheduler.status.value.intervalHours, 8);
      expect((await Backups.list(documents: docs)).length, 2);
    },
  );
  test(
    'concurrent manual backups serialize and each file remains valid',
    () async {
      final files = await Future.wait([
        Backups.create(database: db, documents: docs),
        Backups.create(database: db, documents: docs),
      ]);
      expect(files.map((f) => f.path).toSet().length, 2);
      for (final f in files) {
        expect(await f.length(), greaterThan(0));
      }
      expect(scheduler.status.value.isRunning, isFalse);
    },
  );
  test(
    'failed backup is visible and a subsequent successful backup clears failure',
    () async {
      final blocker = File('${docs.path}/blocked');
      await blocker.writeAsString('block');
      await expectLater(
        Backups.create(database: db, documents: Directory(blocker.path)),
        throwsA(anything),
      );
      expect(scheduler.status.value.error, contains('Backup failed'));
      expect(
        (await db.allSettings())['backupLastError'],
        contains('Backup failed'),
      );
      await Backups.create(database: db, documents: docs);
      expect(scheduler.status.value.error, isEmpty);
    },
  );
  test('stop cancels a start that is still loading settings', () async {
    final starting = scheduler.start(db);
    await scheduler.stop();
    await starting;
    expect(scheduler.isStarted, isFalse);
    await scheduler.checkDue();
    expect(await Backups.list(documents: docs), isEmpty);
  });
}
