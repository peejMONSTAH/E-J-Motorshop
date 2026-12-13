import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../data/database.dart';
import '../main.dart';

/// Portable SQLite backups embed product photos in the same file.
class Backups {
  static const keep = 30;
  static Future<void> _pending = Future<void>.value();
  static bool _restoring = false;
  static final status = ValueNotifier(const BackupStatus());

  /// Also used before database shutdown: manual and automatic work must finish.
  static Future<void> waitForPending() => _pending;

  static Future<Directory> dir({Directory? documents}) async {
    final root = documents ?? await getApplicationDocumentsDirectory();
    return Directory(p.join(root.path, 'Motorshop Backups'))
      ..createSync(recursive: true);
  }

  static Future<File> liveDbFile({Directory? documents}) async => File(
    p.join(
      (documents ?? await getApplicationDocumentsDirectory()).path,
      'motorshop.sqlite',
    ),
  );

  static Future<List<File>> list({Directory? documents}) async {
    return (await dir(documents: documents))
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.sqlite'))
        .toList()
      ..sort((a, b) => b.path.compareTo(a.path));
  }

  static Future<File> create({
    String tag = 'manual',
    AppDatabase? database,
    Directory? documents,
  }) {
    if (_restoring && tag != 'before-restore') {
      return Future.error(StateError('A database restore is in progress.'));
    }
    final result = _pending.then(
      (_) => _create(tag: tag, database: database ?? db, documents: documents),
    );
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  static Future<File> _create({
    required String tag,
    required AppDatabase database,
    Directory? documents,
  }) async {
    status.value = status.value.copyWith(isRunning: true, error: '');
    File? file;
    var completed = false;
    try {
      final name =
          'motorshop_${DateFormat('yyyyMMdd_HHmmss_SSS').format(DateTime.now())}_$tag.sqlite';
      file = File(p.join((await dir(documents: documents)).path, name));
      await database.backupTo(file.path);
      final snapshot = sqlite3.open(file.path);
      try {
        snapshot.execute(
          'CREATE TABLE IF NOT EXISTS backup_images (product_id INTEGER PRIMARY KEY, filename TEXT NOT NULL, bytes BLOB NOT NULL)',
        );
        snapshot.execute('DELETE FROM backup_images');
        for (final row in snapshot.select(
          'SELECT id, image_path FROM products WHERE image_path IS NOT NULL',
        )) {
          final source = File(row['image_path'] as String);
          if (!await source.exists()) continue;
          final filename = '${row['id']}${p.extension(source.path)}';
          snapshot.execute('INSERT INTO backup_images VALUES (?, ?, ?)', [
            row['id'],
            filename,
            await source.readAsBytes(),
          ]);
        }
      } finally {
        snapshot.close();
      }
      completed = true;
      final at = DateTime.now();
      status.value = status.value.copyWith(
        lastSuccessAt: at,
        lastSuccessPath: file.path,
      );
      // A metadata failure must not delete or label this valid snapshot as failed.
      try {
        await database.saveSettings({
          'backupLastSuccessAt': at.toIso8601String(),
          'backupLastSuccessPath': file.path,
          'backupLastError': '',
        });
      } catch (e) {
        status.value = status.value.copyWith(
          error: 'Backup saved, but its status could not be recorded: $e',
        );
      }
      final files = await list(documents: documents);
      for (final old in files.skip(keep)) {
        try {
          await old.delete();
        } catch (e) {
          status.value = status.value.copyWith(
            error: 'Backup saved; could not remove an old backup: $e',
          );
        }
      }
      return file;
    } catch (e) {
      if (!completed && file != null) {
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {
          // Preserve the original failure if a partial file is locked.
        }
      }
      final message = completed
          ? 'Backup saved; backup housekeeping failed: $e'
          : 'Backup failed: $e';
      status.value = status.value.copyWith(error: message);
      try {
        await database.saveSettings({'backupLastError': message});
      } catch (_) {}
      if (completed) return file!;
      rethrow;
    } finally {
      status.value = status.value.copyWith(isRunning: false);
    }
  }

  static File _restoreMarker(Directory root) =>
      File(p.join(root.path, '.motorshop_restore.json'));

  /// Call before opening the app database. An unfinished install rolls back.
  static Future<void> recoverInterruptedRestore({Directory? documents}) async {
    final root = documents ?? await getApplicationDocumentsDirectory();
    final marker = _restoreMarker(root);
    if (!await marker.exists()) return;
    final record =
        jsonDecode(await marker.readAsString()) as Map<String, dynamic>;
    final name = record['stage'];
    final suffixes = record['suffixes'];
    if (name is! String ||
        !name.startsWith('motorshop_restore_') ||
        p.basename(name) != name ||
        name.contains('/') ||
        name.contains('\\') ||
        name.contains('..') ||
        suffixes is! List ||
        !suffixes.contains('') ||
        suffixes.any((s) => !['', '-wal', '-shm', '-journal'].contains(s))) {
      throw const FormatException('Invalid interrupted restore journal.');
    }
    final stage = Directory(p.join(root.path, name));
    if (!await stage.exists() || FileSystemEntity.isLinkSync(stage.path)) {
      throw const FormatException(
        'Interrupted restore recovery folder is missing or invalid.',
      );
    }
    final live = await liveDbFile(documents: root);
    final rollback = File(p.join(stage.path, 'rollback.sqlite'));
    if (await rollback.exists()) {
      // Keep the rollback copies until all replacements have completed: recovery
      // itself may be interrupted and must be safe to repeat.
      for (final suffix in ['', '-wal', '-shm', '-journal']) {
        final original = File('${rollback.path}$suffix');
        final destination = File('${live.path}$suffix');
        if (await original.exists()) {
          await original.copy(destination.path);
        } else if (!suffixes.contains(suffix) && await destination.exists()) {
          await destination.delete();
        }
      }
    } else if (!await live.exists()) {
      throw const FileSystemException(
        'Neither the live database nor its restore rollback exists.',
      );
    }
    // A durable main database must exist before allowing startup to open it.
    if (!await live.exists() || await live.length() == 0) {
      throw const FileSystemException(
        'Interrupted restore did not recover the database.',
      );
    }
    await marker.delete();
    final photos = Directory(p.join(root.path, 'Motorshop Images', name));
    if (await photos.exists()) await photos.delete(recursive: true);
    await stage.delete(recursive: true);
  }

  static Future<void> autoDaily() async {
    final today = DateFormat('yyyyMMdd').format(DateTime.now());
    if ((await list()).any(
      (f) => p.basename(f.path).startsWith('motorshop_$today'),
    ))
      return;
    await create(tag: 'auto');
  }

  /// Validate and migrate an isolated copy before closing the live database.
  /// The app must exit after a successful restore.
  static Future<void> restore(
    File backup, {
    AppDatabase? database,
    Directory? documents,
  }) async {
    if (_restoring)
      throw StateError('A database restore is already in progress.');
    _restoring = true;
    final scheduler = BackupScheduler.instance;
    final wasRunning = scheduler.isStarted;
    await scheduler.stop();
    var databaseClosed = false;
    try {
      final root = documents ?? await getApplicationDocumentsDirectory();
      final stage = await Directory(root.path).createTemp('motorshop_restore_');
      final candidate = File(p.join(stage.path, 'candidate.sqlite'));
      final live = await liveDbFile(documents: root);
      final rollback = File(p.join(stage.path, 'rollback.sqlite'));
      final photoRoot = Directory(p.join(root.path, 'Motorshop Images'));
      final restoredPhotos = Directory(
        p.join(photoRoot.path, p.basename(stage.path)),
      );
      var installed = false;
      try {
        await backup.copy(candidate.path);
        final check = sqlite3.open(candidate.path);
        try {
          if (check
              .select('PRAGMA integrity_check')
              .any((r) => r.values.first != 'ok')) {
            throw const FormatException('Backup database is corrupt.');
          }
          final version =
              check.select('PRAGMA user_version').first.values.first as int;
          if (version < 1 || version > (database ?? db).schemaVersion) {
            throw const FormatException('Unsupported backup database version.');
          }
          for (final table in [
            'products',
            if (version >= 2) ...['sales', 'sale_items'],
          ]) {
            check.select('SELECT * FROM "$table" LIMIT 0');
          }
        } finally {
          check.close();
        }
        final migrated = AppDatabase(NativeDatabase(candidate));
        try {
          for (final table in migrated.allTables) {
            final columns = await migrated
                .customSelect('PRAGMA table_info("${table.actualTableName}")')
                .get();
            final names = columns.map((r) => r.read<String>('name')).toSet();
            if (!table.$columns.every((c) => names.contains(c.$name))) {
              throw FormatException(
                'Backup has an incomplete ${table.actualTableName} table.',
              );
            }
          }
        } finally {
          await migrated.close();
        }
        final stagedDb = sqlite3.open(candidate.path);
        try {
          if (stagedDb.select('PRAGMA foreign_key_check').isNotEmpty) {
            throw const FormatException(
              'Backup contains broken record references.',
            );
          }
          final embedded = stagedDb
              .select(
                "SELECT name FROM sqlite_master WHERE type='table' AND name='backup_images'",
              )
              .isNotEmpty;
          for (final row in stagedDb.select(
            'SELECT id, image_path FROM products WHERE image_path IS NOT NULL',
          )) {
            String? imagePath;
            if (embedded) {
              final photos = stagedDb.select(
                'SELECT filename, bytes FROM backup_images WHERE product_id = ?',
                [row['id']],
              );
              if (photos.isNotEmpty) {
                final filename = photos.first['filename'];
                if (filename is! String ||
                    p.basename(filename) != filename ||
                    filename.contains('..') ||
                    filename.contains('/') ||
                    filename.contains('\\')) {
                  throw const FormatException('Invalid backup photo path.');
                }
                await restoredPhotos.create(recursive: true);
                imagePath = p.join(restoredPhotos.path, filename);
                await File(
                  imagePath,
                ).writeAsBytes(photos.first['bytes'] as List<int>, flush: true);
              }
            } else if (await File(row['image_path'] as String).exists()) {
              imagePath = row['image_path'] as String;
            }
            stagedDb.execute(
              'UPDATE products SET image_path = ? WHERE id = ?',
              [imagePath, row['id']],
            );
          }
          if (embedded) stagedDb.execute('DROP TABLE backup_images');
        } finally {
          stagedDb.close();
        }
        await create(
          tag: 'before-restore',
          database: database,
          documents: root,
        );
        await (database ?? db).close();
        databaseClosed = true;
        // Keep the original and its SQLite sidecars together until installation succeeds.
        final marker = _restoreMarker(root);
        final originalSuffixes = [
          '',
          '-wal',
          '-shm',
          '-journal',
        ].where((suffix) => File('${live.path}$suffix').existsSync()).toList();
        if (!originalSuffixes.contains('')) {
          throw const FileSystemException(
            'The live database is missing; restore was not installed.',
          );
        }
        if (await marker.exists()) {
          throw const FileSystemException(
            'An earlier restore must be recovered before another restore.',
          );
        }
        final pendingMarker = File('${marker.path}.tmp');
        await pendingMarker.writeAsString(
          jsonEncode({
            'stage': p.basename(stage.path),
            'suffixes': originalSuffixes,
          }),
          flush: true,
        );
        await pendingMarker.rename(marker.path);
        final moved = <String>[];
        try {
          for (final suffix in ['', '-wal', '-shm', '-journal']) {
            final original = File('${live.path}$suffix');
            if (await original.exists()) {
              await original.rename('${rollback.path}$suffix');
              moved.add(suffix);
            }
          }
          await candidate.rename(live.path);
          await marker.delete();
          installed = true;
        } catch (_) {
          // The journal also handles failures after candidate installation.
          if (moved.contains('')) {
            await recoverInterruptedRestore(documents: root);
          } else {
            await marker.delete();
          }
          rethrow;
        }
      } finally {
        if (!installed && await restoredPhotos.exists()) {
          await restoredPhotos.delete(recursive: true);
        }
        // If rollback itself fails, preserve the original for manual recovery.
        final hasRecoveryFiles = [
          '',
          '-wal',
          '-shm',
          '-journal',
        ].any((suffix) => File('${rollback.path}$suffix').existsSync());
        if ((installed || !hasRecoveryFiles) && await stage.exists()) {
          await stage.delete(recursive: true);
        }
      }
    } catch (_) {
      if (wasRunning && !databaseClosed) {
        await scheduler.start(database ?? db);
      }
      rethrow;
    } finally {
      _restoring = false;
    }
  }
}

@immutable
class BackupStatus {
  const BackupStatus({
    this.intervalHours = 4,
    this.lastSuccessAt,
    this.lastSuccessPath,
    this.error = '',
    this.isRunning = false,
  });
  final int intervalHours;
  final DateTime? lastSuccessAt;
  final String? lastSuccessPath;
  final String error;
  final bool isRunning;
  DateTime? get nextDue => lastSuccessAt?.add(Duration(hours: intervalHours));
  BackupStatus copyWith({
    int? intervalHours,
    DateTime? lastSuccessAt,
    String? lastSuccessPath,
    String? error,
    bool? isRunning,
  }) => BackupStatus(
    intervalHours: intervalHours ?? this.intervalHours,
    lastSuccessAt: lastSuccessAt ?? this.lastSuccessAt,
    lastSuccessPath: lastSuccessPath ?? this.lastSuccessPath,
    error: error ?? this.error,
    isRunning: isRunning ?? this.isRunning,
  );
}

/// Runs only while the POS is open; overdue backups run on the next startup.
class BackupScheduler {
  BackupScheduler({
    this.documents,
    DateTime Function()? now,
    this.tickInterval = const Duration(minutes: 1),
  }) : _now = now ?? DateTime.now;
  static final instance = BackupScheduler();
  final Directory? documents;
  final DateTime Function() _now;
  final Duration tickInterval;
  ValueNotifier<BackupStatus> get status => Backups.status;
  AppDatabase? _database;
  Timer? _timer;
  Future<void>? _check;
  int _generation = 0;
  bool get isStarted => _database != null;

  Future<void> start(AppDatabase database) async {
    final generation = ++_generation;
    await _stopWork();
    if (generation != _generation) return;
    final saved = await database.allSettings();
    if (generation != _generation) return;
    final interval = int.tryParse(saved['backupIntervalHours'] ?? '') ?? 4;
    status.value = BackupStatus(
      intervalHours: const [1, 4, 8, 24].contains(interval) ? interval : 4,
      lastSuccessAt: DateTime.tryParse(saved['backupLastSuccessAt'] ?? ''),
      lastSuccessPath: saved['backupLastSuccessPath'],
      error: saved['backupLastError'] ?? '',
    );
    _database = database;
    _timer = Timer.periodic(tickInterval, (_) => unawaited(checkDue()));
    // Do not block sign-in on filesystem work.
    unawaited(checkDue());
  }

  Future<void> stop() async {
    ++_generation;
    await _stopWork();
  }

  Future<void> _stopWork() async {
    _timer?.cancel();
    _timer = null;
    _database = null;
    await _check;
    await Backups.waitForPending();
  }

  Future<void> setIntervalHours(int hours) async {
    if (!const [1, 4, 8, 24].contains(hours)) throw ArgumentError.value(hours);
    final database = _database;
    if (database == null) throw StateError('Backup scheduler is not started.');
    await database.saveSettings({'backupIntervalHours': '$hours'});
    status.value = status.value.copyWith(intervalHours: hours);
    await checkDue();
  }

  Future<void> checkDue() {
    if (_check != null) return _check!;
    final database = _database;
    if (database == null || status.value.isRunning) return Future.value();
    final due = status.value.nextDue;
    if (due != null && _now().isBefore(due)) return Future.value();
    return _check = _run(database).whenComplete(() => _check = null);
  }

  Future<void> _run(AppDatabase database) async {
    try {
      await Backups.create(
        tag: 'scheduled',
        database: database,
        documents: documents,
      );
    } catch (_) {
      // create records a visible failure; retry at the next minute tick.
    }
  }
}
